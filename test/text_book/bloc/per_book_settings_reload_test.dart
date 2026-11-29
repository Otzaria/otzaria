import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/utils/reading_position.dart';

import '../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late _FileSystem fileSystem;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    root = await Directory.systemTemp.createTemp('per-book-reload');
    AppPaths.debugOverrideDataRootPath(root.path);
    final original = FileSystemData.instance;
    fileSystem = _FileSystem();
    FileSystemData.instance = fileSystem;
    addTearDown(() => FileSystemData.instance = original);
    DivineNamesRepository.instance
      ..clear()
      ..debugIsDatabaseBook = (title, {categoryId, fileType}) async => false;
  });

  tearDown(() async {
    await PerBookSettings.settle();
    DivineNamesRepository.instance
      ..debugIsDatabaseBook = null
      ..clear();
    AppPaths.debugOverrideDataRootPath(null);
    await root.delete(recursive: true);
  });

  TextBookBloc createBloc(
    TextBook book, {
    _Repository? repository,
    _ReadingPosition? position,
    Future<BookProtection> Function(Book)? protectionLoader,
  }) {
    final bloc = TextBookBloc(
      repository: repository ?? _Repository(),
      protectionLoader: protectionLoader ?? (_) async => BookProtection.none,
      bookNotesLoader: (_) async => BookNotes.empty,
      initialState: TextBookInitial.named(book, 0, false, const []),
      readingPosition: position,
    );
    addTearDown(bloc.close);
    return bloc;
  }

  for (final override in [true, false, null]) {
    test('טעינה משמרת שומרת override=$override בלי להמתין לקובץ', () async {
      final book = TextBook(title: 'ספר בדיקה');
      await PerBookSettings.setDefaultCommentaryOpen(book, override);
      final bloc = createBloc(book);
      expect((await _load(bloc)).defaultCommentaryOpen, override);

      final changed = override == true ? false : true;
      await PerBookSettings.setDefaultCommentaryOpen(book, changed);
      await _whileSettingsLocked(book, () async {
        final loaded = await _load(bloc, preserveState: true, fontSize: 26);
        expect(loaded.defaultCommentaryOpen, override);
        expect(loaded.fontSize, 26);
      });

      final reopened = createBloc(book);
      expect((await _load(reopened)).defaultCommentaryOpen, changed);
    });
  }

  test('טעינה משמרת קוראת תצוגה עדכנית כאשר שמירת תצוגה פעילה', () async {
    await Settings.setValue<bool>(
      SettingsRepository.keyEnablePerBookSettings,
      true,
    );
    final book = TextBook(title: 'ספר בדיקה');
    await TextBookPerBookSettings.mutate(
      book,
      (_) => TextBookPerBookSettings(
        defaultCommentaryOpen: true,
        commentatorsFontSize: 21,
      ),
    );
    final bloc = createBloc(book);
    expect((await _load(bloc)).commentatorsFontSize, 21);
    await TextBookPerBookSettings.mutate(
      book,
      (settings) => settings!.copyWith(
        defaultCommentaryOpen: false,
        commentatorsFontSize: 31,
      ),
    );
    late Future<TextBookLoaded> reloaded;
    await _whileSettingsLocked(book, () async {
      fileSystem.beforeSettingsRead = Completer<void>();
      reloaded = _load(bloc, preserveState: true, fontSize: 26);
      await fileSystem.beforeSettingsRead!.future;
      await Future<void>.delayed(Duration.zero);
      expect((bloc.state as TextBookLoaded).fontSize, 18);
    });
    final loaded = await reloaded;
    expect(loaded.defaultCommentaryOpen, isTrue);
    expect(loaded.commentatorsFontSize, 31);
    expect(loaded.fontSize, 26);
  });

  test('פתיחה ראשונה ממתינה לקובץ וקוראת כיבוי מפורש', () async {
    final book = TextBook(title: 'ספר בדיקה');
    await PerBookSettings.setDefaultCommentaryOpen(book, false);
    final bloc = createBloc(book);
    late Future<TextBookLoaded> loaded;
    await _whileSettingsLocked(book, () async {
      fileSystem.beforeSettingsRead = Completer<void>();
      loaded = _load(bloc);
      await fileSystem.beforeSettingsRead!.future;
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state, isA<TextBookLoading>());
    });
    expect((await loaded).defaultCommentaryOpen, isFalse);
  });

  for (final preserveState in [false, true]) {
    test(
      'סגירה בזמן קריאת הגדרות אינה מחיה את הקורא: preserve=$preserveState',
      () async {
        await Settings.setValue<bool>(
          SettingsRepository.keyEnablePerBookSettings,
          preserveState,
        );
        final book = TextBook(title: 'ספר בדיקה');
        await PerBookSettings.setDefaultCommentaryOpen(book, true);
        final repository = _Repository();
        final position = _ReadingPosition();
        addTearDown(position.dispose);
        final pendingProtection = Completer<BookProtection>();
        addTearDown(() {
          if (!pendingProtection.isCompleted) {
            pendingProtection.complete(BookProtection.none);
          }
        });
        var protectionReads = 0;
        final bloc = createBloc(
          book,
          repository: repository,
          position: position,
          protectionLoader: (_) => preserveState && protectionReads++ == 0
              ? Future.value(BookProtection.none)
              : pendingProtection.future,
        );
        if (preserveState) await _load(bloc);
        final checksBeforeRead = repository.continuousReadingChecks;
        final emitted = <TextBookState>[];
        final subscription = bloc.stream.listen(emitted.add);
        addTearDown(subscription.cancel);
        await _whileSettingsLocked(book, () async {
          fileSystem.beforeSettingsRead = Completer<void>();
          bloc.add(_loadEvent(preserveState: preserveState, fontSize: 26));
          await fileSystem.beforeSettingsRead!.future;
          await Future<void>.delayed(Duration.zero);
          await bloc.close();
          expect(position.isObserved, isFalse);
          pendingProtection.completeError(StateError('הכרטיסייה כבר נסגרה'));
          await Future<void>.delayed(Duration.zero);
        });
        await Future<void>.delayed(Duration.zero);
        expect(bloc.isClosed, isTrue);
        expect(
          emitted.whereType<TextBookLoaded>().where(
            (state) => state.fontSize == 26,
          ),
          isEmpty,
        );
        expect(position.isObserved, isFalse);
        expect(repository.continuousReadingChecks, checksBeforeRead);
      },
    );
  }

  test('שגיאת הגנה עדיין מכשילה טעינה של קורא פעיל', () async {
    final book = TextBook(title: 'ספר בדיקה');
    final pendingProtection = Completer<BookProtection>();
    final bloc = createBloc(
      book,
      protectionLoader: (_) => pendingProtection.future,
    );
    final failed = bloc.stream.firstWhere((state) => state is TextBookError);
    await _whileSettingsLocked(book, () async {
      fileSystem.beforeSettingsRead = Completer<void>();
      bloc.add(_loadEvent());
      await fileSystem.beforeSettingsRead!.future;
      pendingProtection.completeError(StateError('בדיקת כשל הגנה'));
      await Future<void>.delayed(Duration.zero);
      expect(bloc.state, isA<TextBookLoading>());
    });
    final error = await failed.timeout(const Duration(seconds: 5));
    expect((error as TextBookError).message, contains('בדיקת כשל הגנה'));
  });
}

