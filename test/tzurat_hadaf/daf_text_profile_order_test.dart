import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart'
    show wrapDivineNameSpans;
import 'package:otzaria/divine_names/models/divine_name_forms.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/utils/divine_name_markers.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_divine_names.dart';
import 'package:otzaria/tzurat_hadaf/utils/daf_page_text_profile.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text;
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

DafPage _page(List<DafRun> runs) => DafPage(
  tract: 'ברכות',
  page: 'ב-א',
  width: 1000,
  height: 1500,
  boldEm: 1,
  leadEm: 1,
  sources: const ['s'],
  sourceDetails: const [DafTextSource(ref: 's', title: 'ברכות', lineIndex: 1)],
  elements: [
    DafElement(classes: const ['line', 'g'], runs: runs),
  ],
);

List<String> _texts(DafPage page) => [
  for (final r in page.elements.single.runs) r.text,
];

DivineNameSpan _span(String line, String name, int kind, {int from = 0}) {
  final start = line.indexOf(name, from);
  return (start: start, end: start + name.length, kind: kind);
}

/// התוצאה של הקורא הרגיל לאותה שורה: סימנים, פיסוק, סמני השמות ושם הוי"ה.
String _regular(
  String line,
  List<DivineNameSpan> spans,
  TextDisplayProfile p,
) {
  var s = wrapDivineNameSpans(line, spans);
  s = text.removeMarks(s, nikud: p.removeNikud, teamim: p.removeTeamim);
  if (p.removePunctuation) s = text.removePunctuation(s);
  s = resolveDivineNameMarkers(
    s,
    substituteOtherNames: p.substituteDivineNames,
    holyNameStyle: p.replaceHolyNames ? p.holyNameStyle : null,
  );
  if (p.replaceHolyNames) s = text.replaceHolyNames(s, style: p.holyNameStyle);
  return s;
}

