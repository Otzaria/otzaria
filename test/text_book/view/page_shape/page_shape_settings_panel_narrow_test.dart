// issue #7664: בחלונית צרה, כותרות ותיאורים בהגדרות צורת הדף נשברו אות-אות
// והתוויות בבורר התחום נקטעו ("ספ ר...").

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';
import 'package:otzaria/tabs/models/tab_page_shape_layout.dart';
import 'package:otzaria/text_book/view/page_shape/page_shape_settings_panel.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;

import '../../../support/golden_fonts.dart';
import '../../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // גופן אמיתי: בגופן הבדיקה כל אות היא ריבוע, ורוחב המילים אינו מציאותי.
    await loadGoldenFonts();
    final roboto = FontLoader('Roboto')
      ..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'));
    await roboto.load();
  });

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await text_utils.splitByEra(const []);
  });

  // רוחב התוכן: הפאנל הצף ברוחב 200 (המינימום) עד 350 (ברירת המחדל), פחות
  // ריפוד של 16 מכל צד.
  for (final width in [220.0, 260.0, 318.0]) {
    testWidgets('ברוחב $width אף מילה לא נשברת ואף תווית לא נקטעת', (
      tester,
    ) async {
      // חלון של מחשב: הכותרות בשורה אחת (_SettingTitle).
      await tester.binding.setSurfaceSize(const Size(1280, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: SingleChildScrollView(
                child: Align(
                  alignment: AlignmentDirectional.topStart,
                  child: SizedBox(
                    width: width,
                    child: const PageShapeSettingsPanel(
                      availableCommentators: ['רש"י על בראשית'],
                      commentatorDeathYears: {},
                      bookTitle: 'בראשית',
                      currentWorkspaceId: 'ws',
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      final problems = <String>[];
      // שורות ההגדרה המשותפות; שדות הבחירה (מפרש, גופן) מקצרים ערך ב"..." כרגיל.
      final rows = find.byWidgetPredicate(
        (widget) =>
            widget is SettingsSwitchTile ||
            widget is SettingsSegmentedTile ||
            widget is SettingsActionTile,
      );
      final texts = find.descendant(of: rows, matching: find.byType(RichText));
      expect(texts, findsWidgets);
      for (final element in texts.evaluate()) {
        if (_insideDropdown(element)) continue;
        final paragraph = element.renderObject! as RenderParagraph;
        final text = paragraph.text.toPlainText().trim();
        if (text.isEmpty || !paragraph.hasSize) continue;
        final longestWord = _longestWordWidth(paragraph, text);
        if (paragraph.size.width + 0.5 < longestWord) {
          problems.add(
            "נשברה מילה: \"$text\" ${paragraph.size.width.toStringAsFixed(0)}<${longestWord.toStringAsFixed(0)}",
          );
        }
        if (paragraph.didExceedMaxLines) problems.add('נקטע: "$text"');
      }
      expect(problems, isEmpty);

      // המתג נשאר לצד הטקסט בכל רוחב: שורה אחת להגדרה אחת, ולא טקסט ומתחתיו
      // מתג שנראים כשתי הגדרות (Nathaniel-260 ב-#7709).
      final switchesInRow = find.ancestor(
        of: find.byType(Switch),
        matching: find.byType(ListTile),
      );
      expect(switchesInRow, findsNWidgets(2));
    });
  }

  // ברוחב המינימלי של החלונית (200, התוכן 168) ובחלונית 232 אין מקום לטקסט
  // לצד המתג גם בלי האייקון. אז המתג יורד לשורה משלו, בהזחה של הטקסט, כדי
  // שייראה שייך לאותה הגדרה; ו"גלובלי" בשורה נפרדת בבורר (Nathaniel-260
  // ב-#7709).
  for (final width in [168.0, 200.0]) {
    testWidgets('ברוחב $width המתג מתחת לטקסט, בהזחה של הטקסט', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: SingleChildScrollView(
                child: Align(
                  alignment: AlignmentDirectional.topStart,
                  child: SizedBox(
                    width: width,
                    child: const PageShapeSettingsPanel(
                      availableCommentators: ['רש"י על בראשית'],
                      commentatorDeathYears: {},
                      bookTitle: 'בראשית',
                      currentWorkspaceId: 'ws',
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      final tiles = find.byType(SettingsSwitchTile);
      expect(tiles, findsNWidgets(2));
      final problems = <String>[];
      for (final tile in tiles.evaluate()) {
        final title = (tile.widget as SettingsSwitchTile).title;
        final row = find.byElementPredicate((e) => e == tile);
        final titleRect = tester.getRect(
          find.descendant(of: row, matching: find.text(title)),
        );
        final switchRect = tester.getRect(
          find.descendant(of: row, matching: find.byType(Switch)),
        );
        // האייקון נשאר, והמתג מתחת לטקסט ובקצה שלו (מימין, ב-RTL).
        if (find
            .descendant(of: row, matching: find.byType(Icon))
            .evaluate()
            .isEmpty) {
          problems.add('אין אייקון: $title');
        }
        if (switchRect.top < titleRect.bottom) {
          problems.add('המתג לא מתחת לטקסט: $title');
        }
        if ((switchRect.right - titleRect.right).abs() > 1) {
          problems.add(
            'המתג לא בהזחה של הטקסט: $title '
            '${switchRect.right.toStringAsFixed(0)}≠${titleRect.right.toStringAsFixed(0)}',
          );
        }
        for (final element
            in find
                .descendant(of: row, matching: find.byType(RichText))
                .evaluate()) {
          final paragraph = element.renderObject! as RenderParagraph;
          final text = paragraph.text.toPlainText().trim();
          if (text.isEmpty) continue;
          if (paragraph.size.width + 0.5 < _longestWordWidth(paragraph, text)) {
            problems.add('נשברה מילה: "$text"');
          }
          if (paragraph.didExceedMaxLines) problems.add('נקטע: "$text"');
        }
      }
      expect(problems, isEmpty);

      if (width == 168) {
        // "גלובלי" בשורה משלו, מתחת ל"ספר זה" ו"שולחן עבודה זה".
        final global = tester.getRect(find.text('גלובלי'));
        final book = tester.getRect(find.text('ספר זה').first);
        expect(global.top, greaterThan(book.bottom));
      }
    });
  }
  // issue #8493: בבורר "שמירת בחירת מפרשים" עם ארבע אפשרויות (ספר זה, ספר זה
  // בשולחן, קטגוריה, לשונית זו) התווית "קטגוריה" נשברה באמצע המילה
  // ("קטגורי" / "ה") גם ברוחב ברירת המחדל של החלונית: עם שתי שורות לתווית,
  // מילה שנשברה אות-אות לא נספרה כנחתכת, והבורר נשאר בשורה אחת.
  // מתחת ל-208 בהגדלה ×1.3 גם בשתי שורות אין מקום למילה "קטגוריה".
  group('issue #8493: מילה בבורר שמירת המפרשים לא נשברת באמצעה', () {
    for (final scale in [1.0, 1.15, 1.3]) {
      for (final width in [208.0, 238.0, 268.0, 298.0, 318.0]) {
        testWidgets('רוחב $width, הגדלת טקסט $scale', (tester) async {
          await tester.binding.setSurfaceSize(const Size(1280, 3000));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final tabLayout = TabPageShapeLayout();
          addTearDown(tabLayout.dispose);
          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                child: Directionality(
                  textDirection: TextDirection.rtl,
                  child: Scaffold(
                    body: SingleChildScrollView(
                      child: Align(
                        alignment: AlignmentDirectional.topStart,
                        child: SizedBox(
                          width: width,
                          child: PageShapeSettingsPanel(
                            availableCommentators: const ['רש"י על ברכות'],
                            bookTitle: 'ברכות',
                            heCategories: 'תלמוד בבלי, סדר זרעים',
                            currentWorkspaceId: 'ws',
                            tabLayout: tabLayout,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);

          final scopeTile = find.ancestor(
            of: find.text('קטגוריה'),
            matching: find.byWidgetPredicate(
              (widget) => widget is SettingsSegmentedTile,
            ),
          );
          expect(scopeTile, findsOneWidget);
          expect(
            find.descendant(of: scopeTile, matching: find.text('לשונית זו')),
            findsOneWidget,
          );
          final problems = <String>[];
          for (final element
              in find
                  .descendant(of: scopeTile, matching: find.byType(RichText))
                  .evaluate()) {
            final paragraph = element.renderObject! as RenderParagraph;
            final text = paragraph.text.toPlainText().trim();
            if (text.isEmpty || !paragraph.hasSize) continue;
            final longestWord = _longestWordWidth(paragraph, text);
            if (paragraph.size.width + 0.5 < longestWord) {
              problems.add(
                'נשברה מילה: "$text" '
                '${paragraph.size.width.toStringAsFixed(0)}<'
                '${longestWord.toStringAsFixed(0)}',
              );
            }
            if (paragraph.didExceedMaxLines) problems.add('נקטע: "$text"');
          }
          expect(problems, isEmpty);

          // PR #8506 (Nathaniel): ברוחב ברירת המחדל של החלונית (350, תוכן
          // 318) הבורר נכנס בשורה אחת בריווח הצר, ושתי שורות רק כשבאמת צריך.
          final rows = find
              .descendant(
                of: scopeTile,
                matching: find.byWidgetPredicate(
                  (widget) => widget is SegmentedButton,
                ),
              )
              .evaluate()
              .toList();
          if (width == 318 && scale == 1.0) expect(rows, hasLength(1));
          // שתי שורות הן פקד אחד: בלי רווח ביניהן (קו משותף), ומעוגלות רק
          // בפינות החיצוניות.
          if (rows.length == 2) {
            final top = tester.getRect(find.byWidget(rows[0].widget));
            final bottom = tester.getRect(find.byWidget(rows[1].widget));
            expect(bottom.top, lessThan(top.bottom), reason: 'רווח בין השורות');
            BorderRadius radiusOf(Element row) {
              final style = (row.widget as SegmentedButton).style!;
              final shape =
                  style.shape!.resolve(const <WidgetState>{})!
                      as RoundedRectangleBorder;
              return shape.borderRadius.resolve(TextDirection.rtl);
            }

            expect(radiusOf(rows[0]).bottomLeft, Radius.zero);
            expect(radiusOf(rows[0]).bottomRight, Radius.zero);
            expect(radiusOf(rows[1]).topLeft, Radius.zero);
            expect(radiusOf(rows[1]).topRight, Radius.zero);
            expect(radiusOf(rows[0]).topLeft, isNot(Radius.zero));
            expect(radiusOf(rows[1]).bottomRight, isNot(Radius.zero));
          }
        });
      }
    }
  });
}

/// רוחב המילה הארוכה ב-[text], בסגנון של [paragraph].
double _longestWordWidth(RenderParagraph paragraph, String text) {
  var longest = 0.0;
  for (final word in text.split(RegExp(r'\s+'))) {
    final painter = TextPainter(
      text: TextSpan(text: word, style: paragraph.text.style),
      textDirection: TextDirection.rtl,
      textScaler: paragraph.textScaler,
    )..layout();
    if (painter.width > longest) longest = painter.width;
    painter.dispose();
  }
  return longest;
}

bool _insideDropdown(Element element) {
  var found = false;
  element.visitAncestorElements((ancestor) {
    found = ancestor.widget.runtimeType.toString().startsWith(
      'AppDropdownField',
    );
    return !found;
  });
  return found;
}
