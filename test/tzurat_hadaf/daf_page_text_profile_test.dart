import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/tzurat_hadaf/utils/daf_page_text_profile.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

const _asIs = TextDisplayProfile(holyName: HolyNameDisplay.asIs);
const _noNikud = TextDisplayProfile(
  nikud: MarkVisibility.hide,
  teamim: TeamimVisibility.show,
  holyName: HolyNameDisplay.asIs,
);
const _noTeamim = TextDisplayProfile(
  teamim: TeamimVisibility.hide,
  holyName: HolyNameDisplay.asIs,
);
const _noMarks = TextDisplayProfile(
  nikud: MarkVisibility.hide,
  holyName: HolyNameDisplay.asIs,
);

/// טקסט ריצה בודדת אחרי הפרופיל.
String dafRunDisplayText(String value, TextDisplayProfile profile) =>
    applyDafTextProfile(
      _page([DafRun(value, const [])]),
      profile,
    ).elements.first.runs.single.text;

DafPage _page(List<DafRun> runs, {List<DafRun> commentary = const []}) =>
    DafPage(
      tract: 'ברכות',
      page: '2a',
      width: 1000,
      height: 1500,
      boldEm: 1,
      leadEm: 1,
      stretch: 1.2,
      track: 0.04,
      fonts: const {'square': 'OTVilna-Regular'},
      sources: const ['ברכות ב.'],
      sourceDetails: const [DafTextSource(ref: 'ברכות ב.', lineIndex: 4)],
      elements: [
        DafElement(
          classes: const ['line', 'g'],
          right: 30,
          top: 20,
          width: 40,
          fontSize: 2,
          dataW: 40,
          dataF: 1,
          streamId: 'g',
          streamOrder: 3,
          runs: runs,
        ),
        DafElement(
          classes: const ['line', 'r'],
          commentaryKind: 'rs',
          runs: commentary,
        ),
      ],
    );

int _words(String s) => RegExp(r'\S+').allMatches(s).length;

