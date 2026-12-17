import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/divine_names/models/divine_name_forms.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_divine_names.dart';
import 'package:otzaria/tzurat_hadaf/utils/daf_page_text_profile.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

const _substitute = TextDisplayProfile(
  holyName: HolyNameDisplay.asIs,
  divineNames: DivineNamesDisplay.substitute,
);

DafPage _page(List<DafRun> runs) => DafPage(
  tract: 'ברכות',
  page: '2a',
  width: 1000,
  height: 1500,
  boldEm: 1,
  leadEm: 1,
  sources: const ['ברכות ב.', 'רש"י'],
  sourceDetails: const [
    DafTextSource(ref: 'ברכות ב.', title: 'ברכות', lineIndex: 4),
    DafTextSource(ref: 'רש"י', title: 'רש"י על ברכות', lineIndex: 9),
  ],
  elements: [
    DafElement(classes: const ['line', 'g'], runs: runs),
  ],
);

List<String> _texts(DafPage page) => [
  for (final r in page.elements.single.runs) r.text,
];

int _words(String s) => wordRanges(s).length;

DafDivineWord _name(
  int word,
  int kind, {
  int letter = 0,
  int letters = 5,
  String skeleton = 'אלהים',
}) => (
  word: word,
  letter: letter,
  letters: letters,
  kind: kind,
  skeleton: skeleton,
);

DivineNameSpans _spans(Map<int, List<(int, int, int)>> byLine) {
  final builder = DivineNameSpansBuilder();
  for (final line in byLine.keys.toList()..sort()) {
    for (final (start, end, kind) in byLine[line]!) {
      builder.add(line, start, end, kind);
    }
  }
  return builder.build();
}

