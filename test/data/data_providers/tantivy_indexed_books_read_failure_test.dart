import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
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
      'כשל מתמשך: לא מוצג "אינדקס לא קיים", והגישה הבאה פותחת וקוראת מחדש',
      () async {
        var failing = true;
        TantivyDataProvider.readIndexedFilePaths = (engine) async {
          reads++;
          if (failing) throw StateError('read failed');
          return [indexedBook];
        };
        final provider = TantivyDataProvider.instance;

        await expectLater(provider.reopenIndex(force: true), throwsStateError);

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

        failing = false;
        await provider.engine;

        expect(provider.indexedFilePaths, {indexedBook});
        expect(provider.isInitialized.value, isTrue);
        expect(provider.isTempFallback, isFalse);
        expect(provider.activeIndexPath, indexDir.path);
      },
      skip: engineReady ? false : searchEngineSkipReason,
    );
  });
}
