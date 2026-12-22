// The semantic search scope over library, personal and attached books
// (ported from the old engine test to the seforim backend): the app's scope
// facets become the engine's book filter (BookCatalog.booksFor, the same as
// the lexical search), and each book keeps its own key. A library book brings
// its notes book (noteIdBase + id), which resolves to the same book.
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/semantic_search/models/semantic_mode_gate.dart';
import 'package:seforim_search/seforim_db.dart' show noteIdBase;

const _userBase = 1 << 51;

void main() {
  const books = [
    (key: 'id:1', facet: '/c/id:1', id: 1),
    (key: 'uid:4', facet: '/uid:4', id: _userBase + 4),
    (key: 'db:lib:3', facet: '/db:lib:3', id: _userBase + 3),
  ];
  final catalog = BookCatalog({
    1: CatalogBook(TextBook(id: 1, title: 'id:1'), 'id:1', ['/c/id:1']),
  });
  for (final b in books.skip(1)) {
    catalog.byUserBookId[b.id] = CatalogBook(TextBook(title: b.key), b.key, [b.facet]);
  }

  // the search itself runs in the engine's Otzaria layer over these books
  test('the scope keeps exactly the selected books', () {
    for (final selection in [
      [books[1]],
      [books[2]],
      [books[0], books[1]],
      books,
    ]) {
      final facets = selection.map((book) => book.facet).toList();
      expect(
        facets.every((facet) => isSemanticScopeFacetSupported(facet, includeLexical: true)),
        isTrue,
      );
    });

    tearDownAll(() async {
      await engine.optimize();
      engine.dispose();
      if (!Platform.isWindows) await temporary.delete(recursive: true);
    });

    test(
      'semantic-only can skip the lexical count without changing fallback',
      () async {
        Future<SemanticSearchResponse> search(bool count) =>
            repository.searchSemantic(
              SemanticSearchRequest(
                query: 'מרקחת',
                facets: const ['/'],
                limit: 10,
                retrievalMode: SemanticRetrievalMode.semanticOnly,
                lexicalCount: count,
              ),
            );
        final counted = await search(true);
        final skipped = await search(false);
        expect(counted.lexicalCountSkipped, isFalse);
        expect(counted.lexicalTotalCount, books.length);
        expect(skipped.lexicalCountSkipped, isTrue);
        expect(skipped.results, counted.results);
        expect(skipped.executedMode, counted.executedMode);
        expect(skipped.fallbackKind, counted.fallbackKind);
      },
    );

    for (final mode in SemanticLexicalMode.values) {
      test('השליפה מכבדת את הבחירה ואינה מתרחבת לכל הספרייה: $mode', () async {
        for (final selection in [
          [books[1]],
          [books[2]],
          [books[0], books[1]],
          books,
        ]) {
          final facets = selection.map((book) => book.facet).toList();
          expect(
            facets.every(
              (facet) => isSemanticScopeFacetSupported(
                facet,
                includeLexical: true,
              ),
            ),
            isTrue,
          );
          final response = await repository.searchSemantic(
            SemanticSearchRequest(
              query: 'מרקחת',
              facets: semanticScopeFacets(facets),
              limit: 10,
              lexicalMode: mode,
            ),
          );
          expect(
            response.results.map((result) => result.filePath).toSet(),
            selection.map((book) => book.key).toSet(),
          );
          expect(response.lexicalTotalCount, selection.length);
        }
      final ids = catalog.booksFor(semanticScopeFacets(facets));
      expect(ids?.toSet(), {
        for (final book in selection) ...[
          book.id,
          if (book.id < _userBase) noteIdBase + book.id,
        ],
      });
      expect({for (final id in ids!) catalog.of(id)!.key}, selection.map((book) => book.key).toSet());
    }
  });
}
