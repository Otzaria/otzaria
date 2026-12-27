import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _Provider implements LibraryProvider {
  @override
  Future<String?> getBookText(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async =>
      const {
        'חידושי הר"י מיגאש על שבועות',
        'חידושי הרמב"ן על בבא בתרא',
      }.contains(title)
      ? 'טקסט הספר'
      : null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void _seedCatalog(BookSource source) {
  final provider = _Provider();
  final key = BookCompositeKey.create(
    title: 'שו״ת באר מרדכי',
    categoryId: 7,
    source: source,
  );
  LibraryProviderManager.instance.seedMappingsForTesting(
    mapping: {key: provider},
    providers: [provider],
    bookIds: {key: 7458},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  tearDown(LibraryProviderManager.instance.resetForTesting);

  test('שחזור חידושי הר״י מיגאש מ־v43 טוען את הטקסט ב־v44 (#7831)', () async {
    const oldTitle = 'חדושי הר"י מיגאש על שבועות';
    const currentTitle = 'חידושי הר"י מיגאש על שבועות';
    final provider = _Provider();
    final key = BookCompositeKey.create(title: currentTitle, categoryId: 411);
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {key: provider},
      providers: [provider],
      bookIds: {key: 2463},
    );

    final tab = TextBookTab.fromJson({
      'book': TextBook(id: 2463, title: oldTitle, categoryId: 411).toJson(),
      'initalIndex': 137,
    });
    addTearDown(tab.dispose);

    expect(tab.book.title, currentTitle);
    expect(tab.book.id, 2463);
    expect(tab.toJson()['initalIndex'], 137);
    expect(await tab.book.text, 'טקסט הספר');
    expect(
      TextBook(id: 2463, title: 'כותרת אחרת').withCatalogTitle().title,
      'כותרת אחרת',
    );
  });

  test(
    'שחזור חידושי רמב"ן על בבא בתרא מ־v42 טוען את הטקסט ב־v44 (#8220)',
    () async {
      const oldTitle = 'חידושי רמב"ן על בבא בתרא';
      const currentTitle = 'חידושי הרמב"ן על בבא בתרא';
      final provider = _Provider();
      final key = BookCompositeKey.create(title: currentTitle, categoryId: 314);
      LibraryProviderManager.instance.seedMappingsForTesting(
        mapping: {key: provider},
        providers: [provider],
        bookIds: {key: 1984},
      );

      final tab = TextBookTab.fromJson({
        'book': TextBook(id: 1984, title: oldTitle, categoryId: 314).toJson(),
        'initalIndex': 416,
      });
      addTearDown(tab.dispose);

      expect(tab.book.title, currentTitle);
      expect(tab.book.id, 1984);
      expect(tab.toJson()['initalIndex'], 416);
      expect(await tab.book.text, 'טקסט הספר');
    },
  );

  test('טאב מספר שנשמר בכותרת בלי גרשיים נבנה בכותרת הקטלוגית (#2766)', () {
    _seedCatalog(BookSource.official);
    final tab = TextBookTab(
      book: TextBook(title: 'שות באר מרדכי', categoryId: 7),
      index: 0,
    );
    addTearDown(tab.dispose);

    expect(tab.book.title, 'שו״ת באר מרדכי');
    expect(tab.title, 'שו״ת באר מרדכי');
    expect(tab.toJson()['book']['title'], 'שו״ת באר מרדכי');
    expect((tab.bloc.state as TextBookInitial).book.title, 'שו״ת באר מרדכי');
  });

  test('כותרת קטלוגית ממקור אחר אינה מחליפה את הכותרת', () {
    _seedCatalog(BookSource.user);
    final tab = TextBookTab(
      book: TextBook(title: 'שות באר מרדכי', categoryId: 7),
      index: 0,
    );
    addTearDown(tab.dispose);

    expect(tab.book.title, 'שות באר מרדכי');
  });
}
