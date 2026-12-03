import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/link_target_report.dart';

TextBook _book({BookSource source = BookSource.official}) => TextBook(
  id: 7,
  title: 'ספר מקור',
  categoryId: 2,
  source: source,
  versionTitle: 'source-version',
  filePath: '/before/source.txt',
);

Link _link({
  int first = 2,
  int? last = 3,
  int targetFirst = 11,
  BookSource targetSource = BookSource.official,
  String? label = 'ראה כאן',
  String reference = 'ספר יעד סימן א',
  List<LinkAnchorSpan> spans = const [],
}) => Link(
  heRef: reference,
  heRefEnd: 'ספר יעד סימן ב',
  index1: first,
  index1End: last,
  path2: 'ספר יעד',
  index2: targetFirst,
  index2End: 12,
  connectionType: 'REFERENCE',
  targetBookId: 19,
  targetCategoryId: 4,
  targetFileType: 'txt',
  targetSource: targetSource,
  anchorLabel: label,
  anchorStart: 5,
  anchorEnd: 8,
  linkedAnchorStart: 3,
  linkedAnchorEnd: 7,
  anchorOffsetsAreRaw: true,
  anchorSpans: spans,
);

Map<String, dynamic> _identity(LinkTargetReportContext captured) =>
    jsonDecode(captured.identityDetails) as Map<String, dynamic>;

TextBookLoaded _state({List<bool>? loadedLineFlags}) => TextBookLoaded(
  book: _book(),
  showLeftPane: false,
  content: const ['כותרת', 'טקסט המקור', 'סוף הקטע'],
  fontSize: 20,
  showSplitView: false,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  linksByLine: const {},
  tableOfContents: [
    TocEntry(text: 'סימן א', index: 0, level: 2),
    TocEntry(text: 'סימן ב', index: 2, level: 2),
  ],
  loadedLineFlags: loadedLineFlags,
  visibleIndices: const [1],
  selectedIndex: 1,
  searchText: '',
);

