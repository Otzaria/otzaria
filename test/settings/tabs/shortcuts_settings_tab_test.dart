import 'dart:async';

import 'package:otzaria/shortcuts/shortcut_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/shortcuts/shortcut_row_tile.dart';
import 'package:otzaria/settings/widgets/expandable_settings_tile.dart';
import 'package:otzaria/shortcuts/catalog/shortcut_catalog.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';
import 'package:otzaria/shortcuts/shortcut_change.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/shortcuts/shortcut_table.dart';
import 'package:otzaria/shortcuts/shortcut_undo_history.dart';
import 'package:otzaria/shortcuts/view/shortcut_label.dart';
import 'package:otzaria/shortcuts/view/shortcut_recorder.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_surface_colors.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/feedback/app_info_banner.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';
import 'package:otzaria/widgets/widgets_exports.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../helpers/shortcuts_tab_harness.dart';
import '../../helpers/stored_shortcuts.dart';

const _history = 'key-shortcut-open-history';
const _workspace = 'key-shortcut-switch-workspace';
const _library = 'key-shortcut-open-library-browser';
const _commentators = 'key-shortcut-open-commentators-tab';
const _ctrl = [LogicalKeyboardKey.controlLeft];

const _dynamic = DynamicShortcut(
  id: 'd1',
  key: 'ctrl+j',
  kind: DynamicShortcutKind.setTextDisplay,
  change: DynamicDisplayChange(nikud: DynamicMarkChange.hide),
);

class _FailingCache extends MemorySettingsCache {
  bool isFailing = true;

  @override
  Future<void> setObject<T>(String key, T? value) async {
    if (isFailing && key == ShortcutPreferences.storageKey) {
      throw StateError('disk full');
    }
    await super.setObject<T>(key, value);
  }
}

/// הכתיבה הראשונה מחכה ל-[gate].
class _GatedCache extends MemorySettingsCache {
  _GatedCache(this.gate);
  final Future<void> gate;

  Future<void> setNow(String key, String value) =>
      super.setObject<String>(key, value);

  @override
  Future<void> setObject<T>(String key, T? value) async {
    await gate;
    await super.setObject<T>(key, value);
  }
}

