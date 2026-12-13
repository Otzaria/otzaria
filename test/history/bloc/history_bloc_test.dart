import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/history/history_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/workspaces/workspace_scope.dart';

class _BlockingHistoryRepository extends HistoryRepository {
  final loadStarted = Completer<void>();
  final releaseLoad = Completer<List<Bookmark>>();
  final firstSaveStarted = Completer<void>();
  final releaseFirstSave = Completer<void>();
  int saveCount = 0;

  @override
  Future<List<Bookmark>> load() {
    loadStarted.complete();
    return releaseLoad.future;
  }

  /// מה ש"על הדיסק". [mutate] האמיתי קורא אותו מחדש לפני כל החלה, וזה מה
  /// שהופך שתי כתיבות רצופות לצטברות במקום לדרוס.
  List<Bookmark> stored = [];

  @override
  Future<List<Bookmark>> mutate(
    List<Bookmark> Function(List<Bookmark> current) apply,
  ) async {
    saveCount++;
    if (saveCount == 1) {
      firstSaveStarted.complete();
      await releaseFirstSave.future;
    }
    stored = List<Bookmark>.from(apply(List<Bookmark>.from(stored)));
    return List<Bookmark>.from(stored);
  }
}

class _MemoryHistoryRepository extends HistoryRepository {
  List<Bookmark> stored = [];

  @override
  Future<void> clear() async => stored = [];

  @override
  Future<List<Bookmark>> load() async => stored;

  @override
  Future<List<Bookmark>> mutate(
    List<Bookmark> Function(List<Bookmark> current) apply,
  ) async {
    stored = List<Bookmark>.from(apply(List<Bookmark>.from(stored)));
    return List<Bookmark>.from(stored);
  }
}

class _ReloadingHistoryRepository extends HistoryRepository {
  final changes = StreamController<void>.broadcast();
  final initialLoadStarted = Completer<void>();
  final reloadStarted = Completer<void>();
  final initialLoad = Completer<List<Bookmark>>();
  final reload = Completer<List<Bookmark>>();

  @override
  Stream<void> get remoteChanges => changes.stream;

  @override
  Future<List<Bookmark>> load() {
    if (!initialLoadStarted.isCompleted) {
      initialLoadStarted.complete();
      return initialLoad.future;
    }
    reloadStarted.complete();
    return reload.future;
  }
}

Bookmark _bookmark(String title) => Bookmark(
  ref: title,
  book: TextBook(title: title),
  index: 0,
);

