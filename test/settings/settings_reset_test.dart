// "איפוס הגדרות" מחזיר העדפות לברירת המחדל, ומשאיר מידע שהמשתמש יצר.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_registry.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/core/ui_snack.dart' show navigatorKey;
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/data/data_providers/hive_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/plugins/services/plugin_correction_session_service.dart';
import 'package:otzaria/plugins/storage/plugin_system_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/dialogs/safer_mode_password_dialog.dart';
import 'package:otzaria/settings/dialogs/settings_reset_flow.dart';
import 'package:otzaria/settings/services/backup_service.dart';
import 'package:otzaria/settings/services/settings_reset.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_preferences.dart';
import 'package:otzaria/settings/tabs/system_settings_tab.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/misc/restart_widget.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;

class _SettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _LibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

/// סופר כמה פעמים העץ נבנה מחדש, כדי לזהות טעינה מחדש של האפליקציה.
class _RestartProbe extends StatefulWidget {
  const _RestartProbe({required this.onStart, required this.child});

  final VoidCallback onStart;
  final Widget child;

  @override
  State<_RestartProbe> createState() => _RestartProbeState();
}

class _RestartProbeState extends State<_RestartProbe> {
  @override
  void initState() {
    super.initState();
    widget.onStart();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

void main() {
  late Directory root;
  late SettingsBloc settings;
  late _LibraryBloc library;

  /// מידע שהמשתמש יצר, ומצב שמחיקתו שוברת משהו.
  Map<String, Object> userData() => {
    'sz:progress_by_id': '{"1":{"2":true}}',
    'sz:tracked_books': '["1"]',
    'sz:last_touched:1': 4,
    'key-calendar-events':
        '[{"id":"a","title":"יארצייט","date":"2020-01-01T00:00:00.000"}]',
    'key-calendar-google-outbox': '{"a":{"deleted":true}}',
    'key-calendar-zman-alerts': '{"unknown":{"minutesBefore":10}}',
    'key-selected-city': 'חיפה',
    'key-calendar-event-duplicates-cleaned': true,
    'key-google-calendar-enabled': true,
    'key-google-calendar-selected-ids': 'primary,family',
    'key-google-calendar-credentials-json': '{"refreshToken":"x"}',
    'key-google-calendar-sync-past-days': 200,
    'key-google-calendar-sync-future-days': 500,
    'key-google-calendar-last-sync': 1234,
    'key-calendar-ics-subscriptions': '[{"url":"https://example.com/a.ics"}]',
    'key-tikkun-bookmarks': '[{"column":3}]',
    'key-tikkun-nav-state': '{"column":3}',
    'personal_note_draft:בראשית:12': '{"text":"טיוטה"}',
    'key-custom-folders': jsonEncode([
      {'path': p.join(root.path, 'my-books'), 'addToDatabase': false},
    ]),
    'key-merge-user-books-into-library': true,
    'key-offline-mode': true,
    'key-attached-libraries': '[]',
    'key-attached-library-folders': '[]',
    'key-attached-library-pending-updates': '{"a":1}',
    'key-declined-official-libraries': '["declined"]',
    'key-published-official-libraries': '["published"]',
    'key-official-adoption-attempts': '{"a":1}',
    'key-rejected-official-packages': '{"b":1}',
    'key-hidden-book-keys': '["hidden"]',
    'key-hidden-category-paths': '["/hidden"]',
    'pending-hidden-index-reconciliation': true,
    'pending-visibility-index-reconciliation': true,
    'key-library-path': p.join(root.path, 'library'),
    'key-library-folder-name': 'אוצריא',
    'key-android-library-root': '/storage/sd',
    'key-db-effective-path': p.join(root.path, 'db'),
    'key-index-path': p.join(root.path, 'my-index'),
    'key-databases-path': p.join(root.path, 'my-databases'),
    'key-hebrew-books-path': p.join(root.path, 'hebrew-books'),
    'key-backup-path': p.join(root.path, 'my-backups'),
    'key-last-auto-backup': '2026-01-01T00:00:00.000',
    'library-update-marker-check-result': 'ok|1',
    'filePickerDirectory:backup.export': root.path,
    'key-saved-alternative-words': '{"אמר":["ויאמר"]}',
    'key-search-saved-scopes': '[{"name":"שלי","facets":["/תנ\\"ך"]}]',
    'key-find-ref-preference-scores': '{"a":1}',
    'key-find-ref-preference-queries': '{"a":[1]}',
    'key-find-ref-recent-queries': '["בראשית א"]',
    'key-seeded-bundled-plugins': 'some.plugin',
    'key-plugin-store-trust': '{"some.plugin":{}}',
    'key-plugin-usage': '{"days":["2026-01-01"]}',
    'key-semantic-data-enabled': true,
    'key-semantic-download-paused': true,
    'key-semantic-model-choice': 'pardesQa491',
    'key-semantic-model-quantization': 'fp32',
    'key-semantic-skipped-vectors-release': 'v1',
    'key-semantic-last-vectors-update': '2026-01-01T00:00:00.000Z',
    'key-app-installed-at': '2024-01-01T00:00:00.000',
    'key-app-installed-at-source': 'recorded',
    'key-app-updated-at': '2025-01-01T00:00:00.000',
    'key-app-previous-version': '0.9.0',
    'key-app-tracked-version': '1.0.0',
  };

  const dynamicShortcuts =
      '[{"id":"a","key":"ctrl+alt+8","kind":"setTextDisplay",'
      '"change":{"nikud":"hide"}}]';

  /// העדפה ⇒ הערך אחרי איפוס וטעינה מחדש (null: המפתח חסר).
  const preferences = <String, (Object, Object?)>{
    'key-dark-mode': (true, false),
    'key-font-size': (41.0, 25.0),
    'key-font-family': ('MyFont', 'FrankRuhlCLM'),
    'key-sidebar-width': (512.0, 300.0),
    'key-calendar-type': ('gregorian', 'combined'),
    'key-calendar-notification-time': (5, 60),
    'key-protected-mode-enabled': (true, false),
    'key-protected-mode-password-hash': ('hash', null),
    'key-auto-backup-frequency': ('none', null),
    'key-shortcut-open-library-browser': ('ctrl+alt+7', null),
    DynamicShortcutRegistry.settingsKey: (dynamicShortcuts, null),
    'key-tikkun-zoom': (2.0, null),
    'key-hidden-builtin-tool-ids': ('builtin.gematria', null),
    'key-search-manual-category-facets': ('["/x"]', null),
    'page_shape_global_highlight': (true, null),
    'reader-view-mode:x': ('pdf', null),
    'some-future-preference': ('x', null),
  };

  Box<dynamic> box() => Hive.box<dynamic>(HiveCache.keyName);

  Map<Object?, Object?> stored(Iterable<String> keys) => {
    for (final key in keys) key: box().get(key),
  };

  Future<Map<String, Object>> seed() async {
    final data = userData();
    await box().putAll({
      'settings_initialized': true,
      ...data,
      for (final entry in preferences.entries) entry.key: entry.value.$1,
    });
    return data;
  }

  List<File> backups() {
    final dir = Directory(p.join(root.path, 'my-backups'));
    if (!dir.existsSync()) return const [];
    return dir
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('_manual.json'))
        .toList();
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('settings_reset_');
    AppPaths.debugOverrideDataRootPath(root.path);
    AppPaths.debugOverrideDocumentsRootPath(root.path);
    UserStateDatabase.instance.overridePath(p.join(root.path, 'user_state.db'));
    PluginSystemDatabase.instance.resetForTests();
    Hive.init(root.path);
    await Settings.init(cacheProvider: HiveCache());
    DataRepository.instance.library = Future.value(Library(categories: []));
    PackageInfo.setMockInitialValues(
      appName: 'Otzaria',
      packageName: 'org.otzaria',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    settings = _SettingsBloc();
    library = _LibraryBloc();
    whenListen(
      settings,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(
        settingsLanguageCode: 'he',
      ),
    );
    whenListen(
      library,
      const Stream<LibraryState>.empty(),
      initialState: const LibraryState(),
    );
  });

  tearDown(() async {
    BackupService.debugBeforeCreateBackup = null;
    await settings.close();
    await library.close();
    await AttachedLibraryRegistry.instance.reset();
    PluginSystemDatabase.instance.resetForTests();
    await UserStateDatabase.instance.flushWrites();
    UserStateDatabase.instance.close();
    await Hive.close();
    AppPaths.debugOverrideDataRootPath(null);
    AppPaths.debugOverrideDocumentsRootPath(null);
    try {
      await root.delete(recursive: true);
    } on FileSystemException {
      // Windows: קובץ מסד נתונים עדיין פתוח; תיקיית temp בלבד.
    }
  });

  var starts = 0;

  Future<void> pumpTab(WidgetTester tester) async {
    starts = 0;
    await tester.binding.setSurfaceSize(const Size(1100, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      RestartWidget(
        child: _RestartProbe(
          onStart: () => starts++,
          child: MaterialApp(
            navigatorKey: navigatorKey,
            home: MultiBlocProvider(
              providers: [
                RepositoryProvider<SettingsRepository>(
                  create: (_) => SettingsRepository(),
                ),
                BlocProvider<SettingsBloc>.value(value: settings),
                BlocProvider<LibraryBloc>.value(value: library),
              ],
              child: const Scaffold(body: SystemSettingsTab()),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 600 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(done(), isTrue, reason: 'לא הסתיים בזמן');
  }

  Finder dialog() => find.byType(AppDialogFrame);

  Finder dialogButton(String prefix) => find.descendant(
    of: dialog(),
    matching: find.byWidgetPredicate(
      (widget) => widget is ActionButton && widget.text.startsWith(prefix),
    ),
  );

  Future<void> openDialog(WidgetTester tester) async {
    final button = find.byWidgetPredicate(
      (widget) => widget is ActionButton && widget.text == 'אפס הגדרות',
    );
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.tap(button);
    await pumpUntil(tester, () => dialog().evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> tapInDialog(WidgetTester tester, String prefix) async {
    await tester.tap(dialogButton(prefix));
    await tester.pump();
  }

  /// הזמן האמיתי נדרש ל-Hive ול-SQLite. בסוף הבדיקה ממתינים לטעינות שהלשונית
  /// התחילה, כדי שלא יקראו מקופסה סגורה.
  void resetTest(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      await tester.runAsync(() async {
        try {
          await body(tester);
        } finally {
          await tester.pumpWidget(const SizedBox());
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      });
    });
  }

  resetTest('האיפוס משאיר מידע אישי ומחזיר העדפות לברירת המחדל', (
    tester,
  ) async {
    final data = await seed();
    await pumpTab(tester);
    await openDialog(tester);
    await tapInDialog(tester, 'אפס');
    await pumpUntil(tester, () => starts == 2);

    expect(stored(data.keys), data);
    // הטעינה מחדש כותבת ברירות מחדל, ואסור לה לדרוס את מה שנשאר.
    await SettingsRepository().loadSettings();
    expect(stored(data.keys), data);
    expect(stored(preferences.keys), {
      for (final entry in preferences.entries) entry.key: entry.value.$2,
    });
    expect(box().get('settings_initialized'), isTrue);
  });

  resetTest('ביטול לא מוחק דבר ולא יוצר גיבוי', (tester) async {
    await seed();
    await pumpTab(tester);
    final before = box().toMap();
    await openDialog(tester);
    await tapInDialog(tester, 'ביטול');
    await pumpUntil(tester, () => dialog().evaluate().isEmpty);

    expect(box().toMap(), before);
    expect(backups(), isEmpty);
    expect(starts, 1);
  });

  resetTest('הגיבוי שנוצר לפני האיפוס משחזר את ההעדפות', (tester) async {
    final data = await seed();
    DynamicShortcutRegistry.instance.loadFromJson(dynamicShortcuts);
    addTearDown(() => DynamicShortcutRegistry.instance.loadFromJson(''));
    await pumpTab(tester);
    await openDialog(tester);
    await tapInDialog(tester, 'אפס');
    await pumpUntil(tester, () => starts == 2);
    // סימון ב"שמור וזכור" שהלך לאיבוד אחרי האיפוס חוזר מאותו גיבוי.
    await box().delete('sz:progress_by_id');

    final latest = (await BackupService.getAvailableBackups()).first;
    expect(latest.path, backups().single.path);
    final result = await BackupService.restoreFromBackup(latest.path);
    await SettingsRepository().loadSettings();

    expect(result.skippedSections, [
      'bookmarks',
      'history',
      'notes',
      'workspaces',
      'plugins',
    ]);
    for (final MapEntry(:key, :value) in preferences.entries) {
      final restored = ShortcutPreferences.isLegacyKey(key)
          ? ShortcutPreferences.value(key)
          : box().get(key);
      expect(restored, value.$1, reason: key);
    }
    expect(stored(data.keys), data);
    expect(DynamicShortcutRegistry.instance.shortcuts.single.id, 'a');
  });

  /// פותח את האיפוס, מאשר, ומחכה לשאלה שאחרי גיבוי שנכשל.
  Future<Map<dynamic, dynamic>> failBackup(WidgetTester tester) async {
    await seed();
    await pumpTab(tester);
    final before = box().toMap();
    await openDialog(tester);
    await tapInDialog(tester, 'אפס');
    await pumpUntil(
      tester,
      () => dialogButton('אפס בלי גיבוי').evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(box().toMap(), before, reason: 'גיבוי שנכשל לא מוחק דבר');
    expect(starts, 1);
    return before;
  }

  void throwInBackup() =>
      BackupService.debugBeforeCreateBackup = () async =>
          throw const FileSystemException('secret-detail');

  resetTest('גיבוי שנכשל ואחריו ביטול לא מוחק דבר', (tester) async {
    throwInBackup();
    final before = await failBackup(tester);
    expect(find.textContaining('secret-detail'), findsNothing);
    await tapInDialog(tester, 'ביטול');
    await pumpUntil(tester, () => dialog().evaluate().isEmpty);
    expect(box().toMap(), before);
    expect(starts, 1);
  });

  resetTest('אחרי גיבוי שנכשל אפשר לאפס בלי גיבוי', (tester) async {
    throwInBackup();
    await failBackup(tester);
    await tapInDialog(tester, 'אפס בלי גיבוי');
    await pumpUntil(tester, () => starts == 2);
    expect(box().get('key-font-size'), isNull);
    expect(box().get('sz:tracked_books'), '["1"]');
  });

  resetTest('גיבוי חלקי נחשב כישלון', (tester) async {
    final dir = Directory(await AppPaths.getPerBookSettingsPath());
    await dir.create(recursive: true);
    // קובץ שאינו UTF-8 תקין: הגיבוי מדלג עליו ומסמן סעיף חסר.
    await File(p.join(dir.path, 'x.json')).writeAsBytes([0xff, 0xfe, 0xff]);
    final before = await failBackup(tester);
    await tapInDialog(tester, 'ביטול');
    await pumpUntil(tester, () => dialog().evaluate().isEmpty);
    expect(box().toMap(), before);
    expect(backups(), isEmpty);
  });

  resetTest('בזמן הגיבוי מוצגת התקדמות ואיפוס שני לא מתחיל', (tester) async {
    var started = 0;
    final gate = Completer<void>();
    BackupService.debugBeforeCreateBackup = () async {
      started++;
      await gate.future;
    };
    await seed();
    await pumpTab(tester);
    await openDialog(tester);
    await tapInDialog(tester, 'אפס');
    await pumpUntil(tester, () => started == 1);
    await tester.pump(const Duration(milliseconds: 400));

    expect(
      find.descendant(
        of: dialog(),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    // גם חלון אחר, שאינו מכוסה בדיאלוג, אינו מתחיל איפוס נוסף.
    await SettingsResetFlow.run(tester.element(find.byType(SystemSettingsTab)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(dialog(), findsOneWidget);
    expect(box().get('key-font-size'), 41.0);

    gate.complete();
    await pumpUntil(tester, () => starts == 2);
    expect(started, 1);
    expect(backups(), hasLength(1));
  });

  test('שחזור נתונים חסרים מדלג על גיבוי האיפוס החדש יותר', () async {
    await seed();
    final dir = await BackupService.getBackupDirectory();
    final older = File(p.join(dir, 'otzaria_backup_2024-01-01T08-00-00.json'));
    await older.writeAsString(
      jsonEncode({
        'bookmarks': [{}],
      }),
    );
    await older.setLastModified(DateTime(2024));
    await SettingsReset.createBackup();

    final available = await BackupService.getAvailableBackups();
    expect(available.first.path, endsWith('_reset_manual.json'));
    expect(await BackupService.findLatestBackupWithUserData(), older.path);
    final status = await BackupService.analyzeBackupStatus();
    expect(status.lastBackupDate, await older.lastModified());
  });

  resetTest('כשל בהכנת סביבת הריצה משאיר את ההעדפות', (tester) async {
    final corrections = PluginCorrectionSessionService.instance;
    const requestId = 'other-preparation';
    expect(corrections.beginProcessQuitPreparation(requestId), isTrue);
    addTearDown(() => corrections.cancelProcessQuitPreparation(requestId));
    await seed();
    await pumpTab(tester);
    final before = box().toMap();
    await openDialog(tester);
    await tapInDialog(tester, 'אפס');
    await pumpUntil(
      tester,
      () => find
          .textContaining(SettingsMessages.settingsResetFailed)
          .evaluate()
          .isNotEmpty,
    );

    expect(box().toMap(), before);
    expect(starts, 1);
  });

  resetTest('מחיקה שנכשלה לא מציגה איפוס ולא טוענת מחדש', (tester) async {
    throwInBackup();
    await failBackup(tester);
    // הטעינות של הלשונית מסתיימות לפני שהקופסה נסגרת.
    await Future<void>.delayed(const Duration(seconds: 1));
    await box().close();
    await tapInDialog(tester, 'אפס בלי גיבוי');
    await pumpUntil(tester, () => dialog().evaluate().isEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.textContaining(SettingsMessages.settingsResetFailed),
      findsOneWidget,
    );
    expect(starts, 1);

    await Settings.init(cacheProvider: HiveCache());
    expect(box().get('key-font-size'), 41.0);
    expect(box().get('sz:tracked_books'), '["1"]');
  });

  resetTest('במצב סייפר נדרשת סיסמה לפני האיפוס', (tester) async {
    await seed();
    whenListen(
      settings,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(
        settingsLanguageCode: 'he',
        protectedModeEnabled: true,
      ),
    );
    await pumpTab(tester);
    final before = box().toMap();
    await openDialog(tester);
    expect(find.byType(SaferModePasswordDialog), findsOneWidget);
    expect(dialogButton('אפס'), findsNothing);
    await tapInDialog(tester, 'ביטול');
    await pumpUntil(tester, () => dialog().evaluate().isEmpty);
    expect(box().toMap(), before);
  });

  test('מחיקה שנקטעה: ברירות המחדל נכתבות והמידע האישי נשאר', () async {
    final data = await seed();
    // המחיקה מתחילה בדגל, ולכן זה המצב המוקדם ביותר שקטיעה משאירה.
    await box().delete('settings_initialized');
    await SettingsRepository().loadSettings();
    expect(stored(data.keys), data);
    expect(box().get('key-font-size'), 25.0);
  });

  test('בלוק הגדרות פעיל מתיישר עם האיפוס ולא כותב ערכים ישנים', () async {
    await seed();
    final repository = SettingsRepository();
    final bloc = SettingsBloc(
      repository: repository,
      initialSettings: repository.readSettings(),
      externalChanges: Settings.changes,
      ensureFontLoaded: (_) async {},
    );
    addTearDown(bloc.close);
    expect(bloc.state.fontSize, 41.0);

    await SettingsReset.clearPreferences();
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(bloc.state.fontSize, 25.0);
    expect(box().containsKey('key-font-size'), isFalse);
  });

  test('קיצורים דינמיים שבזיכרון לא חוזרים אחרי האיפוס', () async {
    const saved =
        '[{"id":"a","key":"ctrl+alt+8","kind":"setTextDisplay",'
        '"change":{"nikud":"hide"}}]';
    await box().put(DynamicShortcutRegistry.settingsKey, saved);
    DynamicShortcutRegistry.instance.loadFromJson(saved);
    expect(DynamicShortcutRegistry.instance.shortcuts, isNotEmpty);
    await SettingsReset.clearPreferences();
    expect(DynamicShortcutRegistry.instance.shortcuts, isEmpty);
  });

  test('יומן ההעברה של מסדים מצורפים נשאר', () {
    expect(
      SettingsReset.keeps(
        SettingsRepository.keyAttachedLibraryPortableMigration,
      ),
      isTrue,
    );
  });
}
