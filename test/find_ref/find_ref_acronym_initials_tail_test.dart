import 'package:flutter_test/flutter_test.dart';

import 'support/seeded_reference_library.dart';

/// issue #7973: "תוספות בק עד ב" נפתח בדף קב. ראש-התיבות "תוספות על בק" של
/// "תוספות על בבא קמא" מסתיים ב"בק" — ראשי התיבות של המשך שם הספר, לא שם
/// חלק בתוכו (כמו "יורה דעה" ב"טור יורה דעה"). כשהוא נשלח לחיפוש ה-TOC,
/// "בק" נקרא הפוך כדף קב, והדף המבוקש (עד ב) לא נחפש.

// --- נתוני אמת מ-seforim.db (v44) ---

const _tosafotBavaKamma = (
  id: 1925,
  title: 'תוספות על בבא קמא',
  acronyms: [
    "תוס' ב\"ק",
    "תוס' בבא קמא",
    'תוספות ב"ק',
    'תוספות בבא קמא',
    'תוספות על בק',
  ],
);

const _tosafotBavaMetzia = (
  id: 1920,
  title: 'תוספות על בבא מציעא',
  acronyms: [
    "תוס' ב\"מ",
    "תוס' בבא מציעא",
    'תוספות ב"מ',
    'תוספות בבא מציעא',
    'תוספות על במ',
  ],
);

const _tur = (
  id: 380,
  title: 'טור',
  acronyms: ['טור יו"ד', 'טור יורה דעה'],
);

void main() {
  tearDown(resetSeededLibrary);

  for (final (query, book, expected) in [
    ('תוספות בק עד ב', _tosafotBavaKamma, const ['עד', 'ב']),
    ('תוספות במ עד ב', _tosafotBavaMetzia, const ['עד', 'ב']),
  ]) {
    test('"$query" — ראשי התיבות של שם הספר אינם חלק בתוכו', () async {
      seedLibrary([book]);
      final seen = <List<String>?>[];
      await buildFindRefRepo(tocQueryTokensSeen: seen).findRefs(query);

      expect(seen, isNotEmpty);
      expect(seen.first, expected);
      expect(
        seen.any((t) => t?.contains(query.split(' ')[1]) ?? false),
        isFalse,
      );
    });
  }

  test('"טור יורה דעה יב" — שם חלק אמיתי עדיין נשלח לחיפוש ה-TOC', () async {
    seedLibrary(const [_tur]);
    final seen = <List<String>?>[];
    await buildFindRefRepo(tocQueryTokensSeen: seen)
        .findRefs('טור יורה דעה יב');

    expect(seen.first, const ['יורה', 'דעה', 'יב']);
  });
}