void main() {
  group('dafRunDisplayText', () {
    test('מסיר ניקוד בלבד ומשאיר את הטעמים', () {
      expect(
        dafRunDisplayText('בְּרֵאשִׁ֖ית בָּרָ֣א', _noNikud),
        'בראש֖ית בר֣א',
      );
    });

    test('מסיר טעמים בלבד ומשאיר את הניקוד', () {
      expect(
        dafRunDisplayText('בְּרֵאשִׁ֖ית בָּרָ֣א', _noTeamim),
        'בְּרֵאשִׁית בָּרָא',
      );
    });

    test('מסיר ניקוד וטעמים יחד', () {
      expect(dafRunDisplayText('אֱלֹהִ֑ים', _noMarks), 'אלהים');
    });

    test('מקף ופסק אינם משנים את מספר המילים', () {
      const verse = 'כָּל־הָעָ֖ם ׀ וַיֹּ֣אמֶר';
      for (final profile in [_noNikud, _noTeamim, _noMarks]) {
        final shown = dafRunDisplayText(verse, profile);
        expect(_words(shown), _words(verse), reason: '$profile → $shown');
      }
      expect(dafRunDisplayText(verse, _noMarks), 'כל־העם ׀ ויאמר');
    });

    test('רווחים בקצוות הריצה נשמרים', () {
      expect(dafRunDisplayText(' אֱלֹהִים ', _noMarks), ' אלהים ');
      expect(dafRunDisplayText('ה֣', _noMarks), 'ה');
    });

    test('כל סגנון של שם הוי"ה שומר על מספר המילים', () {
      const text = 'וַיֹּאמֶר יְהוָה אֶל מֹשֶׁה';
      final expected = {
        HolyNameDisplay.asIs: text,
        HolyNameDisplay.kufKuf: 'וַיֹּאמֶר יְקוָק אֶל מֹשֶׁה',
        HolyNameDisplay.daletDalet: 'וַיֹּאמֶר יְדוָד אֶל מֹשֶׁה',
        HolyNameDisplay.hehApostrophe: "וַיֹּאמֶר ה' אֶל מֹשֶׁה",
        HolyNameDisplay.doubleYod: 'וַיֹּאמֶר יְיָ אֶל מֹשֶׁה',
      };
      for (final MapEntry(key: style, value: want) in expected.entries) {
        final shown = dafRunDisplayText(
          text,
          TextDisplayProfile(holyName: style),
        );
        expect(shown, want, reason: style.name);
        expect(_words(shown), _words(text));
      }
    });

    test('שם הוי"ה עם תחילית ובלי ניקוד', () {
      expect(
        dafRunDisplayText(
          'וַיהוָה',
          const TextDisplayProfile(
            nikud: MarkVisibility.hide,
            holyName: HolyNameDisplay.kufKuf,
          ),
        ),
        'ויקוק',
      );
    });

    test('הסרת פיסוק אינה מאחדת או מפצלת מילים', () {
      const profile = TextDisplayProfile(
        punctuation: MarkVisibility.hide,
        holyName: HolyNameDisplay.asIs,
      );
      for (final text in ['אמר רבא, - שמע מינה.', 'א,ב ג', ' : ']) {
        final shown = dafRunDisplayText(text, profile);
        expect(_words(shown), _words(text), reason: '"$text" → "$shown"');
      }
      expect(dafRunDisplayText('אמר רבא, שמע', profile), 'אמר רבא שמע');
    });

    test('ציוני המפרשים אינם מוסתרים; שאר השמות רק לפי מופעי המסד', () {
      const markers = TextDisplayProfile(
        holyName: HolyNameDisplay.asIs,
        anchorMarkers: MarkVisibility.hide,
      );
      expect(dafTextProfileChangesText(markers), isFalse);
      const names = TextDisplayProfile(
        holyName: HolyNameDisplay.asIs,
        divineNames: DivineNamesDisplay.substitute,
      );
      expect(dafTextProfileChangesText(names), isTrue);
      expect(dafRunDisplayText('אֱלֹהִים (א)', names), 'אֱלֹהִים (א)');
    });
  });

  group('applyDafTextProfile', () {
    test('פרופיל שאינו משנה טקסט מחזיר את אותו עמוד', () {
      final page = _page(const [DafRun('אֱלֹהִים', [])]);
      expect(identical(applyDafTextProfile(page, _asIs), page), isTrue);
    });

    test('עמוד בלי מה לשנות מוחזר כמות שהוא', () {
      final page = _page(const [DafRun('אמר רבא', [])]);
      expect(identical(applyDafTextProfile(page, _noMarks), page), isTrue);
    });

    test('שומר מקורות, דגלים, ציונים ומבנה', () {
      final page = _page(
        const [
          DafRun('אָמַר ', ['b'], DafRunSource(0, 7)),
          DafRun('אֱלֹהִים', ['mk']),
          DafRun(' כָּל־הָעָ֖ם', [], DafRunSource(0, 8)),
        ],
        commentary: const [
          DafRun('רַשִׁ"י', ['rashi']),
        ],
      );
      final shown = applyDafTextProfile(page, _noMarks);

      expect(shown, isNot(same(page)));
      expect(shown.tract, page.tract);
      expect(shown.page, page.page);
      expect(shown.stretch, page.stretch);
      expect(shown.track, page.track);
      expect(shown.fonts, page.fonts);
      expect(shown.sources, page.sources);
      expect(shown.sourceDetails, page.sourceDetails);
      expect(shown.elements.length, page.elements.length);

      final line = shown.elements[0], original = page.elements[0];
      expect(line.classes, original.classes);
      expect(line.dataW, original.dataW);
      expect(line.streamId, original.streamId);
      expect(line.streamOrder, original.streamOrder);
      expect(
        [for (final r in line.runs) r.text],
        [
          'אמר ',
          'אֱלֹהִים',
          ' כל־העם',
        ],
      );
      for (var i = 0; i < line.runs.length; i++) {
        expect(line.runs[i].flags, original.runs[i].flags);
        expect(line.runs[i].source, same(original.runs[i].source));
        expect(_words(line.runs[i].text), _words(original.runs[i].text));
      }
      expect(shown.elements[1].commentaryKind, 'rs');
      expect(shown.elements[1].runs.single.text, 'רש"י');
    });

    test('שכבת ספר גוברת על השכבה הכללית', () {
      const slot = TextDisplaySlot.root;
      final general = TextDisplayLayer({
        slot: const TextDisplayPatch(nikud: MarkVisibility.hide),
      });
      final book = TextDisplayLayer({
        slot: const TextDisplayPatch(nikud: MarkVisibility.show),
      });
      final tanach = TextDisplayLayer({
        slot: const TextDisplayPatch(holyName: HolyNameDisplay.hehApostrophe),
      });
      final page = _page(const [DafRun('יְהוָה אֱלֹהִים', [])]);

      String render(List<TextDisplayLayer> layers) => applyDafTextProfile(
        page,
        TextDisplayResolver.resolve(slot: slot, layers: layers),
      ).elements.first.runs.single.text;

      expect(render([general]), 'יקוק אלהים');
      expect(render([book, general]), 'יְקוָק אֱלֹהִים');
      expect(render([book, tanach, general]), "ה' אֱלֹהִים");
    });
  });

  test('הדפסה מעמוד קבוע משתמשת בפרופיל הייצוא ולא בפרופיל התצוגה', () {
    const export = TextDisplaySlot(
      target: TextTarget.body,
      view: TextView.regular,
      channel: TextChannel.export,
    );
    final state = TextBookLoaded.initial(
      book: TextBook(title: 'ברכות'),
      index: 0,
      showLeftPane: false,
      splitView: false,
    ).copyWith(showFixedPageView: true);
    final printing = state.copyWith(
      displayPolicy: TextDisplayPolicy.empty.merged(
        TextDisplayBookClass.general,
        export,
        const TextDisplayPatch(
          nikud: MarkVisibility.hide,
          holyName: HolyNameDisplay.hehApostrophe,
        ),
      ),
    );
    final page = _page(const [DafRun('יְהוָה אֱלֹהִים', [])]);
    String text(TextDisplayProfile p) =>
        applyDafTextProfile(page, p).elements.first.runs.single.text;

    expect(text(printing.bodyDisplayProfile), 'יְקוָק אֱלֹהִים');
    expect(text(fixedPagePrintProfile(printing)), "ה' אלהים");
  });
}
