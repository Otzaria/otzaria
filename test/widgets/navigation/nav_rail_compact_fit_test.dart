import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';
import 'package:otzaria/widgets/navigation/nav_rail_column.dart';
import 'package:otzaria/widgets/navigation/nav_rail_item.dart';

import '../../support/golden_fonts.dart';

const _names = ['ספרייה', 'איתור', 'עיון', 'חיפוש', 'כלים', 'הרחבות'];

/// הגובה שנשאר לעמודה בחלון של 440, מתחת לשורת הכותרת.
const _shortRail = 402.0;

/// עמודת הניווט עם תוויות בחלון נמוך: האייקונים באמצע העמודה, ו"הגדרות"
/// נראה שלם.
void main() {
  setUpAll(loadGoldenFonts);

  late List<String> taps;
  setUp(() => taps = []);

  Widget rail({
    required double height,
    bool compact = true,
    bool touch = false,
    double textScale = 1,
    List<String> names = _names,
  }) {
    NavRailItem item(String label) => NavRailItem(
      icon: FluentIcons.book_24_regular,
      label: label,
      isSelected: label == 'עיון',
      compact: compact,
      onTap: () => taps.add(label),
    );
    return MaterialApp(
      theme:
          AppThemeData.light(
            ColorScheme.fromSeed(seedColor: Colors.brown),
            compactMenuMode: compact,
          ).copyWith(
            materialTapTargetSize: touch
                ? MaterialTapTargetSize.padded
                : MaterialTapTargetSize.shrinkWrap,
          ),
      scrollBehavior: const EdgeScrollbarBehavior.right(),
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        minScaleFactor: textScale,
        maxScaleFactor: textScale,
        child: child!,
      ),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Align(
          alignment: Alignment.topRight,
          child: SizedBox(
            width: compact ? NavRailItem.compactWidth : NavRailItem.width,
            height: height,
            child: NavRailColumn(
              items: [for (final name in names) item(name)],
              bottomItem: item('הגדרות'),
            ),
          ),
        ),
      ),
    );
  }

  Finder itemOf(String label) => find.widgetWithText(NavRailItem, label);

  double maxScroll(WidgetTester tester) =>
      Scrollable.of(tester.element(itemOf('ספרייה'))).position.maxScrollExtent;

  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  testWidgets('במצומצם כל שבעת הפריטים נכנסים בחלון של 440', (tester) async {
    await tester.pumpWidget(rail(height: _shortRail));
    await tester.pumpAndSettle();
    expect(maxScroll(tester), 0);
    expect(tester.getRect(itemOf('הגדרות')).bottom, _shortRail);
  }, variant: windows);

  testWidgets('במצומצם התווית קרובה לאייקון שלה יותר מלפריט הבא', (
    tester,
  ) async {
    await tester.pumpWidget(rail(height: _shortRail));
    await tester.pumpAndSettle();
    Rect icon(String label) => tester.getRect(
      find.descendant(of: itemOf(label), matching: find.byType(RtlIcon)),
    );
    final label = tester.getRect(find.text('עיון'));
    expect(
      label.top - icon('עיון').bottom,
      lessThan(icon('חיפוש').top - label.bottom),
    );
  }, variant: windows);

  for (final (compact, names) in [
    (true, [..._names, 'לוח', 'הערות', 'גימטריה']),
    (false, _names),
  ]) {
    final mode = compact ? 'מצומצם' : 'רגיל';
    testWidgets('$mode, כשיש מה לגלול: האייקונים באמצע, "הגדרות" שלם', (
      tester,
    ) async {
      await tester.pumpWidget(
        rail(height: _shortRail, compact: compact, names: names),
      );
      await tester.pumpAndSettle();
      expect(maxScroll(tester), greaterThan(0));
      final column = tester.getRect(find.byType(NavRailColumn));
      for (final name in ['ספרייה', 'הגדרות']) {
        final button = tester.getRect(
          find.descendant(of: itemOf(name), matching: find.byType(IconButton)),
        );
        expect(button.center.dx, column.center.dx, reason: name);
      }
      final settings = tester.getRect(itemOf('הגדרות'));
      expect(settings.bottom, column.bottom);
      expect(itemOf('הגדרות').hitTestable(), findsOneWidget);
    }, variant: windows);
  }

  testWidgets('נמוך מדי לפריט מקובע (מקלדת וירטואלית): הכול גולל', (
    tester,
  ) async {
    for (final height in [40.0, 120.0, 199.0]) {
      await tester.pumpWidget(rail(height: height, textScale: 2));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'גובה $height');
      await tester.ensureVisible(itemOf('הגדרות'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('הגדלת טקסט 2 מעל הסף: בלי חריגה', (tester) async {
    await tester.pumpWidget(rail(height: 200, textScale: 2));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  // "אוטומטי" מחליף צפיפות כשהחלון יורד מגובה 480, גם בזמן ניווט במקלדת.
  testWidgets('החלפת צפיפות שומרת את המיקוד על כל פריט', (tester) async {
    for (final name in ['לוח', 'הגדרות']) {
      taps.clear();
      final names = [..._names, 'לוח'];
      await tester.pumpWidget(rail(height: 700, compact: false, names: names));
      await tester.pumpAndSettle();
      final button = find.descendant(
        of: itemOf(name),
        matching: find.byType(IconButton),
      );
      Focus.of(
        tester.element(
          find.descendant(of: button, matching: find.byType(RtlIcon)),
        ),
      ).requestFocus();
      await tester.pumpAndSettle();
      final focused = primaryFocus;
      // גם הגובה 150 שבו "הגדרות" כבר לא מקובע.
      for (final (compact, height) in [
        (true, _shortRail),
        (true, 150.0),
        (false, 700.0),
      ]) {
        await tester.pumpWidget(
          rail(height: height, compact: compact, names: names),
        );
        await tester.pumpAndSettle();
        expect(primaryFocus, same(focused), reason: '$name, $height');
        expect(focused!.context, isNotNull);
        expect(
          find
              .descendant(
                of: button,
                matching: find.byElementPredicate((e) => e == focused.context),
              )
              .evaluate(),
          isNotEmpty,
          reason: '$name, $height',
        );
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(taps, [name]);
    }
  }, variant: windows);

  // החלון נשאר 440, והפריטים מתכווצים: הגלילה נשארת, והפריט הממוקד לא.
  testWidgets('החלפת צפיפות או גובה משאירה את הפריט הממוקד בתצוגה', (
    tester,
  ) async {
    final names = [..._names, 'לוח', 'הערות', 'גימטריה', 'מידות', 'ביאורים'];
    final states = [
      (false, _shortRail),
      (true, _shortRail),
      (false, 700.0),
      (true, 320.0),
      (false, 250.0),
    ];
    for (final from in states) {
      for (final to in states) {
        for (final name in names) {
          await tester.pumpWidget(
            rail(height: from.$2, compact: from.$1, names: names),
          );
          await tester.pumpAndSettle();
          final button = find.descendant(
            of: itemOf(name),
            matching: find.byType(IconButton),
          );
          await tester.ensureVisible(button);
          Focus.of(
            tester.element(
              find.descendant(of: button, matching: find.byType(RtlIcon)),
            ),
          ).requestFocus();
          await tester.pumpAndSettle();
          await tester.pumpWidget(
            rail(height: to.$2, compact: to.$1, names: names),
          );
          await tester.pumpAndSettle();
          final reason = '$name, $from -> $to';
          final view = tester.getRect(find.byType(SingleChildScrollView));
          expect(
            view.inflate(0.5).expandToInclude(tester.getRect(button)),
            view.inflate(0.5),
            reason: reason,
          );
          expect(button.hitTestable(), findsOneWidget, reason: reason);
        }
      }
    }
  }, variant: windows);

  testWidgets('במצומצם כל הפריט לחיץ, ובמגע הוא 48 לפחות', (tester) async {
    await tester.pumpWidget(rail(height: 600, touch: true));
    await tester.pumpAndSettle();
    final size = tester.getSize(itemOf('כלים'));
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
    await tester.tap(find.text('כלים'));
    await tester.tap(
      find.descendant(of: itemOf('חיפוש'), matching: find.byType(IconButton)),
    );
    expect(taps, ['כלים', 'חיפוש']);
  });
}
