import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/widgets/misc/overlay_scroll_anchor.dart';

import '../support/preview_selection_helpers.dart';

void main() {
  tearDown(LinkPreviewOverlay.dismiss);
  setUp(() => CountingPreviewContent.builds = 0);

  Future<BuildContext> pumpListHost(WidgetTester tester) async {
    late BuildContext hostContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              hostContext = context;
              return ListView.builder(
                itemExtent: 50,
                itemCount: 100,
                itemBuilder: (context, index) => Text('פריט $index'),
              );
            },
          ),
        ),
      ),
    );
    return hostContext;
  }

  /// פותחת חלונית לצד "פריט תפריט" דמוי — כמו תצוגה מקדימה בתפריט ההקשר.
  Object? showBesideItem(
    BuildContext context, {
    Rect itemRect = const Rect.fromLTWH(400, 300, 120, 30),
    WidgetBuilder? contentBuilder,
    OverlayScrollAnchor? scrollAnchor,
    VoidCallback? onPinned,
    bool touchTriggered = false,
  }) {
    return LinkPreviewOverlay.showBesideMenuItem(
      context,
      contentBuilder: contentBuilder ?? (_) => const Text('תוכן חלונית'),
      itemGlobalRect: itemRect,
      minWidth: 0,
      touchTriggered: touchTriggered,
      scrollAnchor: scrollAnchor,
      onPinned: onPinned,
    );
  }

  Rect growingPanelRect(WidgetTester tester) => tester.getRect(
    find
        .ancestor(
          of: find.byType(GrowingPreviewContent),
          matching: find.byType(Material),
        )
        .first,
  );

  /// שני פריימים: מדידה סמויה ואז הצבה במקום הסופי.
  Future<void> pumpPanel(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
  }

  Rect panelRect(WidgetTester tester) => tester.getRect(
    find
        .ancestor(
          of: find.text('תוכן חלונית'),
          matching: find.byType(Material),
        )
        .first,
  );

  testWidgets('חלונית מקובעת נשארת פתוחה ונסגרת רק בלחיצה מחוץ לה', (
    tester,
  ) async {
    final hostContext = await pumpListHost(tester);

    showBesideItem(hostContext);
    await pumpPanel(tester);
    expect(find.text('תוכן חלונית'), findsOneWidget);

    // לחיצה בתוך החלונית מקבעת אותה ואינה סוגרת אותה.
    await tester.tapAt(tester.getCenter(find.text('תוכן חלונית')));
    await tester.pump();
    expect(find.text('תוכן חלונית'), findsOneWidget);

    // סגירה מתוזמנת אינה חלה על חלונית מקובעת.
    LinkPreviewOverlay.scheduleHide();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('תוכן חלונית'), findsOneWidget);

    // לחיצה מחוץ לחלונית סוגרת.
    await tester.tapAt(const Offset(700, 550));
    await tester.pump();
    expect(find.text('תוכן חלונית'), findsNothing);
  });

  group('showBesideMenuItem', () {
    testWidgets('החלונית מוצבת משמאל לפריט (כיוון הפתיחה ב-RTL)', (
      tester,
    ) async {
      final hostContext = await pumpListHost(tester);

      const itemRect = Rect.fromLTWH(400, 300, 120, 30);
      showBesideItem(hostContext, itemRect: itemRect);
      await pumpPanel(tester);

      final rect = panelRect(tester);
      expect(
        rect.right,
        moreOrLessEquals(itemRect.left, epsilon: 0.01),
        reason: 'החלונית צמודה לתפריט, בלי רווח (issue #1422)',
      );
      expect(rect.top, moreOrLessEquals(itemRect.top, epsilon: 0.01));
    });

    testWidgets('כשאין מקום משמאל — החלונית עוברת לימין הפריט', (tester) async {
      final hostContext = await pumpListHost(tester);

      const itemRect = Rect.fromLTWH(10, 100, 120, 30);
      showBesideItem(hostContext, itemRect: itemRect);
      await pumpPanel(tester);

      expect(
        panelRect(tester).left,
        moreOrLessEquals(itemRect.right, epsilon: 0.01),
      );
    });

    // התוכן גולל בעצמו את גופו בתוך המגבלה, כדי שהכותרת לא תיגלל (#2698).
    testWidgets('גובה החלונית מוגבל, והתוכן מקבל את המגבלה לגלילה בתוכה', (
      tester,
    ) async {
      final hostContext = await pumpListHost(tester);
      double? contentMaxHeight;

      showBesideItem(
        hostContext,
        contentBuilder: (_) => LayoutBuilder(
          builder: (_, constraints) {
            contentMaxHeight = constraints.maxHeight;
            return const SizedBox(
              width: 200,
              height: 900,
              child: Text('תוכן חלונית'),
            );
          },
        ),
      );
      await pumpPanel(tester);

      expect(panelRect(tester).height, lessThanOrEqualTo(360));
      expect(contentMaxHeight, lessThanOrEqualTo(360));
    });

    testWidgets('הקשה מחוץ לחלונית שנפתחה במגע אינה מגיעה למה שמתחתיה', (
      tester,
    ) async {
      var tapsBelow = 0;
      late BuildContext hostContext;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                hostContext = context;
                return GestureDetector(
                  onTap: () => tapsBelow++,
                  child: const SizedBox.expand(
                    child: ColoredBox(color: Colors.amber),
                  ),
                );
              },
            ),
          ),
        ),
      );

      showBesideItem(hostContext, touchTriggered: true);
      await pumpPanel(tester);

      await tester.tapAt(const Offset(50, 550));
      await tester.pump();
      expect(find.text('תוכן חלונית'), findsNothing);
      expect(
        tapsBelow,
        0,
        reason: 'המחסום חוסם את מה שמתחת — כדי שהתפריט יישאר פתוח',
      );
    });
  });

  group('קיבוע בלחיצה — בלי בנייה מחדש של החלונית', () {
    testWidgets('הלחיצה מקבעת במקום: התוכן אינו נבנה מחדש והמיקום אינו זז', (
      tester,
    ) async {
      final hostContext = await pumpListHost(tester);
      var pinnedCalls = 0;

      showBesideItem(
        hostContext,
        contentBuilder: (_) => const CountingPreviewContent(),
        onPinned: () => pinnedCalls++,
      );
      await pumpPanel(tester);
      expect(CountingPreviewContent.builds, 1);
      final rectBefore = tester.getRect(
        find
            .ancestor(
              of: find.byType(CountingPreviewContent),
              matching: find.byType(Material),
            )
            .first,
      );

      await tester.tapAt(tester.getCenter(find.byType(CountingPreviewContent)));
      await tester.pump();

      expect(pinnedCalls, 1, reason: 'onPinned נקרא בקיבוע');
      expect(
        CountingPreviewContent.builds,
        1,
        reason:
            'קיבוע חייב להשאיר את אותו עץ widgets — בנייה מחדש קוטעת גרירת '
            'סימון טקסט וגורמת להבהוב',
      );
      expect(
        tester.getRect(
          find
              .ancestor(
                of: find.byType(CountingPreviewContent),
                matching: find.byType(Material),
              )
              .first,
        ),
        rectBefore,
        reason: 'החלונית נשארת בדיוק במקומה בעת הקיבוע',
      );
    });

    testWidgets('הגרירה הראשונה בתוך החלונית מסמנת את הטקסט', (tester) async {
      final hostContext = await pumpListHost(tester);

      showBesideItem(
        hostContext,
        contentBuilder: (_) => const Text('אבגד הוזח טיכל'),
      );
      await pumpPanel(tester);

      await dragAcross(tester, find.text('אבגד הוזח טיכל'));

      expect(find.text('אבגד הוזח טיכל'), findsOneWidget);
      expect(
        await selectionExistsInPanel(tester, find.text('אבגד הוזח טיכל')),
        isTrue,
        reason: 'הגרירה הראשונה בתוך החלונית חייבת לסמן טקסט',
      );
    });

    testWidgets('בלי גרירה אין סימון — בקרה לבדיקת הסימון', (tester) async {
      final hostContext = await pumpListHost(tester);

      showBesideItem(
        hostContext,
        contentBuilder: (_) => const Text('אבגד הוזח טיכל'),
      );
      await pumpPanel(tester);

      expect(
        await selectionExistsInPanel(tester, find.text('אבגד הוזח טיכל')),
        isFalse,
      );
    });

    testWidgets('גם בחלונית ריחוף (showContent) הקיבוע אינו בונה מחדש', (
      tester,
    ) async {
      final hostContext = await pumpListHost(tester);

      LinkPreviewOverlay.showContent(
        hostContext,
        contentBuilder: (_) => const CountingPreviewContent(),
        globalPosition: const Offset(300, 300),
        hoverMode: true,
      );
      await pumpPanel(tester);
      expect(CountingPreviewContent.builds, 1);

      await tester.tapAt(tester.getCenter(find.byType(CountingPreviewContent)));
      await tester.pump();

      expect(find.byType(CountingPreviewContent), findsOneWidget);
      expect(CountingPreviewContent.builds, 1);
    });
  });

  group('מזהה חלונית (token)', () {
    testWidgets('dismiss עם מזהה של חלונית שהוחלפה אינו סוגר את החדשה', (
      tester,
    ) async {
      final hostContext = await pumpListHost(tester);

      final firstToken = showBesideItem(
        hostContext,
        contentBuilder: (_) => const Text('ראשונה'),
      );
      await pumpPanel(tester);
      final secondToken = showBesideItem(
        hostContext,
        contentBuilder: (_) => const Text('שנייה'),
      );
      await pumpPanel(tester);
      expect(find.text('ראשונה'), findsNothing);
      expect(find.text('שנייה'), findsOneWidget);

      LinkPreviewOverlay.dismiss(token: firstToken);
      await tester.pump();
      expect(
        find.text('שנייה'),
        findsOneWidget,
        reason: 'מזהה מיושן אינו סוגר את החלונית הפעילה',
      );

      LinkPreviewOverlay.dismiss(token: secondToken);
      await tester.pump();
      expect(find.text('שנייה'), findsNothing);
    });

    testWidgets('scheduleHide עם מזהה מיושן אינו סוגר את החלונית הפעילה', (
      tester,
    ) async {
      final hostContext = await pumpListHost(tester);

      final firstToken = showBesideItem(
        hostContext,
        contentBuilder: (_) => const Text('ראשונה'),
      );
      await pumpPanel(tester);
      showBesideItem(hostContext, contentBuilder: (_) => const Text('שנייה'));
      await pumpPanel(tester);

      LinkPreviewOverlay.scheduleHide(firstToken);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('שנייה'), findsOneWidget);

      LinkPreviewOverlay.scheduleHide();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('שנייה'), findsNothing);
    });
  });

  group('משטח החלונית', () {
    Material surfaceOf(WidgetTester tester, String text) => tester
        .widgetList<Material>(
          find.ancestor(of: find.text(text), matching: find.byType(Material)),
        )
        .last;

    testWidgets('חלונית צפה: משטח מוגבה, פינות 8, הגבהה 3 וריפוד 16/12', (
      tester,
    ) async {
      final hostContext = await pumpListHost(tester);
      LinkPreviewOverlay.showContent(
        hostContext,
        contentBuilder: (_) => const Text('תוכן הערה'),
        globalPosition: const Offset(600, 300),
      );
      await pumpPanel(tester);

      final cs = Theme.of(hostContext).colorScheme;
      final surface = surfaceOf(tester, 'תוכן הערה');
      // אותו משטח מוגבה כמו תפריט, tooltip ודיאלוג (DESIGN_SYSTEM §2.1.1).
      expect(surface.color, cs.surfaceContainerHigh);
      expect(surface.elevation, AppTokens.elevation2);
      expect(
        surface.shape,
        const RoundedRectangleBorder(borderRadius: AppTokens.borderRadiusAll),
      );
      final panel = tester.getRect(find.byWidget(surface));
      final text = tester.getRect(find.text('תוכן הערה'));
      expect(text.top - panel.top, AppTokens.spaceSMD);
      expect(panel.right - text.right, AppTokens.spaceMD);
    });

    testWidgets('חלונית ליד פריט תפריט: מסגרת וריפוד 12, בלי שינוי', (
      tester,
    ) async {
      final hostContext = await pumpListHost(tester);
      showBesideItem(hostContext);
      await pumpPanel(tester);

      final cs = Theme.of(hostContext).colorScheme;
      final surface = surfaceOf(tester, 'תוכן חלונית');
      expect(surface.color, cs.surfaceContainer);
      expect(
        (surface.shape! as RoundedRectangleBorder).side.color,
        cs.outlineVariant,
      );
      final panel = tester.getRect(find.byWidget(surface));
      final text = tester.getRect(find.text('תוכן חלונית'));
      expect(text.top - panel.top, AppTokens.spaceSMD);
    });
  });

  testWidgets('showContent מציג תוכן כללי במצב ריחוף', (tester) async {
    final hostContext = await pumpListHost(tester);

    LinkPreviewOverlay.showContent(
      hostContext,
      contentBuilder: (_) => const Text('תוכן הערה'),
      globalPosition: const Offset(200, 300),
      hoverMode: true,
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('תוכן הערה'), findsOneWidget);
  });

  testWidgets(
    'בפריים המדידה החלונית מתעלמת מ-pointer ואחרי המיקום מפסיקה',
    (tester) async {
      final hostContext = await pumpListHost(tester);

      LinkPreviewOverlay.showContent(
        hostContext,
        contentBuilder: (_) => const Text('תוכן הערה'),
        globalPosition: const Offset(200, 300),
        hoverMode: true,
      );

      // פריים ראשון (טרם מיקום): החלונית בפינה, חייבת להתעלם מ-pointer כדי לא
      // לגנוב hover מהעוגן ולגרום לה להיסגר-ולהיפתח בלולאה (הבהוב).
      await tester.pump();
      final ignoreDuringMeasure = tester.widget<IgnorePointer>(
        find.ancestor(
          of: find.text('תוכן הערה'),
          matching: find.byType(IgnorePointer),
        ),
      );
      expect(ignoreDuringMeasure.ignoring, isTrue);

      // אחרי המיקום — שוב מגיבה ל-pointer (לסימון/העתקה בתוך החלונית).
      await tester.pump();
      final ignoreAfterPlaced = tester.widget<IgnorePointer>(
        find.ancestor(
          of: find.text('תוכן הערה'),
          matching: find.byType(IgnorePointer),
        ),
      );
      expect(ignoreAfterPlaced.ignoring, isFalse);
    },
  );

  testWidgets('חלונית מקובעת שתוכנה גדל אינה קופצת מעל העוגן', (
    tester,
  ) async {
    // המסך 800x600; העוגן קרוב לתחתית, כך שהתוכן הגדול לא ייכנס מתחתיו.
    final hostContext = await pumpListHost(tester);
    LinkPreviewOverlay.showContent(
      hostContext,
      contentBuilder: (_) => const GrowingPreviewContent(),
      globalPosition: const Offset(400, 480),
      hoverMode: true,
    );
    await pumpPanel(tester);
    final rectBefore = growingPanelRect(tester);
    expect(rectBefore.top, greaterThan(480));

    // לחיצה בתוכן מקבעת את החלונית ומגדילה את התוכן (כמו לחצן "…").
    await tester.tap(find.byType(GrowingPreviewContent));
    await pumpPanel(tester);

    // בלי הקיבוע החלונית הייתה עוברת אל מעל העוגן (תחתיתה ב-470); כעת היא
    // נדחפת למעלה רק כמידת הצורך — תחתיתה בשולי המסך.
    final rectAfter = growingPanelRect(tester);
    expect(rectAfter.bottom, moreOrLessEquals(600 - 8));
    expect(rectAfter.top, greaterThan(rectBefore.bottom - rectAfter.height));
  });

  testWidgets('לחיצה ימנית מחוץ לחלונית מקובעת סוגרת אותה', (tester) async {
    final hostContext = await pumpListHost(tester);

    showBesideItem(hostContext);
    await pumpPanel(tester);
    await tester.tapAt(tester.getCenter(find.text('תוכן חלונית')));
    await tester.pump();
    expect(find.text('תוכן חלונית'), findsOneWidget);

    final gesture = await tester.startGesture(
      const Offset(700, 550),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await gesture.up();
    await tester.pump();

    expect(find.text('תוכן חלונית'), findsNothing);
  });

  group('Escape', () {
    late int escapes;

    /// המארח מחזיק את הפוקוס וסופר את ה-Escape שהגיע אליו.
    Future<BuildContext> pumpFocusedHost(WidgetTester tester) async {
      escapes = 0;
      late BuildContext hostContext;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Focus(
              autofocus: true,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent) escapes++;
                return KeyEventResult.ignored;
              },
              child: LinkPreviewLayer(
                child: Builder(
                  builder: (context) {
                    hostContext = context;
                    return const SizedBox.expand();
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return hostContext;
    }

    for (final hoverMode in [false, true]) {
      testWidgets('סוגר רק את החלונית (hoverMode=$hoverMode)', (tester) async {
        final hostContext = await pumpFocusedHost(tester);
        LinkPreviewOverlay.showContent(
          hostContext,
          contentBuilder: (_) => const Text('תוכן חלונית'),
          globalPosition: const Offset(300, 300),
          hoverMode: hoverMode,
        );
        await pumpPanel(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(find.text('תוכן חלונית'), findsNothing);
        expect(escapes, 0);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        expect(escapes, 1);
      });
    }

    testWidgets('תצוגת ריחוף צמודה לפריט אינה בולעת, ומקובעת נסגרת', (
      tester,
    ) async {
      final hostContext = await pumpFocusedHost(tester);
      showBesideItem(hostContext);
      await pumpPanel(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(escapes, 1);
      expect(find.text('תוכן חלונית'), findsOneWidget);

      await tester.tapAt(tester.getCenter(find.text('תוכן חלונית')));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(escapes, 1);
      expect(find.text('תוכן חלונית'), findsNothing);
    });

    testWidgets('דיאלוג שנפתח מעל החלונית נסגר לפניה', (tester) async {
      final hostContext = await pumpFocusedHost(tester);
      LinkPreviewOverlay.showContent(
        hostContext,
        contentBuilder: (_) => const Text('תוכן חלונית'),
        globalPosition: const Offset(300, 300),
      );
      await pumpPanel(tester);
      unawaited(
        showDialog<void>(
          context: hostContext,
          builder: (_) => const Dialog(child: Text('דיאלוג')),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('דיאלוג'), findsNothing);
      expect(find.text('תוכן חלונית'), findsOneWidget);
    });
  });

  testWidgets('חלונית מקובעת זזה יחד עם גלילת הרשימה שעליה נפתחה', (
    tester,
  ) async {
    final hostContext = await pumpListHost(tester);

    final anchorPosition = tester.getCenter(find.text('פריט 3'));
    final anchor = OverlayScrollAnchor.capture(hostContext, anchorPosition);
    expect(anchor, isNotNull);

    showBesideItem(hostContext, scrollAnchor: anchor);
    await pumpPanel(tester);
    await tester.tapAt(tester.getCenter(find.text('תוכן חלונית')));
    await tester.pump();

    final panelTopBefore = tester.getTopLeft(find.text('תוכן חלונית')).dy;
    final itemTopBefore = tester.getTopLeft(find.text('פריט 3')).dy;

    await tester.drag(find.byType(ListView), const Offset(0, -120));
    await tester.pumpAndSettle();

    final itemDelta = tester.getTopLeft(find.text('פריט 3')).dy - itemTopBefore;
    final panelDelta =
        tester.getTopLeft(find.text('תוכן חלונית')).dy - panelTopBefore;
    expect(itemDelta, lessThan(0));
    expect(panelDelta, moreOrLessEquals(itemDelta, epsilon: 0.01));
  });

  testWidgets('תצוגת ריחוף צמודה לתפריט אינה זזה לפני הקיבוע', (tester) async {
    final hostContext = await pumpListHost(tester);

    final anchorPosition = tester.getCenter(find.text('פריט 3'));
    final anchor = OverlayScrollAnchor.capture(hostContext, anchorPosition);
    expect(anchor, isNotNull);

    showBesideItem(hostContext, scrollAnchor: anchor);
    await pumpPanel(tester);
    final panelTopBefore = tester.getTopLeft(find.text('תוכן חלונית')).dy;

    await tester.drag(find.byType(ListView), const Offset(0, -120));
    await tester.pumpAndSettle();

    expect(
      tester.getTopLeft(find.text('תוכן חלונית')).dy,
      moreOrLessEquals(panelTopBefore, epsilon: 0.01),
      reason:
          'כל עוד התפריט פתוח החלונית נשארת צמודה לפריט התפריט, '
          'ולא לתוכן הנגלל שמתחתיו',
    );
  });

  testWidgets('גלילה שמשליכה את שורת העוגן סוגרת את החלונית', (tester) async {
    final hostContext = await pumpListHost(tester);

    final anchorPosition = tester.getCenter(find.text('פריט 3'));
    final anchor = OverlayScrollAnchor.capture(hostContext, anchorPosition);

    showBesideItem(hostContext, scrollAnchor: anchor);
    await pumpPanel(tester);
    expect(find.text('תוכן חלונית'), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.text('תוכן חלונית')));
    await tester.pump();

    // גלילה רחוקה — פריט 3 מושלך מה-cache של הרשימה והעוגן מת.
    await tester.drag(find.byType(ListView), const Offset(0, -3000));
    await tester.pumpAndSettle();

    expect(find.text('תוכן חלונית'), findsNothing);
  });

  testWidgets('capture מחזיר null בנקודה ללא תוכן נגלל', (tester) async {
    late BuildContext hostContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              hostContext = context;
              return const Center(child: Text('סטטי'));
            },
          ),
        ),
      ),
    );

    final anchor = OverlayScrollAnchor.capture(
      hostContext,
      tester.getCenter(find.text('סטטי')),
    );
    expect(anchor, isNull);
  });
}

/// תוכן שגובהו קופץ בלחיצה — מדמה פרישת "…" בתוך חלונית מקובעת.
class GrowingPreviewContent extends StatefulWidget {
  const GrowingPreviewContent({super.key});

  @override
  State<GrowingPreviewContent> createState() => _GrowingPreviewContentState();
}

class _GrowingPreviewContentState extends State<GrowingPreviewContent> {
  bool _grown = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => setState(() => _grown = true),
      child: SizedBox(
        width: 200,
        height: _grown ? 300 : 40,
        child: const Text('תוכן גדל'),
      ),
    );
  }
}
