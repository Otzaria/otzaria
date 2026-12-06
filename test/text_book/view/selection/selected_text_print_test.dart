import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/core/messages/pdf_messages.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/selection/selected_text_print.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';

String _plain(SelectedTextPrintRequest request) => html_parser
    .parseFragment(request.html)
    .text!
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

Future<SelectedTextPrintRequest?> _capture(
  TextBookLoaded state,
  String? text, {
  int? start = 0,
  int? end = 0,
  SourceSelection? source,
  int maxMatchingLineCount = 0,
}) => SelectedTextPrintRequest.capture(
  state: state,
  selectedText: text,
  lineStart: start,
  lineEnd: end,
  source: source,
  maxMatchingLineCount: maxMatchingLineCount,
);

void main() async {
  test('empty selection does not fall back to the paragraph', () async {
    final state = _state(['entire paragraph']);
    for (final text in <String?>[null, '', ' \n ']) {
      expect(await _capture(state, text), isNull);
    }
  });

  test(
    'partial selection retains only its matching inline formatting',
    () async {
      final request = (await _capture(
        _state(['before <b>selected words</b> after']),
        'selected words',
      ))!;
      expect(_plain(request), 'selected words');
      expect(request.html, contains('<b>selected words</b>'));
      expect(request.html, isNot(contains('before')));
      expect(request.html, isNot(contains('after')));
    },
  );

  test('הדפסת בחירה חלקית משמרת עיצוב וקישור סביב ציון מוסתר', () async {
    const raw =
        'תחילה <strong>אב</strong> <sup class="footnote-marker">(1)</sup> '
        '<a href="https://example.org/ref">גד</a> סוף';
    final rendered = renderSelectionLineWithMarkers(
      rawText: raw,
      settings: const RenderSettings(),
    );
    final start = rendered.text.indexOf('אב');
    final shown = rendered.text.substring(start, rendered.text.indexOf(' סוף'));
    final request = (await _capture(
      _state(
        [raw],
        export: const TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
      ),
      shown,
      source: SourceSelection.strip(
        shownText: shown,
        lines: [rendered],
        startColumn: start,
      ),
    ))!;
    expect(request.sourceSegments, 1);
    expect(
      request.html,
      '<strong>אב</strong> <a href="https://example.org/ref">גד</a>',
    );
  });

  test('selection across paragraphs does not expand either boundary', () async {
    final request = (await _capture(
      _state(['before <b>tail</b>', '<i>head</i> after']),
      'tail\nhead',
      end: 1,
    ))!;
    expect(_plain(request), 'tail head');
    expect(request.sourceSegments, 2);
    expect(request.html, isNot(contains('before')));
    expect(request.html, isNot(contains('after')));
  });

  test(
    'hidden nikud is not reinserted into the selected visible words',
    () async {
      final request = (await _capture(_state(['<b>אָב</b>']), 'אב'))!;
      expect(_plain(request), 'אב');
      expect(request.html, contains('<b>אב</b>'));
    },
  );

  test('unmatched literal angle brackets and ampersands remain text', () async {
    final request = (await _capture(
      _state(['unrelated source']),
      '<ספר> & chosen',
    ))!;
    expect(_plain(request), '<ספר> & chosen');
    expect(request.html, contains('&lt;ספר&gt;'));
    expect(request.html, contains('&amp;'));
  });

  test('literal markup selected from encoded source is not executed', () async {
    final request = (await _capture(
      _state(['<p>&lt;b&gt;chosen&lt;/b&gt;</p>']),
      '<b>chosen</b>',
    ))!;
    expect(_plain(request), '<b>chosen</b>');
    expect(html_parser.parseFragment(request.html).querySelector('b'), isNull);
  });

  test(
    'ambiguous formatting falls back to exactly the selected text',
    () async {
      final request = (await _capture(
        _state(['<b>same</b> then <i>same</i>']),
        'same',
      ))!;
      expect(_plain(request), 'same');
      expect(request.html, 'same');
    },
  );

  test('selection without verse numbers keeps its visible words', () async {
    final request = (await _capture(
      _state(['(א) first tail', '<h2>hidden chapter</h2>', '(ב) head last']),
      'tail head',
      end: 2,
    ))!;
    expect(_plain(request), 'tail head');
    expect(request.sourceSegments, 3);
    expect(request.html, isNot(contains('hidden chapter')));
    expect(request.html, isNot(contains('(ב)')));
  });

  test('the captured book and content survive a later source change', () async {
    final content = ['before <b>original</b> after'];
    final book = TextBook(
      title: 'original book',
      id: 7,
      source: BookSource.attached('catalog-a'),
      categoryId: 12,
      versionTitle: 'edition-a',
    );
    final state = _state(content, book: book);
    final capture = _capture(state, 'original');
    content[0] = 'replacement';
    final request = (await capture)!;
    final next = state.copyWith(book: TextBook(title: 'other', id: 99));
    expect(next.book.id, 99);
    expect(request.book, isNot(same(book)));
    expect(request.book.id, 7);
    expect(request.book.title, 'original book');
    expect(request.book.source, BookSource.attached('catalog-a'));
    expect(request.book.categoryId, 12);
    expect(request.book.versionTitle, 'edition-a');
    expect(_plain(request), 'original');
  });

  for (final pageShape in [false, true]) {
    test(
      'export profile is captured independently of copy: $pageShape',
      () async {
        final state = _state(
          ['אָב,'],
          pageShape: pageShape,
          export: const TextDisplayPatch(
            nikud: MarkVisibility.hide,
            punctuation: MarkVisibility.hide,
          ),
          copy: const TextDisplayPatch(
            nikud: MarkVisibility.show,
            punctuation: MarkVisibility.show,
          ),
        );
        final request = (await _capture(state, 'אָב,'))!;
        expect(request.profile.removeNikud, isTrue);
        expect(request.profile.removePunctuation, isTrue);
        expect(
          state
              .displayProfile(
                target: TextTarget.body,
                channel: TextChannel.copy,
              )
              .removeNikud,
          isFalse,
        );
        expect(_plain(request), 'אָב,');
      },
    );
  }

  test(
    'marker filtering uses the export channel and retains selected headings',
    () async {
      const shown = 'heading\none (א) two';
      final markerAt = shown.indexOf('(א)');
      final source = SourceSelection.strip(
        shownText: shown,
        lines: [
          (
            text: shown,
            blockPrefixLength: 'heading\n'.length,
            markers: [(markerAt, markerAt + 3)],
            structural: [(0, 'heading\n'.length)],
            notes: [],
          ),
        ],
        startColumn: 0,
      );
      expect(source, isNotNull);
      final request = (await _capture(
        _state(
          ['one two'],
          export: const TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
        ),
        shown,
        source: source,
      ))!;
      expect(_plain(request), 'heading one two');
      expect(request.html, isNot(contains('(א)')));
    },
  );

  test(
    'a selection consisting only of a hidden marker has no print content',
    () async {
      final source = SourceSelection.strip(
        shownText: '(א)',
        lines: [
          (
            text: '(א)',
            blockPrefixLength: 0,
            markers: [(0, 3)],
            structural: [],
            notes: [],
          ),
        ],
        startColumn: 0,
      );
      expect(
        await _capture(
          _state(
            ['text'],
            export: const TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
          ),
          '(א)',
          source: source,
        ),
        isNull,
      );
    },
  );

  test('protected printing accepts exactly the allowed source range', () async {
    final request = (await _capture(
      _state(
        List.generate(40, (i) => 'line $i'),
        protection: const BookProtection(level: 2),
      ),
      'chosen',
      end: 39,
    ))!;
    expect(request.sourceSegments, 40);
    expect(request.denialMessage, isNull);
  });

  test(
    'protected printing refuses a range exceeding the publisher limit',
    () async {
      final request = (await _capture(
        _state(
          List.generate(41, (i) => 'line $i'),
          protection: const BookProtection(level: 2),
        ),
        'chosen',
        end: 40,
      ))!;
      expect(request.sourceSegments, 41);
      expect(request.denialMessage, PdfMessages.printSelectionTooLong);
      expect(request.html, isEmpty);
    },
  );

  test(
    'reversed source endpoints have the same protected range count',
    () async {
      final request = (await _capture(
        _state(['first', 'last'], protection: const BookProtection(level: 2)),
        'first last',
        start: 1,
        end: 0,
      ))!;
      expect(request.sourceSegments, 2);
      expect(request.denialMessage, isNull);
    },
  );

  test(
    'an ambiguous wider source cannot bypass the publisher print limit',
    () async {
      final state = _state(
        ['chosen'],
        protection: const BookProtection(level: 2),
      );
      final request = (await _capture(
        state,
        'chosen',
        maxMatchingLineCount: 41,
      ))!;
      expect(request.sourceSegments, 1);
      expect(request.denialMessage, PdfMessages.printSelectionTooLong);
      expect(
        (await _capture(
          state,
          'chosen',
          maxMatchingLineCount: 40,
        ))!.denialMessage,
        isNull,
      );
    },
  );

  test(
    'level-one printing does not inherit the publisher copy limit',
    () async {
      final state = _state(
        List.generate(41, (i) => 'line $i'),
        protection: const BookProtection(level: 1),
      );
      expect(state.protection.allowsCopyOf(41), isFalse);
      expect((await _capture(state, 'chosen', end: 40))!.denialMessage, isNull);
    },
  );

  test(
    'unknown or invalid source ranges fail closed for protected books',
    () async {
      final state = _state([
        'chosen',
      ], protection: const BookProtection(level: 99));
      for (final range in <(int?, int?)>[
        (null, null),
        (0, null),
        (-1, 0),
        (0, 1),
      ]) {
        final request = (await _capture(
          state,
          'chosen',
          start: range.$1,
          end: range.$2,
        ))!;
        expect(request.sourceSegments, isNull);
        expect(
          request.denialMessage,
          PdfMessages.printSelectionRangeUnavailable,
        );
      }
    },
  );

  test('unloaded rows do not verify a publisher-limited range', () async {
    final state = _state(
      ['first', '', 'last'],
      protection: const BookProtection(level: 2),
    ).copyWith(loadedLineFlags: [true, false, true]);
    final request = (await _capture(state, 'first\nlast', end: 2))!;
    expect(request.denialMessage, PdfMessages.printSelectionRangeUnavailable);
  });

  test(
    'unrestricted books may print exact text without inferred source bounds',
    () async {
      final request = (await _capture(
        _state(['<i>chosen</i>']),
        'chosen',
        start: null,
        end: null,
      ))!;
      expect(request.html, 'chosen');
      expect(request.denialMessage, isNull);
    },
  );

  test(
    'the original export restrictions and publisher banner are retained',
    () async {
      const protection = BookProtection(
        level: 2,
        bannerText: 'publisher credit',
      );
      final request = (await _capture(
        _state(['chosen'], protection: protection),
        'chosen',
      ))!;
      expect(request.protection, same(protection));
      expect(request.protection.allowsEditableExport, isFalse);
      expect(request.protection.allowsPdfExport, isFalse);
      expect(request.protection.bannerText, 'publisher credit');
    },
  );
}

TextBookLoaded _state(
  List<String> content, {
  TextBook? book,
  BookProtection protection = BookProtection.none,
  TextDisplayPatch export = const TextDisplayPatch(),
  TextDisplayPatch copy = const TextDisplayPatch(),
  bool pageShape = false,
}) => TextBookLoaded(
  book: book ?? TextBook(title: 'book'),
  showLeftPane: false,
  content: content,
  fontSize: 18,
  showSplitView: false,
  showPageShapeView: pageShape,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  linksByLine: const {},
  tableOfContents: const [],
  visibleIndices: List.generate(content.length, (i) => i),
  selectedIndex: 0,
  searchText: '',
  protection: protection,
  displayPolicy: TextDisplayPolicy.empty
      .merged(
        TextDisplayBookClass.general,
        TextDisplaySlot(
          target: TextTarget.body,
          view: pageShape ? TextView.pageShape : TextView.regular,
          channel: TextChannel.export,
        ),
        export,
      )
      .merged(
        TextDisplayBookClass.general,
        TextDisplaySlot(
          target: TextTarget.body,
          view: pageShape ? TextView.pageShape : TextView.regular,
          channel: TextChannel.copy,
        ),
        copy,
      ),
);
