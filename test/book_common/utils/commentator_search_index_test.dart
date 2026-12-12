import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/utils/commentator_search_index.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';

void main() {
  const titles = [
    'רש"י על בבא קמא',
    'רבינו חננאל על בבא קמא',
    'תוספות על בבא קמא',
    'קצות החושן',
  ];

  // כינויים מילוליים כפי שמגיעים מטבלת book_acronym, כבר מנורמלים.
  const aliases = {
    'רבינו חננאל על בבא קמא': ['רח', 'רח בק', 'רבינו חננאל בק'],
  };

  final index = CommentatorSearchIndex(
    titles,
    aliasesOf: (title) => aliases[title] ?? const [],
  );

  test('שאילתה ריקה או בלי אותיות — אין סינון', () {
    expect(index.match(''), isNull);
    expect(index.match('   '), isNull);
    expect(index.match('"'), isNull);
  });

  test('גרשיים בשאילתה ובשם המפרש אינם משפיעים', () {
    expect(index.match('רשי'), {'רש"י על בבא קמא'});
    expect(index.match('רש"י'), {'רש"י על בבא קמא'});
  });

  test('טעות באות אחת במילה ארוכה עדיין מתאימה', () {
    expect(index.match('החושם'), {'קצות החושן'});
    expect(index.match('חננל'), {'רבינו חננאל על בבא קמא'});
  });

  test('מילים בכל סדר, גם כשחסרה מילת הקישור', () {
    expect(index.match('בבא קמא רשי'), {'רש"י על בבא קמא'});
  });

  test('כינוי מהמאגר מתאים למפרש', () {
    expect(index.match('ר"ח'), {'רבינו חננאל על בבא קמא'});
    expect(index.match('ר"ח ב"ק'), {'רבינו חננאל על בבא קמא'});
  });

  test('כינוי שנגזר מהכותרת מתאים גם בלי רשומה במסד', () {
    final acronyms = AcronymsCache.instance..setAcronymsForTesting(const {});
    addTearDown(acronyms.clear);
    final derived = CommentatorSearchIndex.forLibrary(
      const ['רמב"ם על משנה ברכות', 'רש"י על ברכות'],
      library: null,
      acronyms: acronyms,
    );
    expect(derived.match('פיהמ ברכות'), {'רמב"ם על משנה ברכות'});
  });

  test('שם שאינו קיים לא מתאים לאף מפרש', () {
    expect(index.match('אבן עזרא'), isEmpty);
  });
}
