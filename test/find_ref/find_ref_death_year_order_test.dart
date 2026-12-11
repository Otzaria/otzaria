import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';

/// issue #6877 — באיתור, מפרשים מאותו דור ובאותה רמת התאמה (למשל מפרשי אותו
/// חלק של השו"ע, שחולקים מקום במדף) סודרו לפי אורך הציון, כלומר בסדר שנראה
/// אקראי. מאז #6366 יש שנת פטירה לספר רשמי, והיא מכריעה ביניהם: ישן לפני
/// חדש, ושנה חסרה בסוף.
ReferenceBookHit _hit(int bookId, String title, double orderIndex) =>
    ReferenceBookHit(
      bookId: bookId,
      title: title,
      normalizedTitle: title,
      filePath: '',
      fileType: 'txt',
      matchRank: 2,
      orderIndex: orderIndex,
    );

// כמו בספרייה: מפרשי אורח חיים חולקים את מקום הספר שעליו הם מפרשים.
final _hits = <ReferenceBookHit>[
  _hit(1, 'כף החיים על שלחן ערוך', 10),
  _hit(2, 'באר הגולה על שלחן ערוך', 10),
  _hit(3, 'טורי זהב על שלחן ערוך', 10),
  _hit(4, 'ביאור חדש על שלחן ערוך', 10),
  _hit(5, 'ראשון על שלחן ערוך', 50),
];

const _years = {1: 1939, 2: 1671, 3: 1667, 5: 1340};

String? _pathOf(int id) => switch (id) {
  5 => 'הלכה, ראשונים',
  _ => 'הלכה, אחרונים',
};

FindRefRepository _repo(
  int? Function(int bookId)? deathYear, {
  List<ReferenceBookHit>? hits,
  Future<void> Function()? warmUp,
}) => FindRefRepository(
  isReferenceBooksCacheLoaded: () => true,
  warmUpReferenceBooksCache: () async {},
  searchReferenceBooks: (query, {int limit = 50}) => hits ?? _hits,
  getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async =>
      const [],
  getAllAltTocFlatEntries: () async => const [],
  getCategoryPathSync: _pathOf,
  cachedDeathYear: deathYear,
  warmUpDeathYears: warmUp,
);

Future<List<String>> _titles(FindRefRepository repo) async => [
  for (final r in await repo.findRefs('שלחן ערוך')) r.title,
];

void main() {
  test('שקולים באותו דור: לפי שנת פטירה, ושנה חסרה בסוף', () async {
    expect(await _titles(_repo((id) => _years[id])), [
      'ראשון על שלחן ערוך',
      'טורי זהב על שלחן ערוך',
      'באר הגולה על שלחן ערוך',
      'כף החיים על שלחן ערוך',
      'ביאור חדש על שלחן ערוך',
    ]);
  });

  test('החיפוש הראשון אחרי פתיחת החלון כבר ממוין לפי השנה', () async {
    Map<int, int>? loaded;
    final repo = _repo(
      (id) => loaded?[id],
      warmUp: () async => loaded = _years,
    );
    await repo.prewarmDeathYears();
    expect((await _titles(repo)).take(3), [
      'ראשון על שלחן ערוך',
      'טורי זהב על שלחן ערוך',
      'באר הגולה על שלחן ערוך',
    ]);
  });

  test('הדור והמקום במדף קודמים לשנת הפטירה', () async {
    final titles = await _titles(_repo((id) => id == 5 ? 1900 : 1600));
    expect(titles.first, 'ראשון על שלחן ערוך');
  });

  test('הרלוונטיות קודמת: שנת הפטירה מכריעה רק שוויון מלא', () async {
    final hits = [
      _hit(1, 'קול יעקב על שלחן ערוך', 10),
      _hit(2, 'שלחן ערוך הרב', 10),
      _hit(3, 'חק יעקב על שלחן ערוך', 5),
      _hit(4, 'טורי זהב על שלחן ערוך', 10),
    ];
    const years = {1: 1700, 2: 1900, 3: 1800, 4: 1667};
    expect(await _titles(_repo((id) => years[id], hits: hits)), [
      'שלחן ערוך הרב', // תחילית השם, אף שהוא המאוחר
      'חק יעקב על שלחן ערוך', // מקום מוקדם במדף
      'טורי זהב על שלחן ערוך',
      'קול יעקב על שלחן ערוך',
    ]);
  });

  test('החיתוך מתרחב לכל השקולים עד לתקרה גם כששנות הפטירה שונות', () async {
    // 30 מפרשים שקולים: החיתוך מתרחב לכל השקולים, ושנות הפטירה לא מפצלות
    // את הקבוצה ולא מוחקות ממנה ספרים.
    final many = [
      for (var i = 0; i < 30; i++) _hit(100 + i, 'מפרש $i על שלחן ערוך', 10),
    ];
    final without = await _titles(_repo((_) => null, hits: many));
    final withYears = await _titles(
      _repo((id) => 2000 - id, hits: many),
    );
    expect(withYears.toSet(), without.toSet());
    expect(withYears.first, 'מפרש 29 על שלחן ערוך');
  });
}
