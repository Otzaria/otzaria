import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_fonts.dart';

import 'golden_fonts.dart';

/// The reader explicitly requests these bundled families; loading only the UI
/// family leaves its glyph geometry in flutter_tester's square fallback font.
Future<void> loadReadingCaretFonts({
  String readingFamily = AppFonts.defaultFont,
  bool includeUiAndCommentary = true,
}) async {
  if (includeUiAndCommentary) await loadGoldenFonts();
  final families = {
    readingFamily: [
      'fonts/FrankRuehlCLM-Medium.ttf',
      'fonts/FrankRuehlCLM-Bold.ttf',
    ],
    if (includeUiAndCommentary)
      AppFonts.defaultCommentatorsFont: [
        'fonts/NotoRashiHebrew-VariableFont_wght.ttf',
      ],
  };
  for (final entry in families.entries) {
    final family = AppFonts.renderFontFamily(entry.key)!;
    final loader = FontLoader(family);
    for (final asset in entry.value) {
      loader.addFont(rootBundle.load(asset));
    }
    await loader.load();
    for (final weight in [FontWeight.normal, FontWeight.bold]) {
      double width(String? family) {
        final painter = TextPainter(
          text: TextSpan(
            text: 'בְּרֵאשִׁית אבג iW',
            style: TextStyle(
              fontFamily: family,
              fontSize: 22,
              fontWeight: weight,
              fontVariations: AppFonts.boldFontVariations(family, weight),
            ),
          ),
          textDirection: TextDirection.rtl,
        )..layout();
        final result = painter.width;
        painter.dispose();
        return result;
      }

      final actual = width(family);
      final squareFallback = width(null);
      expect(family, entry.key);
      expect(actual, greaterThan(0));
      expect(
        actual,
        isNot(closeTo(squareFallback, 0.5)),
        reason: '$family must use bundled glyphs, not the square fallback.',
      );
      debugPrint(
        'CARET_FONT family=$family weight=${weight.value} '
        'width=$actual fallbackWidth=$squareFallback',
      );
    }
  }
}
