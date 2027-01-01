import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/text_source_map.dart';
import 'package:otzaria/plugins/services/text_source_map_service.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

void main() {
  const service = TextSourceMapService();

  test('ממפה טקסט זהה כ-identity ומחשב offsets בכל יחידות Unicode', () {
    final map = service.build(
      bookId: 'book',
      sectionIndex: 3,
      rawText: 'א😀ב',
      settings: const RenderSettings(formatParentheses: false),
    );

    expect(map.sourceText, 'א😀ב');
    expect(map.renderedText, 'א😀ב');
    expect(map.sourceTextHash, map.renderedTextHash);
    expect(map.mappings, hasLength(1));
    expect(map.mappings.single.kind, PluginTextSourceMapKind.identity);
    expect(map.mappings.single.sourceEnd.grapheme, 3);
    expect(map.mappings.single.sourceEnd.codePoint, 3);
    expect(map.mappings.single.sourceEnd.utf16, 4);
  });

  group('הערה מוטמעת שאינה מוצגת בשורה', () {
    const raw =
        'אמר רבא<sup class="footnote-marker">1</sup>'
        '<i class="footnote">כן הוא בכ"י</i> הלכה כך';
    PluginTextSourceMap build(RenderSettings settings) => service.build(
      bookId: 'book',
      sectionIndex: 0,
      rawText: raw,
      settings: settings,
    );
    String source(PluginTextSourceMap map, String shown) {
      final at = map.renderedText.indexOf(shown);
      final start = map.renderedText.substring(0, at).characters.length;
      return map.sourceText.characters
          .getRange(
            service.renderedBoundaryToSource(map, start, selectionStart: true),
            service.renderedBoundaryToSource(
              map,
              start + shown.characters.length,
            ),
          )
          .string;
    }

    test('גוף ההערה הוא מקטע נסתר אחד, במקומו', () {
      final map = build(const RenderSettings(formatParentheses: false));
      final hidden = map.mappings.where(
        (s) => s.kind == PluginTextSourceMapKind.hidden,
      );
      expect(hidden, hasLength(1));
      expect(
        map.sourceText.substring(
          hidden.single.sourceStart.utf16,
          hidden.single.sourceEnd.utf16,
        ),
        'כן הוא בכ"י',
      );
    });

    test('מילה לפני ההערה ואחריה ממופה למילה עצמה', () {
      for (final settings in const [
        RenderSettings(),
        RenderSettings(removePunctuation: true),
        RenderSettings(hideNoteMarkers: true),
      ]) {
        final map = build(settings);
        expect(source(map, 'רבא'), 'רבא');
        expect(source(map, 'הלכה'), 'הלכה');
      }
    });
  });

  test('ניקוד ורצפי אימוג׳י נשארים גרפמות שלמות במיפוי דו־כיווני', () {
    const raw = 'אָב👩‍👩‍👧‍👦🇮🇱גְד';
    final map = service.build(
      bookId: 'book',
      sectionIndex: 0,
      rawText: raw,
      settings: const RenderSettings(
        removeNikud: true,
        removeTeamim: true,
        formatParentheses: false,
      ),
    );

    expect(map.sourceText, raw);
    expect(map.renderedText, 'אב👩‍👩‍👧‍👦🇮🇱גד');
    expect(map.sourceGraphemeLength, 6);
    expect(map.renderedGraphemeLength, 6);
    expect(map.mappings.last.sourceEnd.toJson(), {
      'grapheme': 6,
      'codePoint': 15,
      'utf16': 21,
    });
    expect(map.mappings.last.renderedEnd.toJson(), {
      'grapheme': 6,
      'codePoint': 13,
      'utf16': 19,
    });
    for (var boundary = 0; boundary <= 6; boundary++) {
      expect(service.sourceBoundaryToRendered(map, boundary), boundary);
      expect(service.renderedBoundaryToSource(map, boundary), boundary);
    }
  });
  test('תגי HTML אינם חלק משכבת המקור הטקסטואלית', () {
    final map = service.build(
      bookId: 'book',
      sectionIndex: 0,
      rawText: '<b>שלום</b> עולם',
      settings: const RenderSettings(formatParentheses: false),
    );

    expect(map.sourceText, 'שלום עולם');
    expect(map.renderedText, 'שלום עולם');
    expect(map.mappings.single.kind, PluginTextSourceMapKind.identity);
  });

  test('ניקוד שמוסר מהתצוגה ממופה כהחלפת grapheme', () {
    final map = service.build(
      bookId: 'book',
      sectionIndex: 0,
      rawText: 'אָב',
      settings: const RenderSettings(
        removeNikud: true,
        removeTeamim: false,
        formatParentheses: false,
      ),
    );

    expect(map.sourceText, 'אָב');
    expect(map.renderedText, 'אב');
    expect(
      map.mappings.map((segment) => segment.kind),
      contains(PluginTextSourceMapKind.substitution),
    );
  });

  test('כל אות מנוקדת ממופה לאותה אות בלי ניקוד וטעמים', () {
    const raw = 'בְּרֵאשִׁ֖ית בָּרָ֣א אֱלֹהִ֑ים אֵ֥ת הַשָּׁמַ֖יִם';
    final map = service.build(
      bookId: 'book',
      sectionIndex: 0,
      rawText: raw,
      settings: const RenderSettings(
        removeNikud: true,
        removeTeamim: true,
        formatParentheses: false,
      ),
    );

    expect(map.renderedText, 'בראשית ברא אלהים את השמים');
    for (var boundary = 0; boundary <= map.renderedGraphemeLength; boundary++) {
      expect(service.renderedBoundaryToSource(map, boundary), boundary);
      expect(service.sourceBoundaryToRendered(map, boundary), boundary);
    }
  });

  test('מקף שהוסר מהתצוגה אינו מזיז את המילים שאחריו', () {
    const raw = 'עַל־פְּנֵ֣י תְה֑וֹם, וְר֣וּחַ';
    final map = service.build(
      bookId: 'book',
      sectionIndex: 0,
      rawText: raw,
      settings: const RenderSettings(
        removeNikud: true,
        removeTeamim: true,
        removePunctuation: true,
        formatParentheses: false,
      ),
    );

    // "ורוח" אחרי הפסיק שהוסר.
    final rendered = map.renderedText.indexOf('ורוח');
    final source = raw.characters.toList().indexOf('וְ');
    expect(service.renderedBoundaryToSource(map, rendered), source);
    expect(service.sourceBoundaryToRendered(map, source), rendered);
  });

  test('החלפת שם בתצוגה אינה משנה את hash המקור', () {
    final plain = service.build(
      bookId: 'book',
      sectionIndex: 0,
      rawText: 'יהוה מלך',
      settings: const RenderSettings(
        replaceHolyNames: false,
        formatParentheses: false,
      ),
    );
    final replaced = service.build(
      bookId: 'book',
      sectionIndex: 0,
      rawText: 'יהוה מלך',
      settings: const RenderSettings(
        replaceHolyNames: true,
        formatParentheses: false,
      ),
    );

    expect(replaced.sourceTextHash, plain.sourceTextHash);
    expect(replaced.renderedTextHash, isNot(plain.renderedTextHash));
    expect(
      replaced.mappings.map((segment) => segment.kind),
      contains(PluginTextSourceMapKind.substitution),
    );
  });

  test('שינוי גופן אינו משנה אף hash טקסטואלי', () {
    final first = service.build(
      bookId: 'book',
      sectionIndex: 0,
      rawText: 'טקסט',
      settings: const RenderSettings(fontSize: 18),
    );
    final second = service.build(
      bookId: 'book',
      sectionIndex: 0,
      rawText: 'טקסט',
      settings: const RenderSettings(fontSize: 30),
    );

    expect(second.sourceTextHash, first.sourceTextHash);
    expect(second.renderedTextHash, first.renderedTextHash);
  });

  test('סמן שנפתח באות של המילה שאחריו אינו חלק מהמילה', () {
    String shownFor(String source, String shown, String word) {
      final map = service.buildFromProcessedHtml(
        bookId: 'book',
        sectionIndex: 0,
        rawText: source,
        processedHtml: shown,
      );
      final at = source.indexOf(word);
      return map.renderedText.substring(
        service.sourceBoundaryToRendered(map, at, rangeStart: true),
        service.sourceBoundaryToRendered(map, at + word.length),
      );
    }

    const source = 'תנו רבנן הלכה למשה מסיני';
    for (final shown in [
      'תנו רבנן ההלכה למשה מסיני',
      'תנו רבנן הה הלכה למשה מסיני',
      'תנו רבנן (ה) הלכה למשה מסיני',
    ]) {
      expect(shownFor(source, shown, 'הלכה'), 'הלכה', reason: shown);
      expect(shownFor(source, shown, 'רבנן'), 'רבנן', reason: shown);
      expect(shownFor(source, shown, 'למשה'), 'למשה', reason: shown);
    }
    // סמן בסוף מילה, שזהה לאות האחרונה שלה.
    expect(shownFor(source, 'תנו רבנן הלכהה למשה מסיני', 'הלכה'), 'הלכה');
  });

  test('תוספת ארוכה מחלון היישור אינה מזיזה את המילים שאחריה', () {
    const source = 'אמר רבא הלכה כבית הלל בכל מקום ובכל זמן';
    for (final length in [63, 64, 65, 400]) {
      final added = ('קצר ' * length).substring(0, length);
      for (final (from, to) in [
        (source, 'אמר רבא $added הלכה כבית הלל בכל מקום ובכל זמן'),
        ('אמר רבא $added הלכה כבית הלל בכל מקום ובכל זמן', source),
      ]) {
        final map = service.buildFromProcessedHtml(
          bookId: 'book',
          sectionIndex: 0,
          rawText: from,
          processedHtml: to,
        );
        final at = from.indexOf('הלל');
        expect(
          map.renderedText.substring(
            service.sourceBoundaryToRendered(map, at, rangeStart: true),
            service.sourceBoundaryToRendered(map, at + 3),
          ),
          'הלל',
          reason: '$length',
        );
      }
    }
  });

  test('היישור חוזר לטקסט אחרי הבדלים קצרים ותוספת ארוכה', () {
    final prefixSource = 'אב' * 300;
    final prefixDisplay = 'אג' * 300;
    const separator = ' ואז מופיע המשפט הבא: ';
    const suffix = 'הלכה כבית הלל בכל מקום ובכל זמן';
    final insertion = 'תוספת ' * 400;
    final source = '$prefixSource$separator$suffix';
    final display = '$prefixDisplay$separator$insertion$suffix';
    final map = service.buildFromProcessedHtml(
      bookId: 'book',
      sectionIndex: 0,
      rawText: source,
      processedHtml: display,
    );
    final start = source.indexOf(suffix);
    expect(
      service.sourceBoundaryToRendered(map, start, rangeStart: true),
      display.indexOf(suffix),
    );
    expect(
      service.sourceBoundaryToRendered(map, start + suffix.length),
      display.length,
    );
  });
}
