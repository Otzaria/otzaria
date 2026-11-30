import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/utils/file/toc_parser.dart';
import 'package:otzaria/utils/text/copy_utils.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

void main() {
  group('copy-only qamats qatan compatibility (#3577)', () {
    const word = 'ט\u05c7הֳרָתוֹ';
    const converted = 'ט\u05b8הֳרָתוֹ';
    const rows = ['<b>$word</b> ביום'];

    for (final enabled in [false, true]) {
      test(
        'the selected word follows the explicit preference $enabled',
        () async {
          final copy = await buildSelectedTextCopy(
            plainText: word,
            selectedIndex: 0,
            sourceContent: rows,
            textBookState: null,
            settingsState: SettingsState.initial().copyWith(
              copyQamatsQatanAsQamats: enabled,
            ),
          );
          final expected = enabled ? converted : word;
          expect(copy!.plainText, expected);
          expect(copy.htmlText, '<b>$expected</b>');
          expect(rows, ['<b>$word</b> ביום']);
        },
      );
    }

    test(
      'as displayed preserves the original despite the enabled preference',
      () async {
        final copy = await buildSelectedTextCopy(
          plainText: word,
          selectedIndex: 0,
          sourceContent: rows,
          textBookState: null,
          settingsState: SettingsState.initial().copyWith(
            copyQamatsQatanAsQamats: true,
          ),
          copyProfile: const TextDisplayProfile(),
          convertQamatsQatan: false,
        );
        expect(copy!.plainText, word);
        expect(copy.htmlText, '<b>$word</b>');
      },
    );

    test('selection inside a word converts only the selected copy', () async {
      const selected = '\u05c7הֳרָ';
      final copy = await buildSelectedTextCopy(
        plainText: selected,
        selectedIndex: 0,
        sourceContent: rows,
        textBookState: null,
        settingsState: SettingsState.initial().copyWith(
          copyQamatsQatanAsQamats: true,
        ),
      );
      expect(copy!.plainText, '\u05b8הֳרָ');
      expect(copy.htmlText, '<b>\u05b8הֳרָ</b>');
      expect(rows, ['<b>$word</b> ביום']);
    });

    test(
      'copy without vowels stays without vowels when compatibility is on',
      () async {
        final copy = await buildSelectedTextCopy(
          plainText: word,
          selectedIndex: 0,
          sourceContent: rows,
          textBookState: null,
          settingsState: SettingsState.initial().copyWith(
            copyQamatsQatanAsQamats: true,
          ),
          removeNikud: true,
        );
        expect(copy!.plainText, 'טהרתו');
        expect(copy.htmlText, '<b>טהרתו</b>');
      },
    );

    for (final format in ['separate_line_before', 'separate_line_after']) {
      test(
        'separate source headers also convert when punctuation is hidden: $format',
        () async {
          final copy = await buildSelectedTextCopy(
            plainText: word,
            selectedIndex: 1,
            sourceContent: const ['<h2>כ\u05c7ל, פרק</h2>', '<b>$word</b>'],
            textBookState: null,
            settingsState: SettingsState.initial().copyWith(
              copyQamatsQatanAsQamats: true,
              copyWithHeaders: 'book_and_path',
              copyHeaderFormat: format,
            ),
            headerBookOverride: TextBook(title: 'כ\u05c7ל התורה'),
            copyProfile: const TextDisplayProfile(
              punctuation: MarkVisibility.hide,
            ),
          );
          const header = 'כ\u05b8ל התורה, כ\u05b8ל פרק';
          final before = format == 'separate_line_before';
          expect(
            copy!.plainText,
            before ? '$header\n$converted' : '$converted\n$header',
          );
          expect(
            copy.htmlText,
            before
                ? '$header\n<b>$converted</b>'
                : '<b>$converted</b>\n$header',
          );
        },
      );
    }
  });

  group('rich copy across source rows (#5290)', () {
    const rows = [
      '<a href="outside">before</a>',
      'skip <a href="one">first </a>',
      '<i>middle</i>',
      '<a href="two">last</a> skip',
    ];
    for (final gap in ['\n', ' ']) {
      test('copies both hrefs using the selected separator ${gap.codeUnits}', () async {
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
      });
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

    test('different markup on repeated matches across the same boundary is ambiguous', () {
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
    });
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
        'רבי$marker יוחנן',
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
        final state = _state('טקסט', link, const TextDisplayPatch()).copyWith(
          book: _TocBook(TocParser.parseEntriesFromContent(full.join('\n'))),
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
      final state = _state('טקסט', link, const TextDisplayPatch()).copyWith(
        book: _TocBook(TocParser.parseEntriesFromContent(full.join('\n'))),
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
      final state = _state(
        'טקסט',
        link,
        const TextDisplayPatch(),
      ).copyWith(loadedLineFlags: const [true, true, false, false, true, true]);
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
          startColumn: shown.text.indexOf(marker),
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