void main() {
  group('סדר הפעולות כמו בקורא הרגיל', () {
    const line = 'אָמַר אֲדֹנָ֣י יְהוָה, שַׁדַּי אֱלֹהִ֑ים: אָמַר';
    final spans = [
      _span(line, 'אֲדֹנָ֣י', DivineNameKind.adnut),
      _span(line, 'שַׁדַּי', DivineNameKind.shaddai),
      _span(line, 'אֱלֹהִ֑ים', DivineNameKind.elohim),
    ];
    final names = {0: divineNameWords(line, spans)};
    // הריצה הראשונה מסתיימת באות הראשונה של "אדני", כמו אות פתיחה מודגשת.
    final cut = line.indexOf('דֹנָ֣י');
    final page = _page([
      DafRun(line.substring(0, cut), const ['b'], const DafRunSource(0, 0)),
      DafRun(line.substring(cut), const [], const DafRunSource(0, 1)),
    ]);

    for (final nikud in MarkVisibility.values) {
      for (final teamim in TeamimVisibility.values) {
        for (final punctuation in MarkVisibility.values) {
          for (final divine in DivineNamesDisplay.values) {
            for (final holy in [
              HolyNameDisplay.asIs,
              HolyNameDisplay.hehApostrophe,
              HolyNameDisplay.kufKuf,
            ]) {
              final p = TextDisplayProfile(
                nikud: nikud,
                teamim: teamim,
                punctuation: punctuation,
                divineNames: divine,
                holyName: holy,
              );
              test('${p.removeNikud}/${p.removeTeamim}/'
                  '${p.removePunctuation}/${divine.name}/${holy.name}', () {
                final shown = applyDafTextProfile(page, p, divineNames: names);
                expect(_texts(shown).join(), _regular(line, spans, p));
              });
            }
          }
        }
      }
    }
  });

  test('הסתרת פיסוק אינה מוחקת את המקף של שם מוחלף', () {
    const line = 'אמר אדני שדי אמר';
    final spans = [
      _span(line, 'אדני', DivineNameKind.adnut),
      _span(line, 'שדי', DivineNameKind.shaddai),
    ];
    final shown = applyDafTextProfile(
      _page([const DafRun(line, [], DafRunSource(0, 0))]),
      const TextDisplayProfile(
        punctuation: MarkVisibility.hide,
        divineNames: DivineNamesDisplay.substitute,
      ),
      divineNames: {0: divineNameWords(line, spans)},
    );
    expect(
      _texts(shown).single,
      'אמר אד$kDivineNameHyphenני ש$kDivineNameHyphenדי אמר',
    );
  });

  group('פיסוק מוסר פעם אחת לכל שורת מקור', () {
    const hide = TextDisplayProfile(
      punctuation: MarkVisibility.hide,
      holyName: HolyNameDisplay.asIs,
    );
    List<String> shown(List<String> runs) => _texts(
      applyDafTextProfile(
        _page([
          for (var k = 0, w = 0; k < runs.length; k++)
            DafRun(
              runs[k],
              const [],
              DafRunSource(0, () {
                final first = w;
                w += wordRanges(runs[k]).length;
                return first;
              }()),
            ),
        ]),
        hide,
      ),
    );

    test('נקודה ונקודתיים באמצע השורה נמחקות גם בסוף ריצה', () {
      expect(shown(['בעית אימא: ', 'יליף לקרות. ', 'ולא זו:']), [
        'בעית אימא ',
        'יליף לקרות ',
        'ולא זו:',
      ]);
    });

    test('פיסוק עומד נעשה מצמד, ופיסוק בין אותיות נשאר בלי שאר הפיסוק', () {
      expect(shown(['עד חצות – בקריאת', ' אסירי-חשק, שמע א.ב.']), [
        'עד חצות $kDivineNameWordJoiner בקריאת',
        ' אסירי-חשק שמע א.ב.',
      ]);
    });

    test('פיסוק שנחתך לריצה משלו נעשה מצמד בלתי נראה', () {
      final page = _page(const [
        DafRun('בערבין', ['b'], DafRunSource(0, 0)),
        DafRun('. משעה:', [], DafRunSource(0, 0)),
      ]);
      expect(_texts(applyDafTextProfile(page, hide)), [
        'בערבין',
        '$kDivineNameWordJoiner משעה:',
      ]);
    });
  });

  test('מקף נשאר ושאר הסימנים נמחקים מכל חלק', () {
    final page = _page(const [
      DafRun(
        'עַל־הָאָֽרֶץ׃ וְהָאָ֗רֶץ ׀ הָיְתָ֥ה כִּֽי|הוּא אֱלֹהִ֤ים׀',
        [],
        DafRunSource(0, 0),
      ),
    ]);
    const marks = TextDisplayProfile(
      nikud: MarkVisibility.hide,
      teamim: TeamimVisibility.hide,
      holyName: HolyNameDisplay.asIs,
    );
    expect(_texts(applyDafTextProfile(page, marks)), [
      'על־הארץ והארץ ׀ היתה כי|הוא אלהים׀',
    ]);
  });

  group('מילה שאינה המילה השמורה אינה מוחלפת', () {
    const substitute = TextDisplayProfile(
      divineNames: DivineNamesDisplay.substitute,
    );
    const stored = 'ואמר אלהים הדברים';
    final names = {
      0: divineNameWords(stored, [
        _span(stored, 'אלהים', DivineNameKind.elohim),
      ]),
    };

    for (final word in ['אלה', 'אלהי', 'אלהיך', 'ואלהים']) {
      test(word, () {
        final page = _page([
          DafRun('ואמר $word הדברים', const [], const DafRunSource(0, 0)),
        ]);
        expect(
          _texts(applyDafTextProfile(page, substitute, divineNames: names)),
          _texts(page),
        );
      });
    }

    test('המילה השמורה עצמה מוחלפת, גם עם אותיות שימוש', () {
      const prefixed = 'ואמר והאלהים הדברים';
      final withPrefix = {
        0: divineNameWords(prefixed, [
          _span(prefixed, 'אלהים', DivineNameKind.elohim),
        ]),
      };
      expect(
        _texts(
          applyDafTextProfile(
            _page([const DafRun(prefixed, [], DafRunSource(0, 0))]),
            substitute,
            divineNames: withPrefix,
          ),
        ).single,
        'ואמר והאלקים הדברים',
      );
    });
  });

  group('שם שנחצה בין ריצות', () {
    test('כל אות נשארת בריצה שלה, והמקף נצמד לאות שלפניו', () {
      const stored = 'אמר אדני אמר';
      final names = {
        0: divineNameWords(stored, [
          _span(stored, 'אדני', DivineNameKind.adnut),
        ]),
      };
      final shown = applyDafTextProfile(
        _page(const [
          DafRun('אמר א', ['b'], DafRunSource(0, 0)),
          DafRun('דני אמר', [], DafRunSource(0, 1)),
        ]),
        const TextDisplayProfile(divineNames: DivineNamesDisplay.substitute),
        divineNames: names,
      );
      expect(_texts(shown), ['אמר א', 'ד$kDivineNameHyphenני אמר']);
    });

    test('צורה קצרה ממספר הריצות משאירה את השם ככתבו', () {
      final page = _page(const [
        DafRun('י', ['b'], DafRunSource(0, 0)),
        DafRun('ה', [], DafRunSource(0, 0)),
        DafRun('וה אמר', [], DafRunSource(0, 0)),
      ]);
      final shown = applyDafTextProfile(
        page,
        const TextDisplayProfile(holyName: HolyNameDisplay.hehApostrophe),
      );
      expect(_texts(shown), _texts(page));
      for (final run in shown.elements.single.runs) {
        expect(run.text, isNotEmpty);
      }
    });

    test('צורה קצרה בשתי ריצות נותנת לכל ריצה חלק', () {
      final shown = applyDafTextProfile(
        _page(const [
          DafRun('יה', ['b'], DafRunSource(0, 0)),
          DafRun('וה אמר', [], DafRunSource(0, 0)),
        ]),
        const TextDisplayProfile(holyName: HolyNameDisplay.hehApostrophe),
      );
      expect(_texts(shown), ['ה', "' אמר"]);
    });
  });

  group('ישויות רווח בשורה השמורה', () {
    for (final entity in [
      '&nbsp;',
      '&#160;',
      '&#xA0;',
      '&#xa0;',
      '&ensp;',
      '&emsp;',
      '&thinsp;',
      '&hairsp;',
      '&#32;',
      '&#x2009;',
      '&NewLine;',
    ]) {
      test(entity, () {
        final words = divineNameWords('אמר$entityאלהים', [
          (start: 4, end: 9, kind: DivineNameKind.elohim),
        ]);
        expect(words.single.word, 1);
      });
    }

    test('ישות שאינה רווח היא חלק מהמילה', () {
      final words = divineNameWords('אמר&amp;x אלהים', [
        (start: 6, end: 11, kind: DivineNameKind.elohim),
      ]);
      expect(words.single.word, 1);
    });
  });
}
