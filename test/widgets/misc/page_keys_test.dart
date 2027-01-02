import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/layout/tool_scaffold.dart';
import 'package:otzaria/widgets/misc/keyboard_dialog_navigation.dart';
import 'package:otzaria/widgets/misc/page_keys.dart';

import '../../helpers/key_chords.dart';

/// באפליקציה כל מסך יושב ב-PageView שאינו נגלל; הוא תופס את המקש לפני
/// ה-PrimaryScrollController, ובלעדיו הבדיקות עוברות גם כשהמקש מת.
Widget _app(Widget child) => MaterialApp(
  home: Scaffold(
    body: PageView(
      scrollDirection: Axis.vertical,
      physics: const NeverScrollableScrollPhysics(),
      children: [child],
    ),
  ),
);

Widget _rows(ScrollController controller, {double Function(int)? height}) =>
    ListView.builder(
      controller: controller,
      itemCount: 300,
      itemBuilder: (_, i) => SizedBox(
        height: height?.call(i) ?? 40,
        child: TextButton(onPressed: () {}, child: Text('שורה $i')),
      ),
    );

void main() {
  late ScrollController list;
  late FocusNode field;
  setUp(() {
    list = ScrollController();
    field = FocusNode();
  });
  tearDown(() {
    list.dispose();
    field.dispose();
  });

  Future<void> press(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyEvent(key);
    await t.pumpAndSettle();
  }

  Widget fieldAbove({int? maxLines = 1}) => Column(
    children: [
      TextField(focusNode: field, maxLines: maxLines),
      Expanded(child: _rows(list)),
    ],
  );

  testWidgets('דפדוף משדה חיפוש שמעל הרשימה, והמיקוד נשאר בשדה', (t) async {
    await t.pumpWidget(_app(PageKeysRegion(child: fieldAbove())));
    field.requestFocus();
    await t.pump();
    await press(t, LogicalKeyboardKey.pageDown);
    final page = list.offset;
    expect(page, greaterThan(300));
    expect(field.hasPrimaryFocus, isTrue);
    await press(t, LogicalKeyboardKey.pageDown);
    expect(list.offset, closeTo(page * 2, 1));
    await press(t, LogicalKeyboardKey.end);
    expect(list.offset, closeTo(page * 2, 1), reason: 'End שייך לסמן בשדה');
    await press(t, LogicalKeyboardKey.pageUp);
    await press(t, LogicalKeyboardKey.pageUp);
    expect(list.offset, 0);
  });

  testWidgets('שדה רב־שורתי מקבל את כל המקשים', (t) async {
    await t.pumpWidget(_app(PageKeysRegion(child: fieldAbove(maxLines: 3))));
    field.requestFocus();
    await t.pump();
    for (final key in [
      LogicalKeyboardKey.pageDown,
      LogicalKeyboardKey.home,
      LogicalKeyboardKey.end,
    ]) {
      await press(t, key);
      expect(list.offset, 0, reason: key.debugName);
    }
  });

  testWidgets('End מגיע לשורה האחרונה ברשימה עצלה בגבהים שונים, ו-Home חוזר', (
    t,
  ) async {
    await t.pumpWidget(
      _app(
        PageKeysRegion(
          child: _rows(list, height: (i) => i < 20 ? 30 : 30.0 + i),
        ),
      ),
    );
    Focus.of(t.element(find.text('שורה 1'))).requestFocus();
    await t.pump();
    await press(t, LogicalKeyboardKey.end);
    expect(find.text('שורה 299'), findsOneWidget);
    expect(list.position.extentAfter, lessThan(1));
    await press(t, LogicalKeyboardKey.home);
    expect(list.offset, 0);
  });

  testWidgets('צירוף עם Ctrl, Shift, Alt או Meta אינו נבלע', (t) async {
    await t.pumpWidget(_app(PageKeysRegion(child: _rows(list))));
    Focus.of(t.element(find.text('שורה 1'))).requestFocus();
    await t.pump();
    final passed = <KeyEvent>[];
    final region = t.element(find.byType(PageKeysRegion));
    for (final modifier in [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.altLeft,
      null,
      LogicalKeyboardKey.metaLeft,
    ]) {
      modifier == null
          ? holdAltGraph(true)
          : await t.sendKeyDownEvent(modifier);
      for (final (logical, physical) in [
        (LogicalKeyboardKey.home, PhysicalKeyboardKey.home),
        (LogicalKeyboardKey.pageDown, PhysicalKeyboardKey.pageDown),
      ]) {
        final event = KeyDownEvent(
          logicalKey: logical,
          physicalKey: physical,
          timeStamp: Duration.zero,
        );
        if (handlePageKeys(region, event) == KeyEventResult.ignored) {
          passed.add(event);
        }
      }
      modifier == null ? holdAltGraph(false) : await t.sendKeyUpEvent(modifier);
    }
    expect(passed, hasLength(10));
  });

  testWidgets('הרשימה שבה המיקוד קודמת לרשימה הגבוהה יותר', (t) async {
    final short = ScrollController();
    addTearDown(short.dispose);
    await t.pumpWidget(
      _app(
        PageKeysRegion(
          child: Column(
            children: [
              Expanded(flex: 3, child: _rows(list)),
              Expanded(
                child: ListView(
                  controller: short,
                  children: [
                    for (var i = 0; i < 50; i++)
                      TextButton(onPressed: () {}, child: Text('קצרה $i')),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    Focus.of(t.element(find.text('קצרה 0'))).requestFocus();
    await t.pump();
    await press(t, LogicalKeyboardKey.pageDown);
    expect(short.offset, greaterThan(0));
    expect(list.offset, 0);
  });

  testWidgets('חלונית צד: Page Down מהשדה, ו-End משורה אינו מגיע לספר', (
    t,
  ) async {
    t.view.physicalSize = const Size(1400, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final leaked = <LogicalKeyboardKey>[];
    await t.pumpWidget(
      _app(
        Focus(
          canRequestFocus: false,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent) leaked.add(event.logicalKey);
            return KeyEventResult.ignored;
          },
          child: AdaptiveSidePane(
            isOpen: true,
            alignment: AlignmentDirectional.centerEnd,
            onClose: () {},
            paneContent: Material(child: fieldAbove()),
            mainContent: const SizedBox.expand(),
          ),
        ),
      ),
    );
    field.requestFocus();
    await t.pump();
    await press(t, LogicalKeyboardKey.pageDown);
    expect(list.offset, greaterThan(0));
    Focus.of(t.element(find.textContaining('שורה').first)).requestFocus();
    await t.pump();
    await press(t, LogicalKeyboardKey.end);
    expect(list.position.extentAfter, lessThan(1));
    await press(t, LogicalKeyboardKey.home);
    expect(list.offset, 0);
    expect(leaked, isEmpty);
    // Ctrl+End נשאר לספר.
    await t.sendKeyChord(LogicalKeyboardKey.end, const [
      LogicalKeyboardKey.controlLeft,
    ]);
    expect(leaked, contains(LogicalKeyboardKey.end));
  });

  testWidgets('כלי: Page Down מגוללת את התוצאות כשהמיקוד בשדה', (t) async {
    await t.pumpWidget(
      _app(
        ToolScaffold(
          topBar: TextField(focusNode: field),
          body: _rows(list),
        ),
      ),
    );
    field.requestFocus();
    await t.pump();
    await press(t, LogicalKeyboardKey.pageDown);
    expect(list.offset, greaterThan(0));
  });

  for (final inField in [false, true]) {
    testWidgets(
      'דיאלוג ${inField ? 'עם שדה ממוקד' : 'בלי רכיב ממוקד'}: דפדוף בלי Tab',
      (t) async {
        await t.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => DialogKeyboardNavigator(
                    child: Dialog(child: fieldAbove()),
                  ),
                ),
                child: const Text('פתח'),
              ),
            ),
          ),
        );
        await t.tap(find.text('פתח'));
        await t.pumpAndSettle();
        if (inField) field.requestFocus();
        await t.pump();
        await press(t, LogicalKeyboardKey.pageDown);
        expect(list.offset, greaterThan(0));
        if (inField) return;
        await press(t, LogicalKeyboardKey.end);
        expect(list.position.extentAfter, lessThan(1));
      },
    );
  }

  testWidgets('חץ למטה ולמעלה גוללים שורה רק כשהמיקוד על המסך עצמו', (t) async {
    final screen = FocusNode();
    addTearDown(screen.dispose);
    await t.pumpWidget(
      _app(
        Focus(
          focusNode: screen,
          onKeyEvent: handleLineKeys,
          child: _rows(list),
        ),
      ),
    );
    screen.requestFocus();
    await t.pump();
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(list.offset, 50);
    await press(t, LogicalKeyboardKey.arrowUp);
    expect(list.offset, 0);
    expect(
      await t.sendKeyChord(LogicalKeyboardKey.arrowDown, const [
        LogicalKeyboardKey.altLeft,
      ]),
      isFalse,
    );
    Focus.of(t.element(find.text('שורה 1'))).requestFocus();
    await t.pump();
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(list.offset, 0);
    expect(screen.hasPrimaryFocus, isFalse);
  });
}
