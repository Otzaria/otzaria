import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/services/marker_move_request.dart';

import 'marker_test_helpers.dart';

void main() {
  const line = 'בראשית ברא אלהים את השמים ואת הארץ';

  group('a status read from a file', () {
    test('a missing status is active, as in older files', () {
      expect(MarkerAnchorStatus.fromWire(null), MarkerAnchorStatus.active);
    });

    test('a known status is read as it is', () {
      expect(
        MarkerAnchorStatus.fromWire('failed_to_anchor'),
        MarkerAnchorStatus.failed,
      );
    });

    test('an unknown status from a newer file needs repair', () {
      expect(
        MarkerAnchorStatus.fromWire('moved_somewhere'),
        MarkerAnchorStatus.stale,
      );
    });
  });

  group('a mark opened from the list', () {
    test('is not missing while its text is in the book', () {
      final mark = highlightFor('a', [segmentFor(1, line, 'השמים')]);
      expect(markerTextMissing(mark, ['פתיחה', 'פתיחה $line']), isFalse);
    });

    test('is missing when its text is gone', () {
      final mark = highlightFor('a', [segmentFor(1, line, 'השמים')]);
      expect(markerTextMissing(mark, ['פתיחה', 'טקסט אחר לגמרי']), isTrue);
    });

    test('is missing when its paragraph is past the end of the book', () {
      final mark = highlightFor('a', [segmentFor(5, line, 'השמים')]);
      expect(markerTextMissing(mark, [line]), isTrue);
    });

    test('waits to be moved only in its own book', () {
      addTearDown(MarkerMoveRequest.clear);
      final mark = highlightFor('a', [segmentFor(0, line, 'השמים')]);
      MarkerMoveRequest.start(mark);
      expect(MarkerMoveRequest.forBook('בראשית', 'id:1'), mark);
      expect(MarkerMoveRequest.forBook('בראשית', 'id:2'), isNull);
      expect(MarkerMoveRequest.forBook('שמות', 'id:1'), isNull);
      MarkerMoveRequest.clear();
      expect(MarkerMoveRequest.forBook('בראשית', 'id:1'), isNull);
    });
  });

  group('the check that runs in an isolate', () {
    test('reads only the lines of the mark, with their tags removed', () {
      final mark = highlightFor('a', [segmentFor(1, line, 'השמים')]);
      final segments = [for (final s in mark.segments) s.toJson()];
      expect(
        markerTextMissingIn(segments, '<h1>כותרת</h1>\n<b>פתיחה</b> $line'),
        isFalse,
      );
      expect(markerTextMissingIn(segments, 'כותרת\nטקסט אחר'), isTrue);
      expect(markerTextMissingIn(segments, 'כותרת בלבד'), isTrue);
    });
  });
}
