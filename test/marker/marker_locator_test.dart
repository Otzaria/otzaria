import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/text_anchor/anchor_matcher.dart';
import 'package:otzaria/book_common/text_anchor/range_anchor_locator.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/services/marker_locator.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';

import 'marker_test_helpers.dart';

/// עוגן כפי שהקורא יוצר אותו, למופע ה-[occurrence] של [phrase] ב-[source].
MarkerSegment _mark(String source, String phrase, {int occurrence = 0}) =>
    segmentFor(0, source, phrase, occurrence: occurrence);

RangeAnchorLocation _locate(MarkerSegment segment, String text) =>
    locateMarkerSegment(segment, text);

/// הטקסט שנמצא, לפי גבולות ה-grapheme של המיקום.
String _shown(RangeAnchorLocation location, String text) => text.characters
    .toList()
    .sublist(location.range!.start.grapheme, location.range!.end.grapheme)
    .join();

void main() {
  const genesis = 'בראשית ברא אלהים את השמים ואת הארץ';

  test('unchanged text: the stored place', () {
    final mark = _mark(genesis, 'השמים');
    final found = _locate(mark, genesis);
    expect(found.status, AnchorMatchStatus.found);
    expect(found.range!.start.grapheme, mark.start);
  });

  test('words added before the mark: found where the text moved', () {
    const now = 'פתיחה $genesis';
    final found = _locate(_mark(genesis, 'השמים'), now);
    expect(found.status, AnchorMatchStatus.found);
    expect(found.range!.start.grapheme, now.indexOf('השמים'));
  });

  test('punctuation at the edges of the mark stays in the found place', () {
    const was = 'ואמר רבא, הלכה כמותו "בכל מקום" ולא כמותם';
    const now = 'ועוד ואמר רבא, הלכה כמותו "בכל מקום" ולא כמותם';
    final comma = _locate(_mark(was, 'רבא,'), now);
    expect(_shown(comma, now), 'רבא,');
    final quoted = _locate(_mark(was, '"בכל מקום"'), now);
    expect(_shown(quoted, now), '"בכל מקום"');
    // הפיסוק הוסר בעדכון: נמצאות האותיות.
    final gone = _locate(_mark(was, 'רבא,'), now.replaceAll(',', ''));
    expect(_shown(gone, now.replaceAll(',', '')), 'רבא');
  });

  test('a line inserted with the same opening words is not the mark', () {
    final location = _locate(
      _mark('אמר רבי יוחנן שלשה דברים נאמרו בצדיקים', 'אמר רבי'),
      'אמר רבי עקיבא חביב אדם שנברא בצלם',
    );
    expect(location.status, isNot(AnchorMatchStatus.found));
  });

  test('nikud added by the library: still found', () {
    const now = 'בְּרֵאשִׁית בָּרָא אֱלֹהִים אֵת הַשָּׁמַיִם';
    final found = _locate(
      _mark('בראשית ברא אלהים את השמים', 'ברא אלהים'),
      now,
    );
    expect(found.status, AnchorMatchStatus.found);
    expect(_shown(found, now), 'בָּרָא אֱלֹהִים');
  });

  test('one mark fixed inside the marked word: still found', () {
    final found = _locate(
      _mark('וַיֹּאמֶר אֱלֹהִים יְהִי אוֹר', 'אֱלֹהִים'),
      'וַיֹּאמֶר אֱלֹהִים֙ יְהִי אוֹר',
    );
    expect(found.status, AnchorMatchStatus.found);
  });

  test('a short word with one weak side of context does not move', () {
    final location = _locate(
      _mark('תנו רבנן שלשה שותפין יש באדם הקדוש ברוך הוא ואביו ואמו', 'הוא'),
      'מעשה באחד שאמר הוא ואבד את כספו',
    );
    expect(location.status, AnchorMatchStatus.uncertain);
  });

  test('the nearest occurrence without context is not taken', () {
    const line = 'אמר ליה רב פפא לאביי ואמר ליה אביי לרב פפא';
    final location = _locate(
      _mark(line, 'רב פפא'),
      'שאלו רב פפא ואמר רב פפא',
    );
    expect(location.status, isNot(AnchorMatchStatus.found));
  });

  test('the same place in changed text must still agree in context', () {
    // אותו מיקום ואותה מילה, אבל כל מה שסביבה אחר.
    final location = _locate(
      _mark('ויאמר משה אל העם אל תיראו התיצבו וראו', 'אל העם'),
      'וידבר אהרן אל העם כל הדברים אשר דבר',
    );
    expect(location.status, isNot(AnchorMatchStatus.found));
  });

  test('two equally good places are not guessed', () {
    const old = 'וזה לשונו אמר רבא הלכה כך ונראה שזה עיקר';
    final location = _locate(
      _mark(old, 'אמר רבא'),
      '$old. ועוד שם: $old',
    );
    expect(location.status, AnchorMatchStatus.uncertain);
  });

  test('text that is gone is not found', () {
    expect(
      _locate(_mark(genesis, 'השמים'), 'טקסט אחר לגמרי').status,
      AnchorMatchStatus.notFound,
    );
  });

  test('spaces, punctuation and maqaf do not matter', () {
    const now = 'בראשית, ברא־אלהים: את  השמים; ואת הארץ.';
    final found = _locate(_mark(genesis, 'אלהים את השמים'), now);
    expect(found.status, AnchorMatchStatus.found);
    expect(_shown(found, now), 'אלהים: את  השמים');
  });

  test('an anchor saved with only the normalized context still works', () {
    final real = _mark(genesis, 'השמים').range;
    PluginAnchorContext normalizedOnly(PluginAnchorContext c) =>
        PluginAnchorContext(
          raw: '',
          normalized: c.normalized,
          maxGraphemes: c.maxGraphemes,
          actualGraphemes: c.actualGraphemes,
          truncatedAtBoundary: c.truncatedAtBoundary,
        );
    final old = MarkerSegment(
      sectionIndex: 0,
      range: PluginTextRangeAnchor(
        layer: real.layer,
        start: real.start,
        end: real.end,
        exactText: real.exactText,
        beforeText: normalizedOnly(real.beforeText),
        afterText: normalizedOnly(real.afterText),
        occurrenceIndexInSection: real.occurrenceIndexInSection,
        occurrenceCountInSection: real.occurrenceCountInSection,
      ),
    );
    const now = 'פתיחה ארוכה $genesis';
    final found = _locate(old, now);
    expect(found.status, AnchorMatchStatus.found);
    expect(found.range!.start.grapheme, now.indexOf('השמים'));
  });

  test('an imported anchor without context is found only at its place', () {
    final real = _mark('אלף בית גימל', 'בית').range;
    const none = PluginAnchorContext(
      raw: '',
      normalized: '',
      maxGraphemes: 30,
      actualGraphemes: 0,
      truncatedAtBoundary: true,
    );
    final imported = MarkerSegment(
      sectionIndex: 0,
      range: PluginTextRangeAnchor(
        layer: real.layer,
        start: real.start,
        end: real.end,
        exactText: real.exactText,
        beforeText: none,
        afterText: none,
        occurrenceIndexInSection: 0,
        occurrenceCountInSection: 1,
      ),
    );
    expect(
      _locate(imported, 'אלף בית גימל דלת').status,
      AnchorMatchStatus.found,
    );
    expect(
      _locate(imported, 'אלף גימל דלת בית').status,
      AnchorMatchStatus.uncertain,
    );
  });

  test('a fresh anchor and a mark shown once behave the same', () {
    // לפני התיקון ההקשר המנורמל נחתך ברווח רק ביצירה, ולכן עוגן שלא הוצג
    // מעולם אבד בכל תוספת טקסט לפניו.
    final mark = _mark(genesis, 'השמים');
    expect(mark.range.beforeText.normalized.endsWith(' '), isFalse);
    for (final now in ['פתיחה $genesis', '$genesis סוף', 'א $genesis ב']) {
      final found = _locate(mark, now);
      expect(found.status, AnchorMatchStatus.found, reason: now);
      expect(found.range!.start.grapheme, now.indexOf('השמים'), reason: now);
    }
  });
}
