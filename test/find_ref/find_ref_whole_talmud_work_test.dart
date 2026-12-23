import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/find_ref/repository/find_ref_repository.dart';
import 'package:otzaria/find_ref/repository/reference_books_cache.dart';

class _MockDataRepository extends Mock implements DataRepository {}

/// issue #8086: "רעא חולין" / "אייגר חולין" מוצא את "חידושי רבי עקיבא איגר על
/// מסכת חולין", אבל לא את הכותרת "חולין" בתוך "חידושי רע״א על תלמוד בבלי"
/// (ספר 7808 בספרייה 44). "חולין" הוא גם שם של ספר (המסכת), ולכן הגנת
/// "חציית ספר" חסמה את חיפוש תוכן העניינים בכל ספר שהמילה לא בכותרתו.
///
/// המזהים, הכותרות ונתיבי הקטגוריה הם נתוני אמת מ-seforim.db (ספרייה 44).
const _talmudWorkId = 7808;
const _talmudWorkTitle = 'חידושי רע״א על תלמוד בבלי';
const _chullinVolumeId = 2684;
const _chullinId = 132;
const _shabbatId = 104;
const _yorehDeahGlossId = 3850;
const _orachChaimId = 382;

/// ספר אישי: אין לו נתיב קטגוריה (כמו ספר מתיקייה אישית).
const _personalId = 990001;
const _personalChullinId = 990002;

const _categoryPaths = <int, String>{
  _talmudWorkId: 'תלמוד בבלי, אחרונים, חידושי רבי עקיבא איגר',
  _chullinVolumeId: 'תלמוד בבלי, אחרונים, חידושי רבי עקיבא איגר, סדר קדשים',
  _chullinId: 'תלמוד בבלי, סדר קדשים',
  _shabbatId: 'תלמוד בבלי, סדר מועד',
  _yorehDeahGlossId: 'הלכה, שולחן ערוך, מפרשים, הגהות רבי עקיבא איגר',
  _orachChaimId: 'הלכה, שולחן ערוך',
};

ReferenceBookHit _hit(
  int bookId,
  String title, {
  int matchRank = 2,
  String? normalizedTitle,
}) => ReferenceBookHit(
  bookId: bookId,
  title: title,
  normalizedTitle: normalizedTitle ?? title,
  filePath: '',
  fileType: 'txt',
  matchRank: matchRank,
  orderIndex: bookId.toDouble(),
);

final _talmudWork = _hit(
  _talmudWorkId,
  _talmudWorkTitle,
  normalizedTitle: 'חידושי רעא על תלמוד בבלי',
);
final _chullinVolume = _hit(
  _chullinVolumeId,
  'חידושי רבי עקיבא איגר על מסכת חולין',
);
final _yorehDeahGloss = _hit(
  _yorehDeahGlossId,
  'הגהות רבי עקיבא איגר על שלחן ערוך יורה דעה',
);

