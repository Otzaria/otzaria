import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/official_book_title_renames.dart';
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
  Future<bool> hasBook(String title, int categoryId, String fileType) async =>
      false;

  @override
  Future<Set<String>> getAvailableBookTitles() async => {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final manager = LibraryProviderManager.instance;

  tearDown(manager.resetForTesting);

  _Provider seed(String title, int categoryId, int bookId) {
    final provider = _Provider();
    final key = BookCompositeKey.create(title: title, categoryId: categoryId);
    manager.seedMappingsForTesting(
      mapping: {key: provider},
      providers: [provider],
      bookIds: {key: bookId},
    );
    return provider;
  }

  test(
    'ספר ששמו תוקן בעדכון הספרייה 43→44 נפתח מהכותרת הישנה (#7831)',
    () async {
      const oldTitle = 'חדושי הר"י מיגאש על שבועות';
      const newTitle = 'חידושי הר"י מיגאש על שבועות';
      final provider = seed(newTitle, 411, 2463);

      expect(await manager.getBookText(oldTitle, categoryId: 411), 'טקסט');
      expect(provider.requestedTitles, [newTitle]);
      expect(
        manager.catalogTitleFor(
          oldTitle,
          source: BookSource.official,
          bookId: 2463,
        ),
        newTitle,
      );
    },
  );

  test('ספר ששמו תוקן פעמיים נפתח משתי הכותרות הקודמות (#7831)', () async {
    const v39Title = 'חדושי רעא על תלמוד בבלי';
    const v40Title = 'חדושי רע״א על תלמוד בבלי';
    const currentTitle = 'חידושי רע״א על תלמוד בבלי';
    seed(currentTitle, 5, 7808);

    for (final oldTitle in [v39Title, v40Title]) {
      expect(
        manager.catalogTitleFor(
          oldTitle,
          source: BookSource.official,
          bookId: 7808,
        ),
        currentTitle,
        reason: oldTitle,
      );
    }
  });

  test('טבלת שינויי הכותרת חד-משמעית', () {
    final targets = {
      for (final rename in officialBookTitleRenames.values) rename.title,
    };
    for (final MapEntry(key: oldTitle, value: rename)
        in officialBookTitleRenames.entries) {
      expect(targets, isNot(contains(oldTitle)), reason: oldTitle);
      final sameId = officialBookTitleRenames.values.where(
        (other) => other.id == rename.id,
      );
      expect(sameId.map((r) => r.title).toSet(), {
        rename.title,
      }, reason: '${rename.id}');
    }
  });
}
