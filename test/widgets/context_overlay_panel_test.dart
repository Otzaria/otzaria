import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/layout/context_overlay_panel.dart';
import 'package:otzaria/widgets/layout/floating_panel.dart';
import 'package:otzaria/widgets/layout/resizable_drag_handle.dart';
import 'package:otzaria/widgets/layout/side_pane_specs.dart';

class _OverlayHarness extends StatefulWidget {
  final bool deferChildBuildOnOpen;
  final bool preserveChildStateOnClose;

  const _OverlayHarness({
    super.key,
    required this.deferChildBuildOnOpen,
    required this.preserveChildStateOnClose,
  });

  @override
  State<_OverlayHarness> createState() => _OverlayHarnessState();
}

class _OverlayHarnessState extends State<_OverlayHarness> {
  bool _isOpen = false;

  void open() {
    setState(() {
      _isOpen = true;
    });
  }

  void close() {
    setState(() {
      _isOpen = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Stack(
            children: [
              const SizedBox.expand(),
              ContextOverlayPanel(
                isOpen: _isOpen,
                onClose: close,
                deferChildBuildOnOpen: widget.deferChildBuildOnOpen,
                preserveChildStateOnClose: widget.preserveChildStateOnClose,
                child: const Text(
                  'תוכן הפאנל',
                  textDirection: TextDirection.rtl,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void main() {
  testWidgets(
    'דוחה את בניית התוכן לפריים הבא כאשר deferChildBuildOnOpen פעיל',
    (tester) async {
      final key = GlobalKey<_OverlayHarnessState>();

      await tester.pumpWidget(
        _OverlayHarness(
          key: key,
          deferChildBuildOnOpen: true,
          preserveChildStateOnClose: false,
        ),
      );

      key.currentState!.open();
      await tester.pump();

      expect(find.text('תוכן הפאנל'), findsNothing);

      await tester.pump();

      expect(find.text('תוכן הפאנל'), findsOneWidget);
    },
  );

  testWidgets('שומר את התוכן אחרי סגירה כאשר preserveChildStateOnClose פעיל', (
    tester,
  ) async {
    final key = GlobalKey<_OverlayHarnessState>();

    await tester.pumpWidget(
      _OverlayHarness(
        key: key,
        deferChildBuildOnOpen: true,
        preserveChildStateOnClose: true,
      ),
    );

    key.currentState!.open();
    await tester.pump();
    await tester.pump();

    expect(find.text('תוכן הפאנל'), findsOneWidget);

    key.currentState!.close();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('תוכן הפאנל'), findsOneWidget);
  });

  group('ContextOverlayPanel — מיקום Scrollbar בתוך ה-padding הקיים', () {
    Widget buildPanel({
      bool scrollable = false,
      String? title,
      Widget child = const SizedBox.shrink(),
    }) {
      return MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Stack(
              children: [
                const SizedBox.expand(),
                ContextOverlayPanel(
                  isOpen: true,
                  onClose: () {},
                  scrollable: scrollable,
                  title: title,
                  child: child,
                ),
              ],
            ),
          ),
        ),
      );
    }

    testWidgets(
      'scrollable=true — התוכן מוצב ב-16px מקצה ה-Scrollbar, ללא חפיפה',
      (tester) async {
        const childKey = Key('panel-content');
        await tester.pumpWidget(
          buildPanel(
            scrollable: true,
            child: const SizedBox(key: childKey, height: 10),
          ),
        );
        await tester.pump();

        final scrollbarRect = tester.getRect(find.byType(Scrollbar));
        final contentRect = tester.getRect(find.byKey(childKey));

        expect(
          contentRect.left - scrollbarRect.left,
          closeTo(16.0, 0.5),
          reason: 'המרחק מקצה ה-Scrollbar לתוכן הוא 16px — הScrollbar לא חופף לתוכן',
        );
      },
    );

    testWidgets(
      'scrollable=false (ברירת מחדל) — אין Scrollbar ואין SingleChildScrollView',
      (tester) async {
        await tester.pumpWidget(buildPanel(scrollable: false));
        await tester.pump();

        expect(find.byType(Scrollbar), findsNothing);
        expect(find.byType(SingleChildScrollView), findsNothing);
      },
    );

    testWidgets('scrollable=true עם title — הכותרת מוצגת מעל התוכן הגלילה', (
      tester,
    ) async {
      const childKey = Key('panel-content-titled');
      await tester.pumpWidget(
        buildPanel(
          scrollable: true,
          title: 'כותרת הפאנל',
          child: const SizedBox(key: childKey, height: 10),
        ),
      );
      await tester.pump();

      expect(
        find.text('כותרת הפאנל'),
        findsOneWidget,
        reason: 'הכותרת חייבת להיות מוצגת',
      );
      expect(
        find.byType(Scrollbar),
        findsOneWidget,
        reason: 'Scrollbar חייב להיות קיים גם כשיש כותרת',
      );

      final titleRect = tester.getRect(find.text('כותרת הפאנל'));
      final contentRect = tester.getRect(find.byKey(childKey));

      expect(
        titleRect.bottom,
        lessThan(contentRect.top),
        reason: 'הכותרת נמצאת מעל אזור הגלילה',
      );
    });
  });

  group('ContextOverlayPanel — צד פס הגלילה מול ידית הגרירה', () {
    Widget buildAligned(AlignmentDirectional alignment) {
      return MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Stack(
              children: [
                const SizedBox.expand(),
                ContextOverlayPanel(
                  isOpen: true,
                  onClose: () {},
                  scrollable: true,
                  alignment: alignment,
                  child: const Text('תוכן', textDirection: TextDirection.rtl),
                ),
              ],
            ),
          ),
        ),
      );
    }

    testWidgets('פאנל מימין (centerStart) — פס גלילה יחיד בצד ימין, תוכן RTL', (
      tester,
    ) async {
      await tester.pumpWidget(buildAligned(AlignmentDirectional.centerStart));
      await tester.pump();

      expect(
        find.byType(Scrollbar),
        findsOneWidget,
        reason: 'פס גלילה יחיד בלבד — האוטומטי מבוטל דרך ScrollConfiguration',
      );

      expect(
        tester.widget<Scrollbar>(find.byType(Scrollbar)).scrollbarOrientation,
        ScrollbarOrientation.right,
        reason: 'הפס בקצה ימין, הרחק מהידית',
      );

      final contentContext = tester.element(find.byType(SingleChildScrollView));
      expect(
        Directionality.of(contentContext),
        TextDirection.rtl,
        reason: 'התוכן נשאר RTL למרות היפוך כיוון ה-Scrollbar',
      );
    });

    testWidgets('פאנל משמאל (centerEnd) — פס גלילה נשאר בצד שמאל (RTL)', (
      tester,
    ) async {
      await tester.pumpWidget(buildAligned(AlignmentDirectional.centerEnd));
      await tester.pump();

      expect(find.byType(Scrollbar), findsOneWidget);

      expect(
        tester.widget<Scrollbar>(find.byType(Scrollbar)).scrollbarOrientation,
        ScrollbarOrientation.left,
        reason: 'משמאל הידית בקצה ימין — פס הגלילה בשמאל, חריג מתועד',
      );
    });
  });

  group('ContextOverlayPanel — כפתור סגירה (X)', () {
    testWidgets('הכפתור מוצג כשיש title ולחיצה עליו קוראת ל-onClose', (
      tester,
    ) async {
      var closed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: Stack(
                children: [
                  const SizedBox.expand(),
                  ContextOverlayPanel(
                    isOpen: true,
                    onClose: () => closed = true,
                    title: 'כותרת',
                    child: const Text('תוכן'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byTooltip('סגור'), findsOneWidget);

      await tester.tap(find.byTooltip('סגור'));
      await tester.pump();

      expect(closed, isTrue);
    });

    testWidgets('כותרת ארוכה לא עולה על כפתור הסגירה (#7151)', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: Stack(
                children: [
                  const SizedBox.expand(),
                  ContextOverlayPanel(
                    isOpen: true,
                    onClose: () {},
                    title: 'הגדרות תצוגת הספרים הגדרות תצוגת הספרים',
                    child: const Text('תוכן'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final titleRect = tester.getRect(
        find.text('הגדרות תצוגת הספרים הגדרות תצוגת הספרים'),
      );
      final buttonRect = tester.getRect(find.byTooltip('סגור'));
      expect(titleRect.overlaps(buttonRect), isFalse);
    });
  });

  group('ContextOverlayPanel — שוליים בחלון צר', () {
    Widget buildSizedPanel({required double containerWidth}) {
      return MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: containerWidth,
                height: 600,
                child: Stack(
                  children: [
                    const SizedBox.expand(),
                    ContextOverlayPanel(
                      isOpen: true,
                      onClose: () {},
                      width: 520,
                      child: const Text('תוכן'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('ברירת המחדל: SidePaneSpecs.overlayPanelWidth (350)', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Stack(
            children: [
              const SizedBox.expand(),
              ContextOverlayPanel(
                isOpen: true,
                onClose: () {},
                child: const Text('תוכן'),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(SidePaneSpecs.overlayPanelWidth, 350);
      expect(tester.getSize(find.byType(FloatingPanel)).width, 350);
    });

    testWidgets('הרוחב מצומצם לרוחב החלון ונשמרים שוליים משני הצדדים', (
      tester,
    ) async {
      await tester.pumpWidget(buildSizedPanel(containerWidth: 300));
      await tester.pumpAndSettle();

      final containerRect = tester.getRect(find.byType(ContextOverlayPanel));
      final panelRect = tester.getRect(find.byType(FloatingPanel));

      // 300 - 10*2 = 280 → הרוחב מצומצם לרוחב הזמין פחות השוליים
      expect(panelRect.width, closeTo(280, 0.5));
      expect(panelRect.left - containerRect.left, closeTo(10, 0.5));
      expect(containerRect.right - panelRect.right, closeTo(10, 0.5));
    });

    testWidgets('גרירה בחלון צר מ-minWidth לא זורקת (טווח clamp חוקי)', (
      tester,
    ) async {
      // רוחב זמין 180 (< minWidth 200) — הטווח היה מתהפך לולא effectiveDragMax
      await tester.pumpWidget(buildSizedPanel(containerWidth: 180));
      await tester.pumpAndSettle();

      await tester.drag(find.byType(ResizableDragHandle), const Offset(-30, 0));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });

  group('ContextOverlayPanel — ESC סוגר את הפאנל', () {
    late int closeCount;
    late int outerEscapeCount;
    late FocusNode contentFocusNode;

    setUp(() {
      closeCount = 0;
      outerEscapeCount = 0;
      contentFocusNode = FocusNode(debugLabel: 'underlying-content');
    });

    tearDown(() => contentFocusNode.dispose());

    // ה-Focus החיצוני מדמה את מטפלי ה-ESC של המסך (ניקוי הדגשה, מסך מלא).
    Widget buildHarness({
      bool panelVisible = true,
      bool isOpen = true,
      Widget panelChild = const TextField(),
    }) {
      return MaterialApp(
        home: Focus(
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape) {
              outerEscapeCount++;
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Scaffold(
            body: Stack(
              children: [
                Focus(
                  focusNode: contentFocusNode,
                  child: const SizedBox.expand(),
                ),
                Offstage(
                  offstage: !panelVisible,
                  child: ContextOverlayPanel(
                    isOpen: isOpen,
                    onClose: () => closeCount++,
                    child: panelChild,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    testWidgets('פוקוס בתוכן שמתחת — ESC סוגר את הפאנל ונבלע', (tester) async {
      await tester.pumpWidget(buildHarness());
      contentFocusNode.requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);

      expect(closeCount, 1);
      expect(outerEscapeCount, 0);
    });

    testWidgets('פוקוס בשדה בתוך הפאנל — ESC סוגר פעם אחת', (tester) async {
      await tester.pumpWidget(buildHarness());
      await tester.tap(find.byType(TextField));
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);

      expect(closeCount, 1);
      expect(outerEscapeCount, 0);
    });

    testWidgets('סגירה מחזירה את הפוקוס לתוכן שממנו הפאנל נפתח', (
      tester,
    ) async {
      await tester.pumpWidget(buildHarness(isOpen: false));
      contentFocusNode.requestFocus();
      await tester.pump();
      await tester.pumpWidget(buildHarness());
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(contentFocusNode.hasFocus, isFalse);

      await tester.pumpWidget(buildHarness(isOpen: false));
      await tester.pump();
      expect(contentFocusNode.hasPrimaryFocus, isTrue);
    });

    // פאנל החיפוש מחזיק FocusScope משלו.
    testWidgets('סגירה לא מחזירה פוקוס לשדה שמחוץ לפאנל', (tester) async {
      final outer = FocusNode();
      addTearDown(outer.dispose);
      Widget host(bool isOpen) => MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              TextField(focusNode: outer),
              ContextOverlayPanel(
                isOpen: isOpen,
                onClose: () {},
                child: const FocusScope(
                  child: TextField(key: ValueKey('panel'), autofocus: true),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpWidget(host(false));
      outer.requestFocus();
      await tester.pump();
      await tester.pumpWidget(host(true));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('panel')));
      await tester.pumpAndSettle();
      expect(outer.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isTrue);

      await tester.pumpWidget(host(false));
      await tester.pumpAndSettle();
      expect(outer.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('בחירה בפאנל שמחליפה את התוכן לא ממקדת את התוכן שהוסתר', (
      tester,
    ) async {
      Widget host({required bool isOpen, required bool hidden}) => MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              ExcludeFocus(
                excluding: hidden,
                child: Focus(
                  focusNode: contentFocusNode,
                  child: const SizedBox.expand(),
                ),
              ),
              ContextOverlayPanel(
                isOpen: isOpen,
                onClose: () {},
                child: const TextField(),
              ),
            ],
          ),
        ),
      );
      await tester.pumpWidget(host(isOpen: false, hidden: false));
      contentFocusNode.requestFocus();
      await tester.pump();
      await tester.pumpWidget(host(isOpen: true, hidden: false));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField));
      await tester.pump();
      var focused = false;
      contentFocusNode.addListener(
        () => focused = focused || contentFocusNode.hasFocus,
      );
      await tester.pumpWidget(host(isOpen: false, hidden: true));
      await tester.pumpAndSettle();
      expect(focused, isFalse);
    });

    testWidgets('תוכן שמטפל ב-ESC בעצמו — אין סגירה כפולה', (tester) async {
      var innerCount = 0;
      await tester.pumpWidget(
        buildHarness(
          panelChild: Focus(
            autofocus: true,
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.escape) {
                innerCount++;
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: const SizedBox(width: 10, height: 10),
          ),
        ),
      );
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);

      expect(innerCount, 1);
      expect(closeCount, 0);
    });

    testWidgets('דיאלוג מעל הפאנל — ESC סוגר את הדיאלוג בלבד', (tester) async {
      await tester.pumpWidget(buildHarness());
      contentFocusNode.requestFocus();
      await tester.pump();
      showDialog<void>(
        context: tester.element(find.byType(TextField)),
        builder: (_) => const AlertDialog(content: Text('דיאלוג')),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.text('דיאלוג'), findsNothing);
      expect(closeCount, 0);
    });

    testWidgets('פאנל פתוח שאינו מוצג — ESC אינו נבלע', (tester) async {
      await tester.pumpWidget(buildHarness(panelVisible: false));
      contentFocusNode.requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);

      expect(closeCount, 0);
      expect(outerEscapeCount, 1);
    });
  });

  group('ContextOverlayPanel — מעבר Tab כשהפאנל סגור', () {
    late FocusNode before;
    late FocusNode after;
    late FocusNode field;

    setUp(() {
      before = FocusNode(debugLabel: 'before');
      after = FocusNode(debugLabel: 'after');
      field = FocusNode(debugLabel: 'panel-field');
    });
    tearDown(() {
      before.dispose();
      after.dispose();
      field.dispose();
    });

    Widget host({required bool isOpen, bool preserve = true}) => MaterialApp(
      home: Scaffold(
        body: Stack(
          children: [
            Column(
              children: [
                TextButton(
                  focusNode: before,
                  onPressed: () {},
                  child: const Text('לפני'),
                ),
                TextButton(
                  focusNode: after,
                  onPressed: () {},
                  child: const Text('אחרי'),
                ),
              ],
            ),
            ContextOverlayPanel(
              isOpen: isOpen,
              onClose: () {},
              preserveChildStateOnClose: preserve,
              child: Column(
                children: [
                  TextField(focusNode: field),
                  TextButton(onPressed: () {}, child: const Text('פעולה')),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    /// סבב שלם של Tab או Shift+Tab; מחזיר את הצמתים שקיבלו פוקוס.
    Future<Set<FocusNode>> loop(
      WidgetTester tester, {
      bool backwards = false,
    }) async {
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

    for (final settled in [true, false]) {
      testWidgets(
        settled
            ? 'סבב Tab ו-Shift+Tab אחרי הסגירה מדלג על התוכן השמור'
            : 'Tab בזמן אנימציית הסגירה מדלג על התוכן',
        (tester) async {
          await tester.pumpWidget(host(isOpen: true, preserve: settled));
          await tester.pumpAndSettle();
          field.requestFocus();
          await tester.pump();
          await tester.enterText(find.byType(TextField), 'נשמר');

          await tester.pumpWidget(host(isOpen: false, preserve: settled));
          if (settled) {
            await tester.pumpAndSettle();
          } else {
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(find.text('נשמר'), findsOneWidget);
          expect(field.hasFocus, isFalse);

          expect(await loop(tester), {before, after});
          expect(await loop(tester, backwards: true), {before, after});
          await tester.pumpAndSettle();
        },
      );
    }

    testWidgets('פתיחה חוזרת מחזירה את התוכן השמור למעבר Tab', (tester) async {
      await tester.pumpWidget(host(isOpen: true));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'נשמר');
      await tester.pumpWidget(host(isOpen: false));
      await tester.pumpAndSettle();
      await tester.pumpWidget(host(isOpen: true));
      await tester.pumpAndSettle();

      expect(find.text('נשמר'), findsOneWidget);
      expect(await loop(tester), containsAll([before, after, field]));
      field.requestFocus();
      await tester.pump();
      expect(field.hasPrimaryFocus, isTrue);
    });
  });
}