void main() {
  group('שם הוי"ה שנחצה בין שתי ריצות', () {
    final page = _page(const [
      DafRun('וַיהֹ', ['b'], DafRunSource(0, 3)),
      DafRun('וָה אָמַר', [], DafRunSource(0, 3)),
    ]);

    test('החלפה באותו אורך נשארת בגבולות הריצות', () {
      final shown = applyDafTextProfile(page, const TextDisplayProfile());
      expect(_texts(shown), ['וַיקֹ', 'וָק אָמַר']);
    });

    test('החלפה באורך אחר משאירה לכל ריצה את המילה הראשונה שלה', () {
      for (final style in [
        HolyNameDisplay.hehApostrophe,
        HolyNameDisplay.doubleYod,
      ]) {
        final shown = applyDafTextProfile(
          page,
          TextDisplayProfile(holyName: style),
        );
        final texts = _texts(shown);
        expect(_words(texts[1]), 2, reason: '$style → $texts');
        expect(texts[1], isNot(startsWith(' ')), reason: '$style → $texts');
      }
      expect(
        _texts(
          applyDafTextProfile(
            page,
            const TextDisplayProfile(holyName: HolyNameDisplay.hehApostrophe),
          ),
        ),
        ['וַה', "' אָמַר"],
      );
    });

    test('ציון mk מפריד רצפים ואינו משתנה', () {
      final marked = _page(const [
        DafRun('יְהוָה', []),
        DafRun('יהוה', ['mk']),
      ]);
      expect(
        _texts(applyDafTextProfile(marked, const TextDisplayProfile())),
        ['יְקוָק', 'יהוה'],
      );
    });
  });

  group('שאר שמות הקודש', () {
    test('מוחלפים לפי מילה במקור, בלי לשנות את מספר המילים', () {
      final page = _page(const [
        DafRun('אָמַר אֱלֹהִים', [], DafRunSource(0, 5)),
        DafRun(' שַׁדַּי', [], DafRunSource(0, 7)),
      ]);
      final shown = applyDafTextProfile(
        page,
        _substitute,
        divineNames: {
          0: [
            _name(6, DivineNameKind.elohim),
            _name(7, DivineNameKind.shaddai, letters: 3, skeleton: 'שדי'),
          ],
        },
      );
      expect(_texts(shown), [
        'אָמַר אֱלֹקִים',
        ' שַׁ$kDivineNameHyphenדַּי',
      ]);
      for (var i = 0; i < 2; i++) {
        expect(_words(_texts(shown)[i]), _words(_texts(page)[i]));
      }
    });

    test('שם שנחצה בין ריצות, עם אות שימוש', () {
      final page = _page(const [
        DafRun('וֵאלֹ', ['b'], DafRunSource(1, 2)),
        DafRun('הִים רבא', [], DafRunSource(1, 2)),
      ]);
      final shown = applyDafTextProfile(
        page,
        _substitute,
        divineNames: {
          1: [
            _name(2, DivineNameKind.elohim, letter: 1, skeleton: 'ואלהים'),
          ],
        },
      );
      expect(_texts(shown), ['וֵאלֹ', 'קִים רבא']);
    });

    test('שלד שאינו תואם, מילה אחרת או הגדרה כבויה — ככתבו', () {
      final page = _page(const [
        DafRun('אמר רבא', [], DafRunSource(0, 0)),
      ]);
      expect(
        identical(
          applyDafTextProfile(
            page,
            _substitute,
            divineNames: {
              0: [_name(1, DivineNameKind.elohim, letters: 3)],
            },
          ),
          page,
        ),
        isTrue,
      );
      final named = _page(const [
        DafRun('אֱלֹהִים', [], DafRunSource(0, 0)),
      ]);
      expect(
        _texts(
          applyDafTextProfile(
            named,
            const TextDisplayProfile(holyName: HolyNameDisplay.asIs),
            divineNames: {
              0: [_name(0, DivineNameKind.elohim)],
            },
          ),
        ),
        ['אֱלֹהִים'],
      );
    });
  });

  group('divineNameWords', () {
    test('ממפה אופסט גלוי למילה ולאות, מעל תגים וישויות', () {
      const line = '<b>אמר</b> רבי&nbsp;ולאלהים <i>שדי</i>';
      // גלוי: "אמר רבי ולאלהים שדי"
      expect(
        divineNameWords(line, const [
          (start: 10, end: 15, kind: DivineNameKind.elohim),
          (start: 16, end: 19, kind: DivineNameKind.shaddai),
        ]),
        [
          _name(2, DivineNameKind.elohim, letter: 2, skeleton: 'ולאלהים'),
          _name(3, DivineNameKind.shaddai, letters: 3, skeleton: 'שדי'),
        ],
      );
    });

    test('מופע מחוץ לשורה או על רווח מדולג', () {
      expect(
        divineNameWords('אמר רבי', const [
          (start: 3, end: 4, kind: DivineNameKind.el),
          (start: 5, end: 40, kind: DivineNameKind.el),
        ]),
        isEmpty,
      );
    });
  });

  group('DafDivineNamesRepository', () {
    final page = _page(const [
      DafRun('אמר אֱלֹהִים', [], DafRunSource(0, 0)),
    ]);

    test('טוען פעם אחת לכל (ספר, שורה) ומחזיר לפי אינדקס המקור', () async {
      var lineLoads = 0;
      final repository = DafDivineNamesRepository(
        spans: (_) async => _spans({
          4: [(4, 12, DivineNameKind.elohim)],
        }),
        lines: (title, lines) async {
          lineLoads++;
          expect(title, 'ברכות');
          expect(lines, [4]);
          return {4: 'אמר אֱלֹהִים'};
        },
      );
      final names = await repository.forPage(page);
      expect(names, {
        0: [_name(1, DivineNameKind.elohim)],
      });
      await repository.forPage(page);
      expect(lineLoads, 1);

      final shown = await prepareDafPageText(
        page,
        _substitute,
        names: repository,
      );
      expect(_texts(shown), ['אמר אֱלֹקִים']);
    });

    test('בלי ההגדרה אין טעינה כלל', () async {
      final repository = DafDivineNamesRepository(
        spans: (_) => fail('spans loaded'),
        lines: (_, _) => fail('lines loaded'),
      );
      final shown = await prepareDafPageText(
        page,
        const TextDisplayProfile(nikud: MarkVisibility.hide),
        names: repository,
      );
      expect(_texts(shown), ['אמר אלהים']);
    });

    test('ביטול עוצר את הטעינה ואינו שומר תוצאה', () async {
      final spans = Completer<DivineNameSpans>();
      var lineLoads = 0;
      final repository = DafDivineNamesRepository(
        spans: (_) => spans.future,
        lines: (_, _) async {
          lineLoads++;
          return {4: 'אמר אֱלֹהִים'};
        },
      );
      final token = DafLoadToken();
      final pending = repository.forPage(page, token: token);
      token.cancel();
      spans.complete(
        _spans({
          4: [(4, 12, DivineNameKind.elohim)],
        }),
      );
      expect(await pending, isEmpty);
      expect(lineLoads, 0);
    });

    test(
      'ניקוי מאגר השמות של הספרייה מרוקן גם את המטמון של צורת הדף',
      () async {
        var lineLoads = 0;
        final repository = DafDivineNamesRepository(
          spans: (_) async => _spans({
            4: [(4, 12, DivineNameKind.elohim)],
          }),
          lines: (_, _) async {
            lineLoads++;
            return {4: 'אמר אֱלֹהִים'};
          },
        );
        await repository.forPage(page);
        DivineNamesRepository.instance.clear();
        await repository.forPage(page);
        expect(lineLoads, 2);
      },
    );

    test('ספר שאינו זמין נכשל ואינו נשמר כ"אין שמות"', () async {
      final repository = DafDivineNamesRepository(
        spans: (_) async => _spans({
          4: [(4, 12, DivineNameKind.elohim)],
        }),
      );
      await expectLater(repository.forPage(page), throwsStateError);
      await expectLater(repository.forPage(page), throwsStateError);
    });

    test('אחרי כשל בטעינת השורות, ניסיון נוסף מצליח', () async {
      var fail = true;
      final repository = DafDivineNamesRepository(
        spans: (_) async => _spans({
          4: [(4, 12, DivineNameKind.elohim)],
        }),
        lines: (_, _) async {
          if (fail) throw StateError('book unavailable');
          return {4: 'אמר אֱלֹהִים'};
        },
      );
      await expectLater(repository.forPage(page), throwsStateError);
      fail = false;
      final names = await repository.forPage(page);
      expect(names[0]?.single.word, 1);
    });

    test('כשל בטעינה מציג את השמות ככתבם', () async {
      final repository = DafDivineNamesRepository(
        spans: (_) async => throw StateError('db closed'),
        lines: (_, _) async => const {},
      );
      final shown = await prepareDafPageText(
        page,
        _substitute,
        names: repository,
      );
      expect(identical(shown, page), isTrue);
    });

    test('טעינה שבוטלה נכשלת ואינה מחזירה שמות ככתבם', () async {
      final token = DafLoadToken()..cancel();
      final repository = DafDivineNamesRepository(
        spans: (_) async => _spans({}),
        lines: (_, _) async => const {},
      );
      await expectLater(
        prepareDafPageText(page, _substitute, names: repository, token: token),
        throwsStateError,
      );
    });

    test('עמוד בגודל אמיתי מעובד ב-isolate כמו בעיבוד הישיר', () async {
      const run = 'אָמַר אֱלֹהִים, יְהוָה: ';
      const count = 200;
      final stored = List.filled(count, run).join();
      final real = DafPage(
        tract: page.tract,
        page: page.page,
        width: page.width,
        height: page.height,
        boldEm: 1,
        leadEm: 1,
        sources: page.sources,
        sourceDetails: page.sourceDetails,
        elements: [
          for (var e = 0; e < count; e++)
            DafElement(
              classes: const ['line', 'g'],
              runs: [DafRun(run, const [], DafRunSource(0, 3 * e))],
            ),
        ],
      );
      final elohim = run.indexOf('אֱ');
      final repository = DafDivineNamesRepository(
        spans: (_) async => _spans({
          4: [
            for (var e = 0; e < count; e++)
              (
                e * run.length + elohim,
                e * run.length + elohim + 'אֱלֹהִים'.length,
                DivineNameKind.elohim,
              ),
          ],
        }),
        lines: (_, _) async => {4: stored},
      );
      const profile = TextDisplayProfile(
        nikud: MarkVisibility.hide,
        punctuation: MarkVisibility.hide,
        holyName: HolyNameDisplay.kufKuf,
        divineNames: DivineNamesDisplay.substitute,
      );
      final inline = applyDafTextProfile(
        real,
        profile,
        divineNames: await repository.forPage(real),
      );
      final isolated = await prepareDafPageText(
        real,
        profile,
        names: repository,
      );
      List<String> texts(DafPage p) => [
        for (final e in p.elements) e.runs.single.text,
      ];
      expect(texts(isolated), texts(inline));
      expect(texts(isolated).first, 'אמר אלקים יקוק ');
      expect(texts(isolated).last, 'אמר אלקים יקוק: ');
    });
  });
}
