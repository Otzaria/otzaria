import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/text_anchor/anchor_letters.dart';
import 'package:otzaria/book_common/text_anchor/anchor_matcher.dart';
import 'package:otzaria/book_common/text_anchor/anchor_paragraphs.dart';

/// החיפוש בספר, עם האינדקס ובלעדיו, מול בדיקה של כל שורה בפני עצמה.
void main() {
  test('חיפוש בספר מוצא בדיוק את השורות שהבדיקה המלאה מוצאת', () {
    final r = Random(5);
    // מעט מילים, ניקוד, אות נדירה שאינה בתחום הרגיל ושורות ריקות.
    const words = [
      'אמר',
      'רבא',
      'הלכה',
      'כָּל',
      'כלי',
      'תנו',
      'רבנן',
      'ד',
      '𐤀ב',
    ];
    String line() => r.nextInt(12) == 0
        ? ''
        : [
            for (var i = 0; i < 1 + r.nextInt(9); i++)
              words[r.nextInt(words.length)],
          ].join(r.nextInt(5) == 0 ? ', ' : ' ');
    var found = 0;
    for (var round = 0; round < 40; round++) {
      final lines = [for (var i = 0; i < 60; i++) line()];
      final used = AnchorParagraphs(lines);
      // אחרי הרבה חיפושים נבנה אינדקס; [fresh] סורקת את הטקסט.
      for (var i = 0; i < 40; i++) {
        used.linesContaining('הלכהכל').toList();
      }
      for (var k = 0; k < 40; k++) {
        final text = lines[r.nextInt(lines.length)];
        if (text.isEmpty) continue;
        final all = text.split(' ');
        final from = r.nextInt(all.length);
        final to = from + 1 + r.nextInt(min(3, all.length - from));
        final keep = r.nextInt(4);
        final query = AnchorQuery(
          before: all
              .sublist(max(0, from - keep), from)
              .map((w) => '$w ')
              .join(),
          text: all.sublist(from, to).join(' '),
          after: all
              .sublist(to, min(all.length, to + keep))
              .map((w) => ' $w')
              .join(),
          atStart: from == 0,
          atEnd: to == all.length,
        );
        List<({int line, bool single})> places(AnchorParagraphs p) =>
            p.placesOf(query).toList();
        final expected = [
          for (final (i, line) in lines.indexed)
            if (anchorCandidates(AnchorLetters.ofHtml(line), query)
                    .where(
                      (c) =>
                          anchorFitsWhole(AnchorLetters.ofHtml(line), query, c),
                    )
                    .length
                case final n when n > 0)
              (line: i, single: n == 1),
        ];
        final fresh = AnchorParagraphs(lines);
        expect(places(fresh), expected, reason: '$query');
        expect(places(used), expected);
        found += expected.length;
        final context = r.nextInt(query.contextLength + 1);
        final fitting = [
          for (var i = 0; i < lines.length; i++)
            if (fresh.contextIn(i, query) >= context) i,
        ];
        for (final paragraphs in [fresh, used]) {
          expect(
            paragraphs.linesFitting(query, context: context),
            fitting,
            reason: 'context $context',
          );
        }
        final needle = String.fromCharCodes(query.needle);
        final containing = [
          for (var i = 0; i < lines.length; i++)
            if (fresh.joined(i).contains(needle)) i,
        ];
        expect(fresh.linesContaining(needle), containing);
        expect(used.linesContaining(needle), containing);
      }
    }
    expect(found, greaterThan(1000));
  });
}
