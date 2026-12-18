import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/indexing/utils/pending_reindex_store.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/widgets/feedback/indexing_warning.dart';
import 'package:path/path.dart' as p;

import '../../support/search_engine_test_init.dart';
import '../../test_helpers/memory_cache_provider.dart';

/// issue #7676: כשל בקריאת רשימת הספרים מהאינדקס אינו "אין אינדקס".
/// אחרת החיפוש נחסם ב"אינדקס לא קיים" והאינדוקס הבא בונה הכול מחדש.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final engineReady = await tryInitSearchEngine();
  const indexedBook = 'ספרים/בראשית.txt';

  group('TantivyDataProvider — כשל בקריאת הספרים המאונדקסים', () {
    late Directory root;
    late Directory indexDir;
    late int reads;
    late List<String?> loggedPaths;

    setUp(() async {
      if (!engineReady) return;
      root = Directory.systemTemp.createTempSync('otzaria_books_read_');
      indexDir = Directory(p.join(root.path, 'index'))..createSync();
      await Settings.init(cacheProvider: MemoryCacheProvider());
      await Settings.setValue(SettingsRepository.keyIndexPath, indexDir.path);
      await Settings.setValue(
        SettingsRepository.keyLibraryPath,
        p.join(root.path, 'books'),
      );
      AppPaths.debugOverrideDataRootPath(p.join(root.path, 'data'));
      reads = 0;
      loggedPaths = [];
      TantivyDataProvider.indexedBooksReadFailureLog = (path, error, stack) =>
          loggedPaths.add(path);
      // הסינגלטון פותח מנוע כבר ביצירתו — ממתינים לו לפני החלפת הקריאה.
      try {
        await TantivyDataProvider.instance.engine;
      } on StateError {
        // אחרי dispose בטסט הקודם המנוע סגור; reopenIndex פותח אותו.
      }
    });

    tearDown(() async {
      if (!engineReady) return;
      TantivyDataProvider.readIndexedFilePaths = (engine) =>
          engine.getIndexedFilePaths();
      TantivyDataProvider.indexedBooksReadFailureLog = (_, _, _) {};
      await TantivyDataProvider.instance.dispose();
      AppPaths.debugOverrideDataRootPath(null);
      await Settings.clearCache();
      try {
        root.deleteSync(recursive: true);
      } on FileSystemException {
        // ב-Windows המנוע עלול להחזיק קבצים פתוחים בסיום הטסט.
      }
    });

    test('כשל חולף: הקריאה חוזרת והאינדקס הקיים נשאר בשימוש', () async {
      TantivyDataProvider.readIndexedFilePaths = (engine) async {
        if (reads++ == 0) throw StateError('read failed');
        return [indexedBook];
      };
      final provider = TantivyDataProvider.instance;

      await provider.reopenIndex(force: true);
      await provider.engine;

      expect(provider.collectDiagnostics()['indexedBooksStatus'], 'loaded');
      expect(reads, 2);
      expect(provider.indexedFilePaths, {indexedBook});
      expect(provider.isInitialized.value, isTrue);
      expect(
        isSearchBlockedByMissingIndex(providerInitialized: true),
        isFalse,
      );
      expect(loggedPaths, isEmpty, reason: 'כשל שהתאושש אינו שגיאה');
    }, skip: engineReady ? false : searchEngineSkipReason);

    test(
      'כשל מתמשך: המנוע זמין ולא מוצג "אינדקס לא קיים"; הקריאה מנוסה שוב',
      () async {
        var failing = true;
        TantivyDataProvider.readIndexedFilePaths = (engine) async {
          reads++;
          if (failing) throw StateError('read failed');
          return [indexedBook];
        };
        final provider = TantivyDataProvider.instance;

        await provider.reopenIndex(force: true);

        // קבוצה ריקה אחרי כשל אינה "אינדקס ריק": האינדוקס הבא היה מסיק
        // שאף ספר אינו מאונדקס ובונה את כל האינדקס מחדש.
        expect(provider.isInitialized.value, isFalse);
        expect(
          isSearchBlockedByMissingIndex(
            providerInitialized: provider.isInitialized.value,
          ),
          isFalse,
        );
        expect(reads, 2, reason: 'ניסיון חוזר אחד בלבד');
        expect(provider.collectDiagnostics()['indexedBooksStatus'], 'failed');
        expect(loggedPaths, [indexDir.path], reason: 'נרשם ב-errors.txt');
        // המנוע עצמו נשאר פתוח לחיפוש על האינדקס בדיסק.
        await provider.engine;
        expect(provider.isTempFallback, isFalse);
        expect(provider.activeIndexPath, indexDir.path);

        failing = false;
        expect(await provider.indexedBooksReady(), isTrue);

        expect(provider.indexedFilePaths, {indexedBook});
        expect(provider.isInitialized.value, isTrue);
        expect(provider.collectDiagnostics()['indexedBooksStatus'], 'loaded');
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );

    test('איפוס אינו מכניס לאינדקס החדש ספרים מקריאה קודמת', () async {
      final provider = TantivyDataProvider.instance;
      TantivyDataProvider.readIndexedFilePaths = (_) async =>
          throw StateError('read failed');
      await provider.reopenIndex(force: true);
      final oldEngine = await provider.engine;
      final started = Completer<void>();
      final oldPaths = Completer<List<String>>();
      TantivyDataProvider.readIndexedFilePaths = (engine) {
        if (!identical(engine, oldEngine)) return engine.getIndexedFilePaths();
        started.complete();
        return oldPaths.future;
      };

      final retry = provider.indexedBooksReady();
      final concurrent = provider.indexedBooksReady();
      await started.future;
      try {
        await provider.clear();
        expect(oldEngine.isDisposed, isTrue);
        expect(provider.isInitialized.value, isTrue);
      } finally {
        oldPaths.complete([indexedBook]);
      }
      expect(await retry, isFalse);
      expect(await concurrent, isFalse);
      expect(provider.indexedFilePaths, isEmpty);
    }, skip: engineReady ? false : searchEngineSkipReason);

    test('סגירה מבטלת ניסיון נוסף אחרי כשל בקריאה', () async {
      final provider = TantivyDataProvider.instance;
      TantivyDataProvider.readIndexedFilePaths = (_) async =>
          throw StateError('read failed');
      await provider.reopenIndex(force: true);
      final oldEngine = await provider.engine;
      final started = Completer<void>();
      final oldPaths = Completer<List<String>>();
      var attempts = 0;
      TantivyDataProvider.readIndexedFilePaths = (_) {
        if (++attempts == 1) started.complete();
        return oldPaths.future;
      };

      final retry = provider.indexedBooksReady();
      await started.future;
      try {
        await provider.dispose();
        expect(oldEngine.isDisposed, isTrue);
      } finally {
        oldPaths.completeError(StateError('read failed'));
      }
      expect(await retry, isFalse);
      expect(attempts, 1);
      expect(provider.indexedFilePaths, isEmpty);
      expect(loggedPaths, [indexDir.path]);
    }, skip: engineReady ? false : searchEngineSkipReason);

    group('כשל מתמשך: המנוע זמין, רק רשימת הספרים אינה מוכנה', () {
      final book = TextBook(id: 7676, title: 'בראשית');
      final library = Library(categories: [])..books.add(book);
      late bool failing;

      setUp(() async {
        if (!engineReady) return;
        PendingReindexStore.resetMemoryForTesting();
        failing = true;
        TantivyDataProvider.readIndexedFilePaths = (engine) async {
          reads++;
          if (failing) throw StateError('read failed');
          return [BookIdentity.indexedFilePath(book)];
        };
        await TantivyDataProvider.instance.reopenIndex(force: true);
      });

      tearDown(PendingReindexStore.resetMemoryForTesting);

      test(
        'בדיקת הסטטוס בעלייה מסתיימת בלי חריגה לא מטופלת (issue #7676)',
        () async {
          final bloc = IndexingBloc(
            IndexingRepository(TantivyDataProvider.instance),
          );
          addTearDown(bloc.close);
          final settled = bloc.stream.first;

          // חריגה ב-handler מכשילה את הבדיקה כשגיאה לא מטופלת.
          bloc.add(CheckIndexStatus(library));
          await settled.timeout(const Duration(seconds: 5));

          // בלי הרשימה אין ספרים "חסרים" — לא מתחילים בנייה מחדש.
          expect(bloc.state, isA<IndexingComplete>());
          expect(TantivyDataProvider.instance.isInitialized.value, isFalse);
        },
        skip: engineReady ? false : searchEngineSkipReason,
      );

      test(
        'דחיית אינדוקס שומרת שינוי בספר קיים גם כשהקריאה נכשלת (issue #7676)',
        () async {
          final provider = TantivyDataProvider.instance;
          final repository = IndexingRepository(provider);
          final bloc = IndexingBloc(repository);
          addTearDown(bloc.close);
          final settled = bloc.stream.first;

          bloc.add(DeferIndexing(library, changedBooks: [book]));
          await settled.timeout(const Duration(seconds: 5));

          final store = PendingReindexStore.forIndex(provider.activeIndexPath)!;
          expect(await store.load(), {BookIdentity.indexedFilePath(book)});

          // הקריאה התאוששה והספר עדיין באינדקס: רק השינוי השמור מגלה אותו.
          failing = false;
          expect(await repository.hasUnindexedBooks(library), isTrue);
          expect(provider.indexedFilePaths, {
            BookIdentity.indexedFilePath(book),
          });
          expect(provider.isInitialized.value, isTrue);
        },
        skip: engineReady ? false : searchEngineSkipReason,
      );

      test(
        'הבדיקות שלפני עדכון הספרייה בעלייה אינן זורקות (issue #7676)',
        () async {
          // _runStartupLibraryUpdate קורא לשתיהן לפני StartLibraryUpdate;
          // חריגה בהן ביטלה את עדכון הספרייה כשהאינדוקס האוטומטי פעיל.
          final repository = IndexingRepository(TantivyDataProvider.instance);

          expect(await repository.requiresManualReindex(library), isFalse);
          expect(await repository.hasUnindexedBooks(library), isFalse);
        },
        skip: engineReady ? false : searchEngineSkipReason,
      );
    });
  });
}
