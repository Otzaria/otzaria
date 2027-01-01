import 'package:otzaria/text_book/utils/source_text_highlight.dart';
import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/core/external_uri_router.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/text/text_highlight_range.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/text_mark_selection.dart';
import 'package:otzaria/text_book/view/reader_line/reader_line_spec.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/utils/book_link_builder.dart';
import 'package:otzaria/widgets/smart_text/raised_markers.dart';
import 'package:otzaria/widgets/smart_text/render_settings.dart';
import 'package:otzaria/widgets/smart_text/text_renderer_service.dart';

void main() {
  const lines = [
    'לפני ראשון סוף',
    'אמצע שני',
    'שלישי אחרי',
    'ראשון סוף אמצע שני שלישי',
  ];

  for (final last in [1, 2]) {
    test('בחירה חלקית על פני ${last + 1} פסקאות מוגבלת לטווח המקור', () {
      final text = last == 1 ? 'ראשון סוף\nאמצע' : 'ראשון סוף\nאמצע שני\nשלישי';
      final selection = _selection(lines, text, last: last);
      expect(selection.index, 0);
      expect(
        selection.range,
        TextHighlightRange(
          startLine: 0,
          endLine: last,
          startOffset: 5,
          endOffset: last == 1 ? 4 : 5,
        ),
      );
      final state = _state(lines).copyWith(
        highlightText: text,
        permanentHighlightLine: 0,
        highlightRange: selection.range,
      );
      expect(_markedLines(state), [
        'ראשון סוף',
        last == 1 ? 'אמצע' : 'אמצע שני',
        last == 1 ? '' : 'שלישי',
        '',
      ]);
      expect(state.isHighlightYellowBackground(3), isFalse);
    });
  }

  test('פסקה ארוכה אינה מוגבלת במספר השורות החזותיות', () {
    final middle = List.filled(80, 'טקסט ארוך').join(' ');
    final content = ['לפני $middle אחרי'];
    final selected = _selection(content, middle, last: 0);
    final state = _state(content).copyWith(
      highlightText: middle,
      permanentHighlightLine: 0,
      highlightRange: selected.range,
    );
    expect(_markedLines(state), [middle]);
    expect(
      Uri.parse(buildTextMarkLink(42, 0, middle, range: selected.range)!)
          .queryParameters['m'],
      middle,
    );
  });

  test('מופע חוזר באותה פסקה משתמש בעמודת הבחירה', () {
    const content = ['לפני טקסט חזרה טקסט אחרי'];
    final selected = _selection(content, 'טקסט', last: 0, column: 15);
    expect(selected.range!.startOffset, 15);
    expect(selected.range!.endOffset, 19);
    final state = _state(content).copyWith(
      highlightText: selected.text,
      permanentHighlightLine: 0,
      highlightRange: selected.range,
    );
    final rendered = _renderLine(state, 0);
    expect(rendered, contains('לפני טקסט חזרה '));
    expect(_markedText(rendered), 'טקסט');
    expect(
      html.parseFragment(rendered).querySelectorAll('.otzaria-text-mark'),
      hasLength(1),
    );
  });

  for (final selectedWithoutNikud in [false, true]) {
    for (final shownWithoutNikud in [false, true]) {
      test(
        'טווח קנוני שומר קצוות בניקוד ($selectedWithoutNikud/$shownWithoutNikud)',
        () {
          const content = [
            '<b>הַקְדָּמָה</b> אֶחָד וּשְׁנַיִם',
            'שָׁלוֹשׁ אַרְבַּע סוֹף',
            'אֶחָד וּשְׁנַיִם שָׁלוֹשׁ אַרְבַּע',
          ];
          final text = selectedWithoutNikud
              ? 'אחד ושנים\nשלוש ארבע'
              : 'אֶחָד וּשְׁנַיִם\nשָׁלוֹשׁ אַרְבַּע';
          final selected = _selection(
            content,
            text,
            last: 1,
            settings: RenderSettings(removeNikud: selectedWithoutNikud),
          );
          expect(selected.range, isNotNull);
          final state = _state(content).copyWith(
            highlightText: text,
            permanentHighlightLine: 0,
            highlightRange: selected.range,
          );
          expect(
            _markedLines(
              state,
              profile: TextDisplayProfile(
                nikud: shownWithoutNikud
                    ? MarkVisibility.hide
                    : MarkVisibility.show,
              ),
            ),
            shownWithoutNikud
                ? ['אחד ושנים', 'שלוש ארבע', '']
                : ['אֶחָד וּשְׁנַיִם', 'שָׁלוֹשׁ אַרְבַּע', ''],
          );
        },
      );
    }
  }

  test('ציוני מפרשים המוזרקים לפני הטווח אינם מזיזים את קצהו', () {
    final selected = _selection(lines, 'ראשון סוף\nאמצע', last: 1);
    final state = _state(lines).copyWith(
      highlightText: selected.text,
      permanentHighlightLine: 0,
      highlightRange: selected.range,
    );
    final first = _renderLine(
      state,
      0,
      displayed:
          'לפני <span class="link-anchor commentary">(א)</span>ראשון סוף',
    );
    expect(_markedText(first).replaceAll('(א)', ''), 'ראשון סוף');
    expect(TextRendererService.stripHtml(first), 'לפני (א)ראשון סוף');
    expect(_markedText(_renderLine(state, 1)), 'אמצע');
  });

  for (final content in [
    '<b>לפני</b><br>אחרי',
    '<p>לפני</p><p>אחרי</p>',
    '<p>לפני<p>אחרי',
    'לפני&nbsp;<b>אחרי</b>',
  ]) {
    test('תגי שבירה לפני הטווח שומרים את תחילתו: $content', () {
      final plain = TextRendererService.stripHtml(content);
      final start = plain.substring(0, plain.indexOf('אחרי')).characters.length;
      final rendered = TextRendererService.processText(
        content,
        RenderSettings(
          sourceHighlight: SourceTextHighlight(
            source: content,
            start: start,
            end: start + 4,
          ),
        ),
      );
      expect(_markedText(rendered), 'אחרי');
    });
  }

  test('תג שבירה בתוך הטווח אינו מדגיש את המילה הבאה', () {
    const content = 'לפני <b>ראשון</b><br>שני אחרי';
    final rendered = TextRendererService.processText(
      content,
      const RenderSettings(
        sourceHighlight: SourceTextHighlight(
          source: content,
          start: 5,
          end: 14,
        ),
      ),
    );
    expect(_markedText(rendered), 'ראשוןשני');
    expect(html.parseFragment(rendered).querySelectorAll('br'), hasLength(1));
  });

  test('גבול grapheme שחוצה תג עיצוב מדגיש גם את הניקוד', () {
    const content = '<b>א</b>\u05b7ב אחרי';
    final rendered = TextRendererService.processText(
      content,
      const RenderSettings(
        sourceHighlight: SourceTextHighlight(source: content, start: 0, end: 2),
      ),
    );
    expect(_markedText(rendered), 'אַב');
  });

  for (final marker in [
    '<span class="link-anchor link-anchor-1">{לא}</span>',
    '<span class="raised-sup">ב</span>',
    '<span style="color: #123456"><span class="raised-sup">ג</span></span>',
  ]) {
    test('הדגשה אינה צובעת את הגליף השקוף של ציון מורם (#8131): $marker', () {
      final content = 'לפני $marker אחרי';
      final rendered = TextRendererService.processText(
        content,
        RenderSettings(
          sourceHighlight: SourceTextHighlight(
            source: content,
            start: 0,
            end: TextRendererService.stripHtml(content).characters.length,
          ),
        ),
      );
      final fragment = html.parseFragment(rendered);
      final anchor = fragment.querySelector('.link-anchor, .raised-sup')!;
      expect(anchor.querySelectorAll('.otzaria-text-mark'), isEmpty);
      expect(_markedText(rendered), TextRendererService.stripHtml(content));
      final unmarked = TextRendererService.processText(
        content,
        const RenderSettings(),
      );
      expect(
        RaisedMarkers.extract(rendered).map((m) => m.toString()),
        RaisedMarkers.extract(unmarked).map((m) => m.toString()),
      );
    });
  }

  test('הדגשה שומרת סגנון ציון גם כשיש טקסט נוסף בתג העוטף', () {
    const content =
        '<span style="color: #123456"><span class="raised-sup">ג</span>אחרי</span>';
    final plain = TextRendererService.processText(
      content,
      const RenderSettings(),
    );
    final marked = TextRendererService.processText(
      content,
      const RenderSettings(
        sourceHighlight: SourceTextHighlight(source: content, start: 0, end: 1),
      ),
    );
    expect(
      RaisedMarkers.extract(marked).single.inlineHtml,
      RaisedMarkers.extract(plain).single.inlineHtml,
    );
    expect(_markedText(marked), 'ג');
  });

  test('הדגשה אינה משכפלת מידות של תג עוטף', () {
    const content =
        '<span style="color: #123456; font-size: 2em"><span class="raised-sup">ג</span>אחרי</span>';
    final marked = TextRendererService.processText(
      content,
      const RenderSettings(
        sourceHighlight: SourceTextHighlight(source: content, start: 0, end: 1),
      ),
    );
    final fragment = html.parseFragment(marked);
    expect(fragment.querySelectorAll('[style*="font-size"]'), hasLength(1));
    expect(_markedText(marked), 'ג');
    expect(RaisedMarkers.extract(marked).single.inlineHtml, isNull);
  });

  test('הגבלת העתקה מקצרת גם את הטווח וגם את הציטוט', () {
    final content = [for (var i = 0; i < 42; i++) 'פסקה $i סיום'];
    final selected = _selection(
      content,
      content.join('\n'),
      last: 41,
      protection: const BookProtection(level: 2),
      column: 0,
    );
    expect(selected.text.split('\n'), content.take(40).toList());
    expect(selected.range!.startLine, 0);
    expect(selected.range!.endLine, 39);
    expect(selected.range!.endOffset, content[39].characters.length);
    final state = _state(content).copyWith(
      highlightText: selected.text,
      permanentHighlightLine: 0,
      highlightRange: selected.range,
    );
    expect(_markedText(_renderLine(state, 40)), isEmpty);
  });

  test('הגבלת העתקה חלה על מקטעים שמחוברים ברווח בקריאה רציפה', () {
    final content = [for (var i = 0; i < 42; i++) 'פסקה $i סיום'];
    final selected = _selection(
      content,
      content.join(' '),
      last: 41,
      protection: const BookProtection(level: 2),
      column: 0,
    );
    expect(selected.text, content.take(40).join(' '));
    expect(selected.range?.endLine, 39);
    expect(selected.range?.endOffset, content[39].characters.length);
  });

  for (final source in [
    BookSource.official,
    BookSource.user,
    BookSource.attached('portable'),
  ]) {
    test('קישור ופענוח משמרים מקור וטווח: $source', () {
      const range = TextHighlightRange(
        startLine: 5,
        endLine: 7,
        startOffset: 2,
        endOffset: 4,
      );
      const text = 'התחלה\nאמצע\nסוף';
      final uri = Uri.parse(
        buildTextMarkLink(42, 99, text, source: source, range: range)!,
      );
      final action = ExternalUriRouter.parseUri(uri) as OpenBookAction;
      expect(action.bookId, 42);
      expect(action.source, source);
      expect(action.index, 5);
      expect(action.markText, text);
      expect(action.markRange, range);
      expect(action.hasExplicitPosition, isTrue);
      expect(action.searchQuery, isNull);
    });
  }

  test('קישורים ישנים וטווחים פגומים שומרים את הסמנטיקה הקיימת', () {
    for (final suffix in [
      '',
      '&endIndex=0&startOffset=0&endOffset=3',
      '&endIndex=2&startOffset=-1&endOffset=3',
      '&endIndex=2&startOffset=0',
      '&endIndex=1&startOffset=3&endOffset=3',
      '&endIndex=2&startOffset=0&endOffset=not-a-number',
    ]) {
      final action = ExternalUriRouter.parseUri(
        Uri.parse('otzaria://open/book/42?index=1&m=text$suffix'),
      ) as OpenBookAction;
      expect(action.markText, 'text');
      expect(action.markRange, isNull, reason: suffix);
    }
    final section = ExternalUriRouter.parseUri(
      Uri.parse(
        'otzaria://open/book/42?index=1&mark&endIndex=2&startOffset=0&endOffset=3',
      ),
    ) as OpenBookAction;
    expect(section.markSection, isTrue);
    expect(section.markRange, isNull);
    expect(
      TextHighlightRange.tryFromJson({
        'startLine': 0,
        'endLine': 1,
        'startOffset': 0.5,
        'endOffset': 3,
      }),
      isNull,
    );
  });

  test('ניקוי הדגשה ומטמון עיבוד אינם משאירים טווח קודם', () {
    const source = 'ראשון שני שלישי';
    const first = SourceTextHighlight(source: source, start: 0, end: 5);
    const second = SourceTextHighlight(source: source, start: 6, end: 9);
    const settings = RenderSettings(sourceHighlight: first);
    expect(
      _markedText(TextRendererService.processText(source, settings)),
      'ראשון',
    );
    final equivalent = settings.copyWith(
      sourceHighlight: SourceTextHighlight(
        source: String.fromCharCodes(source.codeUnits),
        start: 0,
        end: 5,
      ),
    );
    expect(equivalent, settings);
    expect(equivalent.hashCode, settings.hashCode);
    expect(
      identical(
        TextRendererService.processText(source, settings),
        TextRendererService.processText(source, equivalent),
      ),
      isTrue,
    );
    expect(
      _markedText(
        TextRendererService.processText(
          source,
          settings.copyWith(sourceHighlight: second),
        ),
      ),
      'שני',
    );
    expect(
      _markedText(
        TextRendererService.processText(
          source,
          settings.copyWith(clearSourceHighlight: true),
        ),
      ),
      isEmpty,
    );
    final state = _state([source]).copyWith(
      highlightText: 'ראשון',
      permanentHighlightLine: 0,
      highlightRange: const TextHighlightRange(
        startLine: 0,
        endLine: 0,
        startOffset: 0,
        endOffset: 5,
      ),
    );
    expect(state.copyWith(clearHighlightText: true).highlightRange, isNull);
    expect(
      state.copyWith(clearPermanentHighlight: true).highlightRange,
      isNull,
    );
  });
}

