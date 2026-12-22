
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/utils/literal_search_pattern.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text;
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

void main() {

  test('סימני combining נשארים צמודים מעבר לעיצוב ולא מחליפים אות בסיס', () {
    for (final (html, expected) in [
      ('מ\u0307<b><sup>נ\u0307</sup></b>שה', 'מ\u0307נ\u0307שה'),
      ('\u0307<sup>נ</sup>שה', '\u0307 נ שה'),
      ('מ<b><sup>נ</sup></b>ַשה', 'מנַשה'),
      ('מ<sup>נ</sup>', 'מ נ '),
      ('מ<b><sup>נש</sup></b>ה', 'מ נש ה'),
      ('מ<sup><b>נ </b></sup>שה', 'מ נ  שה'),
    ]) {
      expect(text.stripHtmlForSearch(html), expected, reason: html);
    }
  });

  test('גבולות חלקיים וטווחי UTF16 נבדקים בהקשר HTML מלא', () {
    for (final html in [
      '😀 מ<b><sup>נ</sup></b>שה',
      '😀 מ\u200F<sup><b>נ\u034F</b></sup>\u2069שה',
    ]) {
      final ranges = text.computeHighlightRanges(html, 'מנשה');
      expect(ranges, [
        [3, html.length],
      ]);
      final clean = cleanLineForSearch(html);
      for (final query in ['מנשה ', ' מנשה', 'מנ ', ' מנ', 'נש ', ' נש']) {
        final found = buildLiteralPattern(
          query,
          wholeWord: false,
        )!.regExp.hasMatch(clean);
        expect(
          text.countMatches(html, query, partialWordMatch: true) > 0,
          found,
          reason: '$query: $html',
        );
      }
    }
    const numeric = 'תורה<sup>30</sup>המשך';
    expect(text.countMatches(numeric, 'תורה ', partialWordMatch: true), 1);
  });

  test('BOM שקוף במילה ובשאילתה, כמו יתר תווי הכיווניות', () async {
    expect(normalizeLiteralQuery('מ\uFEFFנשה'), 'מנשה');
    final found = await searchInContent(
      content: ['מנשה', 'מ\uFEFFנשה'],
      query: 'מ\uFEFFנשה',
    );
    expect(found.map((r) => r.index), [0, 1]);
  });

  test('הדגשת sup/sub שומרת על האות התלויה ועל עיצוב המספר התחתי', () {
    for (final html in [
      'מְ<sup>נַ</sup>שֶּׁה',
      'מ<b><sup>נ</sup></b>שה',
      'מ<sub>נ</sub>שה',
    ]) {
      final rendered = TextRendererService.processText(
        html,
        const RenderSettings(searchText: 'מנשה', formatParentheses: false),
      );
      expect(rendered, contains('color: otzaria-search-hit'), reason: html);
      expect(
        text.removeSearchInvisibles(
          text.removeVolwels(text.stripHtmlIfNeeded(rendered)),
        ),
        'מנשה',
      );
    }
    final sub = TextRendererService.processText(
      'א<sub>30</sub>ב',
      const RenderSettings(searchText: '30', formatParentheses: false),
    );
    expect(sub, contains('color: otzaria-search-hit'));
    expect(text.removeSearchInvisibles(text.stripHtmlIfNeeded(sub)), 'א₃₀ב');
    expect(
      TextRendererService.processText(
        'א<sub> 30 </sub>ב',
        const RenderSettings(formatParentheses: false),
      ),
      'א\u2066₃₀\u2069ב',
    );
  });

  test('המנוע המקובע דורש סכמה 12 עם שדות הדגשת מקור', () async {
    final root = Directory.systemTemp.createTempSync('script_schema_');
    addTearDown(() => root.deleteSync(recursive: true));
    final compatibility = await engine.checkIndexCompatibility(path: root.path);
    expect(compatibility.requiredSchemaVersion, 12);
  });
}
