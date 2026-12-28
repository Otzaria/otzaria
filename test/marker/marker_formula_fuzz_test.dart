import 'dart:convert';
import 'dart:math';

import 'package:characters/characters.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show Brightness;
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/services/marker_book_cache.dart';
import 'package:otzaria/marker/services/marker_library_check.dart';
import 'package:otzaria/marker/services/marker_relocate.dart';
import 'package:otzaria/plugins/services/reader_selection_service.dart';

import 'marker_test_helpers.dart';

void main() {
  test('F1 formulaic books: an update never moves a mark silently', () async {
    const heads = [
      'וידבר יהוה אל משה לאמר דבר אל בני ישראל ואמרת אליהם',
      'אמר רבי יוחנן משום רבי שמעון בן יוחאי',
      'תנו רבנן שלשה דברים נאמרו',
      'מתני כיצד מעברין את הערים',
    ];
    const vocab = [
      'אדם',
      'בהמה',
      'כסף',
      'זהב',
      'שדה',
      'כרם',
      'בית',
      'עיר',
      'דרך',
      'אש',
      'מים',
      'לחם',
      'יין',
      'שמן',
      'קרבן',
      'מנחה',
      'חטאת',
      'אשם',
      'שלמים',
      'תרומה',
    ];
    final r = Random(11);
    var total = 0, silent = 0, found = 0, repair = 0;
    // הפסקה שבאה במקום המסומנת, לפי מזהה הסימון.
    final replaced = <MarkerHighlight, String>{};
    final by = <String, int>{};
    for (var round = 0; round < 3000; round++) {
      final book = [
        for (var i = 0; i < 30; i++)
          '${heads[r.nextInt(heads.length)]} ${[for (var w = 0; w < 8; w++) vocab[r.nextInt(vocab.length)]].join(' ')} $i',
      ];
      final line = r.nextInt(30);
      final words = book[line].split(' ');
      final f = r.nextInt(words.length - 2), c = 1 + r.nextInt(2);
      final before = words.take(f).join(' ');
      final start = before.isEmpty ? 0 : before.characters.length + 1;
      final phrase = words.sublist(f, f + c).join(' ');
      final src = book[line];
      final seg = MarkerSegment(
        sectionIndex: line,
        range: const ReaderSelectionService().buildRangeAnchor(
          text: src,
          startGrapheme: start,
          endGrapheme: start + phrase.characters.length,
          layer: 'source',
          sourceTextHash: sha256.convert(utf8.encode(src)).toString(),
        )!,
      );
      final k = [1, 2, 7][r.nextInt(3)];
      final pos = r.nextInt(line + 1);
      final now = [...book]
        ..insertAll(pos, [for (var i = 0; i < k; i++) 'שורה חדשה לגמרי $i']);
      final truth = line + k;
      total++;
      if (line != truth) {
        final mark = highlightFor(
          'm$round',
          [seg],
          book: 'ספר $round',
          uid: 'id:$round',
        );
        replaced[mark] = now[line];
      }
      final next =
          (relocateMarkerSegments([seg], MarkerParagraphs(now)) ?? [seg])
              .single;
      if (next.status != MarkerAnchorStatus.active) {
        repair++;
      } else if (next.sectionIndex == truth && next.start == start) {
        found++;
      } else {
        silent++;
        final key = f < 6 ? 'opening words' : 'body';
        by[key] = (by[key] ?? 0) + 1;
      }
    }
    final guessed = await _painted(replaced, waiting: false);
    final paintedWrong = await _painted(replaced, waiting: true);
    // ignore: avoid_print
    print(
      'F1 total=$total found=$found repair=$repair SILENT_WRONG=$silent '
      'paintedWrongBeforeCheck=$paintedWrong (without waiting $guessed) $by',
    );
    expect(silent, 0);
    expect(guessed, greaterThan(0));
    expect(paintedWrong, 0);
  });
}

/// כמה סימונים הקורא צובע בפסקה שבאה במקומם, לפני שהבדיקה הסתיימה.
Future<int> _painted(
  Map<MarkerHighlight, String> replaced, {
  required bool waiting,
}) async {
  final store = openTestMarkerStore();
  if (waiting) MarkerLibraryCheck.recordLibraryUpdate(const [], all: true);
  await store.repository.importHighlights([...replaced.keys]);
  final cache = MarkerBookCache(
    repository: store.repository,
    changes: store.changes,
  );
  var painted = 0;
  for (final MapEntry(key: mark, value: text) in replaced.entries) {
    await cache.ensureLoaded(mark.bookTitle, mark.bookUid);
    painted += cache
        .paint(
          bookTitle: mark.bookTitle,
          bookUid: mark.bookUid,
          sectionIndex: mark.sectionStart,
          brightness: Brightness.light,
          sourceText: () => text,
        )
        .length;
  }
  cache.dispose();
  store.db.close();
  MarkerLibraryCheck.pendingStore = NoPendingChecks();
  return painted;
}