TextMarkSelection _selection(
  List<String> content,
  String selected, {
  required int last,
  int column = 5,
  RenderSettings settings = const RenderSettings(),
  BookProtection protection = BookProtection.none,
}) => buildReaderTextMarkSelection(
  state: _state(content, protection: protection),
  lines: content,
  paragraphIndex: last,
  selectedText: selected,
  lineStart: 0,
  lineEnd: last,
  startColumn: column,
  settings: settings,
)!;

TextBookLoaded _state(
  List<String> content, {
  BookProtection protection = BookProtection.none,
}) => TextBookLoaded(
  book: TextBook(title: 'ספר טווח', id: 42),
  protection: protection,
  showLeftPane: false,
  content: content,
  fontSize: 18,
  showSplitView: false,
  showPageShapeView: false,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  visibleLinks: const [],
  linksByLine: const {},
  tableOfContents: const [],
  visibleIndices: const [0, 1, 2],
  searchText: '',
);

List<String> _markedLines(
  TextBookLoaded state, {
  TextDisplayProfile profile = TextDisplayProfile.defaults,
}) => [
  for (var i = 0; i < state.content.length; i++)
    _markedText(_renderLine(state, i, profile: profile)),
];

String _renderLine(
  TextBookLoaded state,
  int index, {
  TextDisplayProfile profile = TextDisplayProfile.defaults,
  String? displayed,
}) {
  final spec = buildReaderLineSpec(
    index,
    ReaderLineContext(
      state: state,
      lines: state.content,
      profile: profile,
      lineHtml: (i) => displayed ?? state.content[i],
      fontSize: 18,
      lineHeight: 1.5,
    ),
  );
  return TextRendererService.processText(spec.html, spec.settings);
}

String _markedText(String source) => html
    .parseFragment(source)
    .querySelectorAll('.otzaria-text-mark')
    .map((span) => span.text)
    .join();
