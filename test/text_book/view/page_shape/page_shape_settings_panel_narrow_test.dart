// issue #7664: בחלונית צרה, כותרות ותיאורים בהגדרות צורת הדף נשברו אות-אות
// והתוויות בבורר התחום נקטעו ("ספ ר...").

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';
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
