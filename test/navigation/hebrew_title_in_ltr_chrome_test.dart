import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/navigation/view/tab_visuals.dart';
import 'package:otzaria/settings/l10n/chrome_directionality.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/l10n/settings_text_scope.dart';

/// issue #8372: בממשק באנגלית הכרום LTR, ופיסוק בסוף שם עברי ("ה:", "א'")
/// קפץ לצד הנגדי — לתחילת המילה העברית.
void main() {
  Future<void> pumpTitle(
    WidgetTester tester,
    String title, {
    SettingsLanguage language = SettingsLanguage.english,
    String? location,
    String? bookTitle,
    double width = 600,
  }) => tester.pumpWidget(
    SettingsTextScope(
      language: language,
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: ChromeDirectionality(
          child: DefaultTextStyle(
            style: const TextStyle(fontSize: 10),
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: Builder(
                  builder: (context) => buildFadedTabTitle(
                    context,
                    title,
                    location: location,
                    bookTitle: bookTitle,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  /// הפסקה שמציגה את [char], והקצה השמאלי של התו הזה בה.
  (RenderParagraph, double) leftOf(WidgetTester tester, String char) {
    for (final paragraph in tester.renderObjectList<RenderParagraph>(
      find.byType(RichText),
    )) {
      final text = paragraph.text.toPlainText();
      final index = text.lastIndexOf(char);
      if (index < 0) continue;
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: index, extentOffset: index + char.length),
      );
      return (paragraph, boxes.single.left);
    }
    throw StateError('"$char" לא מוצג');
  }

  /// הקצה השמאלי של כל אחת מהאותיות העבריות ב-[paragraph].
  List<double> hebrewLefts(RenderParagraph paragraph) {
    final text = paragraph.text.toPlainText();
    return [
      for (var i = 0; i < text.length; i++)
        if (RegExp(r'[א-ת]').hasMatch(text[i]))
          paragraph
              .getBoxesForSelection(
                TextSelection(baseOffset: i, extentOffset: i + 1),
              )
              .single
              .left,
    ];
  }

  testWidgets('נקודתיים בסוף שם עברי נשארות בסופו (משמאל) בכרום LTR', (
    tester,
  ) async {
    await pumpTitle(tester, 'טורי אבן ראש השנה ה:');
    final (paragraph, colon) = leftOf(tester, ':');
    for (final letter in hebrewLefts(paragraph)) {
      expect(colon, lessThan(letter));
    }
  });

  testWidgets('גרש בסוף שם עברי (סדר א\') נשאר אחרי האות בכרום LTR', (
    tester,
  ) async {
    await pumpTitle(tester, "סדר א'");
    final (paragraph, geresh) = leftOf(tester, "'");
    for (final letter in hebrewLefts(paragraph)) {
      expect(geresh, lessThan(letter));
    }
  });

  testWidgets('מיקום שמוצג לצד שם הספר: הפיסוק בסופו נשאר בצד שלו', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpTitle(
      tester,
      'בראשית, פרק א:',
      location: 'פרק א:',
    );
    final (paragraph, colon) = leftOf(tester, ':');
    for (final letter in hebrewLefts(paragraph)) {
      expect(colon, lessThan(letter));
    }
  });

  testWidgets('מיקום שמוצג בנפרד כשאין מקום: הפיסוק בסופו נשאר בצד שלו', (
    tester,
  ) async {
    // 18 תווים × 10 = 180px לא נכנסים ב-150: שם הספר נדהה והמיקום נשאר שלם.
    await pumpTitle(
      tester,
      'אבגדהוזחטי, פרק א:',
      location: 'פרק א:',
      width: 150,
    );
    final (paragraph, colon) = leftOf(tester, ':');
    expect(paragraph.text.toPlainText(), contains(','));
    for (final letter in hebrewLefts(paragraph)) {
      expect(colon, lessThan(letter));
    }
  });

  testWidgets('שם אנגלי נשאר LTR: הנקודתיים בסוף מימין', (tester) async {
    await pumpTitle(tester, 'Rosh Hashanah 5:');
    final (paragraph, colon) = leftOf(tester, ':');
    expect(paragraph.text.toPlainText(), 'Rosh Hashanah 5:');
    final h = leftOf(tester, 'R').$2;
    expect(colon, greaterThan(h));
  });

  testWidgets('בממשק עברי הכותרת לא משתנה', (tester) async {
    await pumpTitle(
      tester,
      'טורי אבן ראש השנה ה:',
      language: SettingsLanguage.hebrew,
    );
    final (paragraph, _) = leftOf(tester, ':');
    expect(paragraph.text.toPlainText(), 'טורי אבן ראש השנה ה:');
  });
}