LoadContent _loadEvent({bool preserveState = false, double fontSize = 18}) =>
    LoadContent(
      fontSize: fontSize,
      showSplitView: false,
      removeNikud: false,
      loadCommentators: false,
      preserveState: preserveState,
    );

Future<TextBookLoaded> _load(
  TextBookBloc bloc, {
  bool preserveState = false,
  double fontSize = 18,
}) async {
  final loaded = bloc.stream.firstWhere(
    (state) => state is TextBookLoaded && state.fontSize == fontSize,
  );
  bloc.add(_loadEvent(preserveState: preserveState, fontSize: fontSize));
  return await loaded.timeout(const Duration(seconds: 5)) as TextBookLoaded;
}

Future<void> _whileSettingsLocked(
  TextBook book,
  Future<void> Function() action,
) async {
  final entered = Completer<void>();
  final release = Completer<void>();
  final holding = PerBookSettings.runLockedForKey(
    PerBookSettings.bookKey(book),
    () {
      entered.complete();
      return release.future;
    },
  );
  await entered.future;
  try {
    await action();
  } finally {
    release.complete();
    await holding;
    await PerBookSettings.settle();
  }
}

class _ReadingPosition extends ValueNotifier<ReadingPosition?> {
  _ReadingPosition() : super(null);

  bool get isObserved => hasListeners;
}

class _FileSystem implements FileSystemData {
  Completer<void>? beforeSettingsRead;

  @override
  Future<bool> isTanachBook(
    String title, {
    int? categoryId,
    String? fileType,
  }) async {
    beforeSettingsRead?.complete();
    beforeSettingsRead = null;
    return false;
  }

  @override
  Future<Map<String, Map<String, dynamic>>> get metadata async => const {};

  @override
  Future<Map<String, String>> get titleToPath async => const {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repository extends TextBookRepository {
  _Repository() : super(fileSystem: FileSystemData.instance);

  int continuousReadingChecks = 0;

  @override
  Future<bool> supportsContinuousReadingMode(TextBook book) async {
    continuousReadingChecks++;
    return false;
  }

  @override
  Future<String> getBookContent(TextBook book) async => 'שורה';

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async => const BookContentRange(
    startLine: 0,
    endLine: 0,
    totalLines: 1,
    lines: ['שורה'],
  );

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async => const [];

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => const [];

  @override
  Future<List<String>> getAvailableCommentators(TextBook book) async =>
      const [];
}
