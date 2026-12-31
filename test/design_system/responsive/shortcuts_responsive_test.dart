// Responsive: לשונית קיצורי המקשים (כל נושא פתוח, "קיצורים ששינית", תוצאות
// החיפוש) והקלטה בתוך שורה בכל מצב, מול מטריצת החלונות ומצבי קצה: בלי overflow,
// בלי גלילה אופקית, והפעולה של כל שורה נגישה.
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/shortcuts/shortcut_row_tile.dart';
import 'package:otzaria/settings/shortcuts/shortcut_search_results.dart';
import 'package:otzaria/settings/tabs/shortcuts_settings_tab.dart';
import 'package:otzaria/shortcuts/catalog/shortcut_catalog.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut.dart';
import 'package:otzaria/shortcuts/dynamic/dynamic_shortcut_registry.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../helpers/shortcuts_tab_harness.dart';
import 'responsive_harness.dart';

const _history = 'key-shortcut-open-history';

List<ResponsiveViewport> _matrix() => [
  ...viewportsFor(activeTier),
  const ResponsiveViewport(360, 640),
  const ResponsiveViewport(360, 640, textScale: 1.3),
  const ResponsiveViewport(360, 640, textScale: 2),
  const ResponsiveViewport(420, 800),
  const ResponsiveViewport(420, 800, textScale: 1.3, compact: true),
  const ResponsiveViewport(700, 700),
  const ResponsiveViewport(700, 700, textScale: 2),
  const ResponsiveViewport(1280, 800, textScale: 2),
  const ResponsiveViewport(
    1280,
    800,
    compact: true,
    brightness: Brightness.dark,
  ),
];

Widget _wrap(Widget app) => MultiBlocProvider(
  providers: [
    BlocProvider<SettingsBloc>(
      create: (_) => SettingsBloc(repository: SettingsRepository()),
    ),
    BlocProvider<PluginSystemBloc>(
      create: (_) {
        final bloc = FakePluginSystemBloc();
        whenListen(
          bloc,
          const Stream<PluginSystemState>.empty(),
          initialState: PluginSystemInitial(),
        );
        return bloc;
      },
    ),
  ],
  child: app,
);

void main() {
  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    DynamicShortcutRegistry.instance.replaceAll(const []);
    // צירוף ארוך, התנגשות, ופעולה ששונתה.
    await Settings.setValue<String>(_history, 'ctrl+shift+alt+pagedown');
    await Settings.setValue<String>('key-shortcut-close-tab', 'ctrl+b');
  });
  tearDown(() => DynamicShortcutRegistry.instance.replaceAll(const []));

  testResponsive(
    'קיצורי מקשים: כל נושא פתוח בתורו',
    viewports: _matrix(),
    wrapApp: _wrap,
    build: (_) => const ShortcutsSettingsTab(),
    act: (tester, run) async {
      for (final topic in ShortcutCatalog.topics) {
        await toggleShortcutSection(tester, topic.title);
        for (final action in topic.actions) {
          if (!ShortcutCatalog.isAvailable(action.key)) continue;
          final row = shortcutRow(action.key);
          expect(row, findsOneWidget, reason: action.key);
          // הכפתור נשאר בתוך השורה גם כשהוא יורד מתחת לשם.
          final button = find.descendant(
            of: row,
            matching: find.byWidgetPredicate(
              (widget) => widget is ButtonStyleButton,
            ),
          );
          final rowRect = tester.getRect(row);
          for (final element in button.evaluate()) {
            final rect = tester.getRect(find.byWidget(element.widget));
            expect(
              rect.left >= rowRect.left - 0.5 &&
                  rect.right <= rowRect.right + 0.5,
              isTrue,
              reason: '${action.key}: $rect מחוץ ל-$rowRect',
            );
          }
        }
      }
    },
  );

  testResponsive(
    'קיצורי מקשים: "קיצורים ששינית" וקיצורים דינמיים',
    viewports: _matrix(),
    wrapApp: _wrap,
    build: (_) => const ShortcutsSettingsTab(),
    act: (tester, run) async {
      DynamicShortcutRegistry.instance.replaceAll(const [
        DynamicShortcut(
          id: 'd1',
          key: 'ctrl+shift+alt+pageup',
          kind: DynamicShortcutKind.copySelectionWith,
          change: DynamicDisplayChange(
            nikud: DynamicMarkChange.hide,
            punctuation: DynamicMarkChange.hide,
          ),
        ),
      ]);
      await tester.pumpAndSettle();
      await toggleShortcutSection(tester, 'קיצורים דינמיים');
      await toggleShortcutSection(tester, 'קיצורים ששינית');
    },
    verify: (tester, run) async {
      await expectReachable(
        tester,
        run,
        find.text('איפוס כל הקיצורים'),
        name: 'איפוס',
        scrollable: find.byType(Scrollable).first,
      );
    },
  );

  testResponsive(
    'קיצורי מקשים: תוצאות חיפוש',
    viewports: _matrix(),
    wrapApp: _wrap,
    build: (_) => ShortcutSearchResults(
      query: 'ספר',
      settingsResults: const [],
      onResultTap: (_) {},
    ),
    verify: (tester, run) async {
      expect(find.byType(ShortcutRowTile), findsWidgets);
    },
  );

  const ctrl = [LogicalKeyboardKey.controlLeft];
  for (final (name, keys, modifiers) in [
    ('מקליט', null, ctrl),
    ('צירוף תפוס', LogicalKeyboardKey.keyK, ctrl),
    (
      'קיצור קבוע',
      LogicalKeyboardKey.tab,
      [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.shiftLeft],
    ),
    ('צירוף עריכה', LogicalKeyboardKey.keyC, ctrl),
  ]) {
    testResponsive(
      'הקלטה בתוך השורה: $name',
      viewports: _matrix(),
      wrapApp: _wrap,
      build: (_) => const ShortcutsSettingsTab(),
      act: (tester, run) async {
        await openShortcutRecorder(tester, _history);
        if (keys != null) {
          await pressShortcut(tester, keys, modifiers: modifiers);
        }
      },
      verify: (tester, run) async {
        expectVisible(tester, run, find.text('ביטול'), name: 'ביטול');
        if (name == 'צירוף תפוס') {
          expectVisible(tester, run, find.text('העבר לכאן'), name: 'העבר');
        }
        final row = tester.getRect(shortcutRow(_history));
        final box = tester.getRect(
          find.descendant(
            of: shortcutRow(_history),
            matching: find.byType(FittedBox),
          ),
        );
        expect(box.left >= row.left && box.right <= row.right, isTrue);
      },
    );
  }
}
