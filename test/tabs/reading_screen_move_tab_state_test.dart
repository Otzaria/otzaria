import 'package:flutter/gestures.dart';
import 'package:otzaria/tabs/utils/touch_tab_swipe_recognizer.dart';
import 'package:otzaria/tabs/utils/tab_content_vertical_drag_recognizer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/pdf_headings.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/pdf_book/view/pdf_commentators_tab_screen.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/pdf_commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/reading_screen.dart';
import 'package:otzaria/tabs/utils/trackpad_tab_swipe_recognizer.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tabs/utils/tab_swipe_log.dart';
import 'package:otzaria/widgets/misc/hidden_content_ticker_mode.dart';
import 'package:provider/provider.dart';

import '../helpers/memory_settings_cache.dart';
import '../test_helpers/stub_settings_bloc.dart';
import '../test_helpers/stub_navigation_bloc.dart';

/// אימות התנהגותי של `MoveTab` על ה-`ReadingScreen` האמיתי: אחרי הזזה,
/// ה-`State` של מסך הטאב חייב להיות *אותו מופע*. ב-PDF זה ההבדל בין
/// "המסמך נשאר פתוח" לבין "dispose סוגר אותו ו-initState טוען מהדיסק".
///
/// `PdfBookScreen` דורש pdfrx נייטיב ולכן אינו ניתן להרכבה כאן;
/// `PdfCommentatorsTab` עובר באותו `_buildTabView` עם אותו פרופיל keepAlive.
/// מחליף את `pumpAndSettle`: בזמן טעינה מוצג גלגל מסתובב (החלטה 62) שלעולם
/// לא "נרגע", ו-pumpAndSettle נגמר ב-timeout. מקדמים זמן קבוע (שתי שניות).
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  Future<TabsBloc> pumpReadingScreen(
    WidgetTester tester,
    List<OpenedTab> tabs, {
    int currentTabIndex = 0,
    TextDirection textDirection = TextDirection.ltr,
  }) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final bloc = TabsBloc(repository: _FakeTabsRepository());
    addTearDown(bloc.close);
    bloc.emit(
      TabsState(
        tabs: tabs,
        currentTabIndex: currentTabIndex,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<NavigationBloc>(create: (_) => StubNavigationBloc()),
            BlocProvider<SettingsBloc>.value(value: StubSettingsBloc()),
            BlocProvider<PersonalNotesBloc>.value(
              value: _FakePersonalNotesBloc(),
            ),
            BlocProvider<TabsBloc>.value(value: bloc),
            BlocProvider<HistoryBloc>.value(value: _FakeHistoryBloc()),
            Provider<FocusRepository>.value(value: FocusRepository()),
          ],
          child: Directionality(
            textDirection: textDirection,
            child: const ReadingScreen(),
          ),
        ),
      ),
    );
    await _settle(tester);
    return bloc;
  }

  State? tabScreenState(WidgetTester tester, String title) {
    final finder = find.byWidgetPredicate(
      (w) => w is PdfCommentatorsTabScreen && w.tab.title.contains(title),
      skipOffstage: false,
    );
    if (finder.evaluate().isEmpty) return null;
    return tester.state(finder);
  }

  /// מבקר בכל טאב כדי שכל ה-Stateים ייבנו וישמרו חיים (keepAlive) —
  /// טאב שמעולם לא הוצג פשוט אינו בעץ ואין מה לשמר.
  Future<void> visitAllTabs(
    WidgetTester tester,
    TabsBloc bloc,
    int backTo,
  ) async {
    for (var i = 0; i < bloc.state.tabs.length; i++) {
      bloc.add(SetCurrentTab(i));
      await _settle(tester);
    }
    bloc.add(SetCurrentTab(backTo));
    await _settle(tester);
  }

  testWidgets('עדכון חלון קריאה אחר שומר את גבול הציור של הטאב', (
    tester,
  ) async {
    final first = _tab('ראשון');
    final second = _tab('שני');
    final replacement = _tab('חלופי');
    final firstBloc = TabsBloc(repository: _FakeTabsRepository());
    final secondBloc = TabsBloc(repository: _FakeTabsRepository());
    final window = _Window();
    final firstKeys = AppWindowKeys();
    final secondKeys = AppWindowKeys();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await firstBloc.close();
      await secondBloc.close();
      first.dispose();
      second.dispose();
      replacement.dispose();
    });

    firstBloc.emit(TabsState(tabs: [first], currentTabIndex: 0));
    secondBloc.emit(TabsState(tabs: [second], currentTabIndex: 0));

    Widget reader(TabsBloc bloc, AppWindowKeys keys) => AppWindowScope(
      controller: window,
      geometry: window,
      keys: keys,
      child: MultiBlocProvider(
        providers: [
          BlocProvider<NavigationBloc>(create: (_) => StubNavigationBloc()),
          BlocProvider<SettingsBloc>(create: (_) => StubSettingsBloc()),
          BlocProvider<HistoryBloc>(create: (_) => _FakeHistoryBloc()),
          BlocProvider<TabsBloc>.value(value: bloc),
          Provider<FocusRepository>.value(
            value: FocusRepository.forWindow(keys),
          ),
        ],
        child: const ReadingScreen(),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Row(
          children: [
            Expanded(child: reader(firstBloc, firstKeys)),
            Expanded(child: reader(secondBloc, secondKeys)),
          ],
        ),
      ),
    );
    await _settle(tester);

    GlobalKey boundaryKey(OpenedTab tab) {
      final page = tester.widget<ExcludeFocus>(
        find.byWidgetPredicate(
          (widget) => widget is ExcludeFocus && widget.key == ObjectKey(tab),
        ),
      );
      return ((page.child as HiddenContentTickerMode).child as RepaintBoundary)
              .key!
          as GlobalKey;
    }

    final firstKey = boundaryKey(first);
    firstBloc.emit(firstBloc.state.copyWith(forceUpdate: true));
    await _settle(tester);

    expect(boundaryKey(first), same(firstKey));
    expect(firstKeys.tabContentBoundaries.maybeKeyFor(first), same(firstKey));
    expect(secondKeys.tabContentBoundaries.maybeKeyFor(first), isNull);

    firstBloc.emit(TabsState(tabs: [replacement], currentTabIndex: 0));
    await _settle(tester);
    expect(firstKeys.tabContentBoundaries.maybeKeyFor(first), isNull);
    expect(firstKey.currentContext, isNull);

    secondBloc.emit(TabsState(tabs: [second, first], currentTabIndex: 1));
    await _settle(tester);
    final movedKey = boundaryKey(first);
    expect(movedKey, isNot(same(firstKey)));
    expect(secondKeys.tabContentBoundaries.maybeKeyFor(first), same(movedKey));
  });

  testWidgets('מחוות מעבר טאבים בדסקטופ: trackpad, ומגע במזהה נפרד', (
    tester,
  ) async {
    final tabs = [_tab('א')];
    addTearDown(tabs.single.dispose);
    await pumpReadingScreen(tester, tabs);

    final detectorFinder = find.byWidgetPredicate(
      (widget) => widget is RawGestureDetector && widget.child is PageView,
    );
    expect(detectorFinder, findsOneWidget);

    final detector = tester.widget<RawGestureDetector>(detectorFinder);
    final factory = detector.gestures[TrackpadTabSwipeRecognizer];
    expect(factory, isNotNull);

    final recognizer =
        factory!.constructor() as HorizontalDragGestureRecognizer;
    addTearDown(recognizer.dispose);
    expect(recognizer.supportedDevices, const {PointerDeviceKind.trackpad});

    final touchFactory = detector.gestures[TouchTabSwipeRecognizer];
    expect(touchFactory, isNotNull);
    final touch = touchFactory!.constructor() as TouchTabSwipeRecognizer;
    addTearDown(touch.dispose);
    expect(touch.supportedDevices, const {PointerDeviceKind.touch});

    // ה"בולען" האנכי — המתחרה שמונע מהאופקי לזכות מיד כחבר יחיד בזירה
    // מעל תוכן ללא Scrollable (WebView של תוסף).
    final verticalFactory = detector.gestures[TabContentVerticalDragRecognizer];
    expect(verticalFactory, isNotNull);
    final vertical =
        verticalFactory!.constructor() as VerticalDragGestureRecognizer;
    addTearDown(vertical.dispose);
    expect(vertical.supportedDevices, const {
      PointerDeviceKind.trackpad,
      PointerDeviceKind.touch,
    });
  });

  testWidgets('הבולען האנכי לא גובר על גלילת ה-PDF במגע (#1982)', (
    tester,
  ) async {
    final tabs = [_tab('א')];
    addTearDown(tabs.single.dispose);
    await pumpReadingScreen(tester, tabs);
    final detector = tester.widget<RawGestureDetector>(
      find.byWidgetPredicate(
        (widget) => widget is RawGestureDetector && widget.child is PageView,
      ),
    );

    var contentPanUpdates = 0;
    await tester.pumpWidget(
      RawGestureDetector(
        gestures: {
          TabContentVerticalDragRecognizer:
              detector.gestures[TabContentVerticalDragRecognizer]!,
        },
        // מדמה את ה-InteractiveViewer של pdfrx (ScaleGestureRecognizer).
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onScaleUpdate: (_) => contentPanUpdates++,
          child: const SizedBox.expand(),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      const Offset(300, 300),
      kind: PointerDeviceKind.touch,
    );
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, -10));
    }
    await gesture.up();
    await tester.pump();

    expect(contentPanUpdates, greaterThan(0));
  });

  testWidgets('גלילה אנכית ב-trackpad אינה גוררת את ה-PageView', (
    tester,
  ) async {
    // טאב אמצעי — בקצה ה-clamp על minScrollExtent היה מסתיר את הרעד.
    final tabs = [_tab('א'), _tab('ב'), _tab('ג')];
    addTearDown(() {
      for (final t in tabs) {
        t.dispose();
      }
    });
    final bloc = await pumpReadingScreen(tester, tabs, currentTabIndex: 1);

    final center = tester.getCenter(find.byType(PageView));
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    await gesture.panZoomStart(center, timeStamp: Duration.zero);
    // גלילה אנכית מהירה עם ג'יטר אופקי קל — הפרופיל של גלילת תוכן אמיתית.
    for (var i = 1; i <= 6; i++) {
      await gesture.panZoomUpdate(
        center,
        pan: Offset(i.isEven ? 3.0 : -3.0, -80.0 * i),
        timeStamp: Duration(milliseconds: 10 * i),
      );
      await tester.pump();
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        1,
        reason: 'מחווה אנכית אסור שתזיז את התצוגה — גם לא רעד רגעי',
      );
    }
    await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 70));
    await _settle(tester);

    final pageView = tester.widget<PageView>(find.byType(PageView));
    expect(pageView.controller!.page, 1);
    expect(bloc.state.currentTabIndex, 1);
  });

  testWidgets('גלילה אלכסונית בעיקר אנכית ב-WebView אינה מעבירה טאב', (
    tester,
  ) async {
    final tabs = [_tab('א'), _tab('ב'), _tab('ג')];
    addTearDown(() {
      for (final tab in tabs) {
        tab.dispose();
      }
    });
    final bloc = await pumpReadingScreen(tester, tabs, currentTabIndex: 1);
    final detector = tester.widget<RawGestureDetector>(
      find.byWidgetPredicate(
        (widget) => widget is RawGestureDetector && widget.child is PageView,
      ),
    );
    // WebView נייטיבי לא מוסיף מזהה גלילה לזירת המחוות של Flutter.
    final overlay = Overlay.of(tester.element(find.byType(PageView)));
    final entry = OverlayEntry(
      builder: (_) => Positioned.fill(
        child: RawGestureDetector(
          gestures: detector.gestures,
          child: const ColoredBox(color: Colors.white),
        ),
      ),
    );
    overlay.insert(entry);
    addTearDown(() {
      entry.remove();
      entry.dispose();
    });
    await tester.pump();
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    const center = Offset(400, 400);
    await gesture.panZoomStart(center);
    const pans = [Offset(5, -20), Offset(20, -60), Offset(35, -110)];
    for (var i = 0; i < pans.length; i++) {
      await gesture.panZoomUpdate(
        center,
        pan: pans[i],
        timeStamp: Duration(milliseconds: 10 * (i + 1)),
      );
      await tester.pump();
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        1,
      );
    }
    await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 40));
    await _settle(tester);
    expect(bloc.state.currentTabIndex, 1);
  });

  // צביטה בלוח מגע מעל תוסף (#3972): ה-WebView לא מתחרה בזירה, ותזוזה
  // אופקית קלה של מרכז הצביטה הספיקה כדי להעביר טאב.
  for (final (name, scales, step, externalSelection, expectedIndex) in [
    (
      'צביטה עם סטייה אופקית מעל WebView אינה מעבירה טאב',
      [1.06, 1.12, 1.18, 1.24, 1.3],
      -30.0,
      null,
      1,
    ),
    (
      'החלקה עם רעש scale מעל WebView עדיין מעבירה טאב',
      [1.0005, 0.9991, 1.0009, 0.9993, 1.0001],
      -30.0,
      null,
      2,
    ),
    (
      'צביטה שמזוהה אחרי תחילת ההחלקה משאירה את הטאב הנוכחי',
      [1.0, 1.0, 1.1, 1.2, 1.3],
      -30.0,
      null,
      1,
    ),
    (
      'צביטה פנימה מחזירה את התצוגה גם אחרי חציית אמצע העמוד',
      [1.0, 1.0, 0.95, 0.9, 0.85],
      -240.0,
      null,
      1,
    ),
    (
      'בחירה חיצונית גוברת על חזרה לטאב בעקבות צביטה',
      [1.0, 1.0, 1.1, 1.2, 1.3],
      -240.0,
      0,
      0,
    ),
  ]) {
    testWidgets(name, (tester) async {
      final tabs = [_tab('א'), _tab('ב'), _tab('ג')];
      addTearDown(() {
        for (final tab in tabs) {
          tab.dispose();
        }
      });
      final bloc = await pumpReadingScreen(tester, tabs, currentTabIndex: 1);
      final detector = tester.widget<RawGestureDetector>(
        find.byWidgetPredicate(
          (widget) => widget is RawGestureDetector && widget.child is PageView,
        ),
      );
      final overlay = Overlay.of(tester.element(find.byType(PageView)));
      final entry = OverlayEntry(
        builder: (_) => Positioned.fill(
          child: RawGestureDetector(
            gestures: detector.gestures,
            child: const ColoredBox(color: Colors.white),
          ),
        ),
      );
      overlay.insert(entry);
      addTearDown(() {
        entry.remove();
        entry.dispose();
      });
      await tester.pump();
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      const center = Offset(400, 400);
      await gesture.panZoomStart(center, timeStamp: Duration.zero);
      final controller = tester
          .widget<PageView>(find.byType(PageView))
          .controller!;
      for (var i = 0; i < scales.length; i++) {
        await gesture.panZoomUpdate(
          center,
          pan: Offset(step * (i + 1), 0),
          scale: scales[i],
          timeStamp: Duration(milliseconds: 10 * (i + 1)),
        );
        await tester.pump();
        if (i == 2 && externalSelection != null) {
          bloc.add(SetCurrentTab(externalSelection));
          await tester.pump();
        }
      }
      await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 60));
      await _settle(tester);
      expect(bloc.state.currentTabIndex, expectedIndex);
      expect(controller.page, expectedIndex);
    });
  }

  group('החלקת trackpad — גרירה הדרגתית והתיישבות', () {
    PageController pageControllerOf(WidgetTester tester) =>
        tester.widget<PageView>(find.byType(PageView)).controller!;

    testWidgets('גרירה קצרה מזיזה את התצוגה בהדרגה וחוזרת לטאב הנוכחי', (
      tester,
    ) async {
      final tabs = [_tab('א'), _tab('ב')];
      addTearDown(() {
        for (final t in tabs) {
          t.dispose();
        }
      });
      final bloc = await pumpReadingScreen(tester, tabs);

      final center = tester.getCenter(find.byType(PageView));
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      await gesture.panZoomStart(center, timeStamp: Duration.zero);
      await gesture.panZoomUpdate(
        center,
        pan: const Offset(-200, 0),
        timeStamp: const Duration(milliseconds: 50),
      );
      await tester.pump();

      final midDragPage = pageControllerOf(tester).page!;
      expect(
        midDragPage,
        greaterThan(0.05),
        reason: 'הגרירה חייבת להזיז את התצוגה בהדרגה, לא לחכות לסף',
      );
      expect(midDragPage, lessThan(0.5));
      expect(bloc.state.currentTabIndex, 0);

      // עצירה לפני השחרור — מאפסת את מהירות ההנפה.
      await gesture.panZoomUpdate(
        center,
        pan: const Offset(-200, 0),
        timeStamp: const Duration(milliseconds: 300),
      );
      await gesture.panZoomUpdate(
        center,
        pan: const Offset(-200, 0),
        timeStamp: const Duration(milliseconds: 350),
      );
      await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 400));
      await _settle(tester);

      expect(pageControllerOf(tester).page, 0);
      expect(bloc.state.currentTabIndex, 0);
    });

    testWidgets('גרירה מעבר למחצית הדרך מתיישבת על הטאב הסמוך', (tester) async {
      final tabs = [_tab('א'), _tab('ב')];
      addTearDown(() {
        for (final t in tabs) {
          t.dispose();
        }
      });
      final bloc = await pumpReadingScreen(tester, tabs);

      final center = tester.getCenter(find.byType(PageView));
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      await gesture.panZoomStart(center, timeStamp: Duration.zero);
      await gesture.panZoomUpdate(
        center,
        pan: const Offset(-900, 0),
        timeStamp: const Duration(milliseconds: 100),
      );
      await tester.pump();
      await gesture.panZoomUpdate(
        center,
        pan: const Offset(-900, 0),
        timeStamp: const Duration(milliseconds: 350),
      );
      await gesture.panZoomUpdate(
        center,
        pan: const Offset(-900, 0),
        timeStamp: const Duration(milliseconds: 400),
      );
      await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 450));
      await _settle(tester);

      expect(bloc.state.currentTabIndex, 1);
      expect(pageControllerOf(tester).page, 1);
    });

    testWidgets('הנפה מהירה מעבירה טאב גם לפני מחצית הדרך', (tester) async {
      final tabs = [_tab('א'), _tab('ב')];
      addTearDown(() {
        for (final t in tabs) {
          t.dispose();
        }
      });
      final bloc = await pumpReadingScreen(tester, tabs);

      final center = tester.getCenter(find.byType(PageView));
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      await gesture.panZoomStart(center, timeStamp: Duration.zero);
      for (var i = 1; i <= 5; i++) {
        await gesture.panZoomUpdate(
          center,
          pan: Offset(-30.0 * i, 0),
          timeStamp: Duration(milliseconds: 10 * i),
        );
      }
      await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 60));
      await _settle(tester);

      expect(bloc.state.currentTabIndex, 1);
      expect(pageControllerOf(tester).page, 1);
    });

    group('שינוי בחירה או מבנה בזמן מחווה', () {
      Future<TestGesture> startDrag(WidgetTester tester) async {
        final center = tester.getCenter(find.byType(PageView));
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await gesture.panZoomStart(center, timeStamp: Duration.zero);
        await gesture.panZoomUpdate(
          center,
          pan: const Offset(-100, 0),
          timeStamp: const Duration(milliseconds: 50),
        );
        await tester.pump();
        return gesture;
      }

      Future<void> releaseDrag(WidgetTester tester, TestGesture gesture) async {
        final center = tester.getCenter(find.byType(PageView));
        await gesture.panZoomUpdate(
          center,
          pan: const Offset(-250, 0),
          timeStamp: const Duration(milliseconds: 350),
        );
        await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 400));
        await _settle(tester);
        await tester.pump(const Duration(milliseconds: 400));
      }

      for (final action in ['בחירה', 'הזזה', 'סגירה', 'החלפה', 'הלוך וחזור']) {
        testWidgets('$action בזמן גרירה נשמרת גם אחרי המשך ושחרור', (
          tester,
        ) async {
          final tabs = [for (final t in 'אבגדהוז'.split('')) _tab(t)];
          final replacement = _tab('ח');
          addTearDown(() {
            for (final tab in [...tabs, replacement]) {
              tab.dispose();
            }
          });
          final bloc = await pumpReadingScreen(
            tester,
            tabs,
            currentTabIndex: 3,
          );
          final gesture = await startDrag(tester);
          final event = switch (action) {
            'בחירה' || 'הלוך וחזור' => const SetCurrentTab(6),
            'הזזה' => MoveTab(tabs[0], 6),
            'סגירה' => RemoveTab(tabs[0]),
            _ => ReplaceTab(oldTab: tabs[3], newTab: replacement),
          };
          bloc.add(event);
          if (action == 'הלוך וחזור') bloc.add(const SetCurrentTab(3));
          await tester.pump();
          await tester.pump();
          final expectedIndex = switch (action) {
            'בחירה' || 'הזזה' => 6,
            'סגירה' => 2,
            _ => 3,
          };
          final selected = bloc.state.currentTab;
          expect(bloc.state.currentTabIndex, expectedIndex);
          expect(pageControllerOf(tester).page, expectedIndex);

          await releaseDrag(tester, gesture);
          expect(bloc.state.currentTab, same(selected));
          expect(bloc.state.currentTabIndex, expectedIndex);
          expect(pageControllerOf(tester).page, expectedIndex);
          expect(TabSwipeLog.of(bloc), isEmpty);
        });
      }

      testWidgets('סגירת כל הטאבים בזמן גרירה מסיימת את המחווה בבטחה', (
        tester,
      ) async {
        final tabs = [_tab('א'), _tab('ב')];
        addTearDown(() {
          for (final tab in tabs) {
            tab.dispose();
          }
        });
        final bloc = await pumpReadingScreen(tester, tabs);
        final gesture = await startDrag(tester);
        bloc.add(CloseAllTabs());
        await _settle(tester);
        await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 400));
        await _settle(tester);
        expect(bloc.state.tabs, isEmpty);
        expect(find.byType(PageView), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(milliseconds: 400));
      });

      testWidgets('בחירה באמצע התיישבות מבטלת אותה ומאפשרת הנפה חדשה', (
        tester,
      ) async {
        final tabs = [for (final t in 'אבגדהוז'.split('')) _tab(t)];
        addTearDown(() {
          for (final tab in tabs) {
            tab.dispose();
          }
        });
        final bloc = await pumpReadingScreen(tester, tabs, currentTabIndex: 3);
        Future<void> fling() async {
          final center = tester.getCenter(find.byType(PageView));
          final gesture = await tester.createGesture(
            kind: PointerDeviceKind.trackpad,
          );
          await gesture.panZoomStart(center, timeStamp: Duration.zero);
          for (var i = 1; i <= 5; i++) {
            await gesture.panZoomUpdate(
              center,
              pan: Offset(-30.0 * i, 0),
              timeStamp: Duration(milliseconds: i * 10),
            );
            await tester.pump(const Duration(milliseconds: 10));
          }
          await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 60));
        }

        await fling();
        await tester.pump(const Duration(milliseconds: 32));
        expect(bloc.state.currentTabIndex, 4);
        expect(pageControllerOf(tester).page, lessThan(4));
        bloc.add(const SetCurrentTab(5));
        await tester.pump();
        await tester.pump();
        expect(pageControllerOf(tester).page, 5);
        await fling();
        await _settle(tester);
        expect(bloc.state.currentTabIndex, 6);
        expect(pageControllerOf(tester).page, 6);
        expect(TabSwipeLog.of(bloc).last['from'], 5);
        expect(TabSwipeLog.of(bloc).last['to'], 6);
      });
    });

    // #5211: הנפה שנייה בתחילת אנימציית ההתיישבות של הראשונה נבלעה.
    group('הנפה שנייה באמצע ההתיישבות', () {
      Future<TabsBloc> pumpSeven(WidgetTester tester) {
        final tabs = [for (final t in 'אבגדהוז'.split('')) _tab(t)];
        addTearDown(() {
          for (final t in tabs) {
            t.dispose();
          }
        });
        return pumpReadingScreen(tester, tabs, currentTabIndex: 3);
      }

      /// [sign] שלילי = קדימה (LTR בבדיקות).
      Future<void> fling(WidgetTester tester, double sign, int steps) async {
        final center = tester.getCenter(find.byType(PageView));
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await gesture.panZoomStart(center, timeStamp: Duration.zero);
        for (var i = 1; i <= steps; i++) {
          await gesture.panZoomUpdate(
            center,
            pan: Offset(sign * 30.0 * i, 0),
            timeStamp: Duration(milliseconds: 10 * i),
          );
          await tester.pump(const Duration(milliseconds: 10));
        }
        await gesture.panZoomEnd(
          timeStamp: Duration(milliseconds: 10 * (steps + 1)),
        );
      }

      Future<void> waitFrames(WidgetTester tester, int ms) async {
        for (var t = 0; t < ms; t += 16) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      }

      for (final forward in [true, false]) {
        final direction = forward ? 'קדימה' : 'אחורה';
        final sign = forward ? -1.0 : 1.0;
        for (final delayMs in [0, 16, 32, 64, 96]) {
          for (final steps in [5, 10]) {
            testWidgets('$direction פעמיים, $delayMs ms, $steps צעדים', (
              tester,
            ) async {
              final bloc = await pumpSeven(tester);
              await fling(tester, sign, 5);
              await waitFrames(tester, delayMs);
              expect(bloc.state.currentTabIndex, forward ? 4 : 2);
              await fling(tester, sign, steps);
              await _settle(tester);

              expect(bloc.state.currentTabIndex, forward ? 5 : 1);
              expect(pageControllerOf(tester).page, forward ? 5 : 1);
            });

            testWidgets('$direction ואז חזרה, $delayMs ms, $steps צעדים', (
              tester,
            ) async {
              final bloc = await pumpSeven(tester);
              await fling(tester, sign, 5);
              await waitFrames(tester, delayMs);
              await fling(tester, -sign, steps);
              await _settle(tester);

              expect(bloc.state.currentTabIndex, 3);
              expect(pageControllerOf(tester).page, 3);
            });
          }
        }
      }
    });

    group('כיוונים, מרחק מינימלי וגלילה אנכית (#3946)', () {
      Future<TabsBloc> pumpMiddle(
        WidgetTester tester, {
        TextDirection textDirection = TextDirection.ltr,
      }) {
        final tabs = [for (final t in 'אבגדה'.split('')) _tab(t)];
        addTearDown(() {
          for (final t in tabs) {
            t.dispose();
          }
        });
        return pumpReadingScreen(
          tester,
          tabs,
          currentTabIndex: 2,
          textDirection: textDirection,
        );
      }

      /// [pans] - ה-pan המצטבר בכל עדכון, כל 10ms. [hold] עוצר לפני השחרור.
      Future<void> pan(
        WidgetTester tester,
        List<Offset> pans, {
        bool hold = false,
      }) async {
        final center = tester.getCenter(find.byType(PageView));
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await gesture.panZoomStart(center, timeStamp: Duration.zero);
        var ms = 0;
        for (final offset in pans) {
          ms += 10;
          await gesture.panZoomUpdate(
            center,
            pan: offset,
            timeStamp: Duration(milliseconds: ms),
          );
          await tester.pump(const Duration(milliseconds: 10));
        }
        if (hold) {
          for (final wait in [250, 50]) {
            ms += wait;
            await gesture.panZoomUpdate(
              center,
              pan: pans.last,
              timeStamp: Duration(milliseconds: ms),
            );
          }
        }
        await gesture.panZoomEnd(timeStamp: Duration(milliseconds: ms + 10));
      }

      List<Offset> slowDrag(double dx) => [
        for (var i = 1; i <= 10; i++) Offset(dx * i / 10, 0),
      ];
      List<Offset> fling(double dx) => [
        for (var i = 1; i <= 5; i++) Offset(dx * i / 5, 0),
      ];

      void expectTab(WidgetTester tester, TabsBloc bloc, int index) {
        expect(bloc.state.currentTabIndex, index);
        expect(pageControllerOf(tester).page, index);
      }

      for (final rtl in [true, false]) {
        final textDirection = rtl ? TextDirection.rtl : TextDirection.ltr;
        // ב-RTL גרירה ימינה (dx חיובי) מתקדמת טאב, ב-LTR שמאלה.
        final forward = rtl ? 1.0 : -1.0;
        final name = rtl ? 'RTL' : 'LTR';

        testWidgets('$name: גרירה איטית לשני הכיוונים ובחזרה', (tester) async {
          final bloc = await pumpMiddle(tester, textDirection: textDirection);
          await pan(tester, slowDrag(900 * forward), hold: true);
          await _settle(tester);
          expectTab(tester, bloc, 3);
          await pan(tester, slowDrag(-900 * forward), hold: true);
          await _settle(tester);
          expectTab(tester, bloc, 2);
          await pan(tester, slowDrag(-900 * forward), hold: true);
          await _settle(tester);
          expectTab(tester, bloc, 1);
        });

        testWidgets('$name: היפוך כיוון באמצע ההתיישבות', (tester) async {
          final bloc = await pumpMiddle(tester, textDirection: textDirection);
          await pan(tester, slowDrag(900 * forward), hold: true);
          await tester.pump(const Duration(milliseconds: 32));
          expect(bloc.state.currentTabIndex, 3);
          await pan(tester, slowDrag(-900 * forward), hold: true);
          await _settle(tester);
          expectTab(tester, bloc, 2);
        });

        testWidgets('$name: הנפה לשני הכיוונים', (tester) async {
          final bloc = await pumpMiddle(tester, textDirection: textDirection);
          await pan(tester, fling(150 * forward));
          await _settle(tester);
          expectTab(tester, bloc, 3);
          await pan(tester, fling(-150 * forward));
          await _settle(tester);
          expectTab(tester, bloc, 2);
          await pan(tester, fling(-150 * forward));
          await _settle(tester);
          expectTab(tester, bloc, 1);
        });

        testWidgets('$name: הנפה קצרה מהמרחק המינימלי נשארת בטאב', (
          tester,
        ) async {
          final bloc = await pumpMiddle(tester, textDirection: textDirection);
          for (final sign in [forward, -forward]) {
            await pan(tester, [
              for (var i = 1; i <= 3; i++) Offset(sign * 12.0 * i, 0),
            ]);
            await _settle(tester);
            expectTab(tester, bloc, 2);
          }
        });

        testWidgets('$name: גלילה אנכית שמתחילה בסטייה אופקית', (
          tester,
        ) async {
          final bloc = await pumpMiddle(tester, textDirection: textDirection);
          for (final sign in [forward, -forward]) {
            await pan(tester, [
              Offset(sign * 30, -2),
              Offset(sign * 50, -80),
              Offset(sign * 65, -180),
              Offset(sign * 80, -300),
            ]);
            await _settle(tester);
            expectTab(tester, bloc, 2);
          }
        });

        testWidgets('$name: גלילה אנכית במגע שמתחילה בסטייה אופקית (#3048)', (
          tester,
        ) async {
          final bloc = await pumpMiddle(tester, textDirection: textDirection);
          final detector = tester.widget<RawGestureDetector>(
            find.byWidgetPredicate(
              (w) => w is RawGestureDetector && w.child is PageView,
            ),
          );
          // תוכן בלי מזהי גלילה, כמו PDF שה-pan שלו הפסיד להחלקה.
          final entry = OverlayEntry(
            builder: (_) => Positioned.fill(
              child: RawGestureDetector(
                gestures: detector.gestures,
                child: const ColoredBox(color: Colors.white),
              ),
            ),
          );
          Overlay.of(tester.element(find.byType(PageView))).insert(entry);
          addTearDown(() {
            entry.remove();
            entry.dispose();
          });
          await tester.pump();
          final center = tester.getCenter(find.byType(PageView));
          for (final sign in [forward, -forward]) {
            final gesture = await tester.startGesture(
              center,
              kind: PointerDeviceKind.touch,
            );
            var ms = 0;
            for (final delta in [
              Offset(sign * 30, -2),
              Offset(sign * 20, -78),
              Offset(sign * 15, -100),
              Offset(sign * 15, -120),
            ]) {
              ms += 10;
              await gesture.moveBy(
                delta,
                timeStamp: Duration(milliseconds: ms),
              );
              await tester.pump(const Duration(milliseconds: 10));
            }
            await gesture.up(timeStamp: Duration(milliseconds: ms + 10));
            await _settle(tester);
            expectTab(tester, bloc, 2);
          }
        });
      }
    });

    testWidgets('ההחלקה האחרונה נשמרת לדיווח של החלון', (tester) async {
      final tabs = [_tab('א'), _tab('ב')];
      addTearDown(() {
        for (final t in tabs) {
          t.dispose();
        }
      });
      final bloc = await pumpReadingScreen(tester, tabs);
      final center = tester.getCenter(find.byType(PageView));
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      await gesture.panZoomStart(center, timeStamp: Duration.zero);
      for (var i = 1; i <= 5; i++) {
        await gesture.panZoomUpdate(
          center,
          pan: Offset(-30.0 * i, 0),
          timeStamp: Duration(milliseconds: 10 * i),
        );
      }
      await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 60));
      await _settle(tester);

      final swipe = TabSwipeLog.of(bloc).single;
      expect(swipe['kind'], 'trackpad');
      expect(swipe['from'], 0);
      expect(swipe['to'], 1);
      expect(swipe['dx'], -150);
    });
  });

  group('ReadingScreen + MoveTab — שימור State', () {
    testWidgets('גרירת הטאב הראשון לסוף: כל הטאבים שומרים State', (
      tester,
    ) async {
      final tabs = [_tab('א'), _tab('ב'), _tab('ג')];
      addTearDown(() {
        for (final t in tabs) {
          t.dispose();
        }
      });
      final bloc = await pumpReadingScreen(tester, tabs);
      await visitAllTabs(tester, bloc, 0);

      final before = {
        for (final t in ['א', 'ב', 'ג']) t: tabScreenState(tester, t),
      };
      expect(before.values, everyElement(isNotNull));

      bloc.add(MoveTab(tabs[0], 2));
      await _settle(tester);

      expect(_titles(bloc), ['ב', 'ג', 'א']);
      for (final t in ['א', 'ב', 'ג']) {
        expect(
          identical(tabScreenState(tester, t), before[t]),
          isTrue,
          reason: 'ה-State של "$t" הוחלף — ב-PDF זה dispose וטעינה מחדש',
        );
      }
      // הטאב שנגרר היה הפעיל — ההדגשה עוקבת אחריו למיקום החדש.
      expect(bloc.state.currentTabIndex, 2);
      expect(_short(bloc.state.currentTab!.title), 'א');
    });

    testWidgets('הזזה אחורה: הטאב האחרון לראש, כל ה-Stateים נשמרים', (
      tester,
    ) async {
      final tabs = [_tab('א'), _tab('ב'), _tab('ג')];
      addTearDown(() {
        for (final t in tabs) {
          t.dispose();
        }
      });
      final bloc = await pumpReadingScreen(tester, tabs);
      await visitAllTabs(tester, bloc, 2);

      final before = {
        for (final t in ['א', 'ב', 'ג']) t: tabScreenState(tester, t),
      };

      bloc.add(MoveTab(tabs[2], 0));
      await _settle(tester);

      expect(_titles(bloc), ['ג', 'א', 'ב']);
      for (final t in ['א', 'ב', 'ג']) {
        expect(identical(tabScreenState(tester, t), before[t]), isTrue);
      }
    });
  });

  group('ReadingScreen - unchanged tabs are not rebuilt', () {
    Widget tabScreenWidget(WidgetTester tester, String title) => tester.widget(
      find.byWidgetPredicate(
        (w) => w is PdfCommentatorsTabScreen && w.tab.title.contains(title),
        skipOffstage: false,
      ),
    );

    testWidgets('switching tabs reuses the content of the other tabs', (
      tester,
    ) async {
      final tabs = [_tab('א'), _tab('ב'), _tab('ג')];
      addTearDown(() {
        for (final t in tabs) {
          t.dispose();
        }
      });
      final bloc = await pumpReadingScreen(tester, tabs);
      await visitAllTabs(tester, bloc, 0);

      final before = tabScreenWidget(tester, 'ג');
      bloc.add(const SetCurrentTab(1));
      await _settle(tester);

      expect(
        identical(tabScreenWidget(tester, 'ג'), before),
        isTrue,
        reason: 'a background tab that did not change must not be rebuilt',
      );
    });

    testWidgets('renaming a tab in place still rebuilds its content', (
      tester,
    ) async {
      final tabs = [_tab('א'), _tab('ב')];
      addTearDown(() {
        for (final t in tabs) {
          t.dispose();
        }
      });
      final bloc = await pumpReadingScreen(tester, tabs);
      await visitAllTabs(tester, bloc, 0);

      final before = tabScreenWidget(tester, 'ב');
      bloc.add(RenameTab(tabs[1], 'ב חדש'));
      await _settle(tester);

      expect(identical(tabScreenWidget(tester, 'ב חדש'), before), isFalse);
    });

    testWidgets('pinning a tab reuses the content of every tab', (
      tester,
    ) async {
      final tabs = [_tab('א'), _tab('ב'), _tab('ג')];
      addTearDown(() {
        for (final t in tabs) {
          t.dispose();
        }
      });
      final bloc = await pumpReadingScreen(tester, tabs);
      await visitAllTabs(tester, bloc, 0);

      final before = {
        for (final t in ['א', 'ב', 'ג']) t: tabScreenWidget(tester, t),
      };
      bloc.add(TogglePinTab(tabs[1]));
      await _settle(tester);

      // התוכן אינו קורא את ההצמדה; בנייתו מחדש עלתה מאות ms ב-15 ספרים.
      for (final t in before.keys) {
        expect(identical(tabScreenWidget(tester, t), before[t]), isTrue);
      }
    });

    testWidgets('replacing a tab does not rebuild the other tabs', (
      tester,
    ) async {
      final tabs = [_tab('א'), _tab('ב'), _tab('ג')];
      final replacement = _tab('ד');
      addTearDown(() {
        for (final t in [tabs[0], tabs[1], replacement]) {
          t.dispose();
        }
      });
      final bloc = await pumpReadingScreen(tester, tabs);
      await visitAllTabs(tester, bloc, 0);

      final before = {
        for (final t in ['א', 'ב']) t: tabScreenWidget(tester, t),
      };
      bloc.add(ReplaceTab(oldTab: tabs[2], newTab: replacement));
      await _settle(tester);
      // ההחלפה משחררת את הטאב הישן בהשהיה.
      await tester.pump(const Duration(milliseconds: 400));

      expect(_titles(bloc), ['א', 'ב', 'ד']);
      for (final t in ['א', 'ב']) {
        expect(
          identical(tabScreenWidget(tester, t), before[t]),
          isTrue,
          reason: 'only the replaced tab changed; "$t" must not be rebuilt',
        );
      }
    });

    testWidgets('splitting and unsplitting do not rebuild unrelated tabs', (
      tester,
    ) async {
      final tabs = [_tab('א'), _tab('ב'), _tab('ג')];
      addTearDown(() {
        for (final t in tabs) {
          t.dispose();
        }
      });
      final bloc = await pumpReadingScreen(tester, tabs);
      await visitAllTabs(tester, bloc, 1);

      final before = tabScreenWidget(tester, 'א');
      Future<void> expectUnrelatedTabKept(TabsEvent event) async {
        bloc.add(event);
        await _settle(tester);
        expect(
          identical(tabScreenWidget(tester, 'א'), before),
          isTrue,
          reason: '${event.runtimeType} must not rebuild an unrelated tab',
        );
      }

      await expectUnrelatedTabKept(
        CreateCombinedTab(rightTab: tabs[1], leftTab: tabs[2]),
      );
      await expectUnrelatedTabKept(const SwapSideBySideTabs());
      await expectUnrelatedTabKept(const ExpandCombinedTab(1));
      await expectUnrelatedTabKept(
        CreateCombinedTab(rightTab: tabs[1], leftTab: tabs[2]),
      );
      await expectUnrelatedTabKept(DetachPane(tabs[2], insertIndex: 2));
      final extra = _tab('ה');
      await expectUnrelatedTabKept(OpenTabInSidePane(extra));
      // הבלוק משחרר את החלונית שנסגרה בהשהיה.
      await expectUnrelatedTabKept(ClosePane(extra));
      await tester.pump(const Duration(milliseconds: 400));
      expect(_titles(bloc), ['א', 'ב', 'ג']);
    });

    testWidgets('committing a split ratio does not rebuild any tab content', (
      tester,
    ) async {
      final background = [_tab('א'), _tab('ב'), _tab('ג')];
      final split = CombinedTab(rightTab: _tab('ד'), leftTab: _tab('ה'));
      final tabs = <OpenedTab>[...background, split];
      addTearDown(() {
        for (final t in [...background, split.rightTab, split.leftTab]) {
          t.dispose();
        }
      });
      final bloc = await pumpReadingScreen(tester, tabs);
      await visitAllTabs(tester, bloc, 3);

      const titles = ['א', 'ב', 'ג', 'ד', 'ה'];
      final before = {for (final t in titles) t: tabScreenWidget(tester, t)};
      split.splitRatio = 0.7;
      bloc.add(const UpdateSplitRatio(0.7));
      await _settle(tester);

      expect(split.splitRatio, 0.7);
      for (final t in titles) {
        expect(
          identical(tabScreenWidget(tester, t), before[t]),
          isTrue,
          reason: 'the ratio is already on screen; "$t" must not be rebuilt',
        );
      }
    });
  });

  group('ReadingScreen — ה-PageView עוקב אחרי הטאב הפעיל', () {
    double displayedPage(WidgetTester tester) {
      final pageView = tester.widget<PageView>(find.byType(PageView));
      return pageView.controller!.page!;
    }

    testWidgets('הזזת הטאב הפעיל — התצוגה קופצת למיקום החדש', (tester) async {
      final tabs = [_tab('א'), _tab('ב'), _tab('ג')];
      addTearDown(() {
        for (final t in tabs) {
          t.dispose();
        }
      });
      final bloc = await pumpReadingScreen(tester, tabs);
      await visitAllTabs(tester, bloc, 0);

      bloc.add(MoveTab(tabs[0], 2));
      await _settle(tester);

      expect(bloc.state.currentTabIndex, 2);
      expect(displayedPage(tester), 2);
    });

    testWidgets('הזזת טאב רקע — הנגרר נבחר והתצוגה עוברת אליו', (
      tester,
    ) async {
      final tabs = [_tab('א'), _tab('ב'), _tab('ג'), _tab('ד')];
      addTearDown(() {
        for (final t in tabs) {
          t.dispose();
        }
      });
      final bloc = await pumpReadingScreen(tester, tabs);
      await visitAllTabs(tester, bloc, 0);

      // "ד" מהסוף למקום 1 — כמו בדפדפן, הנגרר הופך לטאב המוצג (issue #1104).
      bloc.add(MoveTab(tabs[3], 1));
      await _settle(tester);

      expect(_titles(bloc), ['א', 'ד', 'ב', 'ג']);
      expect(bloc.state.currentTabIndex, 1);
      expect(
        displayedPage(tester),
        1,
        reason: 'הטאב שנגרר נבחר — התצוגה חייבת לעבור אליו',
      );
    });
  });
}

