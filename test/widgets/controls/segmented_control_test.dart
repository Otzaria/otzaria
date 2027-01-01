import 'dart:ui' show Tristate;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/segmented_control.dart';

Rect _semanticsBounds(SemanticsNode node) {
  var rect = node.rect;
  while (true) {
    final transform = node.transform;
    if (transform != null) rect = MatrixUtils.transformRect(transform, rect);
    final parent = node.parent;
    if (parent == null) return rect;
    node = parent;
  }
}

void main() {
  Widget control({bool? showSelectedIcon}) => MaterialApp(
    home: Scaffold(
      body: showSelectedIcon == null
          ? AppSegmentedControl<int>(
              options: const [
                SegmentOption(value: 1, label: 'One'),
                SegmentOption(value: 2, label: 'Two'),
              ],
              currentValue: 1,
              onChanged: (_) {},
            )
          : AppSegmentedControl<int>(
              options: const [
                SegmentOption(value: 1, label: 'One'),
                SegmentOption(value: 2, label: 'Two'),
              ],
              currentValue: 1,
              onChanged: (_) {},
              showSelectedIcon: showSelectedIcon,
            ),
    ),
  );

  testWidgets('AppSegmentedControl hides the selected check icon by default', (
    tester,
  ) async {
    await tester.pumpWidget(control());

    expect(find.byIcon(FluentIcons.checkmark_24_regular), findsNothing);
    expect(find.byIcon(Icons.check), findsNothing);
  });

  testWidgets('AppSegmentedControl shows the check icon when asked to', (
    tester,
  ) async {
    await tester.pumpWidget(control(showSelectedIcon: true));

    expect(find.byIcon(FluentIcons.checkmark_24_regular), findsOneWidget);
  });

  testWidgets(
    'AppSegmentedControl shows a cut label in full on hover (#1862)',
    (tester) async {
      const labels = [
        'העמוד הנוכחי',
        'הפרשה',
        'הכל',
        'טווח עמודים',
        // גם בשורה לבדה (460) לא נכנסת, ולכן נשארת שורה אחת (#8493).
        'טווח פסוקים מבראשית ועד סוף הספר',
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: SizedBox(
                width: 460,
                child: AppSegmentedControl<String>(
                  expandToFillWidth: true,
                  options: [
                    for (final label in labels)
                      SegmentOption(value: label, label: label),
                  ],
                  currentValue: labels[1],
                  onChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      );

      final cut = tester.renderObject<RenderParagraph>(find.text(labels.last));
      expect(cut.didExceedMaxLines, isTrue);
      expect(find.byTooltip(labels.last), findsOneWidget);
      // תווית שנכנסת במלואה בלי טולטיפ שחוזר עליה.
      expect(find.byTooltip('הכל'), findsNothing);
    },
  );

  testWidgets('מקטע ממוקד נשאר לחיץ במקלדת אחרי שרמז החיתוך מופיע', (
    tester,
  ) async {
    const label = 'select the second choice';
    final selected = <int>[];
    Widget app(double width) => MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: AppSegmentedControl<int>(
              expandToFillWidth: true,
              options: const [
                SegmentOption(value: 0, label: 'first choice'),
                SegmentOption(value: 1, label: label),
              ],
              currentValue: 0,
              onChanged: selected.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app(760));
    final focus = Focus.of(tester.element(find.text(label)));
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);
    await tester.pumpWidget(app(220));
    await tester.pumpAndSettle();
    expect(find.byTooltip(label), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(selected, [1]);
  });

  testWidgets('תווית מקטע קטועה בשל ריווח נגישות ניתנת לקריאה בריחוף', (
    tester,
  ) async {
    Widget app(String label) => MaterialApp(
      home: Scaffold(
        body: Directionality(
          textDirection: TextDirection.rtl,
          child: MediaQuery(
            data: const MediaQueryData(letterSpacingOverride: 12),
            child: SizedBox(
              width: 260,
              child: AppSegmentedControl<int>(
                expandToFillWidth: true,
                options: [
                  SegmentOption(value: 0, label: label),
                  const SegmentOption(value: 1, label: 'b'),
                ],
                currentValue: 0,
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    // נכנסת כשהיא לבד בשורה: אפשרות בכל שורה, והתווית שלמה (#8493).
    const fits = 'abcdefg';
    await tester.pumpWidget(app(fits));
    expect(
      tester.renderObject<RenderParagraph>(find.text(fits)).didExceedMaxLines,
      isFalse,
    );
    expect(find.byType(SegmentedButton<int>), findsNWidgets(2));
    // גם לבד בשורה לא נכנסת: נחתכת, והתווית המלאה בריחוף.
    const label = 'abcdefghijklmnop';
    await tester.pumpWidget(app(label));
    expect(
      tester.renderObject<RenderParagraph>(find.text(label)).didExceedMaxLines,
      isTrue,
    );
    expect(find.byTooltip(label), findsOneWidget);
  });

  testWidgets('AppSegmentedControl uses a custom tooltip and a label key', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppSegmentedControl<int>(
            options: const [
              SegmentOption(value: 1, label: 'One', tooltip: 'First option'),
              SegmentOption(
                value: 2,
                label: 'Two',
                labelKey: ValueKey('second'),
              ),
            ],
            currentValue: 1,
            onChanged: (_) {},
          ),
        ),
      ),
    );

    expect(find.byTooltip('First option'), findsOneWidget);
    expect(find.byTooltip('One'), findsNothing);
    // טולטיפ שחוזר על התווית הגלויה מיותר.
    expect(find.byTooltip('Two'), findsNothing);
    expect(find.byKey(const ValueKey('second')), findsOneWidget);
  });

  // q12 Q8: בטלפון האייקונים לקחו את מקום התווית ("...מד").
  testWidgets('במקטע צר מ-96 בלי אייקונים ובתווית הקצרה, ברוחב רגיל לא', (
    tester,
  ) async {
    Widget at(double width) => MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: AppSegmentedControl<int>(
              expandToFillWidth: true,
              options: const [
                SegmentOption(
                  value: 1,
                  label: 'מדויק',
                  icon: FluentIcons.text_quote_24_regular,
                ),
                SegmentOption(
                  value: 2,
                  label: 'מתקדם',
                  icon: FluentIcons.search_24_regular,
                ),
                SegmentOption(
                  value: 3,
                  label: 'מקורב',
                  icon: FluentIcons.arrow_autofit_width_24_regular,
                ),
                SegmentOption(
                  value: 4,
                  label: 'חיפוש חכם',
                  shortLabel: 'חכם',
                  icon: FluentIcons.sparkle_24_regular,
                ),
              ],
              currentValue: 1,
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );

    await tester.pumpWidget(at(280));
    expect(find.byIcon(FluentIcons.search_24_regular), findsNothing);
    expect(find.text('מתקדם'), findsOneWidget);
    // במקטע צר התווית הקצרה, והמלאה ב-tooltip.
    expect(find.text('חכם'), findsOneWidget);
    expect(find.text('חיפוש חכם'), findsNothing);
    expect(find.byTooltip('חיפוש חכם'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // בגופן הבדיקות (14 לאות) "חיפוש חכם" עם אייקון נכנס במקטע של 200.
    await tester.pumpWidget(at(800));
    expect(find.byIcon(FluentIcons.search_24_regular), findsOneWidget);
    expect(find.text('חיפוש חכם'), findsOneWidget);
    expect(find.text('חכם'), findsNothing);
  });

  // #5644: בשתי אפשרויות הפריסה נבחרה רק לפי הרוחב הקבוע (96), בלי מדידה,
  // ובטלפון התווית המלאה נחתכה ב-ellipsis אף שיש לה תווית קצרה. בגופן
  // הבדיקות כל אות ברוחב 14: "בנפרד ב׳ספרים אישיים׳" (294) לא נכנס בשתי שורות
  // של 90 (מקטע 142 פחות אייקון וריווח), ונכנס בשורה במקטע של 400.
  testWidgets('שתי אפשרויות: תווית שלא נכנסת במדידה מוחלפת בקצרה', (
    tester,
  ) async {
    Widget at(double width) => MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: AppSegmentedControl<int>(
              maxLabelLines: 2,
              options: const [
                SegmentOption(
                  value: 1,
                  label: 'בנפרד ב׳ספרים אישיים׳',
                  shortLabel: 'בנפרד',
                  icon: FluentIcons.folder_24_regular,
                ),
                SegmentOption(
                  value: 2,
                  label: 'מיזוג לעץ הספרייה הכללי',
                  shortLabel: 'ממוזג',
                  icon: FluentIcons.merge_24_regular,
                ),
              ],
              currentValue: 1,
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    // התוויות (Text), בלי האייקונים, שגם הם RichText.
    Iterable<RenderParagraph> labels() => tester.renderObjectList(
      find.descendant(
        of: find.descendant(
          of: find.byType(SegmentedButton<int>),
          matching: find.byType(Text),
        ),
        matching: find.byType(RichText),
      ),
    );

    await tester.pumpWidget(at(284));
    expect(labels(), hasLength(2));
    for (final p in labels()) {
      expect(
        p.didExceedMaxLines,
        isFalse,
        reason: '"${p.text.toPlainText()}" נחתך',
      );
    }
    expect(find.text('בנפרד'), findsOneWidget);
    expect(find.byTooltip('בנפרד ב׳ספרים אישיים׳'), findsOneWidget);

    await tester.pumpWidget(at(800));
    expect(find.text('בנפרד ב׳ספרים אישיים׳'), findsOneWidget);
    expect(find.byIcon(FluentIcons.folder_24_regular), findsOneWidget);
    for (final p in labels()) {
      expect(p.didExceedMaxLines, isFalse);
    }
  });

  testWidgets('שתי אפשרויות: קיצור תווית מתחשב בריווח נגישות', (
    tester,
  ) async {
    const label = 'Separate';
    Widget app(double? spacing) => MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(letterSpacingOverride: spacing),
          child: SizedBox(
            width: 340,
            child: AppSegmentedControl<int>(
              options: const [
                SegmentOption(value: 1, label: label, shortLabel: 'Own'),
                SegmentOption(value: 2, label: 'Merge'),
              ],
              currentValue: 1,
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );

    await tester.pumpWidget(app(null));
    expect(find.text(label), findsOneWidget);
    await tester.pumpWidget(app(12));
    expect(find.text('Own'), findsOneWidget);
    expect(find.byTooltip(label), findsOneWidget);
    expect(
      tester.renderObject<RenderParagraph>(find.text('Own')).didExceedMaxLines,
      isFalse,
    );
  });

  // סקירה שלישית 4.11, q-ss7: 2×2 "רק כשממש קטן ויחתך חלק מהטקסט בכפתור".
  // בגופן הבדיקות כל אות ברוחב 14, והריווח 12 מכל צד: "Three" (70) נכנס
  // במקטע של 94 ומעלה.
  group('twoRowsWhenClipped', () {
    const icons = [
      FluentIcons.text_quote_24_regular,
      FluentIcons.search_24_regular,
      FluentIcons.arrow_autofit_width_24_regular,
      FluentIcons.sparkle_24_regular,
    ];
    Widget at(
      double width, {
      List<String> labels = const ['One', 'Two', 'Three', 'Four'],
      int current = 1,
      ValueChanged<int>? onChanged,
      bool twoRows = true,
      double textScale = 1,
      double? letterSpacing,
    }) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          textScaler: TextScaler.linear(textScale),
          letterSpacingOverride: letterSpacing,
        ),
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: AppSegmentedControl<int>(
                expandToFillWidth: true,
                twoRowsWhenClipped: twoRows,
                options: [
                  for (var i = 0; i < labels.length; i++)
                    SegmentOption(
                      value: i + 1,
                      label: labels[i],
                      icon: icons[i],
                    ),
                ],
                currentValue: current,
                onChanged: onChanged ?? (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    final rows = find.byType(SegmentedButton<int>);

    testWidgets('התוויות נכנסות: שורה אחת, והאייקונים יורדים לפי מדידה', (
      tester,
    ) async {
      // 600: מקטע 150, "Three" עם אייקון (70 ועוד 52) נכנס.
      await tester.pumpWidget(at(600));
      expect(rows, findsOneWidget);
      expect(find.byIcon(icons[1]), findsOneWidget);
      // 400: מקטע 100 — עם אייקון 122 לא נכנס, בלי אייקון (76) כן.
      await tester.pumpWidget(at(400));
      expect(rows, findsOneWidget);
      expect(find.byIcon(icons[1]), findsNothing);
      // 360: מקטע 90, ותוויות של 3 אותיות נכנסות בלי אייקון.
      await tester.pumpWidget(
        at(360, labels: const ['אבג', 'דהו', 'זחט', 'יכל']),
      );
      expect(rows, findsOneWidget);
      expect(find.byIcon(icons[1]), findsNothing);
      for (final p in tester.renderObjectList<RenderParagraph>(
        find.byType(RichText),
      )) {
        expect(p.didExceedMaxLines, isFalse);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('לפני שתי שורות: שורה אחת בריווח הצר (PR #8506)', (
      tester,
    ) async {
      // 360: מקטע 90. בריווח הרגיל ל-"Three" (70) נשארים 66, בצר (8) 74.
      await tester.pumpWidget(at(360));
      expect(rows, findsOneWidget);
      expect(find.byIcon(icons[2]), findsNothing);
      final padding = tester
          .widget<SegmentedButton<int>>(rows)
          .style!
          .padding!
          .resolve(const <WidgetState>{})!;
      expect(padding.horizontal, 16);
      for (final p in tester.renderObjectList<RenderParagraph>(
        find.byType(RichText),
      )) {
        expect(p.didExceedMaxLines, isFalse);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('הריווח הצר נמדד גם עם ריווח אותיות מנגישות', (tester) async {
      await tester.pumpWidget(at(360, letterSpacing: 5));

      final label = tester.renderObject<RenderParagraph>(find.text('Three'));
      expect(label.didExceedMaxLines, isFalse);
      expect(rows, findsNWidgets(2));
    });

    testWidgets('תווית נחתכת גם בלי אייקון: 2×2 עם האייקונים', (tester) async {
      // 320: מקטע 80, ל-"Three" נשארים 64 גם בריווח הצר.
      await tester.pumpWidget(at(320));
      expect(rows, findsNWidgets(2));
      // בשתי שורות מקטע של 180: האייקונים חוזרים, וכל התוויות שלמות.
      expect(find.byIcon(icons[2]), findsOneWidget);
      final three = tester.renderObject<RenderParagraph>(find.text('Three'));
      expect(three.didExceedMaxLines, isFalse);
      expect(
        tester.getTopLeft(find.text('Three')).dy,
        greaterThan(tester.getBottomLeft(find.text('One')).dy),
      );
      expect(tester.takeException(), isNull);

      // שתי השורות פקד אחד: המסגרות נוגעות בקו משותף, בלי רווח. בבדיקה אזור
      // המגע מרופד (48): 4 מעל כל מסגרת (בגובה 40) ומתחתיה.
      final top = tester.getRect(rows.first),
          bottom = tester.getRect(rows.last);
      expect((bottom.top + 4) - (top.bottom - 4), -AppTokens.borderThin);

      // בלי ההגדרה אותו כלל: מילה לא נחתכת כשיש פריסה שבה היא נכנסת (#8493).
      await tester.pumpWidget(at(320, twoRows: false));
      expect(rows, findsNWidgets(2));
    });

    testWidgets('2×2: לחיצה ליד הקו המשותף הולכת לשורה שבצד שלה', (
      tester,
    ) async {
      final calls = <int>[];
      await tester.pumpWidget(
        Theme(
          data: ThemeData(materialTapTargetSize: MaterialTapTargetSize.padded),
          child: at(320, current: 2, onChanged: calls.add),
        ),
      );
      expect(rows, findsNWidgets(2));
      // באזור מגע מרופד (טלפון) השורות חופפות גם בריווח שמעל המסגרת ומתחתיה.
      final line = tester.getRect(rows.last).top + 4;
      final x = tester.getCenter(find.text('One')).dx;
      await tester.tapAt(Offset(x, line - 2));
      await tester.pump();
      await tester.tapAt(Offset(x, line + 3));
      await tester.pump();
      expect(calls, [1, 3]);

      final top = _semanticsBounds(tester.getSemantics(find.text('One')));
      final bottom = _semanticsBounds(tester.getSemantics(find.text('Three')));
      expect(top.bottom, closeTo(bottom.top, 0.001));
    });

    testWidgets('הגדלת טקסט נמדדת: אותו רוחב, ב-×2 שתי שורות', (tester) async {
      const short = ['אבג', 'דהו', 'זחט', 'יכל'];
      await tester.pumpWidget(at(360, labels: short));
      expect(rows, findsOneWidget);
      // ×2: התווית 84, והריווח 8 מכל צד — 74 בלבד.
      await tester.pumpWidget(at(360, labels: short, textScale: 2));
      expect(rows, findsNWidgets(2));
    });

    testWidgets('ב-2×2 בחירה, חצים ו-semantics כמו בשורה', (tester) async {
      final semantics = tester.ensureSemantics();
      var current = 1;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) => at(
            320,
            current: current,
            onChanged: (v) => setState(() => current = v),
          ),
        ),
      );
      expect(rows, findsNWidgets(2));

      // לחיצה על מקטע בשורה השנייה בוחרת אותו, והשורה הראשונה בלי בחירה.
      await tester.tap(find.text('Four'));
      await tester.pumpAndSettle();
      expect(current, 4);
      expect(
        tester.widget<SegmentedButton<int>>(rows.first).selected,
        isEmpty,
      );
      expect(tester.widget<SegmentedButton<int>>(rows.last).selected, {4});
      // אותם דגלים כמו מקטע בשורה אחת (SegmentedButton): נבחר, בקבוצה בלעדית.
      final four = tester.getSemantics(find.text('Four')).getSemanticsData();
      expect(four.flagsCollection.isSelected, Tristate.isTrue);
      expect(four.flagsCollection.isInMutuallyExclusiveGroup, isTrue);
      final one = tester.getSemantics(find.text('One')).getSemanticsData();
      expect(one.flagsCollection.isSelected, Tristate.isFalse);
      expect(one.flagsCollection.isInMutuallyExclusiveGroup, isTrue);

      // לחיצה על הנבחר אינה מבטלת את הבחירה.
      await tester.tap(find.text('Four'));
      await tester.pumpAndSettle();
      expect(current, 4);

      // מקלדת: Tab למקטע הראשון, חץ ימינה לשני, חץ למטה לרביעי, Space בוחר.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(current, 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(current, 3);
      semantics.dispose();
    });

    testWidgets('ב-2×2 לחיצה על הנבחר שקטה, כמו בשורה', (tester) async {
      final calls = <int>[];
      Widget control() => MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: AppSegmentedControl<int>(
                expandToFillWidth: true,
                twoRowsWhenClipped: true,
                options: [
                  for (final (i, label) in [
                    'One',
                    'Two',
                    'Three',
                    'Four',
                  ].indexed)
                    SegmentOption(value: i + 1, label: label, icon: icons[i]),
                ],
                currentValue: 4,
                onChanged: calls.add,
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(control());
      expect(rows, findsNWidgets(2));
      // הנבחר בשורה השנייה, והשורה שלו מתירה בחירה ריקה: הלחיצה עליו לא
      // מדווחת, ומקטע בשורה בלי בחירה מדווח את הערך שלו.
      await tester.tap(find.text('Four'));
      await tester.pump();
      await tester.tap(find.text('Two'));
      await tester.pump();
      expect(calls, [2]);
    });
  });

  // #8493 (PR #8506, Nathaniel): המדידה רצה רק עם twoRowsWhenClipped, ובשתי
  // אפשרויות אף פעם. בגופן הבדיקות כל אות 14: "אוטומטית" (112) לא נכנסת
  // במקטע של 75 (150 / 2 פחות 24), ונכנסת בשורה לבדה (126).
  group('מילה לא נשברת גם בלי twoRowsWhenClipped (#8493)', () {
    final rows = find.byType(SegmentedButton<int>);
    Widget at(double width, List<String> labels, {int maxLines = 1}) =>
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: AppSegmentedControl<int>(
                    expandToFillWidth: true,
                    maxLabelLines: maxLines,
                    height: 40,
                    options: [
                      for (var i = 0; i < labels.length; i++)
                        SegmentOption(value: i, label: labels[i]),
                    ],
                    currentValue: 0,
                    onChanged: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );

    void expectNoBrokenWord(WidgetTester tester) {
      for (final p in tester.renderObjectList<RenderParagraph>(
        find.byType(RichText),
      )) {
        expect(p.didExceedMaxLines, isFalse);
        expect(
          p.size.width,
          greaterThanOrEqualTo(p.getMinIntrinsicWidth(double.infinity) - 0.01),
        );
      }
    }

    testWidgets('שתי אפשרויות, תווית בשתי שורות: אפשרות בכל שורה', (
      tester,
    ) async {
      await tester.pumpWidget(
        at(150, const ['בחירה אוטומטית', 'ידני'], maxLines: 2),
      );
      expect(rows, findsNWidgets(2));
      expect(
        tester.getTopLeft(find.text('ידני')).dy,
        greaterThan(tester.getBottomLeft(find.text('בחירה אוטומטית')).dy),
      );
      expectNoBrokenWord(tester);
      expect(tester.takeException(), isNull);

      // התוויות נכנסות: שורה אחת, כמו קודם.
      await tester.pumpWidget(
        at(400, const ['בחירה אוטומטית', 'ידני'], maxLines: 2),
      );
      expect(rows, findsOneWidget);
    });

    testWidgets('שלוש אפשרויות בשורה אחת: תווית שנחתכת עוברת לשורות', (
      tester,
    ) async {
      // 400: מקטע 133, "שורות בודדות" (168 ועוד 24) לא נכנסת גם בריווח הצר;
      // בשתי שורות (מקטע 200) כן.
      await tester.pumpWidget(at(400, const ['מילים', 'שורות בודדות', 'הכל']));
      expect(rows, findsNWidgets(2));
      expectNoBrokenWord(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('בנייה חוזרת באותו רוחב אינה מודדת שוב', (tester) async {
      await tester.pumpWidget(at(400, const ['מילים', 'שורות', 'הכל']));
      final measured = AppSegmentedControl.debugMeasureCount;
      for (var i = 0; i < 3; i++) {
        await tester.pumpWidget(at(400, const ['מילים', 'שורות', 'הכל']));
      }
      expect(AppSegmentedControl.debugMeasureCount, measured);
      await tester.pumpWidget(at(300, const ['מילים', 'שורות', 'הכל']));
      expect(AppSegmentedControl.debugMeasureCount, greaterThan(measured));
    });

    // הגדרות הנגישות של הטקסט משנות את רוחב התווית: תוצאה שנמדדה בלעדיהן
    // לא נלקחת מהמטמון כשהן משתנות.
    testWidgets('שינוי הגדרת נגישות של טקסט מודד שוב', (tester) async {
      Widget withMedia(MediaQueryData data) => MediaQuery(
        data: data,
        child: at(400, const ['מילים', 'שורות', 'הכל']),
      );
      await tester.pumpWidget(withMedia(const MediaQueryData()));
      for (final data in const [
        MediaQueryData(letterSpacingOverride: 5),
        MediaQueryData(wordSpacingOverride: 5),
        MediaQueryData(lineHeightScaleFactorOverride: 2),
        MediaQueryData(boldText: true),
      ]) {
        final measured = AppSegmentedControl.debugMeasureCount;
        await tester.pumpWidget(withMedia(data));
        expect(
          AppSegmentedControl.debugMeasureCount,
          greaterThan(measured),
          reason: '$data',
        );
      }
    });

    // גופן מערכת נטען אחרי הבנייה הראשונה (FontLoader באותו שם משפחה): מדידה
    // שנעשתה בגופן החלופי אינה נשארת במטמון, כמו ב-newTextOverflowCache.
    testWidgets('גופן שנטען מרוקן את המטמון של המדידה', (tester) async {
      await tester.pumpWidget(at(400, const ['מילים', 'שורות', 'הכל']));
      final measured = AppSegmentedControl.debugMeasureCount;
      await PaintingBinding.instance.handleSystemMessage(const {
        'type': 'fontsChange',
      });
      await tester.pumpWidget(at(400, const ['מילים', 'שורות', 'הכל']));
      expect(AppSegmentedControl.debugMeasureCount, greaterThan(measured));
    });
  });
}
