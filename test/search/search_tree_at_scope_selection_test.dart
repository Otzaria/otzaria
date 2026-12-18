import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart' hide UpdateSearchQuery;
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/utils/category_query_parser.dart';
import 'package:otzaria/search/view/full_text_facet_filtering.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../helpers/memory_settings_cache.dart';

class _MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _BooksRepository extends SearchRepository {
  final requests = <SearchEngineRequest>[];
  final List<Book> books;

  _BooksRepository(this.books);

  @override
  Stream<SearchStreamUpdate> searchTextsStreamWithCounts(
    SearchEngineRequest request, {
    int chunkSize = 50,
  }) {
    requests.add(request);
    final categories = FacetHelper.categoryFacetsOf(request.facets);
    final matchingBooks = books.where(
      (book) => categories.any(
        (facet) => SearchBloc.facetContains(
          facet,
          FacetHelper.buildBookFacet(book.category!.path, book),
        ),
      ),
    );
    final results = [
      for (final book in matchingBooks)
        SearchResult(
          id: BigInt.from(book.id!),
          title: book.title,
          reference: 'פרק א',
          text: 'שלום',
          segment: BigInt.one,
          isPdf: false,
          filePath: 'id:${book.id}',
          mergedCount: 1,
          merged: const [],
          textStatus: TextStatus.ok,
          continuesToNextLine: false,
        ),
    ];
    return Stream.value(
      SearchStreamUpdate(
        totalCount: results.length,
        bookCounts: {for (final result in results) result.filePath: 1},
        results: results,
        truncated: false,
      ),
    );
  }
}

Category _category(
  String title, {
  List<Category> sub = const [],
  List<String> books = const [],
  int firstId = 0,
}) {
  final category = Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 1,
    subCategories: sub,
    books: [],
    parent: null,
  );
  for (final child in sub) {
    child.parent = category;
  }
  for (var i = 0; i < books.length; i++) {
    category.books.add(
      TextBook(id: firstId + i, title: books[i], category: category),
    );
  }
  return category;
}

/// שני ענפים נפרדים בספרייה — כמו רשב"א (ראשונים על הש"ס) ובית יוסף (על הטור).
Library _library() {
  final library = Library(
    categories: [
      _category(
        'תלמוד בבלי',
        sub: [
          _category(
            'ראשונים',
            sub: [
              _category('רשב"א', books: ['חידושי הרשב"א על ברכות'], firstId: 1),
            ],
          ),
        ],
      ),
      _category(
        'הלכה',
        sub: [
          _category(
            'טור',
            sub: [
              _category(
                'בית יוסף',
                books: ['בית יוסף אורח חיים', 'בית יוסף יורה דעה'],
                firstId: 2,
              ),
            ],
          ),
        ],
      ),
    ],
  );
  for (final category in library.subCategories) {
    category.parent = library;
  }
  return library;
}

Future<SearchBloc> _pumpFiltering(
  WidgetTester tester,
  List<String> scope, {
  required Library fixture,
  required SearchRepository repository,
}) async {
  final searchBloc = SearchBloc(
    repository: repository,
    initialConfiguration: SearchConfiguration(
      currentFacets: scope,
      searchScopeFacets: scope,
    ),
  );
  final library = fixture;
  DataRepository.instance.library = Future.value(library);
  final libraryBloc = _MockLibraryBloc();
  whenListen(
    libraryBloc,
    const Stream<LibraryState>.empty(),
    initialState: LibraryState(
      library: library,
      isLoading: false,
      currentCategory: library,
    ),
  );
  final settingsBloc = _MockSettingsBloc();
  whenListen(
    settingsBloc,
    const Stream<SettingsState>.empty(),
    initialState: SettingsState.initial(),
  );
  final tab = SearchingTab('חיפוש', null);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    tab.dispose();
    await searchBloc.close();
    await libraryBloc.close();
    await settingsBloc.close();
  });

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider<SearchBloc>.value(value: searchBloc),
            BlocProvider<LibraryBloc>.value(value: libraryBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: SizedBox(
            width: 320,
            height: 600,
            child: SearchFacetFiltering(tab: tab),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return searchBloc;
}

/// שורת תיקייה בעץ: גם כשהיא מאוחדת עם הוריה לשורה אחת ("הלכה › טור › בית יוסף").
Finder _folderRow(String title) => find.byWidgetPredicate(
  (widget) =>
      widget is Text &&
      (widget.data == title || (widget.data?.endsWith('› $title') ?? false)),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  testWidgets(
    'סינון כפול ב-@: בחירת אחד מהם בעץ משאירה את שורת השני גלויה (issue #7441)',
    (tester) async {
      final library = _library();
      final parsed = parseCategoryQuery('מן היין @רשבא @בית יוסף', library);
      expect(parsed.categoryFound, isTrue);
      final scope = parsed.facets!;
      final repository = _BooksRepository(library.getAllBooks());
      final bloc = await _pumpFiltering(
        tester,
        scope,
        fixture: library,
        repository: repository,
      );
      bloc.add(UpdateSearchQuery(parsed.query));
      await tester.pumpAndSettle();
      expect(bloc.state.results, hasLength(3));
      expect(_folderRow('רשב"א'), findsOneWidget);
      expect(find.text('חידושי הרשב"א על ברכות'), findsOneWidget);
      expect(_folderRow('בית יוסף'), findsOneWidget);

      await tester.tap(_folderRow('בית יוסף'));
      await tester.pumpAndSettle();
      expect(bloc.state.results, hasLength(2));
      expect(bloc.state.searchScopeFacets, scope);
      // כמו לשוניות חיפוש: הבחירה באחד אינה מעלימה את השני מהעץ.
      expect(_folderRow('רשב"א'), findsOneWidget);
      expect(find.text('חידושי הרשב"א על ברכות'), findsOneWidget);
      expect(_folderRow('בית יוסף'), findsOneWidget);

      await tester.tap(_folderRow('רשב"א'));
      await tester.pumpAndSettle();
      expect(bloc.state.results.single.filePath, 'id:1');
      expect(_folderRow('בית יוסף'), findsOneWidget);
    },
  );
}
