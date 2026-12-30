import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/shortcuts/stored_shortcut.dart';
import 'package:otzaria/shortcuts/view/shortcut_recorder.dart';

import '../helpers/memory_settings_cache.dart';
import '../helpers/shortcuts_tab_harness.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _FakeSettingsEvent extends Fake implements SettingsEvent {}

// קיצורים שאינם בשימוש כברירת מחדל על ידי אף הגדרה
// Ctrl+Y שייך להיסטוריה ב-macOS; הצירוף הזה פנוי בכל הפלטפורמות.
const String _unusedShortcut1 = 'ctrl+alt+y';
const String _unusedShortcut2 = 'ctrl+shift+y';

const _library = 'key-shortcut-open-library-browser';
const _commentators = 'key-shortcut-open-commentators-tab';

void _expectUnusedShortcut(String shortcut) {
  expect(
    [
      for (final key in ShortcutValidator.shortcutKeys)
        if (ShortcutValidator.getShortcutValue(key) == shortcut) key,
    ],
    isEmpty,
    reason: 'הקיצור במתקן הבדיקה חייב להיות פנוי: $shortcut',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    registerFallbackValue(_FakeSettingsEvent());
  });

  late _MockSettingsBloc settingsBloc;
  late MemorySettingsCache cache;

  setUp(() async {
    ShortcutHelper.isMacForTesting = false;
    addTearDown(() => ShortcutHelper.isMacForTesting = null);
    cache = MemorySettingsCache();
    await Settings.init(cacheProvider: cache);
    DynamicShortcutRegistry.instance.loadFromJson('[]');
    settingsBloc = _MockSettingsBloc();
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial(),
    );
  });

  void expectNothingSaved() =>
      verifyNever(() => settingsBloc.add(any(that: isA<SettingsEvent>())));

  Object savedEvent() =>
      verify(() => settingsBloc.add(captureAny())).captured.single as Object;

  group('מסך הקיצורים — מניעת שמירת קיצורים כפולים', () {
    Future<void> record(
      WidgetTester tester,
      String id,
      LogicalKeyboardKey key,
      List<LogicalKeyboardKey> modifiers,
    ) async {
      await tester.pumpWidget(buildShortcutsTab(settingsBloc));
      await openShortcutRecorder(tester, id);
      await pressShortcut(tester, key, modifiers: modifiers);
    }

    testWidgets('אינו שומר קיצור שכבר שייך להגדרה אחרת (ברירת מחדל)', (
      tester,
    ) async {
      // ברירת מחדל: key-shortcut-open-library-browser משתמש ב-ctrl+l
      await record(
        tester,
        ShortcutValidator.currentWindowSearchKey,
        LogicalKeyboardKey.keyL,
        [LogicalKeyboardKey.controlLeft],
      );
      expect(find.byType(ShortcutRecorder), findsOneWidget);
      expectNothingSaved();
      await tester.tap(find.text('ביטול'));
      await tester.pumpAndSettle();
      expectNothingSaved();
    });

    testWidgets('שומר קיצור שאינו בשימוש על ידי אף הגדרה', (tester) async {
      _expectUnusedShortcut(_unusedShortcut1);
      await record(tester, _commentators, LogicalKeyboardKey.keyY, [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.altLeft,
      ]);
      expect(find.byType(ShortcutRecorder), findsNothing);
      expect(
        savedEvent(),
        const UpdateShortcut(_commentators, _unusedShortcut1),
      );
      await drainSnack(tester);
    });

    testWidgets('מאפשר שיתוף קיצור בין הגדרות מקבוצה תואמת', (tester) async {
      // הוספת הערה ואירועי לוח השנה תואמות: Ctrl+E נשמר בלי שאלה.
      await record(
        tester,
        ShortcutValidator.addNoteKey,
        LogicalKeyboardKey.keyE,
        [LogicalKeyboardKey.controlLeft],
      );
      expect(
        savedEvent(),
        const UpdateShortcut(ShortcutValidator.addNoteKey, 'ctrl+e'),
      );
      await drainSnack(tester);
    });

    testWidgets('"ללא קיצור" לפעולה מובנית שומר ערך ריק', (tester) async {
      await tester.pumpWidget(buildShortcutsTab(settingsBloc));
      await openShortcutRecorder(tester, _library);
      await tester.tap(find.text('ללא קיצור'));
      await tester.pumpAndSettle();
      expect(savedEvent(), const UpdateShortcut(_library, ''));
      await drainSnack(tester);
    });

    testWidgets('מזהה כתפוס גם קיצור מותאם אישית שנשמר ב-cache', (
      tester,
    ) async {
      await cache.setString('key-shortcut-close-tab', _unusedShortcut2);
      await record(
        tester,
        'key-shortcut-open-history',
        LogicalKeyboardKey.keyY,
        [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.shiftLeft],
      );
      expect(find.byType(ShortcutRecorder), findsOneWidget);
      expectNothingSaved();
    });

    testWidgets('"העבר לכאן" שומר את שתי הפעולות באירוע אחד', (tester) async {
      await record(tester, _commentators, LogicalKeyboardKey.keyL, [
        LogicalKeyboardKey.controlLeft,
      ]);
      await tester.tap(find.text('העבר לכאן'));
      await tester.pumpAndSettle();
      expect(
        savedEvent(),
        RestoreShortcuts({
          _commentators: StoredShortcut.value(_commentators, 'ctrl+l'),
          _library: StoredShortcut.value(_library, ''),
        }),
      );
      expect(find.textContaining('בלי קיצור עכשיו: "ספרייה"'), findsOneWidget);
      await drainSnack(tester);
    });
  });

  group('ShortcutValidator - זיהוי קיצורים כפולים', () {
    test('checkConflicts מגלה ערכים זהים בין הגדרות שאינן תואמות', () async {
      await cache.setString(
        'key-shortcut-open-library-browser',
        _unusedShortcut1,
      );
      await cache.setString('key-shortcut-close-tab', _unusedShortcut1);

      final conflicts = ShortcutValidator.checkConflicts();

      expect(conflicts, contains(_unusedShortcut1));
      expect(
        conflicts[_unusedShortcut1],
        containsAll(<String>[
          'key-shortcut-open-library-browser',
          'key-shortcut-close-tab',
        ]),
      );
    });

    test('checkConflicts אינו מדווח על קיצורים תואמים כקונפליקט', () async {
      // add-note ו-calendar-toggle-events מוגדרות כ-compatible
      await cache.setString('key-shortcut-add-note', _unusedShortcut2);
      await cache.setString(
        'key-shortcut-calendar-toggle-events',
        _unusedShortcut2,
      );

      final conflicts = ShortcutValidator.checkConflicts();

      expect(conflicts, isNot(contains(_unusedShortcut2)));
    });

    test('canShareShortcut מחזיר false עבור הגדרות שאינן תואמות', () {
      expect(
        ShortcutValidator.canShareShortcut(
          'key-shortcut-open-library-browser',
          'key-shortcut-search-current-window',
        ),
        isFalse,
      );
    });
  });
}
