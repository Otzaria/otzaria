import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/services/marker_locator.dart';
import 'package:otzaria/marker/services/marker_relocate.dart';

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';

import 'marker_test_helpers.dart' hide segmentFor;

MarkerSegment segmentFor(
  int section,
  String src,
  String phrase, {
  int occurrence = 0,
}) {
  final a = anchorFor(src, phrase, occurrence: occurrence);
  return MarkerSegment(
    sectionIndex: section,
    range: const ReaderSelectionService().buildRangeAnchor(
      text: src,
      startGrapheme: a.start.grapheme,
      endGrapheme: a.end.grapheme,
      layer: 'source',
      sourceTextHash: sha256.convert(utf8.encode(src)).toString(),
    )!,
  );
}

void main() {
  List<String> torah(int n) => [
    for (var i = 0; i < n; i++)
      'וידבר יהוה אל משה לאמר דבר אל בני ישראל ואמרת אליהם פרשה מספר ${'אבגדהוזחטיכלמנסעפצקרשת'[i]} ענין מיוחד לגמרי',
  ];

  test('R1 repeated opening, one line inserted above', () {
    final book = torah(12);
    final seg = segmentFor(3, book[3], 'וידבר');
    final now = ['שורה חדשה', ...book];
    final next =
        (relocateMarkerSegments([seg], MarkerParagraphs(now)) ?? [seg]).single;
    expect(
      next.status == MarkerAnchorStatus.active && next.sectionIndex != 4,
      isFalse,
    );
  });

  test('R1b same, 8 lines inserted', () {
    final book = torah(20);
    final seg = segmentFor(3, book[3], 'וידבר');
    final now = [for (var i = 0; i < 8; i++) 'שורה חדשה $i', ...book];
    final next =
        (relocateMarkerSegments([seg], MarkerParagraphs(now)) ?? [seg]).single;
    expect(
      next.status == MarkerAnchorStatus.active && next.sectionIndex != 11,
      isFalse,
    );
  });

  test('R1c the unchanged paragraph is found again by its hash', () {
    final book = torah(12);
    final seg = segmentFor(3, book[3], 'וידבר');
    final next =
        (relocateMarkerSegments([
                  seg,
                ], MarkerParagraphs(['שורה חדשה', ...book])) ??
                [seg])
            .single;
    expect((next.status, next.sectionIndex), (MarkerAnchorStatus.active, 4));
  });

  test('R2 paint shows a mark that the check marked as doubtful', () {
    // הקשר חלקי (מעל 12 אותיות) במקום, והקשר מלא בפסקה הסמוכה
    const mine =
        'אמר רבי יוחנן משום רבי שמעון בן יהוצדק כל תלמיד חכם שאין תוכו כברו';
    const other = 'אמר רבי יוחנן משום רבי שמעון בן יוחאי גדולה מילה';
    final seg = segmentFor(0, mine, 'אמר רבי');
    final now = [other, mine];
    final next =
        (relocateMarkerSegments([seg], MarkerParagraphs(now)) ?? [seg]).single;
    final painted = locateMarkerSegment(next, now[next.sectionIndex]);
    expect(next.status == MarkerAnchorStatus.active || !painted.found, isTrue);
  });

  test('R4 letters inside a longer word are not the marked word', () {
    const was = 'שנו חכמים בלשון המשנה כל ישראל יש להם חלק';
    final seg = segmentFor(0, was, 'כל');
    // המילה "כל" נמחקה ונוספה "כלי"
    const now = 'שנו חכמים בלשון המשנה כלי ישראל יש להם חלק';
    final loc = locateMarkerSegment(seg, now);
    expect(loc.found, isFalse);
  });

  test('R5 whole short paragraph marked, then moved and nikud fixed', () {
    final book = ['אחד', 'סליק מסכת', 'שלוש'];
    final seg = segmentFor(1, book[1], 'סליק מסכת');
    final next =
        (relocateMarkerSegments([
                  seg,
                ], MarkerParagraphs(['חדש', 'אחד', 'סליק מסכת', 'שלוש'])) ??
                [seg])
            .single;
    expect((next.status, next.sectionIndex), (MarkerAnchorStatus.active, 2));
  });

  test('R6 whole paragraph marked, one nikud mark fixed in place', () {
    final seg = segmentFor(0, 'בראשית ברא אלהים', 'בראשית ברא אלהים');
    final loc = locateMarkerSegment(seg, 'בראשית ברָא אלהים');
    expect(loc.found, isTrue);
  });

  test('R7 mark of punctuation only survives a change elsewhere', () {
    const was = 'אמר רבא הלכה כך: אמר אביי אסור';
    final seg = segmentFor(0, was, ':');
    final loc = locateMarkerSegment(
      seg,
      'אמר רבא הלכה כך: אמר אביי אסור לגמרי',
    );
    expect(loc.found, isTrue);
  });
}
