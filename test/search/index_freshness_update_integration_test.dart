import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/indexing/models/index_update_mode.dart';
import 'package:otzaria/indexing/models/indexing_resource_policy.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/indexing/utils/pending_reindex_store.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/utils/index_freshness_warner.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../support/search_engine_test_init.dart';
import '../test_helpers/memory_cache_provider.dart';

/// מקור הספר בלבד מוזרק: קובץ טקסט אמיתי, עם מונה קריאות ושער לביטול.
/// בדיקת הטריות, התור, רשימת העבודה וכתיבת האינדקס נשארים אמיתיים.
class _FileBook extends TextBook {
  _FileBook(this.file, String name)
    : super(title: name, filePath: file.path, source: BookSource.user);

  final File file;
  int reads = 0;
  Completer<void>? entered;
  Completer<void>? gate;

  @override
  Future<String> get text async {
    reads++;
    if (entered?.isCompleted == false) entered!.complete();
    await gate?.future;
    return file.readAsString();
  }
}

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final engineReady = await tryInitSearchEngine();
  final warner = IndexFreshnessWarner.instance;

  group('עדכון מהאזהרה מול מנוע אמיתי', () {
    late Directory root;
    late String indexPath;
    late SearchEngine engine;
    late TantivyDataProvider provider;
    late IndexingRepository repository;
    late IndexingBloc bloc;
    late Library library;
    late _FileBook a;
    late _FileBook b;
    late _FileBook pending;
    late _FileBook missing;
    late List<VoidCallback> actions;

    Future<void> settle() async {
      final done = Completer<void>();
      bloc.add(IndexingWorkBarrier(onSettled: done.complete));
      await done.future.timeout(const Duration(seconds: 15));
    }

    for (final change in ['library', 'engine', 'same']) {
      test('פעולה ממתינה בתור מול דור $change', () async {
        await a.file.writeAsString('<h1>ספר א</h1>\nתוכן חדש בספר הראשון');
        await warner.warnIfContentDrifted(a, indexingBloc: bloc);
        await settle();
        a.reads = 0;
        final held = Completer<void>();
        final release = Completer<void>();
        b.entered = held;
        b.gate = release;
        final otherLibrary = Library(categories: [])..books.add(b);
        bloc.add(RunIndexing(otherLibrary, books: const [], changedBooks: [b]));
        try {
          await held.future.timeout(const Duration(seconds: 15));
          actions.single();
          if (change == 'library') {
            DataRepository.instance.library = Future.value(
              Library(categories: []),
            );
          } else if (change == 'engine') {
            provider.engine = Future.value(engine);
          }
        } finally {
          release.complete();
        }
        await settle();
        expect(
          a.reads,
          change == 'same' ? 2 : 0,
          reason: 'הספר נבדק ונכתב רק אם הדור שעליו התבססה הבקשה עוד בתוקף',
        );
      });
    }

    test('עדכון שכבר טופל בריצה אחרת אינו נכתב שוב', () async {
      await a.file.writeAsString('<h1>ספר א</h1>\nתוכן חדש בספר הראשון');
      await warner.warnIfContentDrifted(a, indexingBloc: bloc);
      await settle();
      bloc.add(StartIndexing(library));
      await settle();
      a.reads = 0;
      final progress = <IndexingInProgress>[];
      final listener = bloc.stream
          .where((state) => state is IndexingInProgress)
          .cast<IndexingInProgress>()
          .listen(progress.add);
      addTearDown(listener.cancel);
      actions.single();
      var settledRuns = 0;
      bloc.add(
        RunIndexing(
          library,
          changedBooks: [a],
          shouldRun: () => Future.value(false),
          onSettled: () => settledRuns++,
        ),
      );
      await settle();
      expect(progress, isEmpty);
      expect(a.reads, lessThanOrEqualTo(1));
      expect(settledRuns, 1);
    });

    test('החלפת ספרייה בזמן אימות חוזר מבטלת את הכתיבה', () async {
      await a.file.writeAsString('<h1>ספר א</h1>\nתוכן חדש בספר הראשון');
      await warner.warnIfContentDrifted(a, indexingBloc: bloc);
      await settle();
      provider.isIndexing.value = true;
      provider.isIndexing.value = false;
      a.reads = 0;
      a.entered = Completer<void>();
      a.gate = Completer<void>();
      actions.single();
      await a.entered!.future.timeout(const Duration(seconds: 15));
      DataRepository.instance.library = Future.value(Library(categories: []));
      a.gate!.complete();
      await settle();
      expect(a.reads, 1, reason: 'בוצע אימות ללא כתיבה נוספת');
    });

    void connect() {
      provider = TantivyDataProvider.forTesting(Future.value(engine))
        ..activeIndexPath = indexPath
        ..isInitialized.value = true;
      repository = IndexingRepository(
        provider,
        sampleResources: () async => const IndexingResourcePolicy(
          cpuCount: 2,
          mobile: false,
          totalRamMb: 2048,
        ),
      );
      bloc = IndexingBloc(
        repository,
        indexFreeBytes: () async => -1,
        reportFailures: (_, _) {},
      );
      warner.providerResolver = () => provider;
      warner.debugActionNotifier = ({
        required String message,
        required String actionLabel,
        required VoidCallback onAction,
        required actionPlacement,
        AppWindowKeys? window,
      }) => actions.add(onAction);
    }

    setUp(() async {
      if (!engineReady) return;
      await Settings.init(cacheProvider: MemoryCacheProvider());
      await Settings.setValue<bool>(
        SettingsRepository.keyAutoUpdateIndex,
        false,
      );
      warner.resetForTesting();
      PendingReindexStore.resetMemoryForTesting();
      root = await Directory.systemTemp.createTemp('freshness_update');
      indexPath = '${root.path}/index';
      await Directory(indexPath).create();
      Future<_FileBook> book(String name) async {
        final file = File('${root.path}/$name.txt');
        await file.writeAsString('<h1>ספר $name</h1>\nתוכן מקורי של ספר $name');
        return _FileBook(file, name);
      }

      a = await book('א');
      b = await book('ב');
      pending = await book('ממתין');
      missing = await book('חסר');
      library = Library(categories: [])..books.addAll([a, b, pending, missing]);
      DataRepository.instance.library = Future.value(library);
      engine = await SearchEngine.newInstance(path: indexPath);
      actions = [];
      connect();
      final initial = await repository.runIndexing(
        library,
        books: [a, b, pending],
        onProgress: (_, _) {},
      );
      expect(initial.completed, isTrue);
      expect(initial.indexedBooks, 3);
    });

    tearDown(() async {
      if (!engineReady) return;
      warner.resetForTesting();
      if (a.gate != null && !a.gate!.isCompleted) a.gate!.complete();
      repository.cancelIndexing();
      if (!bloc.isClosed) await bloc.close();
      await engine.closeIndexWriter();
      engine.dispose();
      PendingReindexStore.resetMemoryForTesting();
      try {
        await root.delete(recursive: true);
      } on FileSystemException {
        // Windows עשוי לשמור reader פתוח עד לשחרור משאבי המנוע.
      }
    });

    for (final includePending in [false, true]) {
      test(
        'מחליף את א ושינויים ממתינים=$includePending, בלי לכתוב מחדש את ב',
        () async {
          final bKey = BookIdentity.indexedFilePath(b);
          final oldB = await engine.getBookTextFingerprint(filePath: bKey);
          await a.file.writeAsString(
            '<h1>ספר א</h1>\nתוכן חדש אחרי שינוי הספר הראשון',
          );
          if (includePending) {
            await pending.file.writeAsString(
              '<h1>ממתין</h1>\nגם ספר זה השתנה קודם',
            );
            await repository.rememberChangedBooks([pending]);
          }
          await warner.warnIfContentDrifted(a, indexingBloc: bloc);
          await settle();
          expect(actions, hasLength(1));
          expect(provider.isIndexing.value, isFalse);
          for (final book in [a, b, pending, missing]) {
            book.reads = 0;
          }
          actions.single();
          await settle();
          expect(a.reads, greaterThan(0));
          expect(b.reads, 0);
          expect(pending.reads, includePending ? greaterThan(0) : 0);
          expect(missing.reads, 0);
          expect(await engine.getBookTextFingerprint(filePath: bKey), oldB);
          expect(
            await repository.textBookContentMatchesIndex(
              a,
              await engine.getBookTextFingerprint(
                filePath: BookIdentity.indexedFilePath(a),
              ),
            ),
            isTrue,
          );
          expect(
            provider.indexedFilePaths,
            isNot(contains(BookIdentity.indexedFilePath(missing))),
          );
          expect(
            await PendingReindexStore.forIndex(indexPath)!.load(),
            isEmpty,
          );
          expect(IndexUpdateMode.readStored(), IndexUpdateMode.off);
          await warner.warnIfContentDrifted(a, indexingBloc: bloc);
          expect(
            actions,
            hasLength(1),
            reason: 'אחרי עדכון מוצלח אין אזהרה חוזרת',
          );
        },
      );
    }

    test('ביטול באמצע טעינה שומר את ההחלפה גם אחרי פתיחה מחדש', () async {
      await a.file.writeAsString(
        '<h1>ספר א</h1>\nתוכן חדש שנשמר גם אחרי ביטול',
      );
      await warner.warnIfContentDrifted(a, indexingBloc: bloc);
      await settle();
      a.entered = Completer<void>();
      a.gate = Completer<void>();
      actions.single();
      await a.entered!.future.timeout(const Duration(seconds: 15));
      final stopped = bloc.stream.firstWhere(
        (state) => state is IndexingStopped,
      );
      bloc.add(CancelIndexing());
      await stopped.timeout(const Duration(seconds: 2));
      a.gate!.complete();
      await settle();
      final key = BookIdentity.indexedFilePath(a);
      PendingReindexStore.resetMemoryForTesting();
      expect(
        await PendingReindexStore.forIndex(indexPath)!.load(),
        contains(key),
      );

      await bloc.close();
      warner.resetForTesting();
      await engine.closeIndexWriter();
      engine.dispose();
      engine = await SearchEngine.newInstance(path: indexPath);
      a.entered = null;
      a.gate = null;
      actions.clear();
      connect();
      provider.indexedFilePaths.addAll(await engine.getIndexedFilePaths());
      a.reads = b.reads = 0;
      // כמו „עדכן” בהגדרות הספרייה אחרי חזרה לתוכנה: העבודה שנשמרה
      // נטענת מהדיסק, וספרים קיימים שלא השתנו אינם נכתבים מחדש.
      bloc.add(StartIndexing(library));
      await settle();
      expect(a.reads, greaterThan(0));
      expect(b.reads, 0);
      expect(await PendingReindexStore.forIndex(indexPath)!.load(), isEmpty);
      expect(IndexUpdateMode.readStored(), IndexUpdateMode.off);
      await warner.warnIfContentDrifted(a, indexingBloc: bloc);
      expect(actions, isEmpty);
    });
  }, skip: engineReady ? false : searchEngineSkipReason);
}
