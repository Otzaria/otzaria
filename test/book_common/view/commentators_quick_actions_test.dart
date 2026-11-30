import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/view/commentators_tab_top_bar.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/l10n/settings_text_scope.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/stub_settings_bloc.dart';

Future<List<String>> _pumpBar(
  WidgetTester tester, {
  double width = 1600,
  String variant = 'light',
  SettingsLanguage language = SettingsLanguage.hebrew,
  bool withActions = true,
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final settings = StubSettingsBloc(SettingsState.initial());
  final expanded = ValueNotifier(false);
  final peek = NavPanelPeekController();
  final calls = <String>[];
  final brightness = variant == 'dark' ? Brightness.dark : Brightness.light;
  final colors = AppThemeData.createColorScheme(
    variant == 'white' ? AppSeedColors.white : AppSeedColors.defaultLight,
    brightness,
  );
  final theme = brightness == Brightness.dark
      ? AppThemeData.dark(colors, compactMenuMode: false)
      : AppThemeData.light(colors, compactMenuMode: false);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    peek.dispose();
    expanded.dispose();
    await settings.close();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      builder: (context, child) => SettingsTextScope(
        language: language,
        child: Directionality(
          textDirection: language.textDirection,
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(1.3),
            ),
            child: child!,
          ),
        ),
      ),
      home: BlocProvider<SettingsBloc>.value(
        value: settings,
        child: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: CommentatorsTabTopBar(
              title: 'מפרשים על בראשית, פרק א',
              prevMajorTooltip: 'הפרק הקודם',
              nextMajorTooltip: 'הפרק הבא',
              navPaneOpen: false,
              navPeek: peek,
              onToggleNavPane: () {},
              onPrevMajor: () {},
              onPrevMinor: () {},
              onNextMinor: () {},
              onNextMajor: () {},
              textDisplayAction: ActionButtonData(
                widget: BarButton.icon(
                  tooltip: 'תצוגה',
                  icon: Icons.text_fields,
                  onPressed: () {},
                ),
                icon: Icons.text_fields,
                tooltip: 'תצוגה',
                actionId: ToolbarActionId.textDisplay,
                onPressed: () {},
              ),
              onPrint: () {},
              onSearch: () {},
              allExpanded: expanded,
              onToggleAllExpanded: () {},
              onAddBookmark: () {},
              book: TextBook(title: 'בראשית'),
              onGoToLocation: withActions ? () => calls.add('go') : null,
              onSortCommentatorsByEra: withActions
                  ? () => calls.add('sort')
                  : null,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return calls;
}

Future<void> _tapAction(
  WidgetTester tester,
  String label, {
  String more = 'עוד פעולות',
}) async {
  final button = find.byTooltip(label).hitTestable();
  if (button.evaluate().isNotEmpty) {
    await tester.tap(button.first);
  } else {
    await tester.tap(find.byTooltip(more));
    await tester.pumpAndSettle();
    final item = find.text(label).last;
    await tester.ensureVisible(item);
    await tester.tap(item);
  }
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => Settings.init(cacheProvider: MemorySettingsCache()));

  for (final variant in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1600.0]) {
      testWidgets('פעולות מהירות ב־RTL ובטקסט1.3: $variant/$width', (
        tester,
      ) async {
        final calls = await _pumpBar(tester, width: width, variant: variant);
        final bar = tester.widget<ResponsiveActionBar>(
          find.byType(ResponsiveActionBar),
        );
        expect(
          bar.actions.where((a) => a.actionId == ToolbarActionId.goToLocation),
          hasLength(1),
        );
        await _tapAction(tester, 'דלג למקום');
        expect(calls, ['go']);
        await _tapAction(tester, 'סדר מפרשים לפי דורות');
        expect(calls, ['go', 'sort']);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('ללא callbacks אין פעולות ריקות בסרגל או בתפריט', (
    tester,
  ) async {
    await _pumpBar(tester, withActions: false);
    expect(find.byTooltip('דלג למקום'), findsNothing);
    await tester.tap(find.byTooltip('עוד פעולות'));
    await tester.pumpAndSettle();
    expect(find.text('דלג למקום'), findsNothing);
    expect(find.text('סדר מפרשים לפי דורות'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('תוויות באנגלית והפעלה במקלדת כשהפעולה ממוקדת', (
    tester,
  ) async {
    final calls = await _pumpBar(
      tester,
      language: SettingsLanguage.english,
    );
    final goIcon = find
        .descendant(
          of: find.byTooltip('Go to location'),
          matching: find.byType(Icon),
        )
        .first;
    Focus.of(tester.element(goIcon)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(calls, ['go']);
    await tester.tap(find.byTooltip('More Actions'));
    await tester.pumpAndSettle();
    final sort = find.text('Sort commentaries by era');
    expect(sort, findsOneWidget);
    Focus.of(tester.element(sort)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(calls, ['go', 'sort']);
    expect(tester.takeException(), isNull);
  });
}
