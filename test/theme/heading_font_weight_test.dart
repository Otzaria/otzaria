import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:otzaria/library/view/book_versions_dialog.dart';
import 'package:otzaria/models/book_version.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

/// גופנים שהבולד שלהם הוא אותו ציור אות (מעובה או ציר wght) — הכותרת
/// אצלם נשארת מודגשת.
const _sameFaceFonts = [
  'TaameyDavidCLM',
  'KeterYG',
  'Shofar',
  'Tinos',
  'NotoRashiHebrew',
  'Rubik',
  'NotoSerifHebrew',
];

Widget _wrap(Widget child, {ThemeData? theme}) {
  return MaterialApp(
    theme: theme,
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(body: child),
    ),
  );
}

RichText _findHeading(WidgetTester tester, String text) {
  return tester
      .widgetList<RichText>(find.byType(RichText))
      .firstWhere((w) => w.text.toPlainText().contains(text));
}

void main() {
  group('AppFonts.headingFontWeightOverride', () {
    test('מחזיר 400 לכותרת בגופן עם face בולד נפרד', () {
      for (final tag in AppFonts.headingTags) {
        expect(
          AppFonts.headingFontWeightOverride(tag, 'FrankRuhlCLM'),
          '400',
          reason: tag,
        );
      }
    });

    test('מחזיר משקל מדורג לפי הרמה בגופן ללא face בולד נפרד', () {
      const expected = {
        'h1': '700',
        'h2': '700',
        'h3': '700',
        'h4': '500',
        'h5': '400',
        'h6': '400',
      };
      for (final font in _sameFaceFonts) {
        for (final entry in expected.entries) {
          expect(
            AppFonts.headingFontWeightOverride(entry.key, font),
            entry.value,
            reason: '$font ${entry.key}',
          );
        }
      }
    });

    test('מחזיר null לתגים שאינם כותרת, גם בגופן עם face נפרד', () {
      for (final tag in const ['p', 'div', 'b', 'strong', 'span', 'a']) {
        expect(
          AppFonts.headingFontWeightOverride(tag, 'FrankRuhlCLM'),
          isNull,
          reason: tag,
        );
      }
    });

    test('תג null או גופן null אינם קורסים', () {
      expect(AppFonts.headingFontWeightOverride(null, 'FrankRuhlCLM'), isNull);
      expect(AppFonts.headingFontWeightOverride('h1', null), '700');
      expect(AppFonts.headingFontWeightOverride(null, null), isNull);
    });

    test('גופן מערכת שנטען לו bold אחי מקבל 400', () {
      addTearDown(AppFonts.debugResetSystemFontsCache);
      expect(AppFonts.headingFontWeightOverride('h1', 'Guttman Rashi'), '700');
      AppFonts.debugMarkSeparateBoldSystemFont('Guttman Rashi');
      expect(AppFonts.headingFontWeightOverride('h1', 'Guttman Rashi'), '400');
    });

    // '400' ולא 'normal' — fontWeightTryParse של fwfh מזהה רק מספר או 'bold',
    // ולכן 'normal' נבלע בשקט וההוראה לא מיושמת.
    test('הערך הוא מספר, לא המילה normal', () {
      final value = AppFonts.headingFontWeightOverride('h1', 'FrankRuhlCLM');
      expect(int.tryParse(value!), isNotNull);
    });
  });

  group('AppFonts.headingFontSizeOverride', () {
    const expected = {
      'h1': '1.9em',
      'h2': '1.75em',
      'h3': '1.25em',
      'h4': '1.0em',
      'h5': '0.9em',
      'h6': '0.85em',
    };

    test('הגודל יורד עם הרמה, בכל הגופנים', () {
      for (final font in ['FrankRuhlCLM', ..._sameFaceFonts]) {
        for (final entry in expected.entries) {
          expect(
            AppFonts.headingFontSizeOverride(entry.key, font),
            entry.value,
            reason: '$font ${entry.key}',
          );
        }
      }
    });

    test('תגים שאינם כותרת, תג null וגופן null', () {
      for (final tag in const ['p', 'div', 'b', 'span']) {
        expect(
          AppFonts.headingFontSizeOverride(tag, 'FrankRuhlCLM'),
          isNull,
          reason: tag,
        );
      }
      expect(AppFonts.headingFontSizeOverride(null, 'FrankRuhlCLM'), isNull);
      expect(AppFonts.headingFontSizeOverride('h3', null), '1.25em');
    });

    test('גופן מערכת שנטען לו bold אחי מקבל אותו גודל', () {
      addTearDown(AppFonts.debugResetSystemFontsCache);
      AppFonts.debugMarkSeparateBoldSystemFont('Guttman Rashi');
      expect(AppFonts.headingFontSizeOverride('h4', 'Guttman Rashi'), '1.0em');
    });
  });

  group('SmartTextWidget — כותרות בכל רמות התגים', () {
    testWidgets('h1-h6 בפרנק-רוהל אינן מודגשות', (tester) async {
      for (final tag in AppFonts.headingTags) {
        await tester.pumpWidget(
          _wrap(
            SmartTextWidget(
              text: '<$tag>דף ה.</$tag>',
              settings: const RenderSettings(
                fontSize: 20,
                fontFamily: 'FrankRuhlCLM',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          _findHeading(tester, 'דף ה.').text.style?.fontWeight,
          FontWeight.w400,
          reason: tag,
        );
      }
    });

    testWidgets('h1-h6 בגופן ללא face נפרד נשארות מודגשות', (tester) async {
      for (final font in _sameFaceFonts) {
        await tester.pumpWidget(
          _wrap(
            SmartTextWidget(
              text: '<h3>דף ה.</h3>',
              settings: RenderSettings(fontSize: 20, fontFamily: font),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          _findHeading(tester, 'דף ה.').text.style?.fontWeight,
          FontWeight.bold,
          reason: font,
        );
      }
    });

    testWidgets('גודל הכותרת נשמר — רק ההדגשה יורדת', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const SmartTextWidget(
            text: '<h1>דף ה.</h1>',
            settings: RenderSettings(
              fontSize: 20,
              fontFamily: 'FrankRuhlCLM',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final style = _findHeading(tester, 'דף ה.').text.style;
      expect(style?.fontWeight, FontWeight.w400);
      expect(style?.fontSize, greaterThan(20));
    });

    // issue #900: h3 גדולה מהגוף; h4 בגודל הגוף, וההבדל ממנו בגוון.
    testWidgets('h3 בפרנק-רוהל גדולה מהטקסט ו-h4 בגודלו', (tester) async {
      for (final entry in const {'h3': 1.25, 'h4': 1.0}.entries) {
        await tester.pumpWidget(
          _wrap(
            SmartTextWidget(
              text: '<${entry.key}>דף ה.</${entry.key}>',
              settings: const RenderSettings(
                fontSize: 20,
                fontFamily: 'FrankRuhlCLM',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final style = _findHeading(tester, 'דף ה.').text.style;
        expect(style?.fontWeight, FontWeight.w400, reason: entry.key);
        expect(
          style?.fontSize,
          closeTo(20 * entry.value, 0.01),
          reason: entry.key,
        );
      }
    });

    testWidgets('h3 בגופן שההדגשה בו נשמרת מוגדלת ומודגשת', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const SmartTextWidget(
            text: '<h3>דף ה.</h3>',
            settings: RenderSettings(
              fontSize: 20,
              fontFamily: 'TaameyDavidCLM',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final style = _findHeading(tester, 'דף ה.').text.style;
      expect(style?.fontWeight, FontWeight.bold);
      expect(style?.fontSize, closeTo(20 * 1.25, 0.01));
    });

    // issue #1378: h4 אינה קטנה מהגוף. h5 ו-h6 קטנות ממנו במכוון (0.9 ו-0.85),
    // כחלק מהדרגת הגודל לפי רמה; הן נבדלות מטקסט רגיל בגוון ובמרווח.
    for (final font in const ['FrankRuhlCLM', 'TaameyDavidCLM']) {
      testWidgets('h4 ב-$font אינה קטנה מהטקסט, וגודל הרמות יורד', (
        tester,
      ) async {
        final sizes = <double>[];
        for (final tag in const ['h4', 'h5', 'h6']) {
          await tester.pumpWidget(
            _wrap(
              SmartTextWidget(
                text: '<$tag>דף ה.</$tag>',
                settings: RenderSettings(fontSize: 20, fontFamily: font),
              ),
            ),
          );
          await tester.pumpAndSettle();
          sizes.add(_findHeading(tester, 'דף ה.').text.style!.fontSize!);
        }
        expect(sizes[0], greaterThanOrEqualTo(20));
        expect(sizes[1], lessThan(sizes[0]));
        expect(sizes[2], lessThan(sizes[1]));
      });
    }

    testWidgets('טקסט רגיל (ללא כותרת) אינו מושפע', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const SmartTextWidget(
            text: '<p>שורה <b>מודגשת</b> בפסקה</p>',
            settings: RenderSettings(
              fontSize: 20,
              fontFamily: 'FrankRuhlCLM',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      var foundBold = false;
      _findHeading(tester, 'מודגשת').text.visitChildren((span) {
        if (span is TextSpan &&
            span.text?.contains('מודגשת') == true &&
            span.style?.fontWeight == FontWeight.bold) {
          foundBold = true;
        }
        return true;
      });
      expect(foundBold, isTrue);
    });
  });

  group('BookVersionTile — הערות גרסה מספריא', () {
    Widget buildTile(String notes, String font) {
      return _wrap(
        BookVersionTile(
          book: TextBook(title: 'ברכות'),
          version: BookVersionInfo(
            versionTitle: 'נוסח א',
            heVersionNotes: notes,
            hasContent: true,
          ),
          isOnlyVersion: false,
        ),
        theme: ThemeData(
          textTheme: TextTheme(bodySmall: TextStyle(fontFamily: font)),
        ),
      );
    }

    testWidgets('כותרת בהערה אינה מודגשת בגופן עם face נפרד', (tester) async {
      await tester.pumpWidget(buildTile('<h2>מקור</h2>', 'FrankRuhlCLM'));
      await tester.pumpAndSettle();
      expect(
        _findHeading(tester, 'מקור').text.style?.fontWeight,
        FontWeight.w400,
      );
    });

    testWidgets('כותרת בהערה נשארת מודגשת בגופן ללא face נפרד', (
      tester,
    ) async {
      await tester.pumpWidget(buildTile('<h2>מקור</h2>', 'TaameyDavidCLM'));
      await tester.pumpAndSettle();
      expect(
        _findHeading(tester, 'מקור').text.style?.fontWeight,
        FontWeight.bold,
      );
    });

    testWidgets('הערה בלי כותרת מוצגת כרגיל', (tester) async {
      await tester.pumpWidget(buildTile('הערה <b>חשובה</b>', 'FrankRuhlCLM'));
      await tester.pumpAndSettle();
      expect(find.byType(HtmlWidget), findsOneWidget);
      expect(_findHeading(tester, 'חשובה'), isNotNull);
    });
  });
}