void main() {
  test('report transport limits do not interrupt reader link capture', () {
    final captured = LinkTargetReportContext(
      sourceBook: _book(),
      link: _link(),
      sourceLine: 'א' * 100001,
    );
    expect(captured.data['sourceText'], hasLength(100001));
    final mutated = captured.data;
    mutated['sourceBook']['id'] = 999;
    expect(captured.data['sourceBook']['id'], 7);
  });

  test('captures the source reader and the exact target range separately', () {
    final captured = LinkTargetReportContext(
      sourceBook: _book(),
      link: _link(),
      sourceReference: 'סימן א — סימן ב',
    );
    final identity = _identity(captured);

    expect(captured.sourceBook.id, 7);
    expect(captured.sourceBook.versionTitle, 'source-version');
    expect(captured.sourceLineIndex, 1);
    expect(captured.sourceLastLineIndex, 2);
    expect(identity['sourceLines'], {'first': 2, 'last': 3});
    expect((identity['targetBook'] as Map)['id'], 19);
    expect(identity['targetLines'], {
      'first': 11,
      'last': 12,
      'heRef': 'ספר יעד סימן א',
      'heRefEnd': 'ספר יעד סימן ב',
    });
    expect(captured.targetReference, 'ספר יעד סימן א — ספר יעד סימן ב');
    expect(identity['targetAnchor'], {
      'start': 3,
      'end': 7,
      'unit': 'utf16_code_units',
      'coordinate_space': 'visible_text_with_notes',
    });
    expect(identity['selectedAnchorIndex'], isNull);
    expect((identity['anchor'] as Map)['offsetsAreRaw'], isTrue);
  });

  test(
    'the same target reference in another source remains distinguishable',
    () {
      final first = LinkTargetReportContext(sourceBook: _book(), link: _link());
      final second = LinkTargetReportContext(
        sourceBook: _book().copyWith(id: 8, title: 'ספר מקור אחר'),
        link: _link(),
      );

      expect(first.targetReference, second.targetReference);
      expect(first.identityDetails, isNot(second.identityDetails));
      expect((_identity(second)['sourceBook'] as Map)['id'], 8);
    },
  );

  test('two occurrences of the same target keep their source positions', () {
    final first = LinkTargetReportContext(sourceBook: _book(), link: _link());
    final second = LinkTargetReportContext(
      sourceBook: _book(),
      link: _link(first: 8, last: 8),
    );

    expect(first.targetReference, second.targetReference);
    expect(second.sourceLineIndex, 7);
    expect(_identity(second)['sourceLines'], {'first': 8, 'last': 8});
    expect(first.identityDetails, isNot(second.identityDetails));
  });

  test('attached and official ids are independent namespaces', () {
    final attached = BookSource.attached('my-library');
    final captured = LinkTargetReportContext(
      sourceBook: _book(source: attached),
      link: _link(targetSource: BookSource.user),
    );
    final identity = _identity(captured);

    expect((identity['sourceBook'] as Map)['source'], 'd:my-library');
    expect((identity['sourceBook'] as Map)['id'], 7);
    expect((identity['targetBook'] as Map)['source'], 'u');
    expect(captured.sourceBook.source, attached);
  });

  test(
    'later book and anchor mutations cannot retarget an existing report',
    () {
      final book = _book();
      final spans = [
        const LinkAnchorSpan(start: 5, end: 8, label: 'ראשון'),
      ];
      final captured = LinkTargetReportContext(
        sourceBook: book,
        link: _link(spans: spans),
      );
      final before = captured.identityDetails;
      book.filePath = '/after/another.txt';
      spans.add(const LinkAnchorSpan(start: 25, end: 28, label: 'שני'));

      expect(captured.sourceBook, isNot(same(book)));
      expect(captured.sourceBook.filePath, '/before/source.txt');
      expect(captured.identityDetails, before);
      expect((_identity(captured)['anchor'] as Map)['spans'], [
        {'start': 5, 'end': 8, 'label': 'ראשון'},
      ]);
    },
  );

  test('the linked text preserves literal punctuation and markup', () {
    const label = 'ראה <שם> [א, ב] & "ג"';
    final captured = LinkTargetReportContext(
      sourceBook: _book(),
      link: _link(label: label),
    );
    expect(captured.linkedText, label);
    expect((_identity(captured)['anchor'] as Map)['label'], label);
  });

  test('an absent label falls back to the current reference', () {
    final captured = LinkTargetReportContext(
      sourceBook: _book(),
      link: _link(label: '  '),
    );
    expect(captured.linkedText, 'ספר יעד סימן א');
  });

  test('an absent reference and label fall back to the target book title', () {
    final captured = LinkTargetReportContext(
      sourceBook: _book(),
      link: _link(label: null, reference: ''),
    );
    expect(captured.linkedText, 'ספר יעד');
  });

  test('text reader capture uses source TOC and 1-based source range', () {
    final captured = linkTargetReportContextForText(_state(), _link())!;

    expect(captured.sourceReference, 'סימן א — סימן ב');
    expect(captured.sourceLine, 'טקסט המקור');
    expect(captured.sourceBook.title, 'ספר מקור');
    expect(captured.sourceLineIndex, 1);
    expect(captured.targetReference, 'ספר יעד סימן א — ספר יעד סימן ב');
  });

  test('a placeholder for an unloaded source line is not report content', () {
    final captured = linkTargetReportContextForText(
      _state(loadedLineFlags: [true, false, true]),
      _link(),
    )!;

    expect(captured.sourceLine, isNull);
    expect(captured.sourceReference, 'סימן א — סימן ב');
    expect(_identity(captured)['sourceLines'], {'first': 2, 'last': 3});
  });

  test('a source outside the retained window still keeps its identity', () {
    final captured = linkTargetReportContextForText(
      _state(),
      _link(first: 30, last: 32),
    )!;

    expect(captured.sourceLine, isNull);
    expect(captured.sourceLineIndex, 29);
    expect(captured.sourceLastLineIndex, 31);
  });

  for (final link in [_link(first: 0), _link(targetFirst: 0)]) {
    test(
      'invalid source or target line: ${link.index1}/${link.index2}',
      () {
        expect(linkTargetReportContextForText(_state(), link), isNull);
      },
    );
  }
}