void main() {
  for (final staleError in [false, true]) {
    test('טעינה מחלון אחר מבטלת טעינה ישנה (שגיאה: $staleError)', () async {
      final repository = _ReloadingHistoryRepository();
      final bloc = HistoryBloc(repository);
      addTearDown(() async {
        await bloc.close();
        await repository.changes.close();
      });
      await repository.initialLoadStarted.future;

      repository.changes.add(null);
      await repository.reloadStarted.future;
      final loaded = bloc.stream.firstWhere((state) => state is HistoryLoaded);
      repository.reload.complete([]);
      await loaded;

      if (staleError) {
        repository.initialLoad.completeError(StateError('stale read'));
      } else {
        repository.initialLoad.complete([_bookmark('ספר שנמחק בחלון אחר')]);
      }
      await Future<void>.delayed(Duration.zero);

      expect(bloc.state, isA<HistoryLoaded>());
      expect(bloc.state.history, isEmpty);
    });
  }

  for (final staleError in [false, true]) {
    test('טעינה ישנה אינה דורסת כתיבה (שגיאה: $staleError)', () async {
      final repository = _BlockingHistoryRepository();
      final bloc = HistoryBloc(repository);
      addTearDown(bloc.close);
      await repository.loadStarted.future;

      final opened = _bookmark('ספר א');
      final written = bloc.stream.firstWhere(
        (state) => state is HistoryLoaded && state.history.isNotEmpty,
      );
      bloc.add(BulkAddHistory([opened]));
      await repository.firstSaveStarted.future;
      repository.releaseFirstSave.complete();
      await written;

      // הטעינה קראה את המסד לפני הכתיבה, ומסתיימת רק עכשיו.
      if (staleError) {
        repository.releaseLoad.completeError(StateError('stale read'));
      } else {
        repository.releaseLoad.complete([]);
      }
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(bloc.state, isA<HistoryLoaded>());
      expect(bloc.state.history, [opened]);
    });
  }

  test('כתיבות היסטוריה רצופות נשמרות בלי לדרוס זו את זו', () async {
    final repository = _BlockingHistoryRepository();
    final bloc = HistoryBloc(repository);
    addTearDown(bloc.close);

    await repository.loadStarted.future;
    final loaded = bloc.stream.firstWhere((state) => state is HistoryLoaded);
    repository.releaseLoad.complete([]);
    await loaded;

    final first = _bookmark('ספר א');
    final second = _bookmark('ספר ב');
    bloc.add(BulkAddHistory([first]));
    await repository.firstSaveStarted.future;

    bloc.add(BulkAddHistory([second]));
    await Future<void>.delayed(Duration.zero);
    expect(repository.saveCount, 1);

    repository.releaseFirstSave.complete();
    await bloc.stream.firstWhere((state) => state.history.length == 2);

    expect(bloc.state.history.map((bookmark) => bookmark.book.title), [
      'ספר ב',
      'ספר א',
    ]);
  });

  group('רשומת היסטוריה לפי זהות הספר ולא לפי כותרת', () {
    Future<HistoryBloc> loadedBloc() async {
      final bloc = HistoryBloc(_MemoryHistoryRepository());
      addTearDown(bloc.close);
      await bloc.stream.firstWhere((state) => state is HistoryLoaded);
      return bloc;
    }

    Future<List<Bookmark>> addAll(
      HistoryBloc bloc,
      List<Bookmark> entries,
    ) async {
      for (final entry in entries) {
        bloc.add(BulkAddHistory([entry]));
        await bloc.stream.firstWhere(
          (state) => identical(state.history.firstOrNull, entry),
        );
      }
      return bloc.state.history;
    }

    test('פתיחת ה-PDF של מסכת אינה מוחקת את מיקום הקריאה בטקסט', () async {
      final bloc = await loadedBloc();
      final text = Bookmark(
        ref: 'ברכות ה א',
        book: TextBook(id: 103, title: 'ברכות', categoryId: 3),
        index: 120,
      );
      final pdf = Bookmark(
        ref: 'ברכות עמוד 16',
        book: PdfBook(
          id: 103,
          title: 'ברכות',
          path: '/books/תלמוד בבלי/ברכות.pdf',
          categoryId: 3,
        ),
        index: 16,
      );

      final history = await addAll(bloc, [text, pdf]);

      expect(history, [pdf, text]);
    });

    test('שני קובצי PDF שונים באותה כותרת נשמרים בנפרד', () async {
      final bloc = await loadedBloc();
      Bookmark pdfAt(String path, int page) => Bookmark(
        ref: 'ברכות עמוד $page',
        book: PdfBook(title: 'ברכות', path: path),
        index: page,
      );
      final first = pdfAt('/books/א/ברכות.pdf', 7);
      final second = pdfAt('/books/ב/ברכות.pdf', 30);

      final history = await addAll(bloc, [first, second]);

      expect(history, [second, first]);
    });

    test('ביקור חוזר באותו ספר מחליף את הרשומה הקודמת שלו', () async {
      final bloc = await loadedBloc();
      Bookmark textAt(int index) => Bookmark(
        ref: 'ברכות $index',
        book: TextBook(id: 103, title: 'ברכות', categoryId: 3),
        index: index,
      );
      final older = textAt(5);
      final newer = textAt(40);

      final history = await addAll(bloc, [older, newer]);

      expect(history, [newer]);
    });
  });

  group('תקרה וניקוי לפי שולחן עבודה', () {
    Bookmark entry(
      String title, {
      String? workspaceId,
      bool isSearch = false,
    }) => Bookmark(
      ref: title,
      book: TextBook(title: title),
      index: 0,
      workspaceId: workspaceId,
      isSearch: isSearch,
    );

    Future<(HistoryBloc, _MemoryHistoryRepository)> loadedBloc(
      List<Bookmark> initial,
    ) async {
      final repository = _MemoryHistoryRepository()..stored = initial;
      final bloc = HistoryBloc(repository);
      addTearDown(bloc.close);
      await bloc.stream.firstWhere((state) => state is HistoryLoaded);
      return (bloc, repository);
    }

    test('היסטוריה עמוסה בשולחן אחד אינה מוחקת את זו של שולחן אחר', () async {
      final other = [
        for (var i = 0; i < 5; i++) entry('b$i', workspaceId: 'b'),
      ];
      final mine = [
        for (var i = 0; i < 200; i++) entry('a$i', workspaceId: 'a'),
      ];
      final (bloc, repository) = await loadedBloc([...mine, ...other]);

      bloc.add(BulkAddHistory([entry('חדש', workspaceId: 'a')]));
      await bloc.stream.firstWhere((s) => s.history.first.ref == 'חדש');

      final stored = repository.stored;
      expect(stored.where((b) => b.workspaceId == 'a'), hasLength(200));
      expect(stored.where((b) => b.workspaceId == 'b'), hasLength(5));
      expect(stored.any((b) => b.ref == 'a199'), isFalse);
    });

    test('ניקוי עם שולחן פעיל מוחק רק את שלו ואת המשותף', () async {
      final scope = WorkspaceScope(activeId: 'a', existingIds: {'a', 'b'});
      final (bloc, repository) = await loadedBloc([
        entry('שלי', workspaceId: 'a'),
        entry('משותף'),
        entry('של אחר', workspaceId: 'b'),
        entry('יתום', workspaceId: 'gone'),
      ]);

      bloc.add(ClearHistory(scope: scope));
      await bloc.stream.firstWhere((s) => s.history.length == 2);

      expect(repository.stored.map((b) => b.ref), ['של אחר', 'יתום']);
    });

    test('ניקוי לא מוחק רשומה ישנה ששמה של שולחן אחר', () async {
      final scope = WorkspaceScope(activeId: 'a', existingIds: {'a', 'b'});
      Bookmark legacy(String title, String name) => Bookmark(
        ref: title,
        book: TextBook(title: title),
        index: 0,
        workspaceName: name,
      );
      final (bloc, repository) = await loadedBloc([
        legacy('ישן שלי', 'גמרא'),
        legacy('ישן אחר', 'הלכה'),
      ]);
      bloc.add(SetCurrentWorkspaceName('גמרא', workspaceId: 'a'));

      bloc.add(ClearHistory(scope: scope));
      await bloc.stream.firstWhere((s) => s.history.length == 1);

      expect(repository.stored.map((b) => b.ref), ['ישן אחר']);
    });

    test('ניקוי בלי שולחן פעיל מוחק הכול', () async {
      final (bloc, repository) = await loadedBloc([
        entry('שלי', workspaceId: 'a'),
        entry('של אחר', workspaceId: 'b'),
      ]);

      bloc.add(ClearHistory());
      await bloc.stream.firstWhere((s) => s.history.isEmpty);

      expect(repository.stored, isEmpty);
    });
  });
}
