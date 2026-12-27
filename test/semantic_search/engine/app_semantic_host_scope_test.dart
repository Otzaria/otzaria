import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/models/search_engine_types.dart'
    show ResultsOrder, TextStorage;
import 'package:otzaria/search/seforim/app_sql_connection.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/semantic_search/engine/keyed_semantic_backend.dart';
import 'package:otzaria/semantic_search/engine/resolved_result_list.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_models.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_engine_types.dart';
import 'package:otzaria/semantic_search/models/semantic_mode_gate.dart';
import 'package:otzaria/semantic_search/models/semantic_result_item.dart';
import 'package:otzaria/semantic_search/models/semantic_search_request.dart';
import 'package:otzaria/semantic_search/repository/semantic_results_source.dart';
import 'package:otzaria_search/otzaria_search.dart'
    show SearchCancelToken, SearchCancelledException;
import 'package:sqlite3/sqlite3.dart' show sqlite3;

import '../../support/search_engine_test_init.dart';
import '../../support/seforim_test_library.dart';

/// המנוע אינו מחזיר ברשימה המשולבת ספרים אישיים ומצורפים; האפליקציה מוסיפה
/// אותם, ורק מתוך מה שנבחר.
Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();

  group('היקף אישי ומצורף בחיפוש המשולב', () {
    late SeforimTestLibrary fixture;
    late BookCatalog catalog;
    final host = AppKeyedSemanticHost();
    const official = 'id:1', personal = 'uid:4', attached = 'db:lib:3';

    setUpAll(() async {
      fixture = await SeforimTestLibrary.create([
        const TestLibraryBook(1, 'רשמי', ['מרקחת רשמית']),
      ]);
      final shelf = Category(
        title: 'מדף',
        description: '',
        shortDescription: '',
        order: 9,
        subCategories: [],
        books: [],
        parent: fixture.library,
      );
      shelf.books.addAll([
        TextBook(
          id: 4,
          title: 'אישי',
          source: BookSource.user,
          category: shelf,
        ),
        TextBook(
          id: 3,
          title: 'מצורף',
          source: BookSource.attached('lib'),
          category: shelf,
        ),
      ]);
      fixture.library.subCategories.add(shelf);
      DataRepository.instance.library = Future.value(fixture.library);
      IndexingRepository.invalidateBookOrder();
      await SeforimBackend.instance.close();

      final writer = await SeforimBackend.instance.indexWriter();
      for (final (key, text) in [
        (
          personal,
          'שורה אחרת\nמרקחת אישית\nמשה אהרן\nמשה אחי אהרן\nאהרן ומשה',
        ),
        (attached, 'מרקחת מצורפת'),
      ]) {
        await writer.addTextBookBytes(
          title: key,
          topics: '/מדף',
          filePath: key,
          text: utf8.encode(text),
          textStorage: TextStorage.inIndex,
        );
      }
      await writer.commit();
      (_, catalog) = await SeforimBackend.instance.library();
    });

    tearDownAll(() => fixture.dispose());

    SemanticSearchRequest request(
      List<String> keys, {
      String query = 'מרקחת',
      SemanticLexicalMode mode = SemanticLexicalMode.exact,
      SemanticRetrievalMode retrieval = SemanticRetrievalMode.hybrid,
      int offset = 0,
      String? session,
      ResultsOrder order = ResultsOrder.relevance,
    }) => SemanticSearchRequest(
      order: order,
      query: query,
      facets: semanticScopeFacets([
        for (final key in keys) catalog.byKey[key]?.facets.first ?? key,
      ]),
      limit: session == null ? 10 : 1,
      offset: offset,
      paginationSessionId: session,
      lexicalMode: mode,
      retrievalMode: retrieval,
    );

    Future<List<(String, int)>> added(SemanticSearchRequest request) async => [
      for (final (place: _, :line) in await host.personal(request))
        (catalog.of(line.book)!.key, line.line),
    ]..sort((a, b) => a.$1.compareTo(b.$1));

    for (final mode in SemanticLexicalMode.values) {
      test('מתווספים רק הספרים שנבחרו: ${mode.name}', () async {
        const inAttached = (attached, 0), inPersonal = (personal, 1);
        for (final (selection, lines) in [
          ([personal], [inPersonal]),
          ([attached], [inAttached]),
          ([fixture.facetOf(1), personal], [inPersonal]),
          ([fixture.facetOf(1)], const <(String, int)>[]),
          (['/'], [inAttached, inPersonal]),
        ]) {
          final asked = request(selection, mode: mode);
          expect(await added(asked), lines, reason: '$selection');
          final books = await host.booksFor(asked.facets);
          if (!selection.contains('/')) {
            expect(
              {for (final id in books!) catalog.of(id)!.key},
              {
                for (final key in selection)
                  key == fixture.facetOf(1) ? official : key,
              },
            );
          }
        }
      });
    }

    for (final dictionary in [false, true]) {
      test('ציטוט נמצא כלשונו${dictionary ? ', גם עם המילון' : ''}', () async {
        final backend = SeforimBackend.instance;
        if (dictionary) {
          final path = '${fixture.root.path}/lexical.db';
          sqlite3.open(path)
            ..execute('''
              CREATE TABLE base (id INTEGER PRIMARY KEY, value TEXT NOT NULL UNIQUE);
              CREATE TABLE surface (id INTEGER PRIMARY KEY, value TEXT NOT NULL UNIQUE, base_id INTEGER NOT NULL, notes TEXT);
              CREATE TABLE variant (id INTEGER PRIMARY KEY, value TEXT NOT NULL UNIQUE);
              CREATE TABLE surface_variant (surface_id INTEGER NOT NULL, variant_id INTEGER NOT NULL, PRIMARY KEY (surface_id, variant_id));
            ''')
            ..close();
          final opened = backend.magicDictionary = openAppLexicalDictionary(
            path,
          );
          addTearDown(() {
            opened?.close();
            backend.magicDictionary = null;
          });
        }
        for (final (query, lines) in [
          ('"משה אהרן"', [2]),
          ('"משה אהרן" אהרן', [2]),
          ('משה אהרן', [2, 3]),
        ]) {
          final asked = request(
            [personal],
            query: query,
            mode: kSmartSearchLexicalMode,
          );
          expect(
            [for (final (_, line) in await added(asked)) line]..sort(),
            lines,
            reason: query,
          );
        }
      });
    }

    test('בסדר הקטלוג השורות והמקומות הם לפי הספרים', () async {
      final asked = request(['/'], order: ResultsOrder.catalogue);
      final ranks = (await host.bookRanks(ResultsOrder.catalogue))!;
      final books = [
        for (final (place: _, :line) in await host.personal(asked)) line.book,
      ];
      expect(books.map((id) => catalog.of(id)!.key), [attached, personal]);
      expect([1, ...books].map((id) => ranks[id]), [1, 2, 3]);
      expect(await host.bookRanks(ResultsOrder.relevance), isNull);
    });

    test('חיפוש לפי משמעות בלבד אינו מוסיף תוצאות של מילים', () async {
      expect(
        await added(
          request(['/'], retrieval: SemanticRetrievalMode.semanticOnly),
        ),
        isEmpty,
      );
    });

    test('הטקסט של תוצאה נקרא רק מהספר שלה', () async {
      final lines = {
        official: 1,
        for (final (place: _, :line) in await host.personal(request(['/'])))
          catalog.of(line.book)!.key: line.id,
      };
      Future<String?> text(String key, int line) => resolveSemanticPassage(
        SemanticResultItem(
          title: '',
          reference: '',
          snippetHtml: '',
          isHighlighted: false,
          id: BigInt.from(line),
          segment: 0,
          isPdf: false,
          filePath: key,
          source: SemanticResultSource.semantic,
          fusedScore: 1,
        ),
      );
      expect(await text(official, lines[official]!), 'מרקחת רשמית');
      expect(await text(personal, lines[personal]!), 'מרקחת אישית');
      expect(await text(attached, lines[attached]!), 'מרקחת מצורפת');
      // המספר של השורה ניתן בעדכון לשורה של ספר אחר
      expect(await text('id:7', lines[official]!), isNull);
      expect(await text(attached, lines[personal]!), isNull);
      expect(await text(official, 999999), isNull);
    });

    test('ביטול עוצר גם את החיפוש בספרים האישיים', () async {
      final cancel = SemanticCancelHandle();
      final cancelling = _CancellingHost(cancel);
      await expectLater(
        KeyedSemanticBackend(cancelling).search(request(['/']), cancel: cancel),
        throwsA(
          isA<SemanticFailure>().having(
            (e) => e.kind,
            'kind',
            SemanticFailureKind.cancelled,
          ),
        ),
      );
      expect(cancelling.stopped, isTrue);
    });

    test('רשימה שנסגרה ברקע מתחילה מחדש בבקשה לעוד תוצאות', () async {
      final backend = KeyedSemanticBackend(host);
      Future<SemanticSearchResponse> page(int offset) async =>
          (await backend.search(
            request(['/'], offset: offset, session: 'list'),
            cancel: SemanticCancelHandle(),
          )).response;
      expect((await page(0)).sessionRestarted, isFalse);
      expect((await page(1)).sessionRestarted, isFalse);
      await backend.disable();
      expect((await page(1)).sessionRestarted, isTrue);
      await backend.disable();
      expect((await page(0)).sessionRestarted, isFalse);
    });
  }, skip: ready ? false : searchEngineSkipReason);
}

/// המשתמש מבטל בזמן החיפוש בספרים האישיים.
class _CancellingHost extends AppKeyedSemanticHost {
  _CancellingHost(this.handle);

  final SemanticCancelHandle handle;
  bool stopped = false;

  @override
  Future<List<({int place, ShownLine line})>> personal(
    SemanticSearchRequest request, {
    SearchCancelToken? cancel,
  }) async {
    handle.cancel();
    try {
      return await super.personal(request, cancel: cancel);
    } on SearchCancelledException {
      stopped = true;
      rethrow;
    }
  }
}
