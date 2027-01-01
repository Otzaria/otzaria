import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/tab_visuals.dart';

void main() {
  // בגופן הבדיקות כל תו רוחבו כגודל הגופן: 10 תווים × 10 = 100px.
  const title = 'אבגדהוזחטי';

  Future<void> pumpTitle(WidgetTester tester, double width) =>
      tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.rtl,
          child: DefaultTextStyle(
            style: const TextStyle(fontSize: 10),
            child: Center(
              child: SizedBox(
                width: width,
                child: Builder(
                  builder: (context) => buildFadedTabTitle(context, title),
                ),
              ),
            ),
          ),
        ),
      );

  testWidgets('כותרת שנכנסת במלואה אינה נדהית גם כשהיא מגיעה לקצה (#1933)', (
    tester,
  ) async {
    await pumpTitle(tester, 100);
    expect(find.byType(ShaderMask), findsNothing);
  });

  testWidgets('כותרת שנחתכת נדהית בקצה הסוף', (tester) async {
    await pumpTitle(tester, 60);
    expect(find.byType(ShaderMask), findsOneWidget);
  });

  testWidgets('מיקום אופציונלי מתווסף רק כשהכותרת כולה נכנסת (#7267)', (
    tester,
  ) async {
    const book = 'אבגדהוזחטי';
    const location = 'דף א';
    Future<void> pump(double width) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: DefaultTextStyle(
          style: const TextStyle(fontSize: 10),
          child: Center(
            child: SizedBox(
              width: width,
              child: Builder(
                builder: (context) => buildFadedTabTitle(
                  context,
                  '$book, $location',
                  location: location,
                  bookTitle: book,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await pump(300);
    expect(find.text('$book, $location'), findsOneWidget);

    await pump(150);
    expect(find.text(book), findsOneWidget);
    expect(find.textContaining(location), findsNothing);
  });

  for (final direction in TextDirection.values) {
    for (final scale in [1.0, 1.3]) {
      testWidgets('תחילת הכותרת והמיקום נשמרים ב־$direction ×$scale', (
        tester,
      ) async {
        const location = 'דף א';
        const bookTitle = 'אבגדהוזחטי אבגדהוזחטי';
        const fullTitle = '$bookTitle, $location';
        const titleBoxKey = ValueKey('title-box');
        for (final width in [0.0, 10.0, 35.0, 60.0, 100.0, 180.0, 360.0]) {
          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                child: Directionality(
                  textDirection: direction,
                  child: DefaultTextStyle(
                    style: const TextStyle(fontSize: 10),
                    child: Center(
                      child: SizedBox(
                        key: titleBoxKey,
                        width: width,
                        height: 30,
                        child: Builder(
                          builder: (context) => TabTitleTooltip(
                            title: fullTitle,
                            message: fullTitle,
                            child: buildFadedTabTitle(
                              context,
                              fullTitle,
                              location: location,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          expect(tester.takeException(), isNull);
          if (width == 360) {
            expect(find.text(fullTitle), findsOneWidget);
            expect(find.byType(ShaderMask), findsNothing);
          } else {
            expect(find.byTooltip(fullTitle), findsOneWidget);
          }
          if (width == 180) {
            final book = tester.getRect(find.text(bookTitle));
            final suffix = tester.getRect(find.text(', $location'));
            final box = tester.getRect(find.byKey(titleBoxKey));
            expect(suffix.width, lessThan(box.width));
            expect(
              direction == TextDirection.rtl ? book.right : book.left,
              closeTo(
                direction == TextDirection.rtl ? box.right : box.left,
                0.01,
              ),
            );
            expect(
              direction == TextDirection.rtl ? suffix.left : suffix.right,
              closeTo(
                direction == TextDirection.rtl ? box.left : box.right,
                0.01,
              ),
            );
            final mask = tester.widget<ShaderMask>(find.byType(ShaderMask));
            final alphas = await tester.runAsync(() async {
              const rect = Rect.fromLTWH(0, 0, 100, 1);
              final recorder = ui.PictureRecorder();
              Canvas(
                recorder,
              ).drawRect(rect, Paint()..shader = mask.shaderCallback(rect));
              final picture = recorder.endRecording();
              final image = await picture.toImage(100, 1);
              final pixels = (await image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              ))!;
              final result = [pixels.getUint8(3), pixels.getUint8(99 * 4 + 3)];
              image.dispose();
              picture.dispose();
              return result;
            });
            // ב־RTL נדהה הקצה השמאלי; ב־LTR הקצה הימני.
            expect(
              alphas![direction == TextDirection.rtl ? 0 : 1],
              lessThan(20),
            );
            expect(alphas[direction == TextDirection.rtl ? 1 : 0], 255);
          }
          if (width <= 35) {
            // תחילת שם הספר נשארת גם כשאין מקום למיקום (issue #8554).
            expect(find.text(bookTitle), findsOneWidget);
            expect(find.text(location), findsNothing);
          }
        }
      });
    }
  }

  testWidgets('כרטיסיות תאומות צרות מציגות את תחילת שם הספר (issue #8554)', (
    tester,
  ) async {
    const bookTitle = 'אבגדהוזחטי אבגדהוזחטי';
    const titleBoxKey = ValueKey('title-box');
    for (final width in [60.0, 80.0, 100.0, 140.0, 200.0]) {
      for (final location in ['סימן יג', 'סימן יד']) {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.rtl,
            child: DefaultTextStyle(
              style: const TextStyle(fontSize: 10),
              child: Center(
                child: SizedBox(
                  key: titleBoxKey,
                  width: width,
                  height: 30,
                  child: Builder(
                    builder: (context) => buildFadedTabTitle(
                      context,
                      '$bookTitle, $location',
                      location: location,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        final box = tester.getRect(find.byKey(titleBoxKey));
        final bookFinder = find.text(bookTitle);
        expect(bookFinder, findsOneWidget, reason: 'רוחב $width');
        final bookClip = tester.getRect(
          find.ancestor(of: bookFinder, matching: find.byType(ClipRect)).first,
        );
        expect(bookClip.right, closeTo(box.right, 0.01));
        expect(bookClip.width, greaterThanOrEqualTo(24 - 0.01));
        // המיקום בא אחרי שם הספר, ולא במקומו.
        final suffix = find.textContaining(location);
        expect(suffix, findsOneWidget, reason: 'רוחב $width');
        final suffixClips = find.ancestor(
          of: suffix,
          matching: find.byType(ClipRect),
        );
        final suffixClip = tester.getRect(
          suffixClips.evaluate().isEmpty ? suffix : suffixClips.first,
        );
        expect(suffixClip.right, lessThanOrEqualTo(bookClip.left + 0.01));
        expect(suffixClip.left, greaterThanOrEqualTo(box.left - 0.01));
      }
    }
  });

  testWidgets('תאומות צרות נבדלות: סוף המיקום נשאר גלוי (issue #8554)', (
    tester,
  ) async {
    const bookTitle = 'שולחן ערוך אורח חיים';
    var narrowCases = 0;
    for (final direction in TextDirection.values) {
      for (final width in [50.0, 60.0, 70.0, 80.0]) {
        await tester.pumpWidget(
          Directionality(
            textDirection: direction,
            child: DefaultTextStyle(
              style: const TextStyle(fontSize: 10),
              child: Center(
                child: SizedBox(
                  width: width,
                  height: 30,
                  child: Builder(
                    builder: (context) => buildFadedTabTitle(
                      context,
                      '$bookTitle, סימן יג',
                      location: 'סימן יג',
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        final suffix = find.textContaining('סימן יג');
        expect(suffix, findsOneWidget);
        final text = tester.getRect(suffix);
        final clip = tester.getRect(
          find.ancestor(of: suffix, matching: find.byType(ClipRect)).first,
        );
        if (text.width <= clip.width + 0.5) continue;
        narrowCases++;
        // מה שמבדיל בין תאומות הוא סוף המיקום ("יג"), ולכן הוא הנראה.
        final end = direction == TextDirection.rtl ? text.left : text.right;
        final clipEnd = direction == TextDirection.rtl ? clip.left : clip.right;
        expect(end, closeTo(clipEnd, 0.5), reason: '$direction $width');
      }
    }
    expect(narrowCases, greaterThan(0));
  });

  testWidgets(
    'כרטיסיה תאומה צרה: שם הספר לוקח עד חצי, וסוף המיקום גלוי (issue #8554)',
    (tester) async {
      // שם הספר קיבל תמיד 24px, ולכן בכרטיסיה הפעילה (כפתור הסגירה מצר
      // אותה) המיקום נעלם, והיא נראתה כמו התאומה שלה.
      const bookTitle = 'שולחן ערוך';
      Future<(Rect, Rect, Rect)> pumpTwin(
        double width,
        String location,
        double fontSize,
      ) async {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.rtl,
            child: DefaultTextStyle(
              style: TextStyle(fontSize: fontSize),
              child: Center(
                child: SizedBox(
                  width: width,
                  height: 30,
                  child: Builder(
                    builder: (context) => buildFadedTabTitle(
                      context,
                      '$bookTitle, $location',
                      location: location,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        Rect clipOf(Finder text) => tester.getRect(
          find.ancestor(of: text, matching: find.byType(ClipRect)).first,
        );
        final suffix = find.textContaining(location);
        return (
          clipOf(find.text(bookTitle)),
          clipOf(suffix),
          tester.getRect(suffix),
        );
      }

      for (final width in [20.0, 26.0, 49.0, 102.0]) {
        const location = 'אורח חיים, סימן שמא';
        final (book, suffixClip, suffixText) = await pumpTwin(
          width,
          location,
          10,
        );
        expect(
          book.width,
          lessThanOrEqualTo(width / 2 + 0.01),
          reason: '$width',
        );
        expect(book.width, greaterThan(0), reason: '$width');
        expect(
          suffixClip.width,
          greaterThanOrEqualTo(width - book.width - 0.01),
          reason: '$width',
        );
        // הסוף ("שמא") הוא שנראה: ב-RTL הוא בצד שמאל.
        expect(
          suffixText.left,
          closeTo(suffixClip.left, 0.5),
          reason: '$width',
        );
      }

      // מיקום קצר מחצי הרוחב: נראה כולו, והשאר הולך לשם הספר.
      final (book, suffixClip, suffixText) = await pumpTwin(38, 'א', 5);
      expect(suffixText.width, closeTo(15, 0.01));
      expect(suffixClip.width, greaterThanOrEqualTo(suffixText.width - 0.01));
      expect(book.width, closeTo(38 - 15, 0.01));
    },
  );
}
