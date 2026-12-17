// issue #7657: בכרטיס עם שני זמנים זה לצד זה (עלות השחר 72/90 דק')
// ספרות השעה צריכות לשבת על אותו ציר של הכותרת המשנית שמעליהן. סימן
// השניות (`.`/`:`) שבסוף השעה לא אמור להזיז את הספרות מהמרכז.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_times_panel.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;

const _lri = '\u2066';
const _pdi = '\u2069';

Future<void> _pumpPanel(
  WidgetTester tester, {
  required double width,
  required Map<String, String> times,
  bool twelveHourClock = false,
}) async {
  final state = CalendarState.initial().copyWith(
    selectedGregorianDate: DateTime(2026, 12, 17),
    enabledZmanim: times.keys.toSet(),
    dailyTimes: times,
    twelveHourClock: twelveHourClock,
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: AppThemeData.light(
        AppThemeData.createColorScheme(
          AppSeedColors.defaultLight,
          Brightness.light,
        ),
        compactMenuMode: false,
      ),
      home: Scaffold(
        body: Directionality(
          textDirection: TextDirection.rtl,
          child: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: width,
              child: CalendarTimesPanel(
                state: state,
                onOpenCalendarCalculationPage: (_) async {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// מרכז האופקי (גלובלי) של התווים [start]..[end] בפסקה שהטקסט שלה מכיל
/// [needle].
double _glyphCenterX(
  WidgetTester tester,
  String needle, [
  int? start,
  int? end,
]) {
  final paragraph = tester
      .renderObjectList<RenderParagraph>(find.byType(RichText))
      .singleWhere((p) => p.text.toPlainText().contains(needle));
  final plain = paragraph.text.toPlainText();
  final from = start ?? plain.indexOf(needle);
  final to = end ?? from + needle.length;
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: from, extentOffset: to),
  );
  final left = boxes.map((b) => b.left).reduce((a, b) => a < b ? a : b);
  final right = boxes.map((b) => b.right).reduce((a, b) => a > b ? a : b);
  final topLeft = paragraph.localToGlobal(Offset(left, 0));
  final topRight = paragraph.localToGlobal(Offset(right, 0));
  return (topLeft.dx + topRight.dx) / 2;
}

void main() {
  setUpAll(tz_data.initializeTimeZones);

  for (final width in [300.0, 420.0, 640.0]) {
    testWidgets('ספרות השעה ממורכזות מתחת לכותרת המשנית (רוחב $width)', (
      tester,
    ) async {
      await _pumpPanel(
        tester,
        width: width,
        times: const {
          // נקודותיים: שניות 30–59; נקודה: 0–29
          'alos72Degrees': '${_lri}05:13:$_pdi',
          'alos90Degrees': '${_lri}04:56.$_pdi',
        },
      );

      for (final (label, digits) in [
        ('72 דק׳ (מעלות)', '05:13'),
        ('90 דק׳ (מעלות)', '04:56'),
      ]) {
        final labelX = _glyphCenterX(tester, label);
        final digitsX = _glyphCenterX(tester, digits);
        expect(
          digitsX,
          closeTo(labelX, 0.5),
          reason: '$digits לא על הציר של "$label" (רוחב $width)',
        );
      }
    });
  }
  // סימן השניות מאוזן רק כשכל הטקסט הוא שעה. בתווית לילה עברית
  // (קידוש לבנה) השעה בסוף טקסט עברי, ועותק שקוף היה מזיז את כל התווית
  // מהמרכז.
  testWidgets('תווית לילה עברית נשארת בלי עותק שקוף של סימן השניות', (
    tester,
  ) async {
    const label = 'ליל שני ה\' לחודש ${_lri}20:15.$_pdi';
    await _pumpPanel(
      tester,
      width: 420,
      times: const {'tchilasKidushLevana3': label},
    );

    final paragraph = tester
        .renderObjectList<RenderParagraph>(find.byType(RichText))
        .singleWhere((p) => p.text.toPlainText().contains('20:15'));
    expect(paragraph.text.toPlainText(), label);
  });
}
