import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';
import 'package:otzaria/services/commentary_service.dart';

/// issue #6350 — "כריתות" לא החזיר את "ספר כריתות" (תלמוד בבלי, כללי הש״ס).
///
/// הנתיב אינו כולל תיקיית דור, ולכן הדור נקבע "אחר" והספר נדחק אל מעבר לחיתוך
/// ה-20 מאחורי ~35 מפרשים שהשם מכיל "כריתות". דורו ב-book_generation ראשונים.
const _sefer = 6062;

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

final _hits = <ReferenceBookHit>[
  _hit(1, 'כריתות', 500),
  for (var i = 0; i < 15; i++) _hit(100 + i, 'ראשון $i על כריתות', 100.0 + i),
  for (var i = 0; i < 20; i++) _hit(200 + i, 'אחרון $i על כריתות', 50.0 + i),
  _hit(_sefer, 'ספר כריתות', 10),
];

String? _pathOf(int id) => switch (id) {
  1 => 'תלמוד בבלי, סדר קדשים',
  _sefer => 'תלמוד בבלי, כללי הש״ס',
  >= 200 => 'תלמוד בבלי, אחרונים',
  _ => 'תלמוד בבלי, ראשונים',
};

FindRefRepository _repo(int? Function(int bookId)? eraOrder) =>
    FindRefRepository(
      isReferenceBooksCacheLoaded: () => true,
      warmUpReferenceBooksCache: () async {},
      searchReferenceBooks: (query, {int limit = 50}) => _hits,
      getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async =>
          const [],
      getAllAltTocFlatEntries: () async => const [],
      getCategoryPathSync: _pathOf,
      cachedEraOrder: eraOrder,
    );

Future<List<String>> _titles(FindRefRepository repo, String query) async => [
  for (final r in await repo.findRefs(query)) r.title,
];

void main() {
  test('ספר בנתיב בלי דור מקבל את דורו מ-book_generation', () async {
    final titles = await _titles(
      _repo(
        (id) => id == _sefer
            ? CommentaryEra.rishonim.order
            : CommentaryEra.other.order,
      ),
      'כריתות',
    );

    expect(titles.take(20), contains('ספר כריתות'));
    expect(
      titles.indexOf('ספר כריתות'),
      lessThan(titles.indexOf('אחרון 0 על כריתות')),
      reason: 'ראשון לפני אחרונים, כמו במסך הספרייה',
    );
  });

  test('ספר בלי שורת דור נשאר בדור הנתיב', () async {
    final titles = await _titles(
      _repo((_) => CommentaryEra.other.order),
      'כריתות',
    );

    expect(titles.take(20), isNot(contains('ספר כריתות')));
  });

  test('תיקיית דור מפורשת בנתיב גוברת על הטבלה', () async {
    // הטבלה מסמנת ספר ראשונים כאחרון; הוא נשאר עם הראשונים.
    final titles = await _titles(
      _repo(
        (id) => id == 100
            ? CommentaryEra.acharonim.order
            : CommentaryEra.other.order,
      ),
      'כריתות',
    );

    expect(
      titles.indexOf('ראשון 0 על כריתות'),
      lessThan(titles.indexOf('אחרון 0 על כריתות')),
    );
  });

  test('דור שנטען אחרי החיפוש הראשון מתעדכן בחיפוש הבא', () async {
    var loaded = false;
    final repo = _repo(
      (id) => !loaded
          ? null
          : id == _sefer
          ? CommentaryEra.rishonim.order
          : CommentaryEra.other.order,
    );

    expect(
      (await _titles(repo, 'כריתות')).take(20),
      isNot(contains('ספר כריתות')),
    );
    loaded = true;
    expect((await _titles(repo, 'כריתות')).take(20), contains('ספר כריתות'));
  });
}
