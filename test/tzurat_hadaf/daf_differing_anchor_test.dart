import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_selection_sources.dart';
import 'package:otzaria/tzurat_hadaf/repository/daf_source_coverage.dart';
import 'package:otzaria/tzurat_hadaf/utils/daf_page_text_profile.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_selection_actions.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

const _book = 'ברכות';
const _row = 'אמר רבי תא שמע מינה דבר אחר';
const _line = DafTextSource(ref: 'ב.', title: _book, lineIndex: 4);

/// הדפוס של [_row]: "תא שמע" כמילה אחת, ותוספת לפני "דבר".
const _runs = [
  DafRun('אמר רבי ', [], DafRunSource(0, 0, sourceWords: 2)),
  DafRun('ת"ש ', [], DafRunSource(0, 2, sourceWords: 2, textWords: 1)),
  DafRun('מינה ', [], DafRunSource(0, 4, sourceWords: 1)),
  DafRun('נמי ', [], DafRunSource(0, 5, sourceWords: 0, textWords: 1)),
  DafRun('דבר אחר', [], DafRunSource(0, 5, sourceWords: 2)),
];

DafPage _page(
  List<List<DafRun>> lines, {
  List<String> classes = const ['line', 'g'],
  List<int> gaps = const [],
  List<int> rows = const [],
}) => DafPage(
  tract: 'test',
  page: 'a',
  width: 100,
  height: 150,
  boldEm: 1,
  leadEm: 1,
  sourceDetails: const [
    _line,
    DafTextSource(ref: 'יעד', title: 'ספר יעד'),
  ],
  elements: [
    for (final runs in lines)
      DafElement(classes: classes, runs: runs, gaps: gaps, rows: rows),
  ],
);

List<String> _texts(DafPage page) => [
  for (final e in page.elements)
    for (final r in e.runs) r.text,
];

