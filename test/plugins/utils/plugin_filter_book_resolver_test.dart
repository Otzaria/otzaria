import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/plugins/models/plugin_book_filter.dart';
import 'package:otzaria/plugins/services/plugin_search_dialog_registry.dart';
import 'package:otzaria/plugins/utils/plugin_filter_book_resolver.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/utils/scope_tree.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';

import '../../test_helpers/memory_cache_provider.dart';

Category _category(String title, Category parent) {
  final category = Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 1,
    subCategories: [],
    books: [],
    parent: parent,
  );
  parent.subCategories.add(category);
  return category;
}

void main() {
  late DataRepository repository;

  Future<void> load(void Function(Library library) fill) async {
    final library = Library(categories: []);
    fill(library);
    repository.library = Future.value(library);
    await repository.library;
  }

  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    repository = DataRepository.instance..invalidateLibraryCache();
  });
  tearDown(() => repository.invalidateLibraryCache());

  test('ספר שנפתח מקישור, בלי קטגוריה, מקבל אותה מהקטלוג', () async {
    await load((library) {
      final torah = _category('תורה', _category('תנ"ך', library));
      torah.books.add(TextBook(id: 5, title: 'בראשית', category: torah));
      final personal = _category('ספרים אישיים', library);
      personal.books.add(
        TextBook(
          id: 5,
          title: 'חידושים',
          category: personal,
          source: BookSource.user,
        ),
      );
    });
    final linked = pluginFilterBookOf(TextBook(id: 5, title: 'בראשית'));
    expect(linked.uid, 'id:5');
    expect(linked.categoryPath, '/תנ"ך/תורה');

    // ספר אישי עם אותו מספר הוא ספר אחר.
    final personal = pluginFilterBookOf(
      TextBook(id: 5, title: 'חידושים', source: BookSource.user),
    );
    expect(personal.uid, 'uid:5');
    expect(personal.categoryPath, '/ספרים אישיים');
  });

  test('כרטיסייה בכותרת בלבד: רק התאמה יחידה בקטלוג', () async {
    await load((library) {
      final torah = _category('תורה', library);
      final notes = _category('ליקוטים', library);
      torah.books.addAll([
        TextBook(id: 1, title: 'בראשית', category: torah),
        TextBook(id: 2, title: 'פירוש', category: torah),
        PdfBook(id: 1, title: 'שמות', path: 'a.pdf', category: torah),
      ]);
      notes.books.add(TextBook(id: 3, title: 'פירוש', category: notes));
    });
    final unique = pluginFilterBookOf(TextBook(title: 'בראשית'));
    expect((unique.uid, unique.categoryPath), ('id:1', '/תורה'));

    final ambiguous = pluginFilterBookOf(TextBook(title: 'פירוש'));
    expect(ambiguous.uid, isNot(anyOf('id:2', 'id:3')));
    expect(ambiguous.categoryPath, isNull);

    // ספר טקסט אינו מקבל זהות של PDF באותו שם.
    expect(pluginFilterBookOf(TextBook(title: 'שמות')).categoryPath, isNull);
  });

  test('ספר שעבר תיקייה בעדכון: הקטלוג קודם לנתיב שנשמר בכרטיסייה', () async {
    late TextBook openBook;
    await load((library) {
      final oldShelf = _category('ישן', library);
      openBook = TextBook(id: 9, title: 'טור', category: oldShelf);
      oldShelf.books.add(openBook);
    });
    final saved = TextBook(id: 9, title: 'טור', categoryPath: '/ישן');
    expect(pluginFilterBookOf(saved).categoryPath, '/ישן');
    expect(pluginFilterBookOf(openBook).categoryPath, '/ישן');
    await load((library) {
      final halacha = _category('הלכה', library);
      halacha.books.add(TextBook(id: 9, title: 'טור', category: halacha));
    });
    expect(pluginFilterBookOf(saved).categoryPath, '/הלכה');
    expect(pluginFilterBookOf(openBook).categoryPath, '/הלכה');
  });

  test('מזהה קטלוג ששויך לספר אחר אינו קובע את קטגוריית הספר הפתוח', () async {
    await load((library) {
      final mishnah = _category('משנה', library);
      mishnah.books.add(TextBook(id: 9, title: 'ברכות', category: mishnah));
    });
    final book = TextBook(id: 9, title: 'טור', categoryPath: '/הלכה');
    expect(pluginFilterBookOf(book).categoryPath, '/הלכה');
  });

  test('בחירת תיקייה ששמה מזהה ספר אינה בוחרת את הספר', () async {
    await load((library) {
      _category('id:9', _category('הלכה', library));
      final other = _category('משנה', library);
      other.books.add(TextBook(id: 9, title: 'ברכות', category: other));
    });
    final tree = ScopeTree.fromLibrary(repository.lastSuccessfulLibrary!);
    final category = tree.nodesByFacet['/הלכה/id:9']!;
    final book = tree.nodesByFacet['/משנה/id:9']!;
    expect(category, isA<CategoryScopeNode>());
    expect(book, isA<BookScopeNode>());

    final registry = PluginSearchDialogRegistry.detached();
    addTearDown(registry.dispose);
    registry.registerPayload('test', {
      'id': 'book-only',
      'type': 'checkbox',
      'title': 'ברכות בלבד',
      'bookUids': ['id:9'],
    });
    registry.registerPayload('test', {
      'id': 'category-only',
      'type': 'checkbox',
      'title': 'תיקייה בלבד',
      'bookCategories': ['/משנה/id:9'],
    });
    final [(_, bookItem), (_, categoryItem)] = registry.getAll();
    PluginFilterSearchScope scope(String facet) => PluginFilterSearchScope(
      [facet],
      library: repository.lastSuccessfulLibrary,
    );
    expect(bookItem.isVisibleIn(SearchMode.exact, scope(book.facet)), isTrue);
    expect(
      bookItem.isVisibleIn(SearchMode.exact, scope(category.facet)),
      isFalse,
    );
    expect(
      categoryItem.isVisibleIn(SearchMode.exact, scope(book.facet)),
      isFalse,
    );

    await load((library) {
      final shelf = _category('משנה', library);
      _category('id:9', shelf);
      shelf.books.add(TextBook(id: 9, title: 'ברכות', category: shelf));
    });
    expect(bookItem.isVisibleIn(SearchMode.exact, scope(book.facet)), isFalse);
    expect(
      categoryItem.isVisibleIn(SearchMode.exact, scope(book.facet)),
      isFalse,
    );
  });

  test(
    'payload בלי ספר: מזהה מהלחיצה, וקטגוריה מה-payload או מהקטלוג',
    () async {
      await load((library) {
        final halacha = _category('הלכה', library);
        halacha.books.add(TextBook(id: 9, title: 'טור', category: halacha));
      });
      final fromCatalog = pluginFilterBookOfPayload({
        'type': 'text',
        'source': 'library',
        'bookUid': 'id:9',
      });
      expect((fromCatalog.type, fromCatalog.source), ('text', 'library'));
      expect(fromCatalog.categoryPath, '/הלכה');
      expect(
        pluginFilterBookOfPayload({'categoryPath': '/תנ"ך'}).categoryPath,
        '/תנ"ך',
      );
      expect(pluginFilterBookOfPayload(const {}).categoryPath, isNull);
    },
  );
}
