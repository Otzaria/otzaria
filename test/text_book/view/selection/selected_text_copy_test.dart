import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/selection/commentary_selection.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/reader_paragraph_copy.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart';
import 'package:otzaria/text_book/utils/numbered_note_markers.dart';
import 'package:otzaria/utils/file/toc_parser.dart';
import 'package:otzaria/utils/text/copy_utils.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show stripHtmlIfNeeded;
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

import '../../../fixtures/chavruta_note_markers.dart';

void main() {
  group('rich copy across source rows (#5290)', () {
    const rows = [
      '<a href="outside">before</a>',
      'skip <a href="one">first </a>',
      '<i>middle</i>',
      '<a href="two">last</a> skip',
    ];
    for (final gap in ['\n', ' ']) {
      test(
        'copies both hrefs using the selected separator ${gap.codeUnits}',
        () async {
          final plain = ['first', 'middle', 'last'].join(gap);
          final copy = await buildSelectedTextCopy(
            plainText: plain,
            selectedIndex: 1,
            selectionLineStart: 1,
            selectionLineEnd: 3,
            sourceContent: rows,
            textBookState: null,
            settingsState: SettingsState.initial(),
          );
          expect(copy!.plainText, plain);
          expect(
            copy.htmlText,
            '<a href="one">first</a>$gap<i>middle</i>$gap<a href="two">last</a>',
          );
          final html = CopyUtils.buildStyledHtml(
            htmlText: copy.htmlText,
            fontFamily: 'Arial',
            fontSize: 16,
          );
          expect(html, contains('<a href="one">first</a>'));
          expect(html, contains('<a href="two">last</a>'));
        },
      );
    }

    test('uses displayed text when punctuation is hidden in the source', () {
      expect(
        resolveHtmlTextForSelection(
          plainText: 'one two three',
          selectedIndex: 0,
          selectionLineStart: 0,
          selectionLineEnd: 1,
          sourceContent: const ['<b>one,two</b>', '<a href="three">three</a>'],
        ),
        '<b>one two</b> <a href="three">three</a>',
      );
    });

    test(
      'preserves the link when the selection ends on visible punctuation',
      () {
        expect(
          resolveHtmlTextForSelection(
            plainText: 'first\n.',
            selectedIndex: 0,
            selectionLineStart: 0,
            selectionLineEnd: 1,
            sourceContent: const ['<a href="one">first</a>', '.'],
          ),
          '<a href="one">first</a>\n.',
        );
      },
    );

    test('escapes displayed punctuation and link attributes in rich HTML', () {
      expect(
        resolveHtmlTextForSelection(
          plainText: '<first> & last',
          selectedIndex: 0,
          selectionLineStart: 0,
          selectionLineEnd: 1,
          sourceContent: const [
            '<a href="https://example.org/?x=1&amp;y=2">&lt;first&gt;</a>',
            '&amp; last',
          ],
        ),
        '<a href="https://example.org/?x=1&amp;y=2">&lt;first&gt;</a> '
        '&amp; last',
      );
    });

    test('keeps link text when the source destination is not allowed', () {
      expect(
        resolveHtmlTextForSelection(
          plainText: 'first\nlast',
          selectedIndex: 0,
          selectionLineStart: 0,
          selectionLineEnd: 1,
          sourceContent: const [
            '<a href="file:///fixtures/reference.txt">first</a>',
            '<a href="https://example.org/reference">last</a>',
          ],
        ),
        '<a>first</a>\n<a href="https://example.org/reference">last</a>',
      );
    });

    test('ignores matches outside either end of the known source range', () {
      expect(
        resolveHtmlTextForSelection(
          plainText: 'middle',
          selectedIndex: 2,
          selectionLineStart: 1,
          selectionLineEnd: 3,
          sourceContent: rows,
        ),
        'middle',
      );
    });

    test(
      'different markup on repeated matches across the same boundary is ambiguous',
      () {
        const selected = 'one one one';
        expect(
          resolveHtmlTextForSelection(
            plainText: selected,
            selectedIndex: 0,
            selectionLineStart: 0,
            selectionLineEnd: 1,
            sourceContent: const ['one <a href="a">one</a>', '<b>one</b> one'],
          ),
          selected,
        );
      },
    );
  });

  group('resolveHtmlTextForSelection', () {
    test('מחזיר HTML מקורי כשהבחירה מכסה את כל השורה', () {
      final resolved = resolveHtmlTextForSelection(
        plainText: 'שלום עולם',
        selectedIndex: 0,
        sourceContent: const ['<b>שלום</b> עולם'],
      );

      expect(resolved, '<b>שלום</b> עולם');
    });

    test('מחזיר HTML חתוך כשהבחירה היא רק חלק מהשורה', () {
      final resolved = resolveHtmlTextForSelection(
        plainText: 'שלום',
        selectedIndex: 0,
        sourceContent: const ['<b>שלום</b> עולם'],
      );

      expect(resolved, '<b>שלום</b>');
    });

    test('שומר עיצוב גם בבחירה שחוצה תגית', () {
      final resolved = resolveHtmlTextForSelection(
        plainText: 'לום עו',
        selectedIndex: 0,
        sourceContent: const ['<b>שלום</b> עולם'],
      );

      expect(resolved, '<b>לום</b> עו');
    });

    test('נופל לטקסט פשוט כשהבחירה אינה נמצאת בשורה', () {
      final resolved = resolveHtmlTextForSelection(
        plainText: 'טקסט משורה אחרת',
        selectedIndex: 0,
        sourceContent: const ['<b>שלום</b> עולם'],
      );

      expect(resolved, 'טקסט משורה אחרת');
    });

    test('מחזיר fallback לטקסט פשוט כשאין אינדקס תקין', () {
      final resolved = resolveHtmlTextForSelection(
        plainText: 'שלום',
        selectedIndex: null,
        sourceContent: const ['<b>שלום</b> עולם'],
      );

      expect(resolved, 'שלום');
    });
  });

  group('ציטוטי הלינקר נשמרים כקישור בהעתקה (#5290)', () {
    const line = 'כמו שנאמר ישעיהו לב והלאה';
    final citation = Link(
      heRef: 'ישעיהו לב',
      index1: 1,
      path2: 'ישעיהו',
      index2: 32,
      connectionType: 'LINKER',
      targetBookId: 42,
      anchorStart: line.indexOf('ישעיהו'),
      anchorEnd: line.indexOf(' והלאה'),
    );
    const href = 'otzaria://open/book/42?index=31';

    Future<({String plainText, String htmlText})> copy(String selected) async =>
        (await buildSelectedTextCopy(
          plainText: selected,
          selectedIndex: 0,
          sourceContent: [line],
          textBookState: _state(line, citation, const TextDisplayPatch()),
          settingsState: SettingsState.initial(),
          copyTarget: TextTarget.body,
        ))!;

    test('בחירת השורה כולה', () async {
      final copied = await copy(line);
      expect(copied.htmlText, contains('<a href="$href">ישעיהו לב</a>'));
      expect(copied.plainText, line);
    });

    test('בחירה חלקית שמכסה את הציטוט', () async {
      final copied = await copy('שנאמר ישעיהו לב');
      expect(copied.htmlText, contains('<a href="$href">ישעיהו לב</a>'));
      expect(copied.htmlText, isNot(contains('והלאה')));
      expect(copied.plainText, 'שנאמר ישעיהו לב');
    });
  });

  group('בטור: רווחי תג הסעיף אחרי שחזור הבחירה מהמקור (#4394)', () {
    // תג הסעיף של הטור, ציון מפרש וציון הערה באותה שורה. בתצוגה שני רווחי
    // התג הם U+00A0 (markTurSeifTags), ולכן גם בטקסט שהמשתמש בחר.
    const line =
        'לכן <b data-otzaria-tur-seif="true">[סעיף א]</b> צריך האדם '
        'להתגבר כארי <sup class="footnote-marker">(1)</sup> לעמוד בבוקר';
    final link = Link(
      heRef: 'בית יוסף א, ב',
      index1: 1,
      path2: 'בית יוסף',
      index2: 2,
      connectionType: 'commentary',
      anchorStart: line.indexOf(' כארי'),
      anchorLabel: 'ב',
    );
    final marker = anchorMarkerText(link)!;

    Future<({String plainText, String htmlText})?> copy(
      TextDisplayPatch patch,
    ) async {
      final shown = renderSelectionLineWithMarkers(
        rawText: injectLinkAnchorMarkers(
          rawLine: line,
          anchorLinks: [link],
          styleIndexByCommentator: anchorStyleIndexByCommentator([link]),
          lineIndex: 0,
        ),
        settings: const RenderSettings(),
      );
      expect(shown.markers, hasLength(1));
      expect(shown.notes, hasLength(1));
      final selected = shown.text
          .replaceFirst('סעיף א', 'סעיף\u00A0א')
          .replaceFirst('] ', ']\u00A0');
      expect(selected, contains('\u00A0'));
      return buildSelectedTextCopy(
        plainText: selected,
        selectedIndex: 0,
        sourceContent: [line],
        textBookState: _state(line, link, patch),
        settingsState: SettingsState.initial(),
        copyTarget: TextTarget.body,
        source: SourceSelection.strip(
          shownText: selected,
          lines: [shown],
          startColumn: 0,
        ),
      );
    }

    test('ערוץ ההעתקה מסתיר ציונים — הציונים נשמטים והרווחים רגילים', () async {
      final copied = await copy(
        const TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
      );
      expect(
        copied!.plainText,
        'לכן [סעיף א] צריך האדם להתגבר כארי לעמוד בבוקר',
      );
      expect(copied.htmlText, isNot(contains(marker)));
      expect(copied.htmlText, isNot(contains('(1)')));
      expect(copied.htmlText, isNot(contains('\u00A0')));
    });

    test('ערוץ ההעתקה מציג ציונים — הציונים נשמרים והרווחים רגילים', () async {
      final copied = await copy(const TextDisplayPatch());
      expect(copied!.plainText, contains(marker));
      expect(copied.plainText, contains('(1)'));
      expect(copied.plainText, startsWith('לכן [סעיף א] צריך'));
      expect(copied.plainText, isNot(contains('\u00A0')));
    });
  });

  group('העתקת בחירה לפי ערוץ ההעתקה (#1859)', () {
    final link = Link(
      heRef: 'מפרש בדיקה א, ב',
      index1: 1,
      path2: 'מפרש בדיקה',
      index2: 1,
      connectionType: 'commentary',
      anchorStart: 7,
      anchorLabel: 'ב',
    );
    final marker = anchorMarkerText(link)!;

    Future<String> copyOfSelection({
      required String line,
      required String Function(String shownLine) select,
      TextDisplayPatch copy = const TextDisplayPatch(),
    }) async {
      final state = _state(line, link, copy);
      final shown = renderSelectionLineWithMarkers(
        rawText: injectLinkAnchorMarkers(
          rawLine: line,
          anchorLinks: [link],
          styleIndexByCommentator: anchorStyleIndexByCommentator([link]),
          lineIndex: 0,
        ),
        settings: const RenderSettings(),
      );
      // העוגן בסוף "רבי", לפני הרווח: הציון עובר לתחילת "יוחנן", והרווח שלו
      // אחריו (#4394). הרווח בתחום הציון: מועתק רק כשהציון עצמו מועתק (#7960).
      final (markerStart, markerEnd) = shown.markers.single;
      expect(shown.text.substring(markerStart, markerEnd), '$marker ');
      final selected = select(shown.text);
      final copied = await buildSelectedTextCopy(
        plainText: selected,
        selectedIndex: 0,
        sourceContent: [line],
        textBookState: state,
        settingsState: SettingsState.initial(),
        copyTarget: TextTarget.body,
        source: SourceSelection.strip(
          shownText: selected,
          lines: [shown],
          startColumn: shown.text.indexOf(selected),
        ),
      );
      return copied!.plainText;
    }

    String rabbiYochanan(String shown) =>
        shown.substring(shown.indexOf('רבי'), shown.indexOf('יוחנן') + 5);

    test('ערוץ ההעתקה מסתיר ציונים — הציון שנבחר אינו מועתק', () async {
      expect(
        await copyOfSelection(
          line: 'אמר רבי יוחנן הלכה',
          select: rabbiYochanan,
          copy: const TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
        ),
        'רבי יוחנן',
      );
    });

    test('ערוץ ההעתקה כמו התצוגה — הציון מועתק כפי שהוא מוצג', () async {
      expect(
        await copyOfSelection(
          line: 'אמר רבי יוחנן הלכה',
          select: rabbiYochanan,
        ),
        'רבי $marker יוחנן',
      );
    });

    test('טקסט זהה לציון שמודפס בספר עצמו נשמר', () async {
      expect(
        await copyOfSelection(
          line: 'אמר רבי יוחנן $marker הלכה',
          select: (shown) => shown.substring(shown.indexOf('רבי')),
          copy: const TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
        ),
        'רבי יוחנן $marker הלכה',
      );
    });

    test('Ctrl+C מסיר ניקוד ופיסוק כשערוץ ההעתקה מסתיר אותם', () async {
      const line = 'אָמַר, רַבִּי יוֹחָנָן.';
      final copied = await buildSelectedTextCopy(
        plainText: line,
        selectedIndex: 0,
        sourceContent: const [line],
        textBookState: _state(
          line,
          link,
          const TextDisplayPatch(
            nikud: MarkVisibility.hide,
            punctuation: MarkVisibility.hide,
          ),
        ),
        settingsState: SettingsState.initial(),
        copyTarget: TextTarget.body,
      );
      expect(copied!.plainText, 'אמר רבי יוחנן.');
    });

    test('"העתק בלי ניקוד" מסיר ניקוד גם כשערוץ ההעתקה מציג אותו', () async {
      const line = 'אָמַר רַבִּי';
      final copied = await buildSelectedTextCopy(
        plainText: line,
        selectedIndex: 0,
        sourceContent: const [line],
        textBookState: _state(line, link, const TextDisplayPatch()),
        settingsState: SettingsState.initial(),
        copyTarget: TextTarget.body,
        removeNikud: true,
      );
      expect(copied!.plainText, 'אמר רבי');
    });

    for (final continuous in [false, true]) {
      test('בחירה משלימה הורה חסר במצב רציף=$continuous', () async {
        const full = [
          '<h1>ספר</h1>',
          '<h2>פרק א</h2>',
          '',
          '<h3>הלכה א</h3><h4>סעיף א</h4>',
          'טקסט',
        ];
        const partial = ['', '', '', '<h3>הלכה א</h3><h4>סעיף א</h4>', 'טקסט'];
        final toc = TocParser.parseEntriesFromContent(full.join('\n'));
        final state = _state('טקסט', link, const TextDisplayPatch()).copyWith(
          book: _TocBook(toc),
          tableOfContents: toc,
          content: partial,
          continuousReadingMode: continuous,
          loadedLineFlags: const [false, false, false, true, true],
        );
        final copied = await buildSelectedTextCopy(
          plainText: 'טקסט',
          selectedIndex: 4,
          sourceContent: state.content,
          textBookState: state,
          settingsState: SettingsState.initial().copyWith(
            copyWithHeaders: 'book_and_path',
            copyHeaderFormat: 'separate_line_before',
          ),
        );
        expect(copied!.plainText, 'ספר, פרק א, הלכה א, סעיף א\nטקסט');
        expect(state.isContentLineLoaded(0), isFalse);
        expect(state.isContentLineLoaded(2), isFalse);
        expect(state.isContentLineLoaded(3), isTrue);
      });
    }

    test(
      'Ctrl+C: הכותרת מעץ הכותרות שבקורא, בלי לקרוא אותו שוב מהספרייה',
      () async {
        const full = [
          '<h1>ספר</h1>',
          '<h2>פרק א</h2>',
          '',
          '<h3>הלכה א</h3>',
          'טקסט',
        ];
        const partial = ['', '', '', '<h3>הלכה א</h3>', 'טקסט'];
        // הספרייה סגורה (עדכון ספרייה): קריאת עץ הכותרות נכשלת.
        final book = _ClosedLibraryBook();
        final state = _state('טקסט', link, const TextDisplayPatch()).copyWith(
          book: book,
          tableOfContents: TocParser.parseEntriesFromContent(full.join('\n')),
          content: partial,
          loadedLineFlags: const [false, false, false, true, true],
        );
        final copied = await buildSelectedTextCopy(
          plainText: 'טקסט',
          selectedIndex: 4,
          sourceContent: state.content,
          textBookState: state,
          settingsState: SettingsState.initial().copyWith(
            copyWithHeaders: 'book_and_path',
            copyHeaderFormat: 'separate_line_before',
          ),
        );
        expect(copied!.plainText, 'ספר, פרק א, הלכה א\nטקסט');
        expect(book.tocReads, 0);
      },
    );

    test('metadata אינו נלקח מתוכן או מספר אחר בכותרת override', () async {
      final content = ['<h2>פרק א</h2>', '', '<h3>הלכה א</h3>', 'טקסט'];
      final book = _TocBook(const []);
      final state = _state('טקסט', link, const TextDisplayPatch()).copyWith(
        book: book,
        content: content,
        loadedLineFlags: const [false, false, true, true],
      );
      for (final otherBook in [false, true]) {
        final copied = await buildSelectedTextCopy(
          plainText: 'טקסט',
          selectedIndex: 3,
          sourceContent: state.content,
          textBookState: state,
          settingsState: SettingsState.initial().copyWith(
            copyWithHeaders: 'book_and_path',
            copyHeaderFormat: 'separate_line_before',
          ),
          headerBookOverride: otherBook ? _TocBook(const []) : book,
          headerContentOverride: otherBook ? state.content : List.of(content),
        );
        expect(copied!.plainText, 'ספר, פרק א, הלכה א\nטקסט');
      }
    });

    test('אותם overrides שומרים את מידע הטעינה של אותו ספר ותוכן', () async {
      const full = [
        '<h1>ספר</h1>',
        '<h2>פרק א</h2>',
        '',
        '<h3>הלכה א</h3>',
        'טקסט',
      ];
      const partial = ['', '', '', '<h3>הלכה א</h3>', 'טקסט'];
      final toc = TocParser.parseEntriesFromContent(full.join('\n'));
      final state = _state('טקסט', link, const TextDisplayPatch()).copyWith(
        book: _TocBook(toc),
        tableOfContents: toc,
        content: partial,
        loadedLineFlags: const [false, false, false, true, true],
      );
      final copied = await buildSelectedTextCopy(
        plainText: 'טקסט',
        selectedIndex: 4,
        sourceContent: state.content,
        textBookState: state,
        headerBookOverride: state.book,
        headerContentOverride: state.content,
        settingsState: SettingsState.initial().copyWith(
          copyWithHeaders: 'book_and_path',
          copyHeaderFormat: 'separate_line_before',
        ),
      );
      expect(copied!.plainText, 'ספר, פרק א, הלכה א\nטקסט');
    });

    test('זמינות שורה בלי segments משמרת את חוזה התוכן הישן', () async {
      final content = ['<h2>פרק א</h2>', '', 'טקסט'];
      final state = _state(
        'טקסט',
        link,
        const TextDisplayPatch(),
      ).copyWith(book: _TocBook(const []), content: content);
      expect(state.isContentLineLoaded(1), isTrue);
      final copied = await buildSelectedTextCopy(
        plainText: 'טקסט',
        selectedIndex: 2,
        sourceContent: state.content,
        textBookState: state,
        settingsState: SettingsState.initial().copyWith(
          copyWithHeaders: 'book_and_path',
          copyHeaderFormat: 'separate_line_before',
        ),
      );
      expect(copied!.plainText, 'ספר, פרק א\nטקסט');
    });

    test('כותרת הערה משתמשת במקור בלי לשנות את אינדקס בחירת ה-HTML', () async {
      final state = _state('גוף', link, const TextDisplayPatch()).copyWith(
        content: const [
          '<h2>פרק א</h2>',
          'גוף',
          '<h2>פרק ב</h2>',
          'מקור ההערה',
        ],
      );
      final copied = await buildSelectedTextCopy(
        plainText: 'הערה',
        selectedIndex: 0,
        sourceContent: const ['<b>הערה</b>'],
        textBookState: state,
        settingsState: SettingsState.initial().copyWith(
          copyWithHeaders: 'book_and_path',
          copyHeaderFormat: 'separate_line_before',
        ),
        headerContentOverride: state.content,
        headerIndexOverride: 3,
      );
      expect(copied!.plainText, 'ספר בדיקה, פרק ב\nהערה');
      expect(copied.htmlText, contains('<b>הערה</b>'));
    });

    test('חיפוש זמינות מבחין בגבולות ובטווח חסר, ומאפשר מידע חסר', () {
      final state = _state('טקסט', link, const TextDisplayPatch()).copyWith(
        loadedLineFlags: const [true, true, false, false, true, true],
      );
      for (final i in [-1, 0, 1, 4, 5, 6]) {
        expect(state.isContentLineLoaded(i), isTrue, reason: 'index=$i');
      }
      for (final i in [2, 3]) {
        expect(state.isContentLineLoaded(i), isFalse, reason: 'index=$i');
      }
    });

    test('בחירה של הציון בלבד אינה דורסת את הלוח בריק', () async {
      const line = 'אמר רבי יוחנן הלכה';
      final shown = renderSelectionLineWithMarkers(
        rawText: injectLinkAnchorMarkers(
          rawLine: line,
          anchorLinks: [link],
          styleIndexByCommentator: anchorStyleIndexByCommentator([link]),
        ),
        settings: const RenderSettings(),
      );
      final copied = await buildSelectedTextCopy(
        plainText: marker,
        selectedIndex: 0,
        sourceContent: const [line],
        textBookState: _state(
          line,
          link,
          const TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
        ),
        settingsState: SettingsState.initial(),
        copyTarget: TextTarget.body,
        source: SourceSelection.strip(
          shownText: marker,
          lines: [shown],
          // הציון יושב בעוגן (7); האות לבדה מופיעה גם קודם בשורה.
          startColumn: link.anchorStart!,
        ),
      );
      expect(copied, isNull);
    });

    group('כותרת בשורה נפרדת כשערוץ ההעתקה מסתיר פיסוק (#5463)', () {
      // פסוק כפי שהוא בספר בראשית; הכותרת "פרק א" אינה מסתיימת בנקודה.
      const verse =
          '(א) <big>בְּ</big>רֵאשִׁ֖ית בָּרָ֣א אֱלֹהִ֑ים אֵ֥ת הַשָּׁמַ֖יִם וְאֵ֥ת הָאָֽרֶץ׃';
      const plainVerse =
          '(א) בְּרֵאשִׁ֖ית בָּרָ֣א אֱלֹהִ֑ים אֵ֥ת הַשָּׁמַ֖יִם וְאֵ֥ת הָאָֽרֶץ׃';
      const header = 'ספר בדיקה, פרק א';

      Future<({String plainText, String htmlText})> copyVerse(
        String format, {
        String heading = 'פרק א',
        bool removeNikud = false,
      }) async {
        final state = _state(
          verse,
          link,
          const TextDisplayPatch(punctuation: MarkVisibility.hide),
        ).copyWith(content: ['<h2>$heading</h2>', verse]);
        final copied = await buildSelectedTextCopy(
          plainText: plainVerse,
          selectedIndex: 1,
          sourceContent: state.content,
          textBookState: state,
          settingsState: SettingsState.initial().copyWith(
            copyWithHeaders: 'book_and_path',
            copyHeaderFormat: format,
          ),
          copyTarget: TextTarget.body,
          removeNikud: removeNikud,
        );
        return copied!;
      }

      test('כותרת לפני הטקסט', () async {
        final copied = await copyVerse('separate_line_before');
        expect(copied.plainText, '$header\n$plainVerse');
        expect(
          CopyUtils.buildStyledHtml(
            htmlText: copied.htmlText,
            fontFamily: 'Arial',
            fontSize: 16,
          ),
          allOf(
            startsWith('<div dir="rtl" style='),
            contains('>$header</div><span dir="rtl" style='),
            endsWith('>$verse</span>'),
          ),
        );
      });

      test('כותרת אחרי הטקסט', () async {
        final copied = await copyVerse('separate_line_after');
        expect(copied.plainText, '$plainVerse\n$header');
        expect(
          CopyUtils.buildStyledHtml(
            htmlText: copied.htmlText,
            fontFamily: 'Arial',
            fontSize: 16,
          ),
          allOf(contains('>$verse</div>'), endsWith('>$header</span>')),
        );
      });

      test('העתק בלי ניקוד מסיר ניקוד וטעמים גם מכותרת נפרדת', () async {
        final copied = await copyVerse(
          'separate_line_before',
          heading: 'פֶּ֖רֶק א',
          removeNikud: true,
        );
        const unmarked = '(א) בראשית ברא אלהים את השמים ואת הארץ';
        const htmlUnmarked =
            '(א) <big>ב</big>ראשית ברא אלהים את השמים ואת הארץ';
        expect(copied.plainText, '$header\n$unmarked');
        expect(copied.htmlText, '$header\n$htmlUnmarked');
      });

      for (final entry in const {
        'same_line_after_brackets': '$plainVerse (ספר בדיקה פרק א)',
        'same_line_after_no_brackets': '$plainVerse ספר בדיקה פרק א',
        'same_line_before_brackets': '(ספר בדיקה פרק א) $plainVerse',
        'same_line_before_no_brackets': 'ספר בדיקה פרק א $plainVerse',
      }.entries) {
        test('סינון כותרת נשמר בתבנית ${entry.key}', () async {
          final copied = await copyVerse(entry.key);
          expect(copied.plainText, entry.value);
          expect(copied.htmlText, entry.value.replaceFirst(plainVerse, verse));
        });
      }
    });
  });

  group('ציוני הערות שוליים בהעתקת בחירה (#4389)', () {
    const line = 'אמר<sup class="footnote-marker">(1)</sup> רבי יוחנן';
    final link = Link(
      heRef: 'מפרש בדיקה א, ב',
      index1: 1,
      path2: 'מפרש בדיקה',
      index2: 1,
      connectionType: 'commentary',
    );

    Future<({String plainText, String htmlText})> copyAll(
      TextDisplayPatch copy,
    ) async {
      final shown = renderSelectionLineWithMarkers(
        rawText: line,
        settings: const RenderSettings(),
      );
      final copied = await buildSelectedTextCopy(
        plainText: shown.text,
        selectedIndex: 0,
        sourceContent: const [line],
        textBookState: _state(line, link, copy),
        settingsState: SettingsState.initial(),
        copyTarget: TextTarget.body,
        source: SourceSelection.strip(
          shownText: shown.text,
          lines: [shown],
          startColumn: 0,
        ),
      );
      return (plainText: copied!.plainText, htmlText: copied.htmlText);
    }

    test('הספר מציג וערוץ ההעתקה מסתיר — הציון אינו מועתק', () async {
      final copied = await copyAll(
        const TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
      );
      expect(copied.plainText, 'אמר רבי יוחנן');
      expect(copied.htmlText, isNot(contains('(1)')));
    });

    const richLine =
        'תחילה <strong>אב</strong> <sup class="footnote-marker">(1)</sup> '
        '<a href="https://example.org/ref">גד</a> סוף';
    for (final (hideInDisplay, repeats) in [
      (false, false),
      (true, false),
      (false, true),
    ]) {
      test(
        'שומר עיצוב בבחירה חלקית שחוצה ציון הערה ($hideInDisplay, $repeats)',
        () async {
          final raw = repeats ? '<i>אב גד</i> $richLine' : richLine;
          final rendered = renderSelectionLineWithMarkers(
            rawText: raw,
            settings: RenderSettings(hideNoteMarkers: hideInDisplay),
          );
          final start = rendered.text.lastIndexOf('אב');
          final shown = rendered.text.substring(
            start,
            rendered.text.indexOf(' סוף'),
          );
          final copied = (await buildSelectedTextCopy(
            plainText: shown,
            selectedIndex: 0,
            selectionLineStart: 0,
            selectionLineEnd: 0,
            sourceContent: [raw],
            textBookState: null,
            settingsState: SettingsState.initial(),
            copyProfile: const TextDisplayProfile(
              anchorMarkers: MarkVisibility.hide,
            ),
            source: SourceSelection.strip(
              shownText: shown,
              lines: [rendered],
              startColumn: start,
            ),
          ))!;
          expect(copied.plainText, 'אב גד');
          expect(
            copied.htmlText,
            '<strong>אב</strong> <a href="https://example.org/ref">גד</a>',
          );
        },
      );
    }

    test('ערוץ ההעתקה כמו התצוגה — הציון מועתק', () async {
      final copied = await copyAll(const TextDisplayPatch());
      expect(copied.plainText, contains('(1)'));
      expect(copied.htmlText, contains('(1)'));
    });

    test('הסתרת ציון שומרת על שיוך הפסיק ועל הקישור בבחירה חלקית', () async {
      const raw =
          'תחילה <strong>אב</strong>, <a href="https://example.org/ref">גד</a> '
          '<sup class="footnote-marker">(1)</sup>';
      final notes = pesachimBookNotes(0);
      final rendered = renderSelectionLineWithMarkers(
        rawText: decorateNoteMarkers(raw, lineIndex: 0, dbNotes: notes),
        settings: const RenderSettings(),
      );
      const shown = 'אב, גד (1)';
      final startColumn = rendered.text.indexOf(shown);
      expect(startColumn, greaterThan(0));
      final source = SourceSelection.strip(
        shownText: shown,
        lines: [rendered],
        startColumn: startColumn,
      );
      final settings = SettingsState.initial();

      Future<({String plainText, String htmlText})?> copy(
        MarkVisibility markers,
      ) => buildSelectedTextCopy(
        plainText: shown,
        selectedIndex: 0,
        sourceContent: const [raw],
        textBookState: null,
        settingsState: settings,
        copyProfile: TextDisplayProfile(anchorMarkers: markers),
        source: source,
        sourceBookNotes: notes,
      );

      const expectedHtml =
          '<strong>אב,</strong> <a href="https://example.org/ref">גד</a>';
      const markerHtml = ' <sup class="footnote-marker">(1)</sup>';
      expect(await copy(MarkVisibility.show), (
        plainText: shown,
        htmlText: '$expectedHtml$markerHtml',
      ));
      expect(await copy(MarkVisibility.hide), (
        plainText: 'אב, גד',
        htmlText: expectedHtml,
      ));
    });

    test('ציוני (65)–(69) המזוהים בברכות נשמטים מפורמטי ההעתקה', () async {
      const hide = TextDisplayProfile(anchorMarkers: MarkVisibility.hide);
      final state =
          _state(
            berakhotNoteLines.first,
            link,
            const TextDisplayPatch(),
          ).copyWith(
            book: TextBook(title: chavrutaBerakhotTitle, id: 6794),
            content: berakhotNoteLines,
            bookNotes: berakhotBookNotes,
          );
      final decorated = [
        for (final (index, raw) in berakhotNoteLines.indexed)
          decorateNoteMarkers(
            raw,
            lineIndex: index,
            dbNotes: berakhotBookNotes,
            chavrutaBerakhot: hasChavrutaPlainNoteMarkers(state.book),
          ),
      ];
      final shown = [
        for (final raw in berakhotNoteLines)
          renderSelectionLine(rawText: raw, settings: const RenderSettings()),
      ].join('\n');
      final selected = restoreCommentarySelection(shown, [
        for (final html in decorated)
          renderSelectionLineWithMarkers(
            rawText: html,
            settings: const RenderSettings(),
          ),
      ]);
      final copied = (await buildSelectedTextCopy(
        plainText: selected.text!,
        selectedIndex: 0,
        selectionLineStart: 0,
        selectionLineEnd: 1,
        sourceContent: state.content,
        textBookState: state,
        settingsState: SettingsState.initial(),
        copyTarget: TextTarget.body,
        copyProfile: hide,
        source: selected.source,
      ))!;
      final expected = shown.replaceAll(RegExp(r' \(6[5-9]\)'), '');
      expect(copied.plainText, expected);
      expect(copied.htmlText, contains('<b>ואיכא דאמרי,</b>'));
      expect(copied.htmlText, isNot(contains(RegExp(r'\(6[5-9]\)'))));
      expect(
        decorated
            .map(
              (html) => renderSelectionLine(
                rawText: html,
                settings: const RenderSettings(hideNoteMarkers: true),
              ),
            )
            .join('\n'),
        expected,
      );
    });

    test('העתקת מפרשים מכבדת את טווח הציון המרונדר גם עם כותרת', () async {
      final rendered = renderSelectionLineWithMarkers(
        rawText: decorateNoteMarkers(
          pesachimNoteLine,
          lineIndex: 0,
          dbNotes: pesachimBookNotes(0),
        ),
        settings: const RenderSettings(),
      );
      final selected = restoreCommentarySelection(
        '$pesachimNoteSelection (1)',
        [rendered],
        prefix: 'חברותא על פסחים\n',
      );
      final shown = selected.text!;
      final copied = (await buildSelectedTextCopy(
        plainText: shown,
        selectedIndex: null,
        sourceContent: [shown],
        textBookState: null,
        settingsState: SettingsState.initial(),
        copyTarget: TextTarget.commentary,
        copyProfile: const TextDisplayProfile(
          anchorMarkers: MarkVisibility.hide,
        ),
        source: selected.source,
      ))!;
      expect(copied.plainText, 'חברותא על פסחים\n$pesachimNoteSelection');
      expect(copied.htmlText, isNot(contains('(1)')));
    });
  });

  group('כותרת דף בבחירה שחוצה עמוד (#6943)', () {
    const rows = [
      'ראשית <b>הטקסט</b>',
      '<h2>דף פח.</h2>',
      'המשך <i>הטקסט</i> כאן',
      'סוף',
    ];

    Future<({String plainText, String htmlText})?> copy({
      required String plain,
      required int start,
      required int end,
      List<String> lines = rows,
    }) => buildSelectedTextCopy(
      plainText: plain,
      selectedIndex: start,
      selectionLineStart: start,
      selectionLineEnd: end,
      sourceContent: lines,
      textBookState: null,
      settingsState: SettingsState.initial(),
    );

    for (final gap in ['\n', ' ']) {
      test(
        'כותרת דף אמצעית אינה מועתקת, והעיצוב נשמר (${gap.codeUnits})',
        () async {
          final copied = await copy(
            plain: ['ראשית הטקסט', 'דף פח.', 'המשך הטקסט כאן'].join(gap),
            start: 0,
            end: 2,
          );
          expect(copied!.plainText, 'ראשית הטקסט$gapהמשך הטקסט כאן');
          expect(copied.htmlText, isNot(contains('דף פח')));
          expect(copied.htmlText, contains('<b>הטקסט</b>'));
          expect(copied.htmlText, contains('<i>הטקסט</i>'));
        },
      );
    }

    test('כותרת דף בשורת קצה נשארת — נבחרה בכוונה', () async {
      final copied = await copy(
        plain: 'דף פח.\nהמשך הטקסט כאן',
        start: 1,
        end: 2,
      );
      expect(copied!.plainText, 'דף פח.\nהמשך הטקסט כאן');
      expect(copied.htmlText, contains('דף פח.'));
    });

    test('כותרת אחרת באמצע הבחירה נשארת', () async {
      const lines = ['ראשית', '<h2>פרק ב</h2>', 'המשך'];
      final copied = await copy(
        plain: 'ראשית\nפרק ב\nהמשך',
        start: 0,
        end: 2,
        lines: lines,
      );
      expect(copied!.plainText, 'ראשית\nפרק ב\nהמשך');
      expect(copied.htmlText, contains('פרק ב'));
    });

    test('שורה רגילה שנראית כמו כותרת דף נשארת', () async {
      const lines = ['ראשית', 'דף פח.', 'המשך'];
      final copied = await copy(
        plain: 'ראשית\nדף פח.\nהמשך',
        start: 0,
        end: 2,
        lines: lines,
      );
      expect(copied!.plainText, 'ראשית\nדף פח.\nהמשך');
    });

    for (final prose in ['כתוב על דף פח. לעיל', 'דף פח.']) {
      test('כותרת דף אינה מוחקת התאמה קודמת בגוף ($prose)', () async {
        final lines = [
          'לפני <b>ראשית</b>',
          prose,
          'המשך הפסקה',
          '<h3>דף פח.</h3>',
          '<i>המשך הטקסט</i> אחרי',
        ];
        final restored = restoreSelectedTextLineBreaksDetailed(
          selectedText: 'ראשית$proseהמשך הפסקהדף פח.המשך הטקסט',
          visibleLines: [
            for (final line in lines)
              renderSelectionLine(
                rawText: line,
                settings: const RenderSettings(),
              ),
          ],
        );
        expect((restored.startLine, restored.endLine), (0, 4));
        final copied = await copy(
          plain: restored.text,
          start: restored.startLine!,
          end: restored.endLine!,
          lines: lines,
        );
        expect(copied!.plainText, 'ראשית\n$prose\nהמשך הפסקה\nהמשך הטקסט');
        expect(copied.htmlText, contains('<b>ראשית</b>'));
        expect(copied.htmlText, contains('<i>המשך הטקסט</i>'));
        expect(copied.htmlText, isNot(contains('<h3>')));
      });
    }

    test('מהדורה חלופית עם כותרת מנוקדת, ישויות ושם מותמר בגוף', () async {
      const lines = [
        'לפני <b>אלהים</b>',
        '<H3 dir="rtl">דַּף&nbsp;קִי&#x05f4;ב.</H3>',
        '<i>המשך הטקסט</i> אחרי',
      ];
      final state =
          _state(
            lines.first,
            Link(
              heRef: 'מפרש א',
              index1: 1,
              path2: 'מפרש',
              index2: 1,
              connectionType: 'commentary',
            ),
            const TextDisplayPatch(),
          ).copyWith(
            book: TextBook(title: 'ספר בדיקה', versionTitle: 'מהדורה חלופית'),
            content: lines,
            divineNames:
                (DivineNameSpansBuilder()..add(0, 5, 10, DivineNameKind.elohim))
                    .build(),
            displayOverrides: TextDisplayLayer({
              TextDisplaySlot.root: const TextDisplayPatch(
                nikud: MarkVisibility.hide,
                divineNames: DivineNamesDisplay.substitute,
              ),
            }),
          );
      final copied = await buildSelectedTextCopy(
        plainText: 'אלקים\nדף קי״ב.\nהמשך הטקסט',
        selectedIndex: 0,
        selectionLineStart: 0,
        selectionLineEnd: 2,
        sourceContent: state.content,
        textBookState: state,
        settingsState: SettingsState.initial().copyWith(
          copyWithHeaders: 'none',
        ),
        copyTarget: TextTarget.body,
      );
      expect(copied!.plainText, 'אלקים\nהמשך הטקסט');
      expect(copied.htmlText, '<b>אלקים</b>\n<i>המשך הטקסט</i>');
    });

    test('השמטת כותרת דף שומרת על עיצוב בהסתרת ציון הערה', () async {
      const lines = [
        '<b>ראשית</b> <sup class="footnote-marker">(1)</sup>',
        '<h2>דף פח:</h2>',
        '<i>סוף</i>',
      ];
      final rendered = [
        for (final line in lines)
          renderSelectionLineWithMarkers(
            rawText: line,
            settings: const RenderSettings(),
          ),
      ];
      final shown = rendered.map((line) => line.text).join('\n');
      final copied = await buildSelectedTextCopy(
        plainText: shown,
        selectedIndex: 0,
        selectionLineStart: 0,
        selectionLineEnd: 2,
        sourceContent: lines,
        textBookState: null,
        settingsState: SettingsState.initial(),
        copyProfile: const TextDisplayProfile(
          anchorMarkers: MarkVisibility.hide,
        ),
        source: SourceSelection.strip(
          shownText: shown,
          lines: rendered,
          startColumn: 0,
        ),
      );
      expect(copied!.plainText, 'ראשית\nסוף');
      expect(copied.htmlText, '<b>ראשית</b>\n<i>סוף</i>');
    });

    for (final title in [
      'דף כב ע"א',
      'דף כב עמוד ב',
      'דף כב - א',
      'דף קי"ב.',
    ]) {
      test('כותרת דף בצורה "$title" מוסרת', () async {
        final lines = ['ראשית', '<h3>$title</h3>', 'המשך'];
        final copied = await copy(
          plain: 'ראשית\n$title\nהמשך',
          start: 0,
          end: 2,
          lines: lines,
        );
        expect(copied!.plainText, 'ראשית\nהמשך');
      });
    }

    test('כמה דפים באמצע הבחירה מוסרים כולם', () async {
      const lines = [
        'א',
        '<h2>דף פח.</h2>',
        'ב',
        '<h2>דף פח:</h2>',
        'ג',
      ];
      final copied = await copy(
        plain: 'א\nדף פח.\nב\nדף פח:\nג',
        start: 0,
        end: 4,
        lines: lines,
      );
      expect(copied!.plainText, 'א\nב\nג');
    });

    test('כותרת שאינה נמצאת בטקסט הנבחר — ההעתקה כמו קודם', () async {
      final copied = await copy(
        plain: 'ראשית הטקסט\nהמשך הטקסט כאן',
        start: 0,
        end: 2,
      );
      expect(copied!.plainText, 'ראשית הטקסט\nהמשך הטקסט כאן');
    });

    test('מיפוי לא תואם משאיר אזכור דף בגוף הטקסט', () async {
      const plain = 'ראשית הטקסט\nדף פח.\nהמשך הטקסט כאן';
      for (final (start, end) in [(0, 3), (3, 0)]) {
        final copied = await copy(
          plain: plain,
          start: start,
          end: end,
          lines: [rows[0], 'דף פח.', rows[1], rows[2]],
        );
        expect(copied!.plainText, plain);
        expect(copied.htmlText, plain);
      }
    });

    test('בחירה חוזרת שחוצה את שני הקצוות מועתקת במלואה', () async {
      const plain = 'דף פח.\nדף פח.\nדף פח. דף פח.';
      final copied = await copy(
        plain: plain,
        start: 0,
        end: 2,
        lines: ['דף פח. דף פח.', '<h2>דף פח.</h2>', 'דף פח. דף פח.'],
      );
      expect(copied!.plainText, plain);
      expect(copied.htmlText, plain);
    });
  });

  group('ציוני המפרשים בהעתקה — Ctrl+C ו"העתק את כל הפסקה" (#7960)', () {
    // שו"ע או"ח רלה ג: הציון יושב לפני "לכתחלה", ואחרי רווח שבספר.
    const line = '(ג) לכתחלה צריך לקרות ק"ש';
    final link = Link(
      heRef: 'מפרש בדיקה רלה, ח',
      index1: 1,
      path2: 'מפרש בדיקה',
      index2: 1,
      connectionType: 'commentary',
      anchorStart: line.indexOf('לכתחלה'),
      anchorLabel: 'ח',
    );
    final marker = anchorMarkerText(link)!;
    final styles = anchorStyleIndexByCommentator([link]);

    Future<String?> ctrlC(TextDisplayPatch copy) async {
      final shown = renderSelectionLineWithMarkers(
        rawText: injectLinkAnchorMarkers(
          rawLine: line,
          anchorLinks: [link],
          styleIndexByCommentator: styles,
          lineIndex: 0,
        ),
        settings: const RenderSettings(),
      );
      final copied = await buildSelectedTextCopy(
        plainText: shown.text,
        selectedIndex: 0,
        sourceContent: const [line],
        textBookState: _state(line, link, copy),
        settingsState: SettingsState.initial(),
        copyTarget: TextTarget.body,
        source: SourceSelection.strip(
          shownText: shown.text,
          lines: [shown],
          startColumn: 0,
        ),
      );
      return copied?.plainText;
    }

    Future<({String plainText, String htmlText})> wholeParagraph(
      TextDisplayPatch copy, {
      String source = line,
      List<Link>? anchorLinks,
    }) async {
      final links = anchorLinks ?? [link];
      final state = _state(source, links.first, copy).copyWith(
        links: links,
        linksByLine: {1: links},
      );
      final profile = state.displayProfile(
        target: TextTarget.body,
        channel: TextChannel.copy,
      );
      return buildParagraphCopyText(
        processedText: applyTextDisplayProfile(
          withLinkAnchorMarkersForCopy(
            text: source,
            index: 0,
            state: state,
            copyProfile: profile,
            styleIndexByCommentator: anchorStyleIndexByCommentator(links),
          ),
          profile,
        ),
        index: 0,
        copyWithHeaders: 'none',
        copyHeaderFormat: '',
      );
    }

    test('Ctrl+C: אות הציון מופרדת ברווח מהמילה שאחריה', () async {
      expect(
        await ctrlC(const TextDisplayPatch()),
        '(ג) $marker לכתחלה צריך לקרות ק"ש',
      );
    });

    test('העתק את כל הפסקה: הציון מועתק כמו ב-Ctrl+C', () async {
      expect(
        (await wholeParagraph(const TextDisplayPatch())).plainText,
        '(ג) $marker לכתחלה צריך לקרות ק"ש',
      );
    });

    test('המתג "ציוני המפרשים" כבוי — שתי הדרכים משמיטות את הציון', () async {
      const hide = TextDisplayPatch(anchorMarkers: MarkVisibility.hide);
      expect(await ctrlC(hide), line);
      expect((await wholeParagraph(hide)).plainText, line);
    });

    for (final (source, offset, labels, plain, html) in [
      ('<b>אָב</b> xyz', 2, ['ח', 'ט'], 'אָ (ח) (ט) ב xyz', '<b>אָ'),
      ('<b>אָב</b><br>xyz', 3, ['ח'], 'אָב (ח) xyz', '<br>xyz'),
      ('<b>אָב</b>  xyz', 5, ['ח'], 'אָב  (ח) xyz', '<b>אָב</b>  '),
    ]) {
      test('העתק את כל הפסקה שומר על רווחי המקור והעיצוב: $source', () async {
        final copied = await wholeParagraph(
          const TextDisplayPatch(),
          source: source,
          anchorLinks: [
            for (final label in labels)
              Link(
                heRef: 'מפרש בדיקה רלה, $label',
                index1: 1,
                path2: link.path2,
                index2: 1,
                connectionType: 'commentary',
                anchorStart: offset,
                anchorLabel: label,
              ),
          ],
        );
        expect(copied.plainText, plain);
        expect(copied.htmlText, contains(html));
      });
    }
  });

  group(
    'הגה (<small>) נשמר ב-HTML של Ctrl+C כשציוני המפרשים מוצגים (#7945)',
    () {
      // שו"ע או"ח ג, ב (ספרייה 44): דברי הרמ"א בתוך <small>, כמו שהקורא מציג.
      const title = 'שולחן ערוך, אורח חיים';
      const line =
          '(ב) יהא צנוע בבית הכסא ולא יגלה עצמו עד שישב: <small>הגה ולא '
          'ילכו שני אנשים ביחד גם לא ידבר שם ויסגור הדלת בעדו משום צניעות. '
          '(אור זרוע):</small>';
      final visible = line.replaceAll(RegExp('<[^>]*>'), '');
      Link anchor(String commentator, String before, String label) => Link(
        heRef: '$commentator ג, $label',
        index1: 1,
        path2: commentator,
        index2: 1,
        connectionType: 'commentary',
        anchorStart: visible.indexOf(before),
        anchorLabel: label,
      );
      final links = [
        anchor('משנה ברורה', 'עד שישב', 'ב'),
        anchor('מגן אברהם', 'ולא ילכו', 'א'),
        // פרי מגדים אינו מוצג בתוך השו"ע (#4394) — ולכן גם לא בעותק.
        anchor('פרי מגדים', 'שני אנשים', 'ג'),
      ];

      Future<({String plainText, String htmlText})> ctrlC({
        bool fromRema = false,
        List<Link> loaded = const [],
        Set<String>? shownCommentators,
      }) async {
        final state = TextBookLoaded(
          book: TextBook(title: title),
          showLeftPane: false,
          content: const [line],
          fontSize: 18,
          showSplitView: false,
          showPageShapeView: false,
          activeCommentators: const [],
          commentatorGroups: const [],
          availableCommentators: const [],
          links: [...links, ...loaded],
          linksByLine: {
            1: [...links, ...loaded],
          },
          shownCommentators: shownCommentators,
          tableOfContents: const [],
          removeNikud: false,
          visibleIndices: const [0],
          selectedIndex: 0,
          searchText: '',
        );
        // הקורא מזריק את אותיות המפרשים המוצגים בלבד (#6994).
        final shown = renderSelectionLineWithMarkers(
          rawText: injectLinkAnchorMarkers(
            rawLine: line,
            anchorLinks: state.bodyAnchorLinksAt(0),
            styleIndexByCommentator: anchorStyleIndexByCommentator(state.links),
            lineIndex: 0,
            baseTitle: title,
          ),
          settings: const RenderSettings(),
        );
        final start = fromRema ? shown.text.indexOf('הגה') : 0;
        return (await buildSelectedTextCopy(
          plainText: shown.text.substring(start),
          selectedIndex: 0,
          sourceContent: const [line],
          textBookState: state,
          settingsState: SettingsState.initial(),
          copyTarget: TextTarget.body,
          source: SourceSelection.strip(
            shownText: shown.text,
            lines: [shown],
            startColumn: start,
          ),
        ))!;
      }

      for (final fromRema in [false, true]) {
        test('בחירה ${fromRema ? 'מתוך ההגה' : 'של כל הסעיף'}', () async {
          final copied = await ctrlC(fromRema: fromRema);
          final ma = anchorMarkerText(links[1])!.trim();
          expect(copied.plainText, contains(ma));
          expect(copied.htmlText, contains('<small>הגה'));
          expect(copied.htmlText, contains(ma));
          expect(
            copied.htmlText,
            isNot(contains(anchorMarkerText(links[2])!.trim())),
          );
          if (!fromRema) {
            expect(copied.htmlText, startsWith('(ב) יהא צנוע'));
            expect(copied.htmlText, contains('עד שישב: <small>הגה'));
          }
          expect(
            stripHtmlIfNeeded(copied.htmlText).replaceAll(RegExp(r'\s+'), ' '),
            copied.plainText.replaceAll(RegExp(r'\s+'), ' '),
          );
        });
      }

      test('מפרש שנטען (קטע מלא) ואינו מוצג בגוף — בלי האות שלו', () async {
        // בחירת כותרת טוענת קישורים של כל המפרשים; הקורא מציג רק את אלה
        // שב-shownCommentators, ולכן גם שורת המקור של העותק.
        final hidden = anchor('באר היטב', 'ביחד', 'ד');
        final copied = await ctrlC(
          loaded: [hidden],
          shownCommentators: {'משנה ברורה', 'מגן אברהם', 'פרי מגדים'},
        );
        expect(copied.htmlText, contains('עד שישב: <small>הגה'));
        expect(copied.htmlText, contains(anchorMarkerText(links[1])!.trim()));
        expect(
          copied.htmlText,
          isNot(contains(anchorMarkerText(hidden)!.trim())),
        );
      });

      test('הרחבת שם מוצג אינה מזיזה ציון מפרש מן המילה שלו', () async {
        const sourceLine = '<small>אדני אמר רבי</small>';
        final link = Link(
          heRef: 'משנה ברורה א',
          index1: 1,
          path2: 'משנה ברורה',
          index2: 1,
          connectionType: 'commentary',
          anchorStart: 'אדני '.length,
          anchorLabel: 'א',
        );
        final state = _state(sourceLine, link, TextDisplayPatch.empty).copyWith(
          divineNames:
              (DivineNameSpansBuilder()
                    ..add(0, 0, 'אדני'.length, DivineNameKind.adnut))
                  .build(),
          displayOverrides: TextDisplayLayer({
            TextDisplaySlot.root: const TextDisplayPatch(
              divineNames: DivineNamesDisplay.substitute,
            ),
          }),
        );
        final shown = renderSelectionLineWithMarkers(
          rawText: injectLinkAnchorMarkers(
            rawLine: injectDivineNameMarkers(sourceLine, state.divineNames, 0),
            anchorLinks: [link],
            styleIndexByCommentator: anchorStyleIndexByCommentator([link]),
            lineIndex: 0,
          ),
          settings: RenderSettings.fromProfile(state.bodyDisplayProfile),
        );
        final copied = await buildSelectedTextCopy(
          plainText: shown.text,
          selectedIndex: 0,
          sourceContent: state.content,
          textBookState: state,
          settingsState: SettingsState.initial(),
          copyTarget: TextTarget.body,
          source: SourceSelection.strip(
            shownText: shown.text,
            lines: [shown],
            startColumn: 0,
          ),
        );
        expect(copied!.plainText, 'אד-\u2060ני {א} אמר רבי');
        expect(copied.htmlText, contains('<small>אד-\u2060ני'));
        expect(copied.htmlText, contains('{א}'));
      });
    },
  );
}

TextBookLoaded _state(String line, Link link, TextDisplayPatch copy) {
  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: false,
    content: [line],
    fontSize: 18,
    showSplitView: false,
    showPageShapeView: false,
    activeCommentators: const [],
    commentatorGroups: const [],
    availableCommentators: const [],
    links: [link],
    linksByLine: {
      1: [link],
    },
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
    displayPolicy: TextDisplayPolicy.empty.merged(
      TextDisplayBookClass.general,
      const TextDisplaySlot(
        target: TextTarget.body,
        view: TextView.regular,
        channel: TextChannel.copy,
      ),
      copy,
    ),
  );
}

class _TocBook extends TextBook {
  _TocBook(this.toc) : super(title: 'ספר');
  final List<TocEntry> toc;
  @override
  Future<List<TocEntry>> get tableOfContents async => toc;
}

/// ספר שקריאת עץ הכותרות שלו מהספרייה נכשלת, וסופר את הניסיונות.
class _ClosedLibraryBook extends TextBook {
  _ClosedLibraryBook() : super(title: 'ספר');
  int tocReads = 0;
  @override
  Future<List<TocEntry>> get tableOfContents async {
    tocReads++;
    throw StateError('seforim.db סגור');
  }
}
