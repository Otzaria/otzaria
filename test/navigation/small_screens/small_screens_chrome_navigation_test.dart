import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/navigation/view/custom_title_bar.dart';
import 'package:otzaria/navigation/view/main_window_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/widgets/layout/chrome_auto_hide.dart';
import 'package:otzaria/widgets/navigation/nav_rail_column.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../support/golden_fonts.dart';
import 'small_screens_fixture.dart';

class _ReaderBloc extends Cubit<TextBookState> implements TextBookBloc {
  _ReaderBloc(super.initialState);
  @override
  void add(dynamic event) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SearchBloc extends SearchBloc {
  @override
  void add(SearchEvent event) {}
}

Future<TabsBloc> _pumpWindow(
  WidgetTester tester, {
  Size size = const Size(360, 640),
}) async {
  await Settings.init(cacheProvider: MemorySettingsCache());
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final wrap = smallScreenProviders(
    tester,
    screen: SmallScreen.reader,
    size: size,
  );
  final colors = AppThemeData.createColorScheme(
    AppSeedColors.defaultLight,
    Brightness.light,
  );
  await tester.pumpWidget(
    wrap(
      MaterialApp(
        localizationsDelegates: const [
          GlobalCupertinoLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: const [Locale('he', 'IL')],
        locale: const Locale('he', 'IL'),
        theme: AppThemeData.light(colors, compactMenuMode: false),
        home: const MainWindowScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tester.element(find.byType(MainWindowScreen)).read<TabsBloc>();
}

ChromeAutoHideController _controller(WidgetTester tester) => tester
    .widget<ChromeAutoHideScope>(find.byType(ChromeAutoHideScope))
    .notifier!;

void _publish(TabsBloc bloc, TabsState state) => (bloc as dynamic).emit(state);

void main() {
  setUpAll(() async {
    await loadGoldenFonts();
    await (FontLoader(
      'Roboto',
    )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
  });
  for (final replacement in [
    'close active',
    'workspace',
    'active pane',
    'search',
  ]) {
    testWidgets('$replacement at unchanged index reveals chrome', (
      tester,
    ) async {
      final tabs = await _pumpWindow(
        tester,
        size: replacement == 'active pane'
            ? const Size(1024, 600)
            : const Size(360, 640),
      );
      final original = tabs.state.currentTab! as TextBookTab;
      final other = replacement == 'search'
          ? SearchingTab(
              'חיפוש',
              '',
              searchBloc: _SearchBloc(),
              autoRunInitialSearch: false,
            )
          : TextBookTab(
              book: original.book,
              index: 0,
              blocOverride: _ReaderBloc(original.bloc.state),
            );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        other.dispose();
      });
      if (replacement == 'close active') {
        _publish(tabs, tabs.state.copyWith(tabs: [original, other]));
      } else if (replacement == 'active pane') {
        _publish(
          tabs,
          tabs.state.copyWith(
            tabs: [CombinedTab(rightTab: original, leftTab: other)],
            activePane: ActivePaneUpdate.set(original),
          ),
        );
      }
      await tester.pumpAndSettle();
      final chrome = _controller(tester)..hide();
      await tester.pumpAndSettle();
      expect(chrome.visible, isFalse);
      _publish(
        tabs,
        replacement == 'active pane'
            ? tabs.state.copyWith(activePane: ActivePaneUpdate.set(other))
            : tabs.state.copyWith(tabs: [other], currentTabIndex: 0),
      );
      await tester.pumpAndSettle();
      expect(chrome.visible, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('unrelated tab changes keep chrome hidden', (tester) async {
    final tabs = await _pumpWindow(tester);
    final chrome = _controller(tester)..hide();
    await tester.pumpAndSettle();
    final shell = tester.widget<ChromeAutoHideScope>(
      find.byType(ChromeAutoHideScope),
    );
    for (var i = 0; i < 10; i++) {
      _publish(tabs, tabs.state.copyWith(forceUpdate: true));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(chrome.visible, isFalse);
    expect(
      tester.widget<ChromeAutoHideScope>(find.byType(ChromeAutoHideScope)),
      same(shell),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  // כפתור הפסים שמעל סרגל הניווט הצדי מסתיר ומציג אותו, לזמן ההפעלה בלבד.
  group('כפתור הפסים של סרגל הניווט', () {
    final hideButton = find.byTooltip('הסתר את סרגל הניווט');
    final showButton = find.byTooltip('הצג את סרגל הניווט');
    final rail = find.byType(NavRailColumn);

    testWidgets('מסתיר ומחזיר את הסרגל, ממורכז מעליו', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pumpWindow(tester, size: const Size(1280, 800));

      expect(rail, findsOneWidget);
      expect(
        tester.getSemantics(hideButton),
        matchesSemantics(
          tooltip: 'הסתר את סרגל הניווט',
          isButton: true,
          hasTapAction: true,
          hasFocusAction: true,
          isFocusable: true,
          hasEnabledState: true,
          isEnabled: true,
        ),
      );
      // addTearDown מאוחר מדי: הבדיקה נכשלת על handle פתוח בסופה.
      semantics.dispose();
      final railRect = tester.getRect(rail);
      final button = tester.getCenter(hideButton);
      expect(button.dx, moreOrLessEquals(railRect.center.dx, epsilon: 0.5));
      expect(button.dy, lessThan(railRect.top));

      await tester.tap(hideButton);
      await tester.pumpAndSettle();
      expect(rail, findsNothing);
      expect(hideButton, findsNothing);
      expect(tester.getCenter(showButton), button);

      // מסך מלא מסתיר גם את הכפתור; ביציאה ממנו הסרגל עדיין מוסתר.
      final fullscreen = tester
          .element(find.byType(MainWindowScreen))
          .read<WindowFullscreenCubit>();
      fullscreen.syncFromWindow(true);
      await tester.pumpAndSettle();
      expect(showButton, findsNothing);
      fullscreen.syncFromWindow(false);
      await tester.pumpAndSettle();
      expect(rail, findsNothing);

      await tester.tap(showButton);
      await tester.pumpAndSettle();
      expect(rail, findsOneWidget);
      expect(hideButton, findsOneWidget);
    });

    // האייקון מראה את המצב: לוח בצד ימין (שם הסרגל ב-RTL) עם חץ פנימה כשהוא
    // מוצג, והחוצה כשהוא מוסתר.
    testWidgets('האייקון הוא לוח ימני שמראה אם הסרגל מוצג', (tester) async {
      IconData iconOf(Finder button) => tester
          .widget<Icon>(
            find.descendant(of: button, matching: find.byType(Icon)),
          )
          .icon!;

      await _pumpWindow(tester, size: const Size(1280, 800));
      expect(
        iconOf(hideButton),
        FluentIcons.panel_right_contract_20_regular,
      );

      await tester.tap(hideButton);
      await tester.pumpAndSettle();
      expect(
        iconOf(showButton),
        FluentIcons.panel_right_expand_20_regular,
      );
    });

    testWidgets('הסיור מחזיר סרגל מוסתר, והוא נשאר אחרי הסיור', (
      tester,
    ) async {
      await _pumpWindow(tester, size: const Size(1280, 800));
      await tester.tap(hideButton);
      await tester.pumpAndSettle();
      expect(rail, findsNothing);

      final tour = tester
          .element(find.byType(CustomTitleBar))
          .read<TourCubit>();
      tour.start(libraryLoaded: true);
      await tester.pump();
      await tester.pump();
      expect(rail, findsOneWidget);
      expect(hideButton, findsOneWidget);

      await tour.skip();
      await tester.pumpAndSettle();
      expect(rail, findsOneWidget);
      expect(hideButton, findsOneWidget);
    });

    // חלון מחשב צר: סרגל תחתון, ושורת הכותרת עם כפתורי הפעולה.
    testWidgets('אין כפתור בחלון מחשב צר', (tester) async {
      await _pumpWindow(tester, size: const Size(500, 800));
      final history = find.byWidgetPredicate(
        (w) => w is Tooltip && (w.message ?? '').startsWith('הצג היסטוריה'),
      );
      expect(history, findsOneWidget);
      expect(rail, findsNothing);
      expect(hideButton, findsNothing);
    });

    // טלפון לרוחב: יש סרגל צדי, אבל הכפתור היה בא על חשבון הכרטיסיות.
    testWidgets('אין כפתור בטלפון לרוחב', (tester) async {
      await _pumpWindow(tester, size: const Size(640, 360));
      expect(rail, findsOneWidget);
      expect(hideButton, findsNothing);
    });
  });
}
