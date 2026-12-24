import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/services/marker_range_edit.dart';

import 'marker_test_helpers.dart';

void main() {
  const source = 'בראשית ברא אלהים את השמים ואת הארץ';
  const second = 'והארץ היתה תהו ובהו וחשך על פני תהום';

  MarkerRangeEdit editOf(String phrase) => MarkerRangeEdit.of(
    highlightFor('a', [segmentFor(0, source, phrase)]),
    firstSource: source,
    lastSource: source,
  )!;

  String marked(MarkerRangeEdit edit) =>
      MarkerRangeEdit.textOf(edit.buildSegments()!);

  test('adds and removes whole words at both edges', () {
    final edit = editOf('אלהים את');
    edit.range.growStart();
    expect(marked(edit), 'ברא אלהים את');
    edit.range.growEnd();
    expect(marked(edit), 'ברא אלהים את השמים');
    edit.range
      ..shrinkStart()
      ..shrinkEnd();
    expect(marked(edit), 'אלהים את');
    expect(edit.changed, isFalse);
  });

  test('a single segment stays in its paragraph', () {
    final edit = editOf('בראשית');
    expect(edit.range.crossParagraphs, isFalse);
    expect(edit.range.canGrowStart, isFalse);
    expect(edit.range.canShrinkStart, isFalse);
    expect(edit.range.canShrinkEnd, isFalse);
  });

  test('saved offsets are graphemes even with niqqud', () {
    const pointed = 'בְּרֵאשִׁית בָּרָא אֱלֹהִים';
    final edit = MarkerRangeEdit.of(
      highlightFor('a', [segmentFor(0, pointed, 'בָּרָא')]),
      firstSource: pointed,
      lastSource: pointed,
    )!;
    edit.range.growEnd();
    final segment = edit.buildSegments()!.single;
    expect(segment.range.exactText, 'בָּרָא אֱלֹהִים');
    expect(segment.start, 7);
    expect(segment.end, 16);
    expect(segment.range.end.utf16, pointed.length);
  });

  test('two segments: edges move, middle segments stay as they were', () {
    final head = segmentFor(3, source, 'ואת הארץ');
    final middle = segmentFor(4, 'פסקה באמצע', 'פסקה באמצע');
    final tail = segmentFor(5, second, 'והארץ היתה');
    final edit = MarkerRangeEdit.of(
      highlightFor('a', [head, middle, tail]),
      firstSource: source,
      lastSource: second,
    )!;
    expect(edit.range.crossParagraphs, isTrue);
    edit.range
      ..growStart()
      ..growEnd();
    final segments = edit.buildSegments()!;
    expect(segments, hasLength(3));
    expect(segments.first.sectionIndex, 3);
    expect(segments.first.range.exactText, 'השמים ואת הארץ');
    expect(identical(segments[1], middle), isTrue);
    expect(segments.last.sectionIndex, 5);
    expect(segments.last.range.exactText, 'והארץ היתה תהו');
    expect(
      segments.every((s) => s.status == MarkerAnchorStatus.active),
      isTrue,
    );
  });

  test('shrinking the end into the first paragraph drops the rest', () {
    final head = segmentFor(3, source, 'הארץ');
    final tail = segmentFor(4, second, 'והארץ');
    final edit = MarkerRangeEdit.of(
      highlightFor('a', [head, tail]),
      firstSource: source,
      lastSource: second,
    )!;
    edit.range.shrinkEnd();
    final segments = edit.buildSegments()!;
    expect(segments.single.sectionIndex, 3);
    expect(segments.single.range.exactText, 'הארץ');
  });

  test('a mark that no longer fits its source is refused', () {
    final mark = highlightFor('a', [segmentFor(0, source, 'הארץ')]);
    expect(
      MarkerRangeEdit.of(mark, firstSource: 'קצר', lastSource: 'קצר'),
      isNull,
    );
  });

  test(
    'after text was added before the mark, the editor opens on its words',
    () {
      const now = 'פתיחה ארוכה $source';
      final edit = MarkerRangeEdit.of(
        highlightFor('a', [segmentFor(0, source, 'אלהים את')]),
        firstSource: now,
        lastSource: now,
      )!;
      expect(marked(edit), 'אלהים את');
      edit.range.growStart();
      expect(marked(edit), 'ברא אלהים את');
    },
  );

  test('a mark whose words are gone is not opened on other words', () {
    final mark = highlightFor('a', [segmentFor(0, source, 'אלהים')]);
    const now = 'בראשית ברא משה את השמים ואת הארץ';
    expect(MarkerRangeEdit.of(mark, firstSource: now, lastSource: now), isNull);
  });
}