void main() {
  group('בחירה בריצה שהדפוס בה שונה מהמקור', () {
    final page = _page([_runs]);
    final text = page.elements.single.text;
    late DafSelectionController selection;
    setUp(() {
      selection = DafSelectionController(length: 1, loader: (_) async => page)
        ..register(0, page);
    });
    tearDown(() => selection.dispose());

    void select(String from, [String? to]) {
      final start = text.indexOf(from);
      final last = to ?? from;
      selection
        ..begin(0, 0, start)
        ..extend(0, 0, text.indexOf(last) + last.length);
    }

    DafBookSelection? exact() => dafExactBookSelection(
      sources: dafSelectionSourceTexts(selection),
      book: TextBook(title: _book),
      renderedLine: (i) => i == 4 ? _row : null,
    );

    (int, int) words() {
      final range = dafSelectionSourceTexts(selection)!.single.range;
      return (range.wordStart, range.wordEnd);
    }

    test('הבחירה מכסה את כל מילות המקור של הריצה', () {
      select('ת"ש');
      expect(words(), (2, 4));
      select('רבי', 'מינה');
      expect(words(), (1, 5));
      select('נמי', 'דבר');
      expect(words(), (5, 6));
    });

    test('תוספת לבדה נותנת טווח ריק, והשורה ידועה', () {
      select('נמי');
      expect(words(), (5, 5));
      expect(
        dafBookLines(
          selection.selectedSourcesNow()!,
          TextBook(title: _book),
          9,
        ).lines,
        [4],
      );
    });

    test('עמודה מדויקת בספר רק כשהטקסט המודפס הוא טקסט הספר', () {
      select('דבר אחר');
      expect(exact()?.text, 'דבר אחר');
      expect(exact()?.column, _row.indexOf('דבר'));
      for (final (from, to) in [
        ('ת"ש', null),
        ('נמי', null),
        ('רבי', 'מינה'),
        ('מינה', 'דבר'),
      ]) {
        select(from, to);
        expect(exact(), isNull, reason: from);
      }
    });

    test('המקור המאומת וההעתקה של ריצה שונה ושל תוספת', () async {
      const covered = DafCoveredSource(1, _book, 4, 4, 'x');
      final coverage = DafSourceCoverage(
        const {},
        anchored: {
          DafSourceCoverage.pageKey('test', 'a'): const [covered],
        },
      );
      for (final part in ['ת"ש', 'נמי']) {
        select(part);
        final sources = await coveredDafSelectionSources(
          selection,
          (_) async => page,
          coverage,
          resolve: (_) async => BookProtection.none,
          getRef: (_, _) async => 'ב.',
        );
        expect(sources.single.lineIndex, 4);
        final copied = await coveredDafSelection(
          selection,
          (_) async => page,
          coverage,
          resolve: (_) async => BookProtection.none,
        );
        expect(copied.text, part);
        expect(copied.exclusiveBookLines, isEmpty);
      }
    });

    test('עוגן או יעד שהשתנו בעמוד המוצג נדחים', () async {
      final coverage = DafSourceCoverage(
        const {},
        anchored: {
          DafSourceCoverage.pageKey('test', 'a'): const [
            DafCoveredSource(1, _book, 4, 4, 'x'),
          ],
        },
      );
      for (final changed in [
        _runs[1].copyWith(
          source: const DafRunSource(0, 2, sourceWords: 1, textWords: 1),
        ),
        _runs[1].copyWith(target: 1),
      ]) {
        final stored = _page([
          [_runs[0], changed, ..._runs.skip(2)],
        ]);
        select('ת"ש');
        await expectLater(
          coveredDafSelectionSources(
            selection,
            (_) async => stored,
            coverage,
            resolve: (_) async => BookProtection.none,
            getRef: (_, _) async => 'ב.',
          ),
          throwsStateError,
        );
      }
    });
  });

  group('פרופיל תצוגה בריצה שהדפוס בה שונה מהמקור', () {
    const noPunctuation = TextDisplayProfile(
      punctuation: MarkVisibility.hide,
      holyName: HolyNameDisplay.asIs,
    );

    // גרשיים לפני האות האחרונה הם ראשי תיבות ונשארים; בסוף מילה הם נמחקים. כך
    // התוצאה מגלה אם שתי הריצות נקראו כמילה אחת.
    List<String> hidden(List<List<DafRun>> lines) =>
        _texts(applyDafTextProfile(_page(lines), noPunctuation));

    test('הסתרת פיסוק אינה מדביקה ריצה שונה למילה שבשורה הבאה', () {
      for (final (source, next) in const [
        (
          DafRunSource(0, 5, sourceWords: 1, textWords: 2),
          DafRunSource(0, 6, sourceWords: 1),
        ),
        (
          DafRunSource(0, 6, sourceWords: 0, textWords: 2),
          DafRunSource(0, 6, sourceWords: 1),
        ),
        // קטע שונה שנשבר בין שתי שורות: שתי הריצות נושאות את אותו טווח.
        (
          DafRunSource(0, 5, sourceWords: 2, textWords: 2),
          DafRunSource(0, 5, sourceWords: 2, textWords: 1),
        ),
      ]) {
        expect(
          hidden([
            [DafRun('אב גד"', const [], source)],
            [DafRun('ה', const [], next)],
          ]),
          ['אב גד', 'ה'],
        );
      }
    });

    test('סגנון שמשתנה באמצע מילה שונה או נוספת אינו מפצל אותה', () {
      for (final source in const [
        DafRunSource(0, 2, sourceWords: 2, textWords: 1),
        DafRunSource(0, 2, sourceWords: 0, textWords: 1),
      ]) {
        expect(
          hidden([
            [
              DafRun('ת"', const ['b'], source),
              const DafRun('א', ['mk']),
              DafRun('ש', const [], source),
            ],
          ]),
          ['ת"', 'א', 'ש'],
        );
        // רווח שבין הריצות מפריד ביניהן.
        expect(
          hidden([
            [
              DafRun('גד"', const [], source),
              const DafRun(' ', []),
              DafRun('ה', const [], source),
            ],
          ]),
          ['גד', ' ', 'ה'],
        );
      }
    });

    test('שם קודש מוחלף גם כשהוא אחת ממילות הריצה השונה', () {
      const name = (
        word: 3,
        letter: 0,
        letters: 5,
        kind: DivineNameKind.elohim,
        skeleton: 'אלהים',
      );
      final shown = applyDafTextProfile(
        _page([
          const [
            DafRun(
              'וימר אלהים לו',
              [],
              DafRunSource(0, 2, sourceWords: 2, textWords: 3),
            ),
          ],
        ]),
        const TextDisplayProfile(
          divineNames: DivineNamesDisplay.substitute,
          holyName: HolyNameDisplay.asIs,
        ),
        divineNames: const {
          0: [name],
        },
      );
      expect(_texts(shown).single, isNot(contains('אלהים')));
      expect(_texts(shown).single, startsWith('וימר '));
      expect(_texts(shown).single, endsWith(' לו'));
    });
  });

  group('gaps ו-rows אחרי החלפת טקסט', () {
    const runs = [
      DafRun('אָמַר יְהוָה, ', ['b']),
      DafRun('אָ בָ', ['mk']),
      DafRun(' אֱלֹהִ֑ים – שָׁלוֹם: ', []),
      DafRun(' ', []),
      DafRun('כָּל־הָעָ֖ם יְהוָ֥ה בָּא׃', []),
    ];
    final text = [for (final r in runs) r.text].join();
    final mark = runs[0].text.length;
    final spaces = [
      for (var i = 0; i < text.length; i++)
        if (text[i] == ' ' && (i < mark || i >= mark + runs[1].text.length)) i,
    ];

    /// המילה שלפני כל היסט, לפי מספרה בטקסט: אינה תלויה באורכי המילים.
    List<int> ordinals(String text, List<int> offsets) => [
      for (final at in offsets)
        [
          for (var i = 0; i < at; i++)
            if (isSpaceUnit(text.codeUnitAt(i))) i,
        ].length,
    ];

    for (final nikud in MarkVisibility.values) {
      for (final teamim in TeamimVisibility.values) {
        for (final punctuation in MarkVisibility.values) {
          for (final holy in HolyNameDisplay.values) {
            test('${nikud.name}/${teamim.name}/${punctuation.name}/'
                '${holy.name}', () {
              final some = [spaces[1], spaces[3], spaces.last];
              final shown = applyDafTextProfile(
                _page([runs], gaps: spaces, rows: some),
                TextDisplayProfile(
                  nikud: nikud,
                  teamim: teamim,
                  punctuation: punctuation,
                  holyName: holy,
                ),
              ).elements.single;
              for (final (moved, original) in [
                (shown.gaps, spaces),
                (shown.rows, some),
              ]) {
                expect(moved, hasLength(original.length));
                for (final at in moved) {
                  expect(shown.text[at], ' ');
                }
                expect(
                  ordinals(shown.text, moved),
                  ordinals(text, original),
                );
              }
            });
          }
        }
      }
    }

    test('ההיסטים זזים בפועל, ובלי היסטים נשארת הרשימה הריקה', () {
      const profile = TextDisplayProfile(
        nikud: MarkVisibility.hide,
        holyName: HolyNameDisplay.asIs,
      );
      final shown = applyDafTextProfile(_page([runs], gaps: spaces), profile);
      expect(shown.elements.single.gaps, isNot(spaces));
      expect(shown.elements.single.rows, isEmpty);
    });

    test('העמוד שהוחלף עובר את אימות החבילה', () {
      final shown = applyDafTextProfile(
        _page([runs], classes: const ['head'], rows: [spaces[1]]),
        const TextDisplayProfile(nikud: MarkVisibility.hide),
      );
      final json = shown.toJson();
      expect(
        DafPage.fromJson(json).elements.single.rows,
        shown.elements.single.rows,
      );
    });
  });
}
