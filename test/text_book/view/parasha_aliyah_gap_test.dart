import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/utils/inline_section_markers.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/smart_text_widget.dart';

import '../../test_helpers/memory_cache_provider.dart';

/// הכותרות כפי שהקורא מזריק אותן מעל השורה, בגופן הספרים.
Future<Map<String, Rect>> _render(
  WidgetTester tester,
  List<InlineSectionHeading> headings,
) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppThemeData.light(
        compactMenuMode: false,
        AppThemeData.createColorScheme(Colors.deepPurple, Brightness.light),
      ),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: SmartTextWidget(
            text: sectionHeadingsHtml(headings),
            settings: const RenderSettings(
              fontSize: 20,
              fontFamily: 'FrankRuhlCLM',
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return {
    for (final h in headings)
      h.label: tester.getRect(
        find.textContaining(h.label, findRichText: true).first,
      ),
  };
}

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    final books = FontLoader('FrankRuhlCLM');
    for (final weight in ['Medium', 'Bold']) {
      books.addFont(rootBundle.load('fonts/FrankRuehlCLM-$weight.ttf'));
    }
    await books.load();
  });

  testWidgets('"ראשון" is right under the parasha heading (issue #8226)', (
    tester,
  ) async {
    final rects = await _render(tester, const [
      (label: 'פרשת ויחי', kind: InlineSectionHeadingKind.section),
      (label: 'ראשון', kind: InlineSectionHeadingKind.aliyah),
    ]);
    final gap = rects['ראשון']!.top - rects['פרשת ויחי']!.bottom;
    expect(gap, lessThan(2));
  });

  testWidgets('an aliyah alone sits where it sat before', (tester) async {
    // כותרת שפותחת את הבלוק לא מקבלת מרווח מעליה, ולכן "שני" בין פסוקים
    // נשאר במקומו גם בלי ה-margin-top.
    final alone = await _render(tester, const [
      (label: 'שני', kind: InlineSectionHeadingKind.aliyah),
    ]);
    expect(alone['שני']!.top, 0);
  });
}
