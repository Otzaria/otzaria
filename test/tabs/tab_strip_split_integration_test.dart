import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/windowing/runner_window_channel.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/view/reading_tab_strip.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/combined_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tabs/view/pane_drag_handle.dart';
import 'package:otzaria/tabs/view/pane_drop_geometry.dart';
import 'package:otzaria/tabs/view/pane_drop_target.dart';
import 'package:otzaria/tabs/view/split_pane_view.dart';

import '../helpers/memory_settings_cache.dart';

/// בדיקת השרשרת המלאה של גרירת כרטיסיה לפיצול: הרצועה → מטען הגרירה →
/// יעד ההפלה → הגיאומטריה → אירוע ה-bloc → הטאב המפוצל → הרינדור.
///
/// כל חוליה נבדקת בנפרד בחבילות אחרות; כאן נבדק שהן מחוברות — באג שבו
/// הגרירה סימנה אזור אך השחרור לא פיצל בפועל נפל דווקא בין החוליות.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  const tabWidth = 120.0;

  /// כרטיסיות ששוחררו כדי להיפתח בחלון חדש (#7119).
  final newWindowDrops = <OpenedTab>[];
  final outsideDrops = <OpenedTab>[];
  tearDown(() {
    newWindowDrops.clear();
    outsideDrops.clear();
    RunnerWindowChannel.debugSupportedOverride = null;
  });

  PdfBookTab leaf(String title) => PdfBookTab(
    book: PdfBook(title: title, path: '/tmp/$title.pdf'),
    pageNumber: 1,
  );

  List<String> titles(OpenedTab tab) =>
      leafPanes(tab).map((pane) => pane.title).toList();

  /// מסך קריאה מוקטן: אותה חיווט שב-`reading_screen`, בלי תוכן הספרים.
  Widget host(TabsBloc bloc, Map<String, int> initCounts) {
    return MaterialApp(
      // ידית הגרירה של חלונית נגררת מיידית רק בדסקטופ.
      theme: ThemeData(platform: TargetPlatform.windows),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: BlocProvider<TabsBloc>.value(
          value: bloc,
          child: Scaffold(
            body: BlocBuilder<TabsBloc, TabsState>(
              builder: (context, state) {
                final current = state.currentTab;
                return Column(
                  children: [
                    SizedBox(
                      key: const Key('strip'),
                      height: 40,
                      child: ReadingTabStrip(
                        stripColor: const Color(0xFFF2EBE0),
                        tabs: state.tabs,
                        widths: [for (final _ in state.tabs) tabWidth],
                        onReorder: (tab, index) =>
                            bloc.add(MoveTab(tab, index)),
                        onDroppedOutside: (tab, _) => outsideDrops.add(tab),
                        acceptsExternal: (tab) => bloc.state.tabs.any(
                          (t) => t is CombinedTab && t.sibling(tab) != null,
                        ),
                        onExternalDrop: (tab, insertIndex) => bloc.add(
                          DetachPane(tab, insertIndex: insertIndex),
                        ),
                        tabBuilder: (tab, index, width) => SizedBox(
                          width: width,
                          child: ColoredBox(
                            color: const Color(0xFFDDDDDD),
                            child: Center(child: Text('טאב ${tab.title}')),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: current == null
                          ? const SizedBox.shrink()
                          : PaneDropTarget(
                              tab: current,
                              // כמו ב-reading_screen (#7119).
                              canDropToNewWindow: (dragged) =>
                                  tabDropOpensNewWindow(
                                    bloc.state.tabs,
                                    dragged,
                                  ),
                              onDropToNewWindow: newWindowDrops.add,
                              onDrop: (dragged, side) {
                                final incomingFirst =
                                    side == PaneDropSide.start;
                                bloc.add(
                                  CreateCombinedTab(
                                    rightTab: incomingFirst ? dragged : current,
                                    leftTab: incomingFirst ? current : dragged,
                                  ),
                                );
                              },
                              child: SplitPaneView(
                                root: current,
                                onRatioChanged: (ratio) =>
                                    bloc.add(UpdateSplitRatio(ratio)),
                                paneBuilder: (pane) => PaneDragHandleScope(
                                  pane: pane,
                                  enabled: current is CombinedTab,
                                  child: _PaneBody(
                                    pane: pane,
                                    initCounts: initCounts,
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// מרימה מסך עם הכרטיסיות הנתונות ומחזירה את ה-bloc ומפת מוני ה-initState.
  Future<(TabsBloc, Map<String, int>)> pumpScreen(
    WidgetTester tester,
    List<OpenedTab> tabs,
  ) async {
    final bloc = TabsBloc(repository: _FakeTabsRepository());
    final initCounts = <String, int>{};
    addTearDown(() async => bloc.close());

    bloc.add(ReplaceAllTabs(tabs, 0));
    await tester.pumpWidget(host(bloc, initCounts));
    await tester.pumpAndSettle();
    return (bloc, initCounts);
  }

  Future<void> dragTab(
    WidgetTester tester,
    String title,
    Offset target, {
    PointerDeviceKind kind = PointerDeviceKind.mouse,
  }) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('טאב $title')),
      kind: kind,
    );
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveTo(target);
    // אזור הקריאה מקבל את הגרירה רק אחרי סף המשיכה מהרצועה (#7121).
    await tester.pump(kTabTearOutDelay);
    await gesture.up();
    await tester.pumpAndSettle();
  }

  /// מלבן החלונית עצמה ולא של הטקסט שבתוכה.
  Rect paneRect(WidgetTester tester, String title) => tester.getRect(
    find.ancestor(
      of: find.text('חלונית $title'),
      matching: find.byType(ClipRect),
    ),
  );

  Rect readingArea(WidgetTester tester) =>
      tester.getRect(find.byType(SplitPaneView));

  group('כשאפשר לפתוח חלונות: אמצע = חלון חדש (issue #7119)', () {
    setUp(() => RunnerWindowChannel.debugSupportedOverride = true);

    testWidgets('גרירת עכבר ושחרור באמצע אזור הקריאה — חלון חדש, בלי פיצול', (
      tester,
    ) async {
      final (bloc, _) = await pumpScreen(tester, [leaf('א'), leaf('ב')]);
      final dragged = bloc.state.tabs[1];
      final area = readingArea(tester);

      await dragTab(tester, 'ב', area.center);

      expect(newWindowDrops, [same(dragged)]);
      expect(outsideDrops, isEmpty);
      expect(bloc.state.tabs, hasLength(2));
      expect(bloc.state.tabs.whereType<CombinedTab>(), isEmpty);
    });

    testWidgets('מגע נוסף בזמן גרירת עכבר אינו משנה את יעד השחרור', (
      tester,
    ) async {
      final (bloc, _) = await pumpScreen(tester, [leaf('א'), leaf('ב')]);
      final dragged = bloc.state.tabs[1];
      final area = readingArea(tester);
      final mouse = await tester.startGesture(
        tester.getCenter(find.text('טאב ב')),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveTo(area.center);
      await tester.pump(kTabTearOutDelay);

      final touch = await tester.startGesture(
        tester.getCenter(find.text('טאב א')),
      );
      await mouse.moveBy(const Offset(1, 0));
      await mouse.up();
      await touch.cancel();
      await tester.pumpAndSettle();

      expect(newWindowDrops, [same(dragged)]);
      expect(outsideDrops, isEmpty);
      expect(bloc.state.tabs.whereType<CombinedTab>(), isEmpty);
    });

    testWidgets('גם הכרטיסייה המוצגת נפתחת בחלון חדש, אפילו בקצה', (
      tester,
    ) async {
      final (bloc, _) = await pumpScreen(tester, [leaf('א'), leaf('ב')]);
      final shown = bloc.state.currentTab!;
      final area = readingArea(tester);

      await dragTab(
        tester,
        shown.title,
        Offset(area.right - 10, area.center.dy),
      );

      expect(newWindowDrops, [same(shown)]);
      expect(bloc.state.tabs.whereType<CombinedTab>(), isEmpty);
    });

    testWidgets('שחרור בחמישית הימנית ב-RTL עדיין מפצל, הנגררת מימין', (
      tester,
    ) async {
      final (bloc, _) = await pumpScreen(tester, [leaf('א'), leaf('ב')]);
      final area = readingArea(tester);

      await dragTab(tester, 'ב', Offset(area.right - 20, area.center.dy));

      expect(newWindowDrops, isEmpty);
      expect(bloc.state.currentTab, isA<CombinedTab>());
      expect(titles(bloc.state.currentTab!), ['ב', 'א']);
    });

    for (final kind in [
      PointerDeviceKind.touch,
      PointerDeviceKind.stylus,
      PointerDeviceKind.invertedStylus,
    ]) {
      testWidgets('גרירה ב־$kind נשארת פיצול לפי חצאים', (tester) async {
        final (bloc, _) = await pumpScreen(tester, [leaf('א'), leaf('ב')]);
        final area = readingArea(tester);

        await dragTab(
          tester,
          'ב',
          Offset(area.center.dx + 60, area.center.dy),
          kind: kind,
        );

        expect(newWindowDrops, isEmpty);
        expect(bloc.state.currentTab, isA<CombinedTab>());
      });
    }
  });

  group('גרירה משורת הכרטיסיות אל אזור הקריאה', () {
    for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.stylus]) {
      testWidgets('גרירה אופקית ב־$kind יוצרת פיצול בפועל', (tester) async {
        final (bloc, _) = await pumpScreen(tester, [leaf('א'), leaf('ב')]);
        final area = readingArea(tester);
        await dragTab(
          tester,
          'ב',
          Offset(area.right - 20, area.center.dy),
          kind: kind,
        );
        expect(bloc.state.tabs, hasLength(1));
        expect(bloc.state.currentTab, isA<CombinedTab>());
        expect(titles(bloc.state.currentTab!), ['ב', 'א']);
        expect(find.text('חלונית א'), findsOneWidget);
        expect(find.text('חלונית ב'), findsOneWidget);
      });
    }

    testWidgets('שחרור בחצי הימני ב-RTL מכניס את הנגררת מימין', (tester) async {
      final (bloc, _) = await pumpScreen(tester, [leaf('א'), leaf('ב')]);

      final area = readingArea(tester);
      await dragTab(tester, 'ב', Offset(area.right - 20, area.center.dy));

      expect(bloc.state.tabs, hasLength(1));
      final root = bloc.state.currentTab!;
      expect(root, isA<CombinedTab>());
      expect(titles(root), ['ב', 'א']);

      // שתי החלוניות מוצגות בפועל, והנגררת מימין.
      expect(find.text('חלונית א'), findsOneWidget);
      expect(find.text('חלונית ב'), findsOneWidget);
      expect(
        paneRect(tester, 'ב').center.dx,
        greaterThan(paneRect(tester, 'א').center.dx),
      );
      // הכרטיסיה יצאה מהרצועה — היא כבר חלונית.
      expect(find.text('טאב ב'), findsNothing);
    });

    testWidgets('שחרור בחצי השמאלי ב-RTL מכניס את הנגררת משמאל', (
      tester,
    ) async {
      final (bloc, _) = await pumpScreen(tester, [leaf('א'), leaf('ב')]);

      final area = readingArea(tester);
      await dragTab(tester, 'ב', Offset(area.left + 20, area.center.dy));

      final root = bloc.state.currentTab! as CombinedTab;
      expect(titles(root), ['א', 'ב']);
      expect(
        paneRect(tester, 'ב').center.dx,
        lessThan(paneRect(tester, 'א').center.dx),
      );
    });

    testWidgets('הגובה שבו משחררים אינו משנה', (tester) async {
      final (bloc, _) = await pumpScreen(tester, [leaf('א'), leaf('ב')]);

      final area = readingArea(tester);
      await dragTab(tester, 'ב', Offset(area.center.dx, area.bottom - 8));

      final root = bloc.state.currentTab!;
      expect(root, isA<CombinedTab>());
      expect(titles(root), ['ב', 'א']);
    });

    testWidgets('קו האמצע מפריד בין הצדדים גם בשחרור סמוך לו', (tester) async {
      // הצד נקבע לפי מיקום המצביע. הרצועה מסתמכת על
      // `pointerDragAnchorStrategy` כדי שיעד ההפלה יקבל אותו ולא את פינת
      // ה-feedback; בלעדיו שחרור סמוך לאמצע נופל לצד ההפוך.
      final (rightDrop, _) = await pumpScreen(tester, [leaf('א'), leaf('ב')]);
      final area = readingArea(tester);
      await dragTab(tester, 'ב', Offset(area.center.dx + 8, area.center.dy));
      expect(titles(rightDrop.state.currentTab!), ['ב', 'א']);

      final (leftDrop, _) = await pumpScreen(tester, [leaf('א'), leaf('ב')]);
      await dragTab(tester, 'ב', Offset(area.center.dx - 8, area.center.dy));
      expect(titles(leftDrop.state.currentTab!), ['א', 'ב']);
    });

    testWidgets('טאב שכבר מפוצל אינו מקבל כרטיסייה שלישית', (tester) async {
      final (bloc, _) = await pumpScreen(tester, [
        leaf('א'),
        leaf('ב'),
        leaf('ג'),
      ]);

      final area = readingArea(tester);
      await dragTab(tester, 'ב', Offset(area.right - 20, area.center.dy));
      // 'א' ו-'ב' התמזגו; 'ג' נשארה כרטיסייה בפני עצמה.
      expect(bloc.state.tabs, hasLength(2));

      // הפיצול השני נדחה: 'ג' נשארת בשורת הכרטיסיות.
      await dragTab(tester, 'ג', readingArea(tester).center);

      expect(bloc.state.tabs, hasLength(2));
      expect(leafPanes(bloc.state.currentTab!), hasLength(2));
      expect(find.text('טאב ג'), findsOneWidget);
      expect(find.text('חלונית ג'), findsNothing);
    });

    testWidgets('גרירת הכרטיסיה המוצגת על עצמה אינה משנה דבר', (tester) async {
      final (bloc, _) = await pumpScreen(tester, [leaf('א'), leaf('ב')]);

      await dragTab(tester, 'א', readingArea(tester).center);

      expect(bloc.state.tabs, hasLength(2));
      expect(bloc.state.currentTab!.title, 'א');
      expect(bloc.state.currentTab, isNot(isA<CombinedTab>()));
    });
  });

  group('שימור מצב הקריאה', () {
    testWidgets('פיצול אינו בונה מחדש את החלונית שהייתה מוצגת', (tester) async {
      final (_, initCounts) = await pumpScreen(tester, [
        leaf('א'),
        leaf('ב'),
      ]);
      expect(initCounts['א'], 1);

      final area = readingArea(tester);
      await dragTab(tester, 'ב', Offset(area.left + 20, area.center.dy));

      // המפתח היציב מעביר את ה-Element במקום להרוס אותו: בלי זה מיקום
      // הקריאה של הספר שהיה פתוח היה מתאפס בכל פיצול.
      expect(initCounts['א'], 1, reason: 'החלונית הקיימת לא נבנתה מחדש');
      expect(initCounts['ב'], 1);
    });

    testWidgets('סגירת חלונית אינה בונה מחדש את אחותה', (tester) async {
      final (bloc, initCounts) = await pumpScreen(tester, [
        leaf('א'),
        leaf('ב'),
      ]);
      final area = readingArea(tester);
      await dragTab(tester, 'ב', Offset(area.left + 20, area.center.dy));

      final closing = (bloc.state.currentTab! as CombinedTab).leftTab;
      bloc.add(ClosePane(closing));
      await tester.pumpAndSettle();
      // חלון השחרור הדחוי של החלונית שנסגרה — בלי המתנה נשאר טיימר תלוי.
      await tester.pump(const Duration(milliseconds: 400));

      expect(bloc.state.currentTab!.title, 'א');
      expect(find.text('חלונית ב'), findsNothing);
      expect(initCounts['א'], 1, reason: 'האחות שנשארה לא נבנתה מחדש');
    });

    testWidgets('פירוק הפיצול אינו בונה מחדש את שתי החלוניות', (tester) async {
      final (bloc, initCounts) = await pumpScreen(tester, [
        leaf('א'),
        leaf('ב'),
      ]);
      final area = readingArea(tester);
      await dragTab(tester, 'ב', Offset(area.left + 20, area.center.dy));

      bloc.add(const ExpandCombinedTab(0));
      await tester.pumpAndSettle();

      expect(bloc.state.tabs, hasLength(2));
      expect(initCounts['א'], 1);
      expect(initCounts['ב'], 1);
    });
  });

  group('גרירת חלונית חזרה אל הרצועה', () {
    /// ידית הגרירה של החלונית ששמה [title].
    Finder handleOf(WidgetTester tester, String title) => find.descendant(
      of: find.ancestor(
        of: find.text('חלונית $title'),
        matching: find.byType(ClipRect),
      ),
      matching: find.byType(PaneDragHandleButton),
    );

    testWidgets('שחרור הידית ברצועה מפרק את החלונית לכרטיסייה', (tester) async {
      final (bloc, _) = await pumpScreen(tester, [leaf('א'), leaf('ב')]);
      final area = readingArea(tester);
      await dragTab(tester, 'ב', Offset(area.left + 20, area.center.dy));
      expect(bloc.state.currentTab, isA<CombinedTab>());

      final strip = tester.getRect(find.byKey(const Key('strip')));
      final gesture = await tester.startGesture(
        tester.getCenter(handleOf(tester, 'ב')),
      );
      await tester.pump(const Duration(milliseconds: 20));
      // ב-RTL הקצה השמאלי של הרצועה הוא סוף הרשימה.
      await gesture.moveTo(Offset(strip.left + 10, strip.center.dy));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(bloc.state.tabs, hasLength(2));
      expect(bloc.state.currentTab, isNot(isA<CombinedTab>()));
      expect(bloc.state.tabs.map((t) => t.title), ['א', 'ב']);
      // החלונית שנגררה חזרה היא הכרטיסייה המוצגת.
      expect(bloc.state.currentTab!.title, 'ב');
      expect(find.text('טאב ב'), findsOneWidget);
    });

    testWidgets('ההפרדה בגרירה אינה בונה מחדש את הספרים', (tester) async {
      final (bloc, initCounts) = await pumpScreen(tester, [
        leaf('א'),
        leaf('ב'),
      ]);
      final area = readingArea(tester);
      await dragTab(tester, 'ב', Offset(area.left + 20, area.center.dy));

      final strip = tester.getRect(find.byKey(const Key('strip')));
      final gesture = await tester.startGesture(
        tester.getCenter(handleOf(tester, 'ב')),
      );
      await tester.pump(const Duration(milliseconds: 20));
      await gesture.moveTo(Offset(strip.left + 10, strip.center.dy));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(bloc.state.currentTab!.title, 'ב');
      expect(initCounts['ב'], 1, reason: 'החלונית שנגררה לא נבנתה מחדש');
    });

    testWidgets('בטאב שאינו מפוצל אין ידית גרירה', (tester) async {
      await pumpScreen(tester, [leaf('א'), leaf('ב')]);

      expect(find.byType(PaneDragHandleButton), findsNothing);
    });
  });

  group('שחרור בתוך הרצועה', () {
    testWidgets('מסדר מחדש ואינו מפצל', (tester) async {
      final (bloc, _) = await pumpScreen(tester, [leaf('א'), leaf('ב')]);

      final strip = tester.getRect(find.byKey(const Key('strip')));
      await dragTab(tester, 'ב', Offset(strip.right - 4, strip.center.dy));

      expect(bloc.state.tabs, hasLength(2));
      expect(bloc.state.tabs.map((t) => t.title), ['ב', 'א']);
      expect(bloc.state.currentTab, isNot(isA<CombinedTab>()));
      // כמו בדפדפן: הכרטיסיה שנגררה נבחרת בתום הסידור (issue #1104).
      expect(bloc.state.currentTab!.title, 'ב');
    });

    testWidgets('שחרור באזור הריק של הרצועה אינו מפצל ואינו מסדר', (
      tester,
    ) async {
      final (bloc, _) = await pumpScreen(tester, [leaf('א'), leaf('ב')]);
      final before = bloc.state.tabs.map((t) => t.title).toList();

      final strip = tester.getRect(find.byKey(const Key('strip')));
      await dragTab(tester, 'ב', Offset(strip.left + 20, strip.center.dy));

      // מיקום ההכנסה בקצה הזורם הוא סוף הרשימה — כלומר המקום שממנו יצאה.
      expect(bloc.state.tabs.map((t) => t.title), before);
      expect(bloc.state.currentTab, isNot(isA<CombinedTab>()));
    });
  });
}

/// תוכן חלונית שמונה כמה פעמים נבנה ה-State שלו — כך נמדד שימור המצב.
class _PaneBody extends StatefulWidget {
  final OpenedTab pane;
  final Map<String, int> initCounts;

  const _PaneBody({required this.pane, required this.initCounts});

  @override
  State<_PaneBody> createState() => _PaneBodyState();
}

class _PaneBodyState extends State<_PaneBody> {
  @override
  void initState() {
    super.initState();
    widget.initCounts.update(
      widget.pane.title,
      (value) => value + 1,
      ifAbsent: () => 1,
    );
  }

  @override
  Widget build(BuildContext context) {
    // אותה תבנית שבה AppTopBar משבץ את ידית הגרירה לפי ה-scope.
    final dragPane = PaneDragHandleScope.paneOf(context);
    return ColoredBox(
      color: const Color(0xFFEEEEEE),
      child: Column(
        children: [
          if (dragPane != null) PaneDragHandleButton(pane: dragPane),
          Expanded(child: Center(child: Text('חלונית ${widget.pane.title}'))),
        ],
      ),
    );
  }
}

class _FakeTabsRepository extends TabsRepository {
  @override
  List<OpenedTab> loadTabs({bool newRuntime = false}) => const [];

  @override
  int loadCurrentTabIndex() => 0;

  @override
  Future<void> saveTabs(List<OpenedTab> tabs, int currentTabIndex) async {}

  @override
  Future<void> saveCurrentTabIndex(
    List<OpenedTab> tabs,
    int currentTabIndex,
  ) async {}
}
