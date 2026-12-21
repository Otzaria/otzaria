import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/book_source.dart';

class _Provider implements LibraryProvider {
  final requestedTitles = <String>[];

  @override
  bool get isInitialized => true;

  @override
  Future<String?> getBookText(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async {
    requestedTitles.add(title);
    return 'טקסט';
  }

  @override
  Future<Set<String>> getAvailableBookTitles() async => {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

BookCompositeKey _key(
  String title,
  int categoryId, {
  String fileType = 'txt',
  BookSource source = BookSource.official,
}) => BookCompositeKey.create(
  title: title,
  categoryId: categoryId,
  fileType: fileType,
  source: source,
);

const _oldTitle = 'חדושי הר"י מיגאש על שבועות';
const _newTitle = 'חידושי הר"י מיגאש על שבועות';

void main() {
  final manager = LibraryProviderManager.instance;

  tearDown(manager.resetForTesting);

  group('ספר ששמו שונה בעדכון הספרייה (#7831)', () {
    test('נפתר לכותרת הנוכחית לפי מזהה הספר', () async {
      final provider = _Provider();
      final key = _key(_newTitle, 7);
      manager.seedMappingsForTesting(
        mapping: {key: provider},
        providers: [provider],
        bookIds: {key: 2463},
      );

      final current = manager.catalogTitleFor(
        _oldTitle,
        source: BookSource.official,
        bookId: 2463,
      );
      expect(current, _newTitle);
      expect(await manager.getBookText(current!), 'טקסט');
      expect(provider.requestedTitles, [_newTitle]);
    });

    test('בלי מזהה, במזהה אחר או ממקור לא רשמי — הכותרת נשארת', () {
      final provider = _Provider();
      final key = _key(_newTitle, 7);
      manager.seedMappingsForTesting(
        mapping: {key: provider},
        providers: [provider],
        bookIds: {key: 2463},
      );

      expect(
        manager.catalogTitleFor(_oldTitle, source: BookSource.official),
        isNull,
      );
      expect(
        manager.catalogTitleFor(
          _oldTitle,
          source: BookSource.official,
          bookId: 9999,
        ),
        isNull,
      );
      expect(
        manager.catalogTitleFor(
          _oldTitle,
          source: BookSource.user,
          bookId: 2463,
        ),
        isNull,
      );
      expect(
        manager.catalogTitleFor(
          _newTitle,
          source: BookSource.official,
          bookId: 2463,
        ),
        isNull,
      );
      expect(manager.getProviderForBook(_oldTitle), isNull);
    });

    test('כותרת רשמית שעדיין קיימת גוברת על המזהה', () {
      final provider = _Provider();
      final renamed = _key(_newTitle, 7);
      final exact = _key(_oldTitle, 8);
      manager.seedMappingsForTesting(
        mapping: {renamed: provider, exact: provider},
        providers: [provider],
        bookIds: {renamed: 2463, exact: 50},
      );

      expect(
        manager.catalogTitleFor(
          _oldTitle,
          source: BookSource.official,
          bookId: 2463,
        ),
        isNull,
      );
    });

    test('כותרת שקיימת רק כספר אישי אינה חוסמת את הספר הרשמי', () {
      final provider = _Provider();
      final official = _key(_newTitle, 7);
      manager.seedMappingsForTesting(
        mapping: {
          official: provider,
          _key(_oldTitle, 3, source: BookSource.user): provider,
        },
        providers: [provider],
        bookIds: {official: 2463},
      );

      expect(
        manager.catalogTitleFor(
          _oldTitle,
          source: BookSource.official,
          bookId: 2463,
        ),
        _newTitle,
      );
    });

    test('PDF רשמי שנשאר בשם הקודם אינו חוסם את ספר הטקסט', () {
      final provider = _Provider();
      final renamed = _key(_newTitle, 7);
      final pdf = _key(_oldTitle, 7, fileType: 'pdf');
      manager.seedMappingsForTesting(
        mapping: {renamed: provider, pdf: provider},
        providers: [provider],
        bookIds: {renamed: 2463, pdf: 3000},
      );

      expect(
        manager.catalogTitleFor(
          _oldTitle,
          source: BookSource.official,
          bookId: 2463,
        ),
        _newTitle,
      );
    });

    test('ספר שאינו טקסט אינו ממופה לפי מזהה', () {
      final provider = _Provider();
      final pdf = _key(_newTitle, 7, fileType: 'pdf');
      manager.seedMappingsForTesting(
        mapping: {pdf: provider},
        providers: [provider],
        bookIds: {pdf: 2463},
      );

      expect(
        manager.catalogTitleFor(
          _oldTitle,
          source: BookSource.official,
          bookId: 2463,
        ),
        isNull,
      );
    });
  });
}