/// כותרות הטאבים ללא הקידומת "מפרשים | " שמוסיף [PdfCommentatorsTab].
List<String> _titles(TabsBloc bloc) =>
    bloc.state.tabs.map((t) => _short(t.title)).toList();

String _short(String title) => title.replaceFirst('מפרשים | ', '');

/// כרטסיית מפרשים קלה שנטענת סינכרונית — טאב אמיתי לכל דבר.
PdfCommentatorsTab _tab(String title) {
  final sourceTab = PdfBookTab(
    book: PdfBook(title: title, path: '/tmp/$title.pdf'),
    pageNumber: 1,
  );
  sourceTab.pdfHeadings = PdfHeadings(
    bookTitle: title,
    headingsMap: {'פרק א': 1},
  );
  sourceTab.currentTitle.value = 'פרק א';
  sourceTab.currentTextLineNumber = 1;
  sourceTab.currentTextLineNumberEnd = 9;
  return PdfCommentatorsTab(sourceTab: sourceTab);
}

class _FakeTabsRepository implements TabsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isMethod) {
      final name = invocation.memberName.toString();
      if (name.contains('save') ||
          name.contains('remap') ||
          name.contains('flush')) {
        return Future<void>.value();
      }
      if (name.contains('loadTabs')) return <OpenedTab>[];
      if (name.contains('loadCurrentTabIndex')) return 0;
    }
    return null;
  }
}

class _FakeHistoryBloc extends Bloc<HistoryEvent, HistoryState>
    implements HistoryBloc {
  _FakeHistoryBloc() : super(HistoryInitial()) {
    on<HistoryEvent>((_, _) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePersonalNotesBloc
    extends Bloc<PersonalNotesEvent, PersonalNotesState>
    implements PersonalNotesBloc {
  _FakePersonalNotesBloc()
    : super(
        const PersonalNotesState(
          isLoading: false,
          bookId: '',
          locatedNotes: [],
          missingNotes: [],
          errorMessage: null,
          filteredLocatedNotes: [],
          filteredMissingNotes: [],
        ),
      ) {
    on<PersonalNotesEvent>((_, _) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Window extends Fake implements AppWindowController, AppWindowGeometry {}