FindRefRepository _repo({
  required Map<int, List<Map<String, dynamic>>> toc,
  List<int>? tocBooksSeen,
  List<Map<String, dynamic>> globalAltToc = const [],
}) {
  final repo = FindRefRepository(
    dataRepository: _MockDataRepository(),
    isReferenceBooksCacheLoaded: () => true,
    warmUpReferenceBooksCache: () async {},
    getCategoryPath: (bookId) async => _categoryPaths[bookId] ?? '',
    getCategoryPathSync: (bookId) => _categoryPaths[bookId],
    searchReferenceBooks: (query, {int limit = 50}) => switch (query) {
      'רעא' => [
        _chullinVolume,
        _talmudWork,
        _yorehDeahGloss,
        _hit(_personalId, 'רעא הערות אישיות'),
      ],
      'חולין' => [
        _hit(_chullinId, 'חולין', matchRank: 0),
        _hit(_personalChullinId, 'חולין', matchRank: 0),
      ],
      'שבת' => [_hit(_shabbatId, 'שבת', matchRank: 0)],
      _ => const <ReferenceBookHit>[],
    },
    getTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async {
      tocBooksSeen?.add(bookId);
      return toc[bookId] ?? const <Map<String, dynamic>>[];
    },
    getAltTocEntriesForReference: (bookId, bookTitle, {queryTokens}) async =>
        const <Map<String, dynamic>>[],
    getAllAltTocFlatEntries: () async => globalAltToc,
  );
  addTearDown(repo.dispose);
  return repo;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'רעא חולין: הכותרת "חולין" בחיבור על כל התלמוד הבבלי נמצאת (issue #8086)',
    () async {
      final repo = _repo(
        toc: {
          _talmudWorkId: [
            {
              'reference': '$_talmudWorkTitle חולין',
              'segment': 16481,
              'level': 2,
            },
          ],
        },
      );

      final results = await repo.findRefs('רעא חולין');

      expect(
        results.map((r) => r.reference),
        contains('$_talmudWorkTitle חולין'),
      );
    },
  );

  test('ספר ממדור אחר בספרייה עדיין לא נבדק לפי שם המסכת', () async {
    final tocBooksSeen = <int>[];
    final repo = _repo(
      toc: {
        _talmudWorkId: [
          {
            'reference': '$_talmudWorkTitle חולין',
            'segment': 16481,
            'level': 2,
          },
        ],
        _yorehDeahGlossId: [
          {
            'reference': 'הגהות רבי עקיבא איגר על שלחן ערוך יורה דעה חולין',
            'segment': 7,
            'level': 2,
          },
        ],
      },
      tocBooksSeen: tocBooksSeen,
    );

    final results = await repo.findRefs('רעא חולין');

    expect(tocBooksSeen, isNot(contains(_yorehDeahGlossId)));
    expect(results.map((r) => r.bookId), isNot(contains(_yorehDeahGlossId)));
  });

  test(
    'כותרת המסכת בחיבור על כל התלמוד אינה מבטלת את ההתאמות הגלובליות',
    () async {
      // "רעא שבת" ב-dev מחזיר גם "שולחן ערוך, אורח חיים הלכות שבת סימן רעא"
      // מתוכן העניינים הגלובלי. הכותרת "שבת" ב-7808 לא תעלים אותו.
      final repo = _repo(
        toc: {
          _talmudWorkId: [
            {
              'reference': '$_talmudWorkTitle שבת',
              'segment': 454,
              'level': 2,
            },
          ],
        },
        globalAltToc: const [
          {
            'bookId': _orachChaimId,
            'bookTitle': 'שולחן ערוך, אורח חיים',
            'bookOrderIndex': 0.0,
            'reference': 'שולחן ערוך, אורח חיים הלכות שבת סימן רעא',
            'segment': 2147,
            'level': 2,
            'dbLineId': 0,
          },
        ],
      );

      final references = (await repo.findRefs(
        'רעא שבת',
      )).map((r) => r.reference);

      expect(references, contains('$_talmudWorkTitle שבת'));
      expect(
        references,
        contains('שולחן ערוך, אורח חיים הלכות שבת סימן רעא'),
      );
    },
  );

  test('התאמות מאותו מדור אינן דוחקות חיפושי תוכן עניינים קיימים', () async {
    const existingId = 990003;
    const existingTitle = 'חיבור הלכתי';
    final repo = FindRefRepository(
      isReferenceBooksCacheLoaded: () => true,
      warmUpReferenceBooksCache: () async {},
      getCategoryPathSync: (bookId) =>
          bookId == existingId ? 'הלכה' : 'תלמוד בבלי',
      getCategoryPath: (_) async => '',
      searchReferenceBooks: (query, {int limit = 50}) => switch (query) {
        'רעא' => [
          for (var i = 1; i <= 50; i++) _hit(i, 'רעא עיונים $i', matchRank: 1),
          _hit(existingId, existingTitle, matchRank: 3),
        ],
        'חולין' => [_hit(_chullinId, 'חולין', matchRank: 0)],
        _ => const <ReferenceBookHit>[],
      },
      getTocForBooks: (requests) async => [
        for (final request in requests)
          (
            toc: [
              {
                'reference': '${request.bookTitle} חולין',
                'segment': 1,
                'level': 2,
              },
            ],
            altToc: [],
          ),
      ],
      getTocEntriesForReference: (_, _, {queryTokens}) async => const [],
      getAllAltTocFlatEntries: () async => const [],
    );
    addTearDown(repo.dispose);

    final results = await repo.findRefs('רעא חולין');

    expect(results.map((r) => r.reference), contains('$existingTitle חולין'));
  });

  test('ספר בלי קטגוריה (ספר אישי) עדיין לא נבדק לפי שם המסכת', () async {
    // גם "חולין" אישי בלי קטגוריה לא הופך את שניהם ל"אותו מדור".
    final tocBooksSeen = <int>[];
    final repo = _repo(
      toc: {
        _personalId: [
          {'reference': 'רעא הערות אישיות חולין', 'segment': 3, 'level': 2},
        ],
      },
      tocBooksSeen: tocBooksSeen,
    );

    final results = await repo.findRefs('רעא חולין');

    expect(tocBooksSeen, isNot(contains(_personalId)));
    expect(results.map((r) => r.bookId), isNot(contains(_personalId)));
  });
}
