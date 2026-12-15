import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/utils/daf_heading_range.dart';
import 'package:otzaria/text_book/utils/section_source_links.dart';

/// תוכן העניינים של עירובין בספרייה v43 (שורות מבוססות אפס, 3854 שורות).
List<TocEntry> _eruvinToc() {
  final root = TocEntry(text: 'עירובין', index: 0, level: 0);
  root.children.addAll([
    for (final (text, index) in [
      ('דף ב.', 1),
      ('דף ב:', 16),
      ('דף ג.', 33),
      ('דף יז.', 586),
      ('דף יז:', 609),
      ('דף יח.', 630),
      ('דף קד:', 3823),
      ('דף קה.', 3841),
    ])
      TocEntry(text: text, index: index, parent: root),
  ]);
  return [root];
}

final _eruvin = TextBook(title: 'עירובין', categoryId: 14);

/// היעד המוצהר של הפסקה הראשונה תחת הכותרת (index2 מבוסס 1, כמו ב-Link).
Link _source(int targetLine, {String title = 'עירובין'}) => Link(
  heRef: 'מפרש',
  index1: 1,
  path2: title,
  index2: targetLine,
  connectionType: LinkTypes.source,
  targetCategoryId: 14,
  targetSource: BookSource.official,
  baseProvenance: 2,
);

DafHeadingSources _sources({
  Future<List<TocEntry>> Function(TextBook)? tocOf,
  List<String>? requested,
}) => DafHeadingSources(
  tractateOf: (link) async {
    requested?.add(link.path2);
    return link.path2 == 'עירובין' ? _eruvin : null;
  },
  tocOf: tocOf ?? (_) async => _eruvinToc(),
  lineCountOf: (_) async => 3854,
);

Future<(int, int?)> _range(Link source, String heading) async {
  final link = await dafHeadingSourceRange(
    source,
    heading,
    sources: _sources(),
  );
  return (link.index2, link.index2End);
}

void main() {
  group('כותרת דף במפרש על הבבלי מקשרת לכל העמוד (issue #6967)', () {
    // גבולות העמוד שמדד Y-PLONI ב-v43 (מבוססי אפס, כולל): +1 ב-Link.
    test('רש"י עירובין יז: — שורות 610–629', () async {
      // הדיבור הראשון ברש"י (שורה 780) מוצהר על עירובין שורה 610.
      expect(await _range(_source(611), '<h2>דף יז:</h2>'), (611, 630));
    });

    test('תוספות עירובין יז: — שורות 610–629', () async {
      // הדיבור הראשון בתוספות (שורה 166) מוצהר על עירובין שורה 614.
      expect(await _range(_source(615), '<h2>דף יז:</h2>'), (611, 630));
    });

    test(
      'רשב"א עירובין ב. — שורות 2–15, גם כשהדיבור הראשון בעמוד הבא',
      () async {
        // הדיבור הראשון ברשב"א (שורה 3) מוצהר על עירובין שורה 25 (דף ב:).
        expect(await _range(_source(26), '<h2>דף ב.</h2>'), (3, 16));
      },
    );

    test('העמוד האחרון נגמר בסוף המסכת', () async {
      expect(await _range(_source(3842), '<h2>דף קה.</h2>'), (3843, 3854));
    });

    test('כותרת שאינה כותרת דף (שולחן ערוך) — הקישור לא משתנה', () async {
      final requested = <String>[];
      final source = _source(5, title: 'שולחן ערוך יורה דעה');
      final link = await dafHeadingSourceRange(
        source,
        '<h2>סימן א</h2>',
        sources: _sources(requested: requested),
      );
      expect(link, same(source));
      expect(requested, isEmpty);
    });

    test(
      'יעד שאינו מסכת בבלי, או עמוד שאינו בתוכן העניינים — ללא שינוי',
      () async {
        final other = _source(5, title: 'ירושלמי עירובין');
        expect(
          await dafHeadingSourceRange(other, 'דף ב.', sources: _sources()),
          same(other),
        );
        final source = _source(611);
        expect(
          await dafHeadingSourceRange(source, 'דף רכ.', sources: _sources()),
          same(source),
        );
      },
    );

    test('תשובה שהתיישנה אינה מוצגת ואינה נפתחת', () async {
      final pending = <Completer<List<TocEntry>>>[];
      final latest = LatestDafHeadingSource(
        sources: _sources(
          tocOf: (_) {
            pending.add(Completer());
            return pending.last.future;
          },
        ),
      );
      final delivered = <int?>[];
      void deliver(Link link) => delivered.add(link.index2End);

      latest.resolve(_source(611), 'דף יז:', deliver);
      latest.resolve(_source(2), 'דף ב.', deliver);
      await pumpEventQueue();
      for (final completer in pending.reversed) {
        completer.complete(_eruvinToc());
      }
      await pumpEventQueue();
      expect(delivered, [16], reason: 'רק הבקשה האחרונה');

      latest.resolve(_source(611), 'דף יז:', deliver);
      await pumpEventQueue();
      latest.cancel();
      pending.last.complete(_eruvinToc());
      await pumpEventQueue();
      expect(delivered, [16], reason: 'ביטול (הסמן עזב) מבטל גם תשובה ממתינה');

      final shulchanAruch = _source(5, title: 'שולחן ערוך יורה דעה');
      final immediate = <Link>[];
      latest.resolve(shulchanAruch, 'סימן א', immediate.add);
      expect(immediate.single, same(shulchanAruch), reason: 'מיד, כמו קודם');
    });
  });

  test('קישור כותרת נושא את שורת הכותרת; סמן סעיף לא', () {
    final lines = ['<h2>דף ב.</h2>', 'דיבור ראשון'];
    String? headingOf({String? marker}) {
      final decorated = decorateSectionSource(
        html: lines[0],
        lines: lines,
        lineIndex: 0,
        marker: marker,
        sourceAt: (_) => _source(2),
        sourceBookKey: 'key',
      );
      final url = html
          .parseFragment(decorated)
          .querySelector('a')!
          .attributes['href']!;
      return sectionHeadingFromUrl(url, lines);
    }

    expect(headingOf(), '<h2>דף ב.</h2>');
    expect(headingOf(marker: 'א'), isNull);
  });
}
