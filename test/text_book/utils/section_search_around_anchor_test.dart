import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';

import '../../support/search_engine_test_init.dart';
import 'literal_pattern_test_helper.dart';

/// issue #8405 — מעבר לתקרת 1000 התוצאות הסריקה מחזירה את ההופעות שסביב
/// השורה הפתוחה, ולא רק את הראשונות.
Future<void> main() async {
  await tryInitSearchEngine();

  tearDown(() async {
    await resetSectionSearchWorkerForTesting();
  });

  group('searchInContent - ההופעות שסביב השורה הפתוחה (issue #8405)', () {
    final content = [for (var i = 0; i < 6000; i++) 'שורה $i שמע ישראל'];

    test('בטווח — 1000 סביב השורה, חצי לפניה, הכל בתוך הטווח', () async {
      bool? truncated;
      bool? skipped;
      final results = await searchInContent(
        content: content,
        query: 'שמע',
        patternSource: literalPatternSource('שמע'),
        range: (start: 1000, end: 4000),
        anchorLine: 3000,
        onTruncated: (t) => truncated = t,
        onSkippedBefore: (s) => skipped = s,
      );
      expect(results.first.index, 2500);
      expect(results.last.index, 3499);
      expect(results.length, 1000);
      expect(truncated, isTrue);
      expect(skipped, isTrue);
    });

    test('שורה פתוחה אחרי סוף הטווח — 1000 האחרונות שבו', () async {
      bool? skipped;
      final results = await searchInContent(
        content: content,
        query: 'שמע',
        patternSource: literalPatternSource('שמע'),
        range: (start: 0, end: 5000),
        anchorLine: 5500,
        onSkippedBefore: (s) => skipped = s,
      );
      expect(results.first.index, 4000);
      expect(results.last.index, 4999);
      expect(skipped, isTrue);
    });
  });
}