void main() {
  late SettingsBloc settings;

  setUp(() async {
    ShortcutUndoHistory.clear();
    ShortcutHelper.isMacForTesting = false;
    await Settings.init(cacheProvider: MemorySettingsCache());
    DynamicShortcutRegistry.instance.replaceAll(const []);
    ShortcutValidator.registerPluginShortcutKeys(const {});
    ShortcutValidator.registerPluginShortcuts(const {});
  });
  tearDown(() {
    ShortcutHelper.isMacForTesting = null;
    RunnerWindowChannel.debugSupportedOverride = null;
    DynamicShortcutRegistry.instance.replaceAll(const []);
    ShortcutValidator.registerPluginShortcutKeys(const {});
  });

  // ה-bloc נוצר בתוך גוף הבדיקה, כדי שהאירועים שלו ירוצו באזור הזמן המדומה.
  SettingsBloc createSettings() {
    final bloc = SettingsBloc(repository: SettingsRepository());
    addTearDown(() => unawaited(bloc.close()));
    return bloc;
  }

  Future<void> pumpTab(
    WidgetTester tester, {
    PluginSystemState? plugins,
    Size size = const Size(900, 700),
    ThemeData? theme,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    settings = createSettings();
    await tester.pumpWidget(
      buildShortcutsTab(settings, plugins: plugins, theme: theme),
    );
    await tester.pumpAndSettle();
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
  }

  ScrollPosition scrollOf(WidgetTester tester) =>
      tester.state<ScrollableState>(find.byType(Scrollable).first).position;

  group('נושאים', () {
    testWidgets('כל הנושאים סגורים בכניסה, ורק אחד פתוח בכל פעם', (
      tester,
    ) async {
      await pumpTab(tester);
      for (final topic in ShortcutCatalog.topics) {
        expect(find.text(topic.title), findsOneWidget);
      }
      expect(find.byType(ShortcutRowTile), findsNothing);

      await toggleShortcutSection(tester, 'כרטיסיות');
      expect(shortcutRow('key-shortcut-close-tab'), findsOneWidget);
      await toggleShortcutSection(tester, 'סימניות, הערות והיסטוריה');
      expect(shortcutRow('key-shortcut-close-tab'), findsNothing);
      expect(shortcutRow(_history), findsOneWidget);
      await toggleShortcutSection(tester, 'סימניות, הערות והיסטוריה');
      expect(find.byType(ShortcutRowTile), findsNothing);
    });

    testWidgets('בנושא מוצגות כל הפעולות שלו, גם בלי קיצור', (tester) async {
      RunnerWindowChannel.debugSupportedOverride = true;
      await pumpTab(tester);
      for (final topic in ShortcutCatalog.topics) {
        await toggleShortcutSection(tester, topic.title);
        for (final action in topic.actions) {
          expect(shortcutRow(action.key), findsOneWidget, reason: action.key);
        }
        for (final shortcut in topic.fixed) {
          expect(shortcutRow(shortcut.id), findsOneWidget);
        }
      }
    });

    testWidgets('ב"לבן" בבהיר קו האזורים תוחם את שורות הנושא הפתוח', (
      tester,
    ) async {
      final theme = AppThemeData.light(
        AppThemeData.createColorScheme(AppSeedColors.white, Brightness.light),
        compactMenuMode: false,
        variant: AppThemeVariant.white,
      );
      await pumpTab(tester, theme: theme);
      await toggleShortcutSection(tester, 'כרטיסיות');

      final line = theme.extension<AppSurfaceColors>()!.regionBorder!;
      final borders = [
        for (final material in tester.widgetList<Material>(
          find.byType(Material),
        ))
          if (material.shape case final Border border) border,
      ];
      expect(borders.length, greaterThan(2));
      expect(borders.first.top.color, line);
      expect(borders.last.bottom.color, line);
      expect(borders[1].top.style, BorderStyle.none);
      // בין השורות רק המפריד העדין של רשימה.
      expect(
        borders[1].bottom.color,
        AppSurfaces.subtleDivider(theme.colorScheme),
      );
    });

    testWidgets('"חלון חדש" אינו מוצג בלי ריבוי חלונות', (tester) async {
      RunnerWindowChannel.debugSupportedOverride = false;
      await pumpTab(tester);
      await toggleShortcutSection(tester, 'מסכים וחלונות');
      expect(shortcutRow(_workspace), findsOneWidget);
      expect(shortcutRow(ShortcutValidator.openNewWindowKey), findsNothing);
    });

    testWidgets('הכותרת שנלחצה אינה זזה בשום פריים כשנושא מעליה נסגר', (
      tester,
    ) async {
      await pumpTab(tester);
      await toggleShortcutSection(tester, 'דפים, פרקים וקטעים');
      final header = shortcutSectionHeader('מסכים וחלונות');
      await tester.ensureVisible(header);
      await tester.pumpAndSettle();
      final position = scrollOf(tester);
      // הכותרת באמצע המסך, ומעליה יותר תוכן ממה שייסגר.
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      final before = tester.getTopLeft(header).dy;

      await tester.tap(header);
      final tops = <double>[];
      for (var i = 0; i < 16; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        tops.add(tester.getTopLeft(header).dy);
      }
      expect(
        tops,
        everyElement(moreOrLessEquals(before, epsilon: 1.5)),
        reason: 'מיקום הכותרת בכל פריים: $tops',
      );
      await tester.pumpAndSettle();
      expect(shortcutRow('key-shortcut-next-toc'), findsNothing);
      expect(shortcutRow(_workspace), findsOneWidget);
    });

    testWidgets('פתיחת נושא באמצע המסך אינה גוללת, גם כשהוא ארוך מהמסך', (
      tester,
    ) async {
      await pumpTab(tester, size: const Size(900, 500));
      final header = shortcutSectionHeader('דפים, פרקים וקטעים');
      final before = tester.getTopLeft(header).dy;
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(scrollOf(tester).pixels, 0);
      expect(tester.getTopLeft(header).dy, before);
      expect(scrollOf(tester).maxScrollExtent, greaterThan(500));
    });

    testWidgets('כותרת בתחתית המסך עולה רק עד שרואים שורה מתחתיה', (
      tester,
    ) async {
      await pumpTab(tester, size: const Size(900, 500));
      final header = shortcutSectionHeader('מסכים וחלונות');
      final position = scrollOf(tester);
      position.jumpTo(
        position.pixels + tester.getBottomLeft(header).dy - 500,
      );
      await tester.pump();
      final before = tester.getRect(header);
      expect(before.bottom, moreOrLessEquals(500, epsilon: 1));

      await tester.tap(header);
      await tester.pump(const Duration(milliseconds: 16));
      final tops = <double>[];
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        tops.add(tester.getTopLeft(header).dy);
      }
      final settled = tester.getTopLeft(header).dy;
      expect(settled, moreOrLessEquals(before.top - before.height, epsilon: 2));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(header).dy,
        settled,
        reason: 'אין תנועה נוספת אחרי הפתיחה: $tops',
      );
    });

    testWidgets('הכפתורים בטור אחד, ורווח שווה משני צדי השורות המוזחות', (
      tester,
    ) async {
      const library = 'key-shortcut-open-library-browser';
      await Settings.setValue<String>(library, 'ctrl+shift+y');
      await pumpTab(tester, size: const Size(1280, 900));
      await toggleShortcutSection(tester, 'מסכים וחלונות');
      Rect button(String id) => tester.getRect(
        find
            .descendant(
              of: shortcutRow(id),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is ButtonStyleButton && widget is! IconButton,
              ),
            )
            .last,
      );
      for (final id in [library, _workspace]) {
        final row = tester.getRect(shortcutRow(id));
        const margin = AppTokens.spaceMD + AppTokens.spaceLG;
        expect(button(id).left - row.left, margin, reason: id);
        final icon = tester.getRect(
          find.descendant(of: shortcutRow(id), matching: find.byType(RtlIcon)),
        );
        expect(row.right - icon.right, margin, reason: id);
      }
    });

    testWidgets('בהפחתת תנועה הפתיחה מיידית והכותרת נשארת במקומה', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pumpTab(tester);
      await toggleShortcutSection(tester, 'דפים, פרקים וקטעים');
      final header = shortcutSectionHeader('מסכים וחלונות');
      await tester.ensureVisible(header);
      await tester.pump();
      final position = scrollOf(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      final before = tester.getTopLeft(header).dy;
      await tester.tap(header);
      await tester.pump();
      expect(
        tester.getTopLeft(header).dy,
        moreOrLessEquals(before, epsilon: 1.5),
      );
      await tester.pumpAndSettle();
      expect(shortcutRow(_workspace), findsOneWidget);
    });
  });

  group('שינוי קיצור', () {
    testWidgets('הקלטה שומרת, מודיעה ומציעה ביטול שמחזיר את הקודם', (
      tester,
    ) async {
      await pumpTab(tester);
      await openShortcutRecorder(tester, _history);
      await pressShortcut(tester, LogicalKeyboardKey.keyJ, modifiers: _ctrl);

      expect(find.byType(ShortcutRecorder), findsNothing);
      expect(shownKeys(_history, 'ctrl+j'), findsOneWidget);
      expect(find.textContaining('נשמר: '), findsOneWidget);

      await tester.tap(find.text('בטל'));
      await tester.pumpAndSettle();
      expect(shownKeys(_history, 'ctrl+h'), findsOneWidget);
      expect(find.text('השינוי בוטל: "היסטוריה"'), findsOneWidget);
      expect(ShortcutPreferences.read().containsKey(_history), isFalse);
      await drainSnack(tester);
    });

    testWidgets('העברה: השנייה נשארת בלי קיצור, והביטול מחזיר את שתיהן', (
      tester,
    ) async {
      await pumpTab(tester);
      await openShortcutRecorder(tester, _history);
      await pressShortcut(tester, LogicalKeyboardKey.keyK, modifiers: _ctrl);
      await tester.tap(find.text('העבר לכאן'));
      await tester.pumpAndSettle();
      expect(settings.state.shortcuts[_history], 'ctrl+k');
      expect(settings.state.shortcuts[_workspace], '');

      await tester.tap(find.text('בטל'));
      await tester.pumpAndSettle();
      expect(settings.state.shortcuts[_history], 'ctrl+h');
      expect(settings.state.shortcuts[_workspace], 'ctrl+k');
      await drainSnack(tester);
    });

    group('שינוי מחלון אחר בזמן השאלה', () {
      Future<void> askToMove(WidgetTester tester) async {
        await pumpTab(tester);
        await openShortcutRecorder(tester, _history);
        await pressShortcut(tester, LogicalKeyboardKey.keyK, modifiers: _ctrl);
        expect(find.text('העבר לכאן'), findsOneWidget);
      }

      testWidgets('הקיצור החדש של הפעולה הקודמת אינו נמחק', (tester) async {
        await askToMove(tester);
        await storeShortcut(_workspace, 'ctrl+q');
        await tester.tap(find.text('העבר לכאן'));
        await tester.pumpAndSettle();
        expect(settings.state.shortcuts[_history], 'ctrl+k');
        expect(settings.state.shortcuts[_workspace], 'ctrl+q');
        expect(find.textContaining('נשמר: '), findsOneWidget);
        expect(find.textContaining('בלי קיצור עכשיו'), findsNothing);
        await drainSnack(tester);
      });

      testWidgets('פעולה נוספת שתפסה את הצירוף: שואלים עליה שוב', (
        tester,
      ) async {
        await askToMove(tester);
        await storeShortcut(_workspace, 'ctrl+q');
        await storeShortcut(_library, 'ctrl+k');
        await tester.tap(find.text('העבר לכאן'));
        await tester.pumpAndSettle();
        expect(settings.state.shortcuts[_history], isNot('ctrl+k'));
        expect(
          tester.widget<AppInfoBanner>(find.byType(AppInfoBanner)).message,
          contains('"ספרייה"'),
        );

        await tester.tap(find.text('העבר לכאן'));
        await tester.pumpAndSettle();
        expect(settings.state.shortcuts[_history], 'ctrl+k');
        expect(settings.state.shortcuts[_library], '');
        expect(settings.state.shortcuts[_workspace], 'ctrl+q');
        await drainSnack(tester);
      });
    });

    testWidgets('שמירה שמרוקנת שורה אחרת אינה סוגרת הקלטה שנפתחה בה', (
      tester,
    ) async {
      await pumpTab(tester);
      await openShortcutRecorder(tester, _history);
      await pressShortcut(tester, LogicalKeyboardKey.keyK, modifiers: _ctrl);
      final gate = Completer<void>();
      await Settings.init(cacheProvider: _GatedCache(gate.future));
      await tester.tap(find.text('העבר לכאן'));
      await tester.pump();
      await openShortcutRecorder(tester, _workspace);

      gate.complete();
      await tester.pumpAndSettle();
      expect(settings.state.shortcuts[_workspace], '');
      expect(
        tester
            .widget<ShortcutRecorder>(find.byType(ShortcutRecorder))
            .settingKey,
        _workspace,
      );
      expect(
        FocusManager.instance.primaryFocus!.debugLabel,
        'shortcut_recorder_box',
      );
      await pressShortcut(tester, LogicalKeyboardKey.keyJ, modifiers: _ctrl);
      expect(settings.state.shortcuts[_workspace], 'ctrl+j');
      await drainSnack(tester);
    });

    testWidgets('ברירת מחדל תפוסה, והמשתמש עבר בינתיים: הודעה בלי למשוך אותו', (
      tester,
    ) async {
      await storeShortcut(_history, 'ctrl+q');
      await storeShortcut(_workspace, 'ctrl+h');
      final gate = Completer<void>();
      await pumpTab(tester);
      await showShortcutRow(tester, _history);
      // שמירה שממתינה בתור, כדי שהמשתמש יספיק לעבור.
      final cache = _GatedCache(gate.future);
      await cache.setNow(_history, 'ctrl+q');
      await cache.setNow(_workspace, 'ctrl+h');
      await Settings.init(cacheProvider: cache);
      final other = ShortcutUndoHistory.save(
        settings,
        () => ShortcutChange.assign(_library, 'ctrl+u'),
      );
      await tester.tap(
        find.byTooltip(
          'החזר לברירת המחדל (${isolatedShortcut('ctrl+h')})',
        ),
      );
      await tester.pump();
      await openShortcutRecorder(tester, _workspace);
      final focused = FocusManager.instance.primaryFocus;

      gate.complete();
      await other;
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, focused);
      expect(
        tester
            .widget<ShortcutRecorder>(find.byType(ShortcutRecorder))
            .settingKey,
        _workspace,
      );
      expect(find.textContaining('לא נשמר'), findsOneWidget);
      await drainSnack(tester);
    });

    testWidgets('עבר לשורה אחרת לפני שהשמירה נדחתה: הודעה, בלי למשוך אותו', (
      tester,
    ) async {
      await pumpTab(tester);
      await openShortcutRecorder(tester, _history);
      // השמירה ממתינה בתור לשינוי מחלון אחר, שתופס את אותו צירוף.
      final gate = Completer<void>();
      final cache = _GatedCache(gate.future);
      await Settings.init(cacheProvider: cache);
      final other = ShortcutUndoHistory.save(
        settings,
        () => ShortcutChange.assign(_library, 'ctrl+j'),
      );
      await pressShortcut(tester, LogicalKeyboardKey.keyJ, modifiers: _ctrl);
      await openShortcutRecorder(tester, _workspace);
      final focused = FocusManager.instance.primaryFocus;

      gate.complete();
      await other;
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, focused);
      expect(
        tester.widget<ShortcutRecorder>(find.byType(ShortcutRecorder)),
        isA<ShortcutRecorder>().having(
          (it) => it.settingKey,
          'settingKey',
          _workspace,
        ),
      );
      expect(find.textContaining('לא נשמר'), findsOneWidget);
      expect(settings.state.shortcuts[_library], 'ctrl+j');
      expect(settings.state.shortcuts[_history], isNot('ctrl+j'));
      await drainSnack(tester);
    });

    testWidgets('שמירה שנכשלה: הודעת שגיאה, והקיצור הקודם נשאר', (
      tester,
    ) async {
      await Settings.init(cacheProvider: _FailingCache());
      await pumpTab(tester);
      await openShortcutRecorder(tester, _history);
      await pressShortcut(tester, LogicalKeyboardKey.keyJ, modifiers: _ctrl);
      expect(find.textContaining('נכשלה'), findsOneWidget);
      expect(find.textContaining('נשמר: '), findsNothing);
      expect(find.text('בטל'), findsNothing);
      expect(shownKeys(_history, 'ctrl+h'), findsOneWidget);
      expect(ShortcutPreferences.read().containsKey(_history), isFalse);
      await drainSnack(tester);
    });

    testWidgets('כפתור ברירת המחדל מוצג רק כששונה, ואומר לאיזה צירוף', (
      tester,
    ) async {
      await pumpTab(tester);
      await showShortcutRow(tester, _history);
      final reset = find.byTooltip(
        'החזר לברירת המחדל (${isolatedShortcut('ctrl+h')})',
      );
      expect(reset, findsNothing);

      await openShortcutRecorder(tester, _history);
      await pressShortcut(tester, LogicalKeyboardKey.keyJ, modifiers: _ctrl);
      expect(reset, findsOneWidget);
      await tester.tap(reset);
      await tester.pumpAndSettle();
      expect(shownKeys(_history, 'ctrl+h'), findsOneWidget);
      expect(reset, findsNothing);
      await drainSnack(tester);
    });

    testWidgets('ברירת מחדל שנתפסה בינתיים פותחת את שאלת ההעברה', (
      tester,
    ) async {
      await Settings.setValue<String>(_history, 'ctrl+j');
      await Settings.setValue<String>(_workspace, 'ctrl+h');
      await pumpTab(tester);
      await showShortcutRow(tester, _history);
      await tester.tap(
        find.byTooltip('החזר לברירת המחדל (${isolatedShortcut('ctrl+h')})'),
      );
      await tester.pumpAndSettle();
      expect(find.text('העבר לכאן'), findsOneWidget);
      await tester.tap(find.text('העבר לכאן'));
      await tester.pumpAndSettle();
      expect(settings.state.shortcuts[_history], 'ctrl+h');
      expect(ShortcutTable.read().isChanged(_history), isFalse);
      expect(settings.state.shortcuts[_workspace], '');
      await drainSnack(tester);
    });

    testWidgets('ההקלטה בתוך השורה, בלי חלון, והשורה כולה נשארת במסך', (
      tester,
    ) async {
      await pumpTab(tester, size: const Size(900, 500));
      await showShortcutRow(tester, _history);
      final position = scrollOf(tester);
      position.jumpTo(
        position.pixels + tester.getBottomLeft(shortcutRow(_history)).dy - 500,
      );
      await tester.pump();
      await openShortcutRecorder(tester, _history);
      expect(find.byType(Dialog), findsNothing);
      expect(
        find.descendant(
          of: shortcutRow(_history),
          matching: find.text('הקש קיצור'),
        ),
        findsOneWidget,
      );
      expect(
        tester.getBottomLeft(shortcutRow(_history)).dy,
        lessThanOrEqualTo(500.5),
      );
      await pressShortcut(tester, LogicalKeyboardKey.escape);
    });

    testWidgets('לחיצה על שורה אחרת עוברת להקליט בה', (tester) async {
      const first = 'key-shortcut-open-bookmarks';
      await pumpTab(tester);
      await openShortcutRecorder(tester, first);
      await tester.tap(
        find.descendant(
          of: shortcutRow(_history),
          matching: find.byType(ListTile),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ShortcutRecorder), findsOneWidget);
      expect(
        find.descendant(
          of: shortcutRow(_history),
          matching: find.byType(ShortcutRecorder),
        ),
        findsOneWidget,
      );
      await pressShortcut(tester, LogicalKeyboardKey.keyJ, modifiers: _ctrl);
      expect(settings.state.shortcuts[_history], 'ctrl+j');
      expect(settings.state.shortcuts[first], 'ctrl+shift+b');
      await drainSnack(tester);
    });

    testWidgets('קיצור דינמי: מקליטים בתוך החלון שלו, ו-Esc לא סוגר אותו', (
      tester,
    ) async {
      DynamicShortcutRegistry.instance.replaceAll(const [_dynamic]);
      await pumpTab(tester);
      await toggleShortcutSection(tester, 'קיצורים דינמיים');
      await tester.tap(find.text('ערוך'));
      await tester.pumpAndSettle();
      final record = find.text('הקלט מקשים');
      await tester.ensureVisible(record);
      await tester.pumpAndSettle();
      await tester.tap(record);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      await pressShortcut(tester, LogicalKeyboardKey.escape);
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(ShortcutRecorder), findsNothing);

      await tester.tap(record);
      await tester.pumpAndSettle();
      await pressShortcut(tester, LogicalKeyboardKey.keyJ, modifiers: _ctrl);
      expect(find.byType(ShortcutRecorder), findsNothing);
      await tester.tap(find.text('שמור'));
      await tester.pumpAndSettle();
      expect(DynamicShortcutRegistry.instance.shortcuts.single.key, 'ctrl+j');
      await drainSnack(tester);
    });

    testWidgets('הפוקוס חוזר לשורה בביטול ובשמירה', (tester) async {
      await pumpTab(tester);
      bool rowHasFocus() => tester
          .widget<ListTile>(
            find.descendant(
              of: shortcutRow(_history),
              matching: find.byType(ListTile),
            ),
          )
          .focusNode!
          .hasPrimaryFocus;

      await openShortcutRecorder(tester, _history);
      expect(rowHasFocus(), isFalse);
      await pressShortcut(tester, LogicalKeyboardKey.escape);
      expect(rowHasFocus(), isTrue);

      // Enter על השורה הממוקדת פותח שוב.
      await pressShortcut(tester, LogicalKeyboardKey.enter);
      expect(find.byType(ShortcutRecorder), findsOneWidget);
      await pressShortcut(tester, LogicalKeyboardKey.keyJ, modifiers: _ctrl);
      expect(rowHasFocus(), isTrue);
      await drainSnack(tester);
    });
  });

  group('הקיצורים שלך', () {
    testWidgets('בלי שינויים: הסבר, בלי חץ ובלי לחיצה', (tester) async {
      await pumpTab(tester);
      final tile = tester.widget<ExpandableSettingsTile>(
        shortcutSectionHeader('קיצורים ששינית'),
      );
      expect(tile.onTap, isNull);
      expect(tile.subtitle, 'כל הקיצורים כמו בברירת המחדל');
    });

    testWidgets('עד שלושה שמות, ומעבר לזה מספר; ברירת המחדל מוצגת בשורה', (
      tester,
    ) async {
      await Settings.setValue<String>(_history, 'ctrl+j');
      await Settings.setValue<String>(_commentators, 'ctrl+q');
      await pumpTab(tester);
      expect(find.text('פתח כרטיסיית מפרשים, היסטוריה'), findsOneWidget);

      await toggleShortcutSection(tester, 'קיצורים ששינית');
      expect(
        find.text('ברירת המחדל: ${isolatedShortcut('ctrl+h')}'),
        findsOneWidget,
      );
      expect(find.text('ברירת המחדל: בלי קיצור'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await Settings.setValue<String>(_workspace, 'ctrl+u');
      await Settings.setValue<String>('key-shortcut-open-settings', '');
      await pumpTab(tester);
      expect(find.text('4 פעולות'), findsOneWidget);
    });

    testWidgets('איפוס הכול אחרי אישור, והקיצורים הדינמיים נשארים', (
      tester,
    ) async {
      DynamicShortcutRegistry.instance.replaceAll(const [_dynamic]);
      await Settings.setValue<String>(_history, 'ctrl+q');
      await pumpTab(tester);
      await toggleShortcutSection(tester, 'קיצורים ששינית');
      await tester.ensureVisible(find.text('איפוס כל הקיצורים'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('איפוס כל הקיצורים'));
      await tester.pumpAndSettle();
      expect(find.textContaining('הקיצורים הדינמיים לא ישתנו'), findsOneWidget);
      expect(settings.state.shortcuts[_history], isNot('ctrl+h'));

      await tester.tap(find.text('איפוס'));
      await tester.pumpAndSettle();
      expect(settings.state.shortcuts[_history], 'ctrl+h');
      expect(find.text('כל הקיצורים כמו בברירת המחדל'), findsOneWidget);
      expect(DynamicShortcutRegistry.instance.shortcuts, [_dynamic]);
      await drainSnack(tester);
    });

    testWidgets('קיצור שהשתנה בחלון אחר בזמן שאלת האיפוס אינו מתאפס', (
      tester,
    ) async {
      await storeShortcut(_history, 'ctrl+q');
      await pumpTab(tester);
      await toggleShortcutSection(tester, 'קיצורים ששינית');
      await tester.ensureVisible(find.text('איפוס כל הקיצורים'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('איפוס כל הקיצורים'));
      await tester.pumpAndSettle();
      await storeShortcut(_library, 'ctrl+j');
      await tester.tap(find.text('איפוס'));
      await tester.pumpAndSettle();
      expect(find.textContaining('לא אופסו'), findsOneWidget);
      expect(SettingsRepository().readShortcuts()[_history], 'ctrl+q');
      expect(SettingsRepository().readShortcuts()[_library], 'ctrl+j');
      await drainSnack(tester);
    });

    testWidgets('איפוס הכול ניתן לביטול, והפוקוס עובר לכותרת', (tester) async {
      await Settings.setValue<String>(_history, 'ctrl+q');
      await Settings.setValue<String>(_workspace, '');
      await pumpTab(tester);
      await toggleShortcutSection(tester, 'קיצורים ששינית');
      await tester.ensureVisible(find.text('איפוס כל הקיצורים'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('איפוס כל הקיצורים'));
      await tester.pumpAndSettle();
      expect(find.text('פעולה זו אינה הפיכה!'), findsNothing);
      await tester.tap(find.text('איפוס'));
      await tester.pumpAndSettle();
      expect(
        FocusManager.instance.primaryFocus!.debugLabel,
        'changed_header_empty',
      );

      await tester.tap(find.text('בטל'));
      await tester.pumpAndSettle();
      expect(settings.state.shortcuts[_history], 'ctrl+q');
      expect(settings.state.shortcuts[_workspace], '');
      expect(FocusManager.instance.primaryFocus!.debugLabel, 'changed_header');
      await drainSnack(tester);
    });

    testWidgets('איפוס שיוצר התנגשות אומר זאת', (tester) async {
      DynamicShortcutRegistry.instance.replaceAll([
        _dynamic.copyWith(key: 'ctrl+h'),
      ]);
      await Settings.setValue<String>(_history, 'ctrl+q');
      await pumpTab(tester);
      await toggleShortcutSection(tester, 'קיצורים ששינית');
      await tester.ensureVisible(find.text('איפוס כל הקיצורים'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('איפוס כל הקיצורים'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('איפוס'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('אותו צירוף משמש כמה פעולות'),
        findsOneWidget,
      );
      expect(find.textContaining('"היסטוריה"'), findsOneWidget);
      await drainSnack(tester);
    });

    testWidgets('החזרת פריט מעבירה את הפוקוס לכותרת, גם כשהוא האחרון', (
      tester,
    ) async {
      await Settings.setValue<String>(_history, 'ctrl+q');
      await Settings.setValue<String>(_commentators, 'ctrl+u');
      await pumpTab(tester);
      await toggleShortcutSection(tester, 'קיצורים ששינית');
      for (final (id, label) in [
        (_commentators, 'changed_header'),
        (_history, 'changed_header_empty'),
      ]) {
        final reset = find.descendant(
          of: shortcutRow(id),
          matching: find.byType(AppIconButton),
        );
        await tester.ensureVisible(reset);
        await tester.pumpAndSettle();
        await tester.tap(reset);
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus!.debugLabel, label);
      }
      await drainSnack(tester);
    });

    testWidgets('פוקוס על כפתור האיפוס אינו מסמן את השורה, ו-Tab מגיע אליו', (
      tester,
    ) async {
      await Settings.setValue<String>(_history, 'ctrl+q');
      await pumpTab(tester);
      await showShortcutRow(tester, _history);
      final row = tester
          .widget<ListTile>(
            find.descendant(
              of: shortcutRow(_history),
              matching: find.byType(ListTile),
            ),
          )
          .focusNode!;
      row.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(row.hasFocus, isFalse);
      expect(
        FocusManager.instance.primaryFocus!.context!
            .findAncestorWidgetOfExactType<AppIconButton>(),
        isNotNull,
      );
      await pressShortcut(tester, LogicalKeyboardKey.enter);
      expect(settings.state.shortcuts[_history], 'ctrl+h');
      await drainSnack(tester);
    });

    testWidgets('שורת הכרטיסיות אומרת כשחלק מהצירופים נתפסו', (tester) async {
      await Settings.setValue<String>(_history, 'ctrl+3');
      await pumpTab(tester);
      await showShortcutRow(tester, 'fixed:tab-by-position');
      expect(
        find.text('${isolatedShortcut('ctrl+3')} מפעיל עכשיו: היסטוריה'),
        findsOneWidget,
      );
      expect(find.text('התנגשות'), findsNothing);
    });

    testWidgets('מחיקת קיצור דינמי ניתנת לביטול', (tester) async {
      DynamicShortcutRegistry.instance.replaceAll(const [_dynamic]);
      await pumpTab(tester);
      await toggleShortcutSection(tester, 'קיצורים דינמיים');
      await tester.tap(find.text('מחק'));
      await tester.pumpAndSettle();
      expect(shortcutRow(_dynamic.settingKey), findsNothing);
      await tester.tap(find.text('בטל'));
      await tester.pumpAndSettle();
      expect(shortcutRow(_dynamic.settingKey), findsOneWidget);
      await drainSnack(tester);
    });

    group('קיצור דינמי שנערך בשני חלונות', () {
      List<DynamicShortcut> saved() =>
          DynamicShortcutRegistry.instance.shortcuts;

      /// פותח את הקיצור לעריכה ומשנה בטיוטה רק את הניקוד.
      Future<DynamicShortcut> editMarks(WidgetTester tester) async {
        DynamicShortcutRegistry.instance.replaceAll(const [_dynamic]);
        await pumpTab(tester);
        await toggleShortcutSection(tester, 'קיצורים דינמיים');
        await tester.tap(find.text('ערוך'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('החלף').first);
        await tester.pumpAndSettle();
        return _dynamic.copyWith(
          change: _dynamic.change.copyWith(nikud: DynamicMarkChange.toggle),
        );
      }

      Future<void> tapText(WidgetTester tester, String text) async {
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
      }

      /// סוגר דיאלוג שיש בו שינויים.
      Future<void> discard(WidgetTester tester) async {
        await tapText(tester, 'ביטול');
        await tapText(tester, 'סגור בלי לשמור');
        expect(find.byType(Dialog), findsNothing);
      }

      final other = _dynamic.copyWith(target: TextTarget.commentary);

      testWidgets('השינוי מהחלון השני אינו נדרס, והטיוטה אינה אובדת', (
        tester,
      ) async {
        final draft = await editMarks(tester);
        DynamicShortcutRegistry.instance.replaceAll([other]);
        await tapText(tester, 'שמור');
        expect(saved(), [other]);
        expect(find.byType(Dialog), findsOneWidget);
        expect(find.textContaining('השתנה בחלון אחר'), findsOneWidget);

        // רק אחרי שהמשתמש יודע על השינוי, שמירה נוספת מחליפה אותו.
        await tapText(tester, 'שמור בכל זאת');
        expect(saved(), [draft]);
        expect(find.byType(Dialog), findsNothing);
        await tapText(tester, 'בטל');
        expect(saved(), [other]);
        await drainSnack(tester);
      });

      testWidgets('"הצג את השינוי" טוען את מה ששמור, וממשיכים ממנו', (
        tester,
      ) async {
        await editMarks(tester);
        DynamicShortcutRegistry.instance.replaceAll([other]);
        await tapText(tester, 'שמור');
        await tapText(tester, 'הצג את השינוי');
        expect(find.textContaining('השתנה בחלון אחר'), findsNothing);
        await tester.tap(find.text('החלף').first);
        await tester.pumpAndSettle();
        await tapText(tester, 'שמור');
        expect(saved(), [
          other.copyWith(
            change: other.change.copyWith(nikud: DynamicMarkChange.toggle),
          ),
        ]);
        await drainSnack(tester);
      });

      testWidgets('שינוי נוסף אחרי האזהרה עוצר שוב', (tester) async {
        await editMarks(tester);
        DynamicShortcutRegistry.instance.replaceAll([other]);
        await tapText(tester, 'שמור');
        final third = other.copyWith(plainTextOnly: true);
        DynamicShortcutRegistry.instance.replaceAll([third]);
        await tapText(tester, 'שמור בכל זאת');
        expect(saved(), [third]);
        await discard(tester);
        expect(saved(), [third]);
      });

      testWidgets('נמחק: אינו חוזר בלי ידיעת המשתמש', (tester) async {
        final draft = await editMarks(tester);
        DynamicShortcutRegistry.instance.replaceAll(const []);
        await tapText(tester, 'שמור');
        expect(saved(), isEmpty);
        expect(find.textContaining('נמחק בחלון אחר'), findsOneWidget);
        await tapText(tester, 'שמור בכל זאת');
        expect(saved(), [draft]);
        await drainSnack(tester);
      });

      /// מקליט [key] בתוך הדיאלוג.
      Future<void> recordInDialog(
        WidgetTester tester,
        LogicalKeyboardKey key,
      ) async {
        await tester.ensureVisible(find.text('הקלט מקשים'));
        await tester.pumpAndSettle();
        await tapText(tester, 'הקלט מקשים');
        await pressShortcut(tester, key, modifiers: _ctrl);
      }

      testWidgets('הצירוף נתפס בינתיים: הדיאלוג נשאר ושואל אם להעביר', (
        tester,
      ) async {
        await editMarks(tester);
        await recordInDialog(tester, LogicalKeyboardKey.keyQ);
        await storeShortcut(_history, 'ctrl+q');
        await tapText(tester, 'שמור');
        expect(saved(), [_dynamic]);
        expect(
          tester.widget<AppInfoBanner>(find.byType(AppInfoBanner)).message,
          contains('"היסטוריה"'),
        );
        await tapText(tester, 'העבר לכאן');
        await tapText(tester, 'שמור');
        expect(saved().single.key, 'ctrl+q');
        expect(SettingsRepository().readShortcuts()[_history], '');
        await drainSnack(tester);
      });

      testWidgets('הצירוף ששאלו עליו התפנה בינתיים: "שמור" בוחר בו', (
        tester,
      ) async {
        await editMarks(tester);
        await recordInDialog(tester, LogicalKeyboardKey.keyK);
        await storeShortcut(_workspace, 'ctrl+q');
        await tapText(tester, 'שמור');
        expect(find.byType(ShortcutRecorder), findsNothing);
        await tapText(tester, 'שמור');
        expect(saved().single.key, 'ctrl+k');
        expect(SettingsRepository().readShortcuts()[_workspace], 'ctrl+q');
        await drainSnack(tester);
      });

      testWidgets('Esc בהקלטה מוותר על הצירוף, ו"שמור" שומר את השאר', (
        tester,
      ) async {
        final draft = await editMarks(tester);
        await recordInDialog(tester, LogicalKeyboardKey.keyK);
        await pressShortcut(tester, LogicalKeyboardKey.escape);
        await tapText(tester, 'שמור');
        expect(saved(), [draft]);
        await drainSnack(tester);
      });

      testWidgets('התנגשות ישנה אינה מונעת לשנות רק את התצוגה', (tester) async {
        final draft = await editMarks(tester);
        await storeShortcut(_history, _dynamic.key);
        await tapText(tester, 'שמור');
        expect(saved(), [draft]);
        await drainSnack(tester);
      });

      testWidgets('התנגשות ישנה שהמשתמש אישר להעביר: הצירוף באמת עובר', (
        tester,
      ) async {
        await editMarks(tester);
        await storeShortcut(_history, _dynamic.key);
        await recordInDialog(tester, LogicalKeyboardKey.keyJ);
        await tapText(tester, 'העבר לכאן');
        await tapText(tester, 'שמור');
        expect(SettingsRepository().readShortcuts()[_history], '');
        expect(saved().single.key, _dynamic.key);
        expect(find.textContaining('בלי קיצור עכשיו'), findsOneWidget);
        await drainSnack(tester);
      });

      testWidgets('השמירה נכשלה: הדיאלוג נשאר עם הטיוטה, ואפשר לנסות שוב', (
        tester,
      ) async {
        final draft = await editMarks(tester);
        final cache = _FailingCache();
        await Settings.init(cacheProvider: cache);
        await tapText(tester, 'שמור');
        expect(find.byType(Dialog), findsOneWidget);
        expect(find.textContaining('נכשלה'), findsOneWidget);
        expect(saved(), [_dynamic]);

        cache.isFailing = false;
        await tapText(tester, 'שמור');
        expect(saved(), [draft]);
        expect(find.byType(Dialog), findsNothing);
        await drainSnack(tester);
      });

      testWidgets('הגענו למספר המרבי בחלון אחר: הטיוטה נשארת', (tester) async {
        await pumpTab(tester);
        await toggleShortcutSection(tester, 'קיצורים דינמיים');
        await tapText(tester, 'הוסף');
        await recordInDialog(tester, LogicalKeyboardKey.keyQ);
        final full = [
          for (var i = 0; i < DynamicShortcutRegistry.maxShortcuts; i++)
            DynamicShortcut(
              id: 'x$i',
              key: '',
              kind: _dynamic.kind,
              change: _dynamic.change,
            ),
        ];
        DynamicShortcutRegistry.instance.replaceAll(full);
        await tapText(tester, 'שמור');
        expect(saved(), full);
        expect(find.byType(Dialog), findsOneWidget);
        expect(find.textContaining('המרבי'), findsOneWidget);
        await drainSnack(tester);
        await discard(tester);
        await drainSnack(tester);
      });

      testWidgets('סגירה עם שינויים שואלת, ובלי שינויים לא', (tester) async {
        await editMarks(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await tapText(tester, 'המשך לערוך');
        expect(find.byType(Dialog), findsOneWidget);
        await discard(tester);
        expect(saved(), [_dynamic]);

        await tapText(tester, 'ערוך');
        await tapText(tester, 'ביטול');
        expect(find.byType(Dialog), findsNothing);
      });

      testWidgets('סגירה כשצירוף שהוקש מחכה לתשובה שואלת, בכל דרך', (
        tester,
      ) async {
        DynamicShortcutRegistry.instance.replaceAll(const [_dynamic]);
        await pumpTab(tester);
        await toggleShortcutSection(tester, 'קיצורים דינמיים');
        for (final close in [
          () => tester.tap(find.text('ביטול').last),
          () => tester.tap(find.byTooltip('סגור')),
          () => tester.tapAt(const Offset(2, 2)),
        ]) {
          await tapText(tester, 'ערוך');
          await recordInDialog(tester, LogicalKeyboardKey.keyK);
          await close();
          await tester.pumpAndSettle();
          await tapText(tester, 'סגור בלי לשמור');
          expect(find.byType(Dialog), findsNothing);
          expect(saved(), [_dynamic]);
        }
      });

      testWidgets('"שמור" מקורא מסך, בלי לעזוב את ההקלטה, שואל שוב', (
        tester,
      ) async {
        await editMarks(tester);
        await recordInDialog(tester, LogicalKeyboardKey.keyK);
        // פעולת נגישות מפעילה את הכפתור ישירות, בלי מצביע ובלי פוקוס.
        tester
            .widget<ActionButton>(
              find.ancestor(
                of: find.text('שמור'),
                matching: find.byType(ActionButton),
              ),
            )
            .onPressed!();
        await tester.pumpAndSettle();
        expect(saved(), [_dynamic]);
        await tapText(tester, 'העבר לכאן');
        await tapText(tester, 'שמור');
        expect(saved().single.key, 'ctrl+k');
        await drainSnack(tester);
      });

      testWidgets('"שמור" כשצירוף תפוס מחכה לתשובה שואל עליו, ולא שומר הישן', (
        tester,
      ) async {
        await editMarks(tester);
        await recordInDialog(tester, LogicalKeyboardKey.keyK);
        expect(find.text('העבר לכאן'), findsOneWidget);
        await tapText(tester, 'שמור');
        expect(saved(), [_dynamic]);
        expect(find.text('העבר לכאן'), findsOneWidget);

        // גם שינוי של שדה אחר אינו מוותר על התשובה.
        await tester.ensureVisible(find.text('מפרשים'));
        await tapText(tester, 'מפרשים');
        await tapText(tester, 'שמור');
        expect(saved(), [_dynamic]);

        await tapText(tester, 'העבר לכאן');
        await tapText(tester, 'שמור');
        expect(saved().single.key, 'ctrl+k');
        expect(SettingsRepository().readShortcuts()[_workspace], '');
        await drainSnack(tester);
      });

      group('בזמן שהשמירה נכתבת', () {
        late Completer<void> gate;
        Future<DynamicShortcut> startSaving(WidgetTester tester) async {
          final draft = await editMarks(tester);
          gate = Completer<void>();
          await Settings.init(cacheProvider: _GatedCache(gate.future));
          await tester.tap(find.text('שמור'));
          await tester.pump();
          return draft;
        }

        testWidgets('Esc, "ביטול" ולחיצה בחוץ אינם סוגרים, והמסך שמתחת נשאר', (
          tester,
        ) async {
          final draft = await startSaving(tester);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.tap(find.text('ביטול'));
          await tester.tapAt(const Offset(2, 2));
          await tester.pump(const Duration(milliseconds: 50));
          expect(find.byType(Dialog), findsOneWidget);

          gate.complete();
          await tester.pumpAndSettle();
          expect(saved(), [draft]);
          expect(find.byType(Dialog), findsNothing);
          expect(find.text('קיצורים דינמיים'), findsOneWidget);
          await drainSnack(tester);
        });

        testWidgets('תפריט שנפתח מעל הדיאלוג: אפשר להמשיך לערוך ולשמור', (
          tester,
        ) async {
          await startSaving(tester);
          showDialog<void>(
            context: tester.element(find.byType(Dialog)),
            builder: (_) => const Center(child: Text('מעל')),
          );
          await tester.pump();
          gate.complete();
          await tester.pumpAndSettle();
          expect(find.byType(Dialog), findsOneWidget);
          await tester.tapAt(const Offset(2, 2));
          await tester.pumpAndSettle();
          expect(find.text('מעל'), findsNothing);

          await tapText(tester, 'מפרשים');
          await tapText(tester, 'שמור');
          expect(find.textContaining('השתנה בחלון אחר'), findsNothing);
          expect(saved().single.target, TextTarget.commentary);
          await drainSnack(tester);
        });

        testWidgets('הצירוף שנשלח נתפס, ובינתיים הוקלט אחר: אין על מה לשאול', (
          tester,
        ) async {
          await editMarks(tester);
          await recordInDialog(tester, LogicalKeyboardKey.keyQ);
          gate = Completer<void>();
          await Settings.init(cacheProvider: _GatedCache(gate.future));
          final other = ShortcutUndoHistory.save(
            settings,
            () => ShortcutChange.assign(_history, 'ctrl+q'),
          );
          await tester.tap(find.text('שמור'));
          await tester.pump();
          await recordInDialog(tester, LogicalKeyboardKey.keyU);

          gate.complete();
          await other;
          await tester.pumpAndSettle();
          expect(find.byType(ShortcutRecorder), findsNothing);
          await tapText(tester, 'שמור');
          expect(saved().single.key, 'ctrl+u');
          expect(SettingsRepository().readShortcuts()[_history], 'ctrl+q');
          await drainSnack(tester);
        });

        testWidgets('הצירוף נתפס כשהתוכנה ברקע: שואל בלי למשוך את החלון', (
          tester,
        ) async {
          await editMarks(tester);
          await recordInDialog(tester, LogicalKeyboardKey.keyQ);
          gate = Completer<void>();
          await Settings.init(cacheProvider: _GatedCache(gate.future));
          final other = ShortcutUndoHistory.save(
            settings,
            () => ShortcutChange.assign(_history, 'ctrl+q'),
          );
          await tester.tap(find.text('שמור'));
          await tester.pump();
          final root = FocusManager.instance.rootScope..requestScopeFocus();
          await tester.pump();

          gate.complete();
          await other;
          await tester.pumpAndSettle();
          expect(find.text('העבר לכאן'), findsOneWidget);
          expect(FocusManager.instance.primaryFocus, root);
          await drainSnack(tester);
        });

        testWidgets('שינוי בטופס אינו אובד: הדיאלוג נשאר, ושמירה נוספת שומרת', (
          tester,
        ) async {
          await startSaving(tester);
          await tester.tap(find.text('מפרשים'));
          await tester.pump();
          gate.complete();
          await tester.pumpAndSettle();
          expect(find.byType(Dialog), findsOneWidget);
          await tapText(tester, 'שמור');
          expect(saved().single.target, TextTarget.commentary);
          expect(
            saved().single.change.nikud,
            DynamicMarkChange.toggle,
          );
          expect(find.byType(Dialog), findsNothing);
          await drainSnack(tester);
        });
      });
    });

    testWidgets('"תוספים" מוצג רק כשיש כאלה, ואפשר לתת להם קיצור', (
      tester,
    ) async {
      await pumpTab(tester);
      expect(find.text('תוספים'), findsNothing);

      final key = ShortcutValidator.openPluginShortcutKey('demo');
      ShortcutValidator.registerPluginShortcutKeys({key: 'פתיחת תוסף demo'});
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpTab(tester, plugins: PluginSystemLoaded([testPlugin('demo')]));
      await toggleShortcutSection(tester, 'תוספים');
      expect(find.text('פתיחת תוסף demo'), findsOneWidget);
      await tester.tap(find.text('הוסף קיצור'));
      await tester.pumpAndSettle();
      await pressShortcut(tester, LogicalKeyboardKey.keyJ, modifiers: _ctrl);
      expect(settings.state.shortcuts[key], 'ctrl+j');
      await drainSnack(tester);
    });
  });

  group('התנגשות קיימת', () {
    testWidgets('השורה אומרת מי עוד משתמש בצירוף, והנושא הסגור מסומן', (
      tester,
    ) async {
      await Settings.setValue<String>(_history, 'ctrl+k');
      await pumpTab(tester);
      expect(find.text('התנגשות'), findsNWidgets(2));

      await showShortcutRow(tester, _history);
      expect(
        find.text('אותו צירוף משמש גם: החלף שולחן עבודה'),
        findsOneWidget,
      );
    });

    testWidgets('קיצור ישן שיושב על קיצור קבוע מסומן גם הוא', (tester) async {
      await Settings.setValue<String>(_history, 'f11');
      await pumpTab(tester);
      await showShortcutRow(tester, _history);
      expect(find.text('אותו צירוף משמש גם: מסך מלא'), findsOneWidget);
    });

    testWidgets('פעולות שחולקות צירוף בכוונה אינן מסומנות', (tester) async {
      await pumpTab(tester);
      expect(find.text('התנגשות'), findsNothing);
    });
  });

  group('נגישות', () {
    testWidgets('שורה מוכרזת פעם אחת עם השם, הצירוף והפעולה', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpTab(tester);
      await showShortcutRow(tester, _history);
      final node = tester.getSemantics(
        find.descendant(
          of: shortcutRow(_history),
          matching: find.byType(ListTile),
        ),
      );
      expect(node.label, contains('היסטוריה'));
      expect(node.label, matches(RegExp(r'CTRL\s\+\sH')));
      expect(node.label, contains('לחץ לשינוי'));
      expect(node, isSemantics(isButton: true, hasTapAction: true));
      expect(
        find.semantics.byLabel(RegExp(r'CTRL\s\+\sH')),
        findsOne,
        reason: 'הכפתור שבתוך השורה אינו מוכרז שוב',
      );
      semantics.dispose();
    });

    testWidgets('כותרת הנושא מכריזה אם הוא פתוח', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpTab(tester);
      Finder header() => find.descendant(
        of: shortcutSectionHeader('כרטיסיות'),
        matching: find.byType(ListTile),
      );
      expect(
        tester.getSemantics(header()),
        isSemantics(hasExpandedState: true, isExpanded: false),
      );
      await toggleShortcutSection(tester, 'כרטיסיות');
      expect(
        tester.getSemantics(header()),
        isSemantics(hasExpandedState: true, isExpanded: true),
      );
      semantics.dispose();
    });

    testWidgets('Tab עובר בין השורות, תחנה אחת לכל שורה', (tester) async {
      await pumpTab(tester);
      await toggleShortcutSection(tester, 'מפרשים וחלוניות');
      final header = tester.widget<ListTile>(
        find.descendant(
          of: shortcutSectionHeader('מפרשים וחלוניות'),
          matching: find.byType(ListTile),
        ),
      );
      header.focusNode!.requestFocus();
      await tester.pump();
      for (final action
          in ShortcutCatalog.topics
              .firstWhere((t) => t.id == 'panes')
              .actions) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(
          tester
              .widget<ListTile>(
                find.descendant(
                  of: shortcutRow(action.key),
                  matching: find.byType(ListTile),
                ),
              )
              .focusNode!
              .hasFocus,
          isTrue,
          reason: action.key,
        );
      }
    });
  });

  testWidgets('בממשק באנגלית הכול מתורגם', (tester) async {
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    RunnerWindowChannel.debugSupportedOverride = true;
    settings = createSettings();
    await tester.pumpWidget(
      buildShortcutsTab(settings, language: SettingsLanguage.english),
    );
    await tester.pumpAndSettle();
    final hebrew = RegExp('[א-ת]');
    void expectEnglish() {
      for (final text in tester.widgetList<Text>(find.byType(Text))) {
        final shown = text.data ?? text.textSpan!.toPlainText();
        expect(shown, isNot(matches(hebrew)));
      }
    }

    expectEnglish();
    for (final topic in ShortcutCatalog.topics) {
      await toggleShortcutSection(
        tester,
        resolveSettingsText(topic.title, language: SettingsLanguage.english),
      );
      expectEnglish();
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
