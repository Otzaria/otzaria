import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/layout/floating_panel.dart';
import 'package:otzaria/widgets/layout/resizable_drag_handle.dart';

class _CounterPane extends StatefulWidget {
  const _CounterPane({super.key});

  @override
  State<_CounterPane> createState() => _CounterPaneState();
}

class _CounterPaneState extends State<_CounterPane> {
  int _count = 0;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text('count: $_count'),
        TextButton(
          onPressed: () {
            setState(() {
              _count++;
            });
          },
          child: const Text('increment'),
        ),
      ],
    );
  }
}

void main() {
  for (final (width, floating) in [
    (1200.0, false),
    (1200.0, true),
    (400.0, false),
  ]) {
    testWidgets(
      'closed pane stays lazy until maintainState ($width, $floating)',
      (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        var maintainState = false;
        var isOpen = false;
        late StateSetter rebuild;
        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                rebuild = setState;
                return Scaffold(
                  body: AdaptiveSidePane(
                    isOpen: isOpen,
                    maintainState: maintainState,
                    floatOverContent: floating,
                    onClose: () {},
                    mainContent: const Text('reader'),
                    paneContent: const _CounterPane(),
                    autoHandleResponsiveVisibility: false,
                  ),
                );
              },
            ),
          ),
        );
        expect(find.byType(_CounterPane, skipOffstage: false), findsNothing);
        rebuild(() => maintainState = true);
        await tester.pumpAndSettle();
        final pane = tester.state(
          find.byType(_CounterPane, skipOffstage: false),
        );
        rebuild(() => isOpen = true);
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(_CounterPane)), same(pane));
        await tester.tap(find.text('increment'));
        rebuild(() {
          isOpen = false;
          maintainState = false;
        });
        await tester.pumpAndSettle();
        rebuild(() => isOpen = true);
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(_CounterPane)), same(pane));
        expect(find.text('count: 1'), findsOneWidget);
      },
    );
  }

  testWidgets('AdaptiveSidePane calls onPaneResizeEnd after dragging', (
    tester,
  ) async {
    double paneWidth = 300;
    var resizeEnded = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: StatefulBuilder(
            builder: (context, setState) {
              return Scaffold(
                body: SizedBox(
                  width: 1200,
                  height: 700,
                  child: AdaptiveSidePane(
                    isOpen: true,
                    alignment: AlignmentDirectional.centerEnd,
                    paneWidth: paneWidth,
                    minMainContentWidth: 420,
                    onClose: () {},
                    mainContent: const SizedBox.expand(),
                    paneContent: const Text('pane'),
                    isResizable: true,
                    onPaneWidthChanged: (nextWidth) {
                      setState(() {
                        paneWidth = nextWidth;
                      });
                    },
                    onPaneResizeEnd: () {
                      resizeEnded = true;
                    },
                    autoHandleResponsiveVisibility: false,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );

    await tester.drag(find.byType(ResizableDragHandle), const Offset(-40, 0));
    await tester.pumpAndSettle();

    expect(resizeEnded, isTrue);
    expect(paneWidth, isNot(300));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('onLayoutModeChanged מדווח push במסך רחב ו-overlay במסך צר', (
    tester,
  ) async {
    // ה-reanchor בטקסט צריך לרוץ רק כשהחלונית דוחקת את התוכן (push). בדיקה
    // שהדיווח מבחין בין רחב (push=true) לצר (overlay=false).
    late StateSetter setRootState;
    var containerWidth = 1200.0;
    final reported = <bool>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: StatefulBuilder(
            builder: (context, setState) {
              setRootState = setState;
              return Scaffold(
                body: Center(
                  child: SizedBox(
                    width: containerWidth,
                    height: 700,
                    child: AdaptiveSidePane(
                      isOpen: true,
                      alignment: AlignmentDirectional.centerEnd,
                      paneWidth: 300,
                      minMainContentWidth: 420,
                      onClose: () {},
                      mainContent: const SizedBox.expand(),
                      paneContent: const Text('pane'),
                      onLayoutModeChanged: reported.add,
                      autoHandleResponsiveVisibility: false,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(reported.last, isTrue);

    setRootState(() => containerWidth = 500);
    await tester.pumpAndSettle();

    expect(reported.last, isFalse);
  });

  testWidgets('AdaptiveSidePane preserves wide pane state across close/open', (
    tester,
  ) async {
    late StateSetter setRootState;
    var isOpen = true;

    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: StatefulBuilder(
            builder: (context, setState) {
              setRootState = setState;
              return Scaffold(
                body: SizedBox(
                  width: 1200,
                  height: 700,
                  child: AdaptiveSidePane(
                    isOpen: isOpen,
                    alignment: AlignmentDirectional.centerEnd,
                    paneWidth: 300,
                    minMainContentWidth: 420,
                    onClose: () {},
                    mainContent: const SizedBox.expand(),
                    paneContent: const _CounterPane(),
                    autoHandleResponsiveVisibility: false,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('increment'));
    await tester.pumpAndSettle();
    expect(find.text('count: 1'), findsOneWidget);

    setRootState(() {
      isOpen = false;
    });
    await tester.pumpAndSettle();

    setRootState(() {
      isOpen = true;
    });
    await tester.pumpAndSettle();

    expect(find.text('count: 1'), findsOneWidget);

    await tester.tap(find.text('increment'));
    await tester.pumpAndSettle();
    expect(find.text('count: 2'), findsOneWidget);
  });

  testWidgets(
    'AdaptiveSidePane does not build paneContent before first open (wide)',
    (tester) async {
      // אופטימיזציית ביצועים: paneContent כבד (TocViewer וכו') לא צריך להיבנות
      // לפני שהפאנל נפתח לראשונה - מונע frame builds של 12+ שניות בספרים גדולים.
      late StateSetter setRootState;
      var isOpen = false;
      var paneBuildCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: StatefulBuilder(
              builder: (context, setState) {
                setRootState = setState;
                return Scaffold(
                  body: SizedBox(
                    width: 1200,
                    height: 700,
                    child: AdaptiveSidePane(
                      isOpen: isOpen,
                      alignment: AlignmentDirectional.centerEnd,
                      paneWidth: 300,
                      minMainContentWidth: 420,
                      onClose: () {},
                      mainContent: const SizedBox.expand(),
                      paneContent: Builder(
                        builder: (context) {
                          paneBuildCount++;
                          return const Text('pane_marker');
                        },
                      ),
                      autoHandleResponsiveVisibility: false,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );

      // לפני פתיחה ראשונה - התוכן לא נבנה כלל
      expect(paneBuildCount, 0);
      expect(find.text('pane_marker'), findsNothing);

      // פתיחה ראשונה - התוכן נבנה ומופיע
      setRootState(() {
        isOpen = true;
      });
      await tester.pumpAndSettle();
      expect(paneBuildCount, greaterThan(0));
      expect(find.text('pane_marker'), findsOneWidget);

      // סגירה אחרי פתיחה - התוכן נשאר במגדל (לשמירת state)
      setRootState(() {
        isOpen = false;
      });
      await tester.pumpAndSettle();
      expect(find.text('pane_marker'), findsOneWidget);
    },
  );

  testWidgets(
    'AdaptiveSidePane does not build paneContent before first open (narrow)',
    (tester) async {
      late StateSetter setRootState;
      var isOpen = false;
      var paneBuildCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: StatefulBuilder(
              builder: (context, setState) {
                setRootState = setState;
                return Scaffold(
                  body: SizedBox(
                    width: 500,
                    height: 700,
                    child: AdaptiveSidePane(
                      isOpen: isOpen,
                      alignment: AlignmentDirectional.centerEnd,
                      paneWidth: 300,
                      minMainContentWidth: 420,
                      onClose: () {},
                      mainContent: const SizedBox.expand(),
                      paneContent: Builder(
                        builder: (context) {
                          paneBuildCount++;
                          return const Text('pane_marker_narrow');
                        },
                      ),
                      autoHandleResponsiveVisibility: false,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );

      // לפני פתיחה ראשונה - התוכן לא נבנה גם במצב narrow
      expect(paneBuildCount, 0);
      expect(find.text('pane_marker_narrow'), findsNothing);

      // פתיחה - התוכן נבנה
      setRootState(() {
        isOpen = true;
      });
      await tester.pumpAndSettle();
      expect(paneBuildCount, greaterThan(0));
      expect(find.text('pane_marker_narrow'), findsOneWidget);
    },
  );

  testWidgets('AdaptiveSidePane places overlay drag handle at pane edge', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SizedBox(
              width: 500,
              height: 700,
              child: AdaptiveSidePane(
                isOpen: true,
                alignment: AlignmentDirectional.centerEnd,
                paneWidth: 300,
                minMainContentWidth: 420,
                onClose: () {},
                mainContent: const SizedBox.expand(),
                paneContent: const Text('pane'),
                isResizable: true,
                onPaneWidthChanged: (_) {},
                autoHandleResponsiveVisibility: false,
              ),
            ),
          ),
        ),
      ),
    );

    // handle ממוקם בקצה הפנימי של הפאנל, שמוזז _kNarrowSideGap (10) מהדופן,
    // וחודר פנימה רק kPaneHandleInnerReach (4) כדי לא לכסות את פס הגלילה
    // → right = 10 + 300 - 4 = 306 → dx = 500 - 306 = 194
    expect(tester.getTopRight(find.byType(ResizableDragHandle)).dx, 194.0);
  });

  // אזורי רגרסיה לאופטימיזציה של commit 4996fff (דחיית בנייה ראשונה של הפאנל)
  testWidgets('isOpen=true מ-initState בונה את הפאנל מיידית (לא נדחה)', (
    tester,
  ) async {
    // השדה _paneEverOpened מאותחל ל-widget.isOpen ב-initState. אם מישהו
    // ימחק את הקו הזה, הפאנל לא ייבנה בפתיחה הראשונה כשהוא נפתח כברירת מחדל.
    var paneBuildCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SizedBox(
              width: 1200,
              height: 700,
              child: AdaptiveSidePane(
                isOpen: true, // פתוח כבר ב-initState
                alignment: AlignmentDirectional.centerEnd,
                paneWidth: 300,
                minMainContentWidth: 420,
                onClose: () {},
                mainContent: const SizedBox.expand(),
                paneContent: Builder(
                  builder: (context) {
                    paneBuildCount++;
                    return const Text('initial_pane');
                  },
                ),
                autoHandleResponsiveVisibility: false,
              ),
            ),
          ),
        ),
      ),
    );

    expect(paneBuildCount, greaterThan(0));
    expect(find.text('initial_pane'), findsOneWidget);
  });

  testWidgets('פתיחה→סגירה→פתיחה רב-פעמית שומרת state ולא מאפסת את הפאנל', (
    tester,
  ) async {
    // ממה שזה מגן: לוגיקה של "_paneEverOpened לא מתאפס לעולם". טסט קיים
    // בודק מחזור אחד; כאן מוודאים שגם 3+ מחזורים שומרים את ה-state ולא
    // מאפסים את ה-Counter.
    late StateSetter setRootState;
    var isOpen = true;

    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: StatefulBuilder(
            builder: (context, setState) {
              setRootState = setState;
              return Scaffold(
                body: SizedBox(
                  width: 1200,
                  height: 700,
                  child: AdaptiveSidePane(
                    isOpen: isOpen,
                    alignment: AlignmentDirectional.centerEnd,
                    paneWidth: 300,
                    minMainContentWidth: 420,
                    onClose: () {},
                    mainContent: const SizedBox.expand(),
                    paneContent: const _CounterPane(),
                    autoHandleResponsiveVisibility: false,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );

    // 3 לחיצות → count=3
    await tester.tap(find.text('increment'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('increment'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('increment'));
    await tester.pumpAndSettle();
    expect(find.text('count: 3'), findsOneWidget);

    // שלושה מחזורים של סגירה ופתיחה — count חייב להישאר 3
    for (var i = 0; i < 3; i++) {
      setRootState(() => isOpen = false);
      await tester.pumpAndSettle();
      setRootState(() => isOpen = true);
      await tester.pumpAndSettle();
    }
    expect(find.text('count: 3'), findsOneWidget);
  });

  testWidgets('שינוי width לא בונה מחדש את paneContent אחרי שנפתח', (
    tester,
  ) async {
    // הגנה: paneContent ב-Builder לא צריך להיבנות מחדש כל פעם שה-parent
    // מעדכן את הרוחב. בנייה מחדש = איבוד state בילדים.
    late StateSetter setRootState;
    var width = 300.0;
    var paneBuildCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: StatefulBuilder(
            builder: (context, setState) {
              setRootState = setState;
              return Scaffold(
                body: SizedBox(
                  width: 1200,
                  height: 700,
                  child: AdaptiveSidePane(
                    isOpen: true,
                    alignment: AlignmentDirectional.centerEnd,
                    paneWidth: width,
                    minMainContentWidth: 420,
                    onClose: () {},
                    mainContent: const SizedBox.expand(),
                    paneContent: Builder(
                      builder: (context) {
                        paneBuildCount++;
                        return const Text('content');
                      },
                    ),
                    autoHandleResponsiveVisibility: false,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );

    final initialBuilds = paneBuildCount;
    expect(initialBuilds, greaterThan(0));

    // שינוי רוחב הפאנל — paneContent עצמו לא תלוי ברוחב
    setRootState(() => width = 350);
    await tester.pumpAndSettle();
    setRootState(() => width = 400);
    await tester.pumpAndSettle();

    // אסור שהרוחב יגרום לבנייה מחודשת רבה של ה-builder.
    // התרת רמת ביצועים סבירה (לא יותר מ-3 בנייות נוספות לשני שינויים).
    expect(
      paneBuildCount - initialBuilds,
      lessThanOrEqualTo(3),
      reason: 'שינוי רוחב הפאנל לא אמור לבנות מחדש את paneContent — זה מאבד state בילדים',
    );
  });

  // ── בדיקות צבע רקע ──────────────────────────────────────────────────────────
  //
  // AdaptiveSidePane אחראי לצבע הרקע של החלונית דרך _buildPaneShell.
  // paneContent **לא** אמור להגדיר צבע רקע משלו (Material/Container עם color,
  // ColoredBox וכו') — אחרת הוא דורס את הצבע שמגיע מ-AdaptiveSidePane.
  //
  // החריג המותר: העברת paneColor מפורשת ל-AdaptiveSidePane עצמו (כמו ב-library_browser).

  Widget buildPaneWithColor({required Color paneContentColor}) {
    return MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: SizedBox(
            width: 1200,
            height: 700,
            child: AdaptiveSidePane(
              isOpen: true,
              alignment: AlignmentDirectional.centerEnd,
              paneWidth: 300,
              minMainContentWidth: 420,
              onClose: () {},
              mainContent: const SizedBox.expand(),
              // paneContent עם צבע רקע פנימי — זה הדפוס האסור
              paneContent: ColoredBox(
                color: paneContentColor,
                child: const SizedBox.expand(),
              ),
              autoHandleResponsiveVisibility: false,
            ),
          ),
        ),
      ),
    );
  }

  testWidgets(
    'צבע הרקע של החלונית מגיע מ-AdaptiveSidePane ולא מ-paneContent (wide)',
    (tester) async {
      // בודק שה-FloatingPanel (שהוא _buildPaneShell במצב wide) מקבל את
      // AppSurfaces.panelBackground ולא נדרס על ידי תוכן פנימי.
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Builder(
              builder: (context) {
                final expectedColor = AppSurfaces.panelBackground(context);
                return Scaffold(
                  body: SizedBox(
                    width: 1200,
                    height: 700,
                    child: AdaptiveSidePane(
                      isOpen: true,
                      alignment: AlignmentDirectional.centerEnd,
                      paneWidth: 300,
                      minMainContentWidth: 420,
                      onClose: () {},
                      mainContent: const SizedBox.expand(),
                      paneContent: Builder(
                        builder: (context) {
                          // מאמת שהצבע שמגיע ל-FloatingPanel תואם את ברירת המחדל
                          final panel = context
                              .findAncestorWidgetOfExactType<FloatingPanel>();
                          expect(
                            panel?.color,
                            expectedColor,
                            reason: 'FloatingPanel צריך לקבל את AppSurfaces.panelBackground',
                          );
                          return const SizedBox.shrink();
                        },
                      ),
                      autoHandleResponsiveVisibility: false,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
    },
  );

  testWidgets(
    'paneColor מפורש מועבר ל-FloatingPanel במקום ברירת המחדל (wide)',
    (
      tester,
    ) async {
      // זהו הדפוס המותר: העברת paneColor ל-AdaptiveSidePane עצמו (כמו library_browser).
      const customColor = Color(0xFFAABBCC);

      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: SizedBox(
                width: 1200,
                height: 700,
                child: AdaptiveSidePane(
                  isOpen: true,
                  alignment: AlignmentDirectional.centerEnd,
                  paneWidth: 300,
                  minMainContentWidth: 420,
                  onClose: () {},
                  mainContent: const SizedBox.expand(),
                  paneContent: Builder(
                    builder: (context) {
                      final panel = context
                          .findAncestorWidgetOfExactType<FloatingPanel>();
                      expect(
                        panel?.color,
                        customColor,
                        reason: 'paneColor מפורש צריך להגיע ל-FloatingPanel כפי שהוגדר',
                      );
                      return const SizedBox.shrink();
                    },
                  ),
                  paneColor: customColor,
                  autoHandleResponsiveVisibility: false,
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  testWidgets(
    'paneContent עם ColoredBox ישיר מכיל ColoredBox בתוך FloatingPanel (רגרסיה: דריסת צבע)',
    (tester) async {
      // בודק את מבנה ה-widget tree: אם paneContent מכיל ColoredBox עם צבע,
      // הוא יופיע בתוך ה-FloatingPanel ויהיה נצפה ב-tree.
      // זה מתעד את ה-invariant: paneContent לא אמור להכיל ColoredBox/Material עם color.
      // אם יום אחד FloatingPanel יכלוא את הצבע — הטסט הזה יצביע על כך.

      await tester.pumpWidget(
        buildPaneWithColor(paneContentColor: Colors.red),
      );
      await tester.pumpAndSettle();

      expect(
        find.byType(FloatingPanel),
        findsOneWidget,
        reason: 'AdaptiveSidePane חייב לעטוף את paneContent ב-FloatingPanel במצב wide',
      );

      // ColoredBox עם Colors.red אמור להיות בתוך ה-FloatingPanel —
      // זה מוכיח שהוא נמצא ב-tree ולא נחסם. אם הטסט יכשל כאן,
      // FloatingPanel מנע את הוספת ה-ColoredBox לעץ (שינוי ב-_buildPaneShell).
      final coloredBoxFinder = find.descendant(
        of: find.byType(FloatingPanel),
        matching: find.byType(ColoredBox),
      );
      expect(
        coloredBoxFinder,
        findsOneWidget,
        reason:
            'ColoredBox בתוך paneContent צריך להיות נצפה בתוך FloatingPanel — '
            'הוא דורס את הצבע שהוגדר ב-AdaptiveSidePane',
      );

      // מוודא שהצבע של ה-ColoredBox הפנימי שונה מהצבע שהוגדר ב-FloatingPanel —
      // זו הוכחה שיש סתירה בין הצבע הפנימי לצבע שמגיע מ-AdaptiveSidePane.
      final coloredBox = tester.widget<ColoredBox>(coloredBoxFinder);
      final floatingPanel = tester.widget<FloatingPanel>(
        find.byType(FloatingPanel),
      );
      expect(
        coloredBox.color,
        isNot(equals(floatingPanel.color)),
        reason:
            'הצבע של ColoredBox הפנימי שונה מצבע FloatingPanel — '
            'זו ראיה לדריסה ויזואלית אסורה',
      );
    },
  );

  testWidgets(
    'attachToTopEdge: מעטפת ריבועית צמודה + עיגול קעור כטלאי, ללא FloatingPanel (wide)',
    (tester) async {
      const paneColor = Color(0xFF123456);

      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: SizedBox(
                width: 1200,
                height: 700,
                child: AdaptiveSidePane(
                  isOpen: true,
                  alignment: AlignmentDirectional.centerEnd,
                  attachToTopEdge: true,
                  paneColor: paneColor,
                  paneWidth: 300,
                  minMainContentWidth: 420,
                  onClose: () {},
                  mainContent: const SizedBox.expand(),
                  paneContent: const SizedBox.expand(),
                  autoHandleResponsiveVisibility: false,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byType(FloatingPanel),
        findsNothing,
        reason: 'במצב הצמדה החלונית אינה חלונית צפה (FloatingPanel)',
      );

      // המעטפת ריבועית (העיגול הקעור מצויר בנפרד כטלאי, לא כ-borderRadius).
      final shell = tester.widget<Material>(
        find.byWidgetPredicate((w) => w is Material && w.color == paneColor),
      );
      expect(
        shell.borderRadius,
        anyOf(isNull, equals(BorderRadius.zero)),
        reason: 'מעטפת החלונית ריבועית; העיגול הקעור אינו borderRadius',
      );

      // קיים טלאי CustomPaint בצבע החלונית שמצייר את העיגול הקעור בפינה.
      final filletPainter = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .where(
            (cp) =>
                cp.painter.runtimeType.toString() == '_ConcaveCornerPainter',
          );
      expect(
        filletPainter,
        isNotEmpty,
        reason: 'צריך להתקיים טלאי עיגול קעור בפינה הפנימית-עליונה',
      );
    },
  );

  // ── מיקום פס הגלילה בקצה החיצוני ─────────────────────────────────────────
  //
  // רגרסיה: ידית הגרירה (ResizableDragHandle) יושבת בקצה הפנימי של הפאנל.
  // אם פס הגלילה נשאר בקצה ה-trailing הרגיל (אותו צד ב-RTL) הידית חוסמת את
  // הלחיצה עליו. AdaptiveSidePane חייב לדחוף את הפס לקצה החיצוני (הצמוד לדופן
  // החלון), בצד הנגדי לידית.

  Widget buildScrollablePane({required AlignmentDirectional alignment}) {
    return MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: SizedBox(
            width: 1200,
            height: 700,
            child: AdaptiveSidePane(
              isOpen: true,
              alignment: alignment,
              paneWidth: 300,
              minMainContentWidth: 420,
              onClose: () {},
              mainContent: const SizedBox.expand(),
              paneContent: ListView(
                children: List.generate(
                  50,
                  (i) => SizedBox(height: 40, child: Text('item $i')),
                ),
              ),
              isResizable: true,
              onPaneWidthChanged: (_) {},
              autoHandleResponsiveVisibility: false,
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('פאנל בצד ימין (centerEnd): פס הגלילה בקצה החיצוני (ימין)', (
    tester,
  ) async {
    // הפס נבנה דרך ScrollBehavior שמוסיף Scrollbar רק בדסקטופ — כופים פלטפורמה.
    // try/finally מבטיח איפוס גם אם pumpWidget/pumpAndSettle/expect יזרקו: כך
    // ה-override לא דולף, ולא נוצרת שגיאה משנית שמסתירה את הכשל האמיתי. (אסור
    // להשתמש כאן ב-addTearDown — הוא רץ אחרי בדיקת ה-invariant של foundation.)
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await tester.pumpWidget(
        buildScrollablePane(alignment: AlignmentDirectional.centerEnd),
      );
      await tester.pumpAndSettle();

      final scrollbar = tester.widget<Scrollbar>(find.byType(Scrollbar));
      expect(scrollbar.scrollbarOrientation, ScrollbarOrientation.right);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('פאנל בצד שמאל (centerStart): פס הגלילה בקצה החיצוני (שמאל)', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await tester.pumpWidget(
        buildScrollablePane(alignment: AlignmentDirectional.centerStart),
      );
      await tester.pumpAndSettle();

      final scrollbar = tester.widget<Scrollbar>(find.byType(Scrollbar));
      expect(scrollbar.scrollbarOrientation, ScrollbarOrientation.left);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  // ── שוליים במצב צף (narrow) ───────────────────────────────────────────────

  Widget buildNarrowPane({required double containerWidth}) {
    return MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: containerWidth,
              height: 600,
              child: AdaptiveSidePane(
                isOpen: true,
                alignment: AlignmentDirectional.centerEnd,
                paneWidth: 300,
                minMainContentWidth: 420,
                onClose: () {},
                mainContent: const SizedBox.expand(),
                paneContent: const Text('pane'),
                autoHandleResponsiveVisibility: false,
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('מצב צף: הפאנל מוזז מהדופן ומשאיר שוליים חיצוניים', (
    tester,
  ) async {
    await tester.pumpWidget(buildNarrowPane(containerWidth: 500));
    await tester.pumpAndSettle();

    final containerRect = tester.getRect(find.byType(AdaptiveSidePane));
    final paneRect = tester.getRect(find.byType(FloatingPanel));

    // centerEnd → הפאנל בימין; שוליים חיצוניים (ימין) של 10px
    expect(containerRect.right - paneRect.right, closeTo(10, 0.5));
    // הרוחב לא צומצם (300 < 500-20)
    expect(paneRect.width, closeTo(300, 0.5));
  });

  testWidgets('מצב צף: בחלון צר מאוד הרוחב מצומצם ונשמרים שוליים משני הצדדים', (
    tester,
  ) async {
    await tester.pumpWidget(buildNarrowPane(containerWidth: 250));
    await tester.pumpAndSettle();

    final containerRect = tester.getRect(find.byType(AdaptiveSidePane));
    final paneRect = tester.getRect(find.byType(FloatingPanel));

    // 250 - 10*2 = 230 → הרוחב מצומצם לרוחב הזמין
    expect(paneRect.width, closeTo(230, 0.5));
    expect(paneRect.left - containerRect.left, closeTo(10, 0.5));
    expect(containerRect.right - paneRect.right, closeTo(10, 0.5));
  });

  group('חלונית מרחפת (floatOverContent)', () {
    Widget pane({
      required bool float,
      bool isOpen = true,
      VoidCallback? onClose,
    }) => MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: SizedBox(
            width: 1200,
            height: 700,
            child: AdaptiveSidePane(
              isOpen: isOpen,
              alignment: AlignmentDirectional.centerEnd,
              paneWidth: 300,
              minMainContentWidth: 420,
              onClose: onClose ?? () {},
              floatOverContent: float,
              attachToTopEdge: true,
              mainContent: const Align(
                alignment: Alignment.centerLeft,
                child: _CounterPane(key: ValueKey('main')),
              ),
              paneContent: const _CounterPane(key: ValueKey('pane')),
            ),
          ),
        ),
      ),
    );

    Finder inPane(String key, Finder f) =>
        find.descendant(of: find.byKey(ValueKey(key)), matching: f);

    testWidgets('מרחפת מעל התוכן בלי לצמצם אותו, ולחיצה על ההצללה סוגרת', (
      tester,
    ) async {
      var closed = 0;
      await tester.pumpWidget(pane(float: true, onClose: () => closed++));
      await tester.pumpAndSettle();

      final main = tester.getRect(find.byKey(const ValueKey('main')));
      final paneRect = tester.getRect(find.byKey(const ValueKey('pane')));
      expect(main.left, 0, reason: 'התוכן תופס את כל הרוחב');
      expect(paneRect.right, closeTo(800, 0.5));

      await tester.tapAt(const Offset(200, 300));
      expect(closed, 1);
    });

    for (final float in [true, false]) {
      testWidgets('Esc סוגר רק חלונית מרחפת (float=$float)', (tester) async {
        var closed = 0;
        await tester.pumpWidget(pane(float: float, onClose: () => closed++));
        await tester.pumpAndSettle();

        for (final key in ['pane', 'main']) {
          Focus.of(
            tester.element(inPane(key, find.text('increment'))),
          ).requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        }
        expect(closed, float ? 2 : 0);
      });
    }

    testWidgets('סגירה משחררת פוקוס שנשאר בחלונית, גם מתוך FocusScope', (
      tester,
    ) async {
      final paneScope = FocusScopeNode();
      addTearDown(paneScope.dispose);
      Widget build(bool isOpen) => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 1200,
            height: 700,
            child: AdaptiveSidePane(
              isOpen: isOpen,
              alignment: AlignmentDirectional.centerEnd,
              paneWidth: 300,
              minMainContentWidth: 420,
              onClose: () {},
              floatOverContent: true,
              mainContent: const _CounterPane(key: ValueKey('main')),
              paneContent: FocusScope(
                node: paneScope,
                child: const _CounterPane(key: ValueKey('pane')),
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(build(true));
      await tester.pumpAndSettle();
      Focus.of(
        tester.element(inPane('pane', find.text('increment'))),
      ).requestFocus();
      await tester.pump();
      expect(paneScope.hasFocus, isTrue);

      // שורת עץ שנלחצה וסגרה את החלונית: החיצים לא יגיעו אליה יותר.
      await tester.pumpWidget(build(false));
      await tester.pump();
      expect(paneScope.hasFocus, isFalse);
    });

    testWidgets('נעיצה וביטולה אינם בונים מחדש את החלונית ואת התוכן', (
      tester,
    ) async {
      await tester.pumpWidget(pane(float: false));
      await tester.pumpAndSettle();

      await tester.tap(inPane('pane', find.text('increment')));
      await tester.tap(inPane('main', find.text('increment')));
      await tester.pump();

      for (final float in [true, false]) {
        await tester.pumpWidget(pane(float: float));
        await tester.pumpAndSettle();
        expect(inPane('pane', find.text('count: 1')), findsOneWidget);
        expect(inPane('main', find.text('count: 1')), findsOneWidget);
      }
    });
  });

  for (final (layout, width, floating) in [
    ('דוחקת', 1200.0, false),
    ('מרחפת', 1200.0, true),
    ('מכסה', 400.0, false),
  ]) {
    for (final nested in [false, true]) {
      testWidgets(
        'סגירת חלונית $layout מחזירה את הפוקוס לתוכן'
        '${nested ? ' שבתוכו חלונית נוספת' : ''}',
        (tester) async {
          final content = FocusNode();
          final field = FocusNode();
          final paneField = FocusNode();
          addTearDown(content.dispose);
          addTearDown(field.dispose);
          addTearDown(paneField.dispose);
          Widget sidePane({
            required bool isOpen,
            required Widget main,
            required Widget pane,
          }) => AdaptiveSidePane(
            isOpen: isOpen,
            alignment: AlignmentDirectional.centerEnd,
            paneWidth: 300,
            minMainContentWidth: 420,
            onClose: () {},
            floatOverContent: floating,
            mainContent: main,
            paneContent: pane,
          );
          Future<void> show(bool isOpen) async {
            final main = Column(
              children: [
                Focus(focusNode: content, child: const Text('ספר')),
                TextField(focusNode: field),
              ],
            );
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: Align(
                    child: SizedBox(
                      width: width,
                      child: sidePane(
                        isOpen: isOpen,
                        main: nested
                            ? sidePane(
                                isOpen: false,
                                main: main,
                                pane: const Text('פנימית'),
                              )
                            : main,
                        pane: TextField(focusNode: paneField),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
          }

          await show(true);
          content.requestFocus();
          await tester.pump();
          paneField.requestFocus();
          await tester.pump();
          await show(false);
          expect(content.hasPrimaryFocus, isTrue);

          // שדה טקסט בתוכן אינו ממוקד: במגע זה היה פותח מקלדת.
          await show(true);
          field.requestFocus();
          await tester.pump();
          paneField.requestFocus();
          await tester.pump();
          await show(false);
          expect(paneField.hasFocus, isFalse);
          expect(field.hasFocus, isFalse);

          // סגירה כשהפוקוס בתוכן לא מזיזה אותו.
          await show(true);
          field.requestFocus();
          await tester.pump();
          await show(false);
          expect(field.hasPrimaryFocus, isTrue);
        },
      );
    }
    for (final settled in [true, false]) {
      testWidgets(
        'סבב Tab אחרי סגירה מדלג על תוכן החלונית '
        '($layout, ${settled ? 'סגורה' : 'באנימציה'})',
        (tester) async {
          tester.view.physicalSize = Size(width, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final main = [FocusNode(), FocusNode()];
          final field = FocusNode();
          addTearDown(field.dispose);
          for (final node in main) {
            addTearDown(node.dispose);
          }
          Widget host(bool isOpen) => MaterialApp(
            home: Scaffold(
              body: AdaptiveSidePane(
                isOpen: isOpen,
                floatOverContent: floating,
                paneWidth: 300,
                onClose: () {},
                autoHandleResponsiveVisibility: false,
                mainContent: Column(
                  children: [
                    for (final node in main)
                      TextButton(
                        focusNode: node,
                        onPressed: () {},
                        child: const Text('ספר'),
                      ),
                  ],
                ),
                paneContent: Column(
                  children: [
                    TextField(focusNode: field),
                    TextButton(onPressed: () {}, child: const Text('שורה')),
                  ],
                ),
              ),
            ),
          );
          Future<Set<FocusNode>> loop({bool backwards = false}) async {
            final visited = <FocusNode>{};
            for (var i = 0; i < 8; i++) {
              if (backwards) {
                await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
              }
              await tester.sendKeyEvent(LogicalKeyboardKey.tab);
              if (backwards) {
                await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
              }
              await tester.pump();
              visited.add(FocusManager.instance.primaryFocus!);
            }
            return visited;
          }

          await tester.pumpWidget(host(true));
          await tester.pumpAndSettle();
          field.requestFocus();
          await tester.pump();
          await tester.enterText(find.byType(TextField), 'נשמר');

          await tester.pumpWidget(host(false));
          if (settled) {
            await tester.pumpAndSettle();
          } else {
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(field.hasFocus, isFalse);
          expect(await loop(), main.toSet());
          expect(await loop(backwards: true), main.toSet());

          await tester.pumpAndSettle();
          await tester.pumpWidget(host(true));
          field.requestFocus();
          await tester.pumpAndSettle();
          expect(field.hasPrimaryFocus, isTrue);
          expect(find.text('נשמר'), findsOneWidget);
          expect(await loop(), containsAll([...main, field]));
        },
      );
    }
  }
}
