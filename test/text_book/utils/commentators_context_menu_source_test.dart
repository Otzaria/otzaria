import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/utils/commentators_context_menu.dart';

import '../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });
  setUp(() {
    CommentaryService.clearEraCache();
    CommentaryService.seedEraCache({'מפרש': CommentaryEra.other});
  });
  tearDown(CommentaryService.clearEraCache);

  final book = TextBook(id: 1, title: 'ספר');

  test(
    'המטמון שומר את המקור המינימלי לכל מפרש בלי תלות בסדר התוצאות',
    () async {
      final cache = ParagraphCommentatorsCache();
      addTearDown(cache.dispose);
      final repository = _Repository([
        _link(9),
        _link(5),
        _link(7),
        _link(4, type: LinkTypes.reference),
        _link(6, title: 'תרגום', type: LinkTypes.targum),
      ]);
      await cache.prefetch(
        repository: repository,
        book: book,
        paragraphIndex: 3,
        endIndex: 8,
      );
      expect(cache.firstSourceIndex(book, 3, 'מפרש', endIndex: 8), 4);
      expect(cache.firstSourceIndex(book, 3, 'תרגום', endIndex: 8), 5);
      expect(cache.value(book, 3, endIndex: 8), ['מפרש', 'תרגום']);
      expect(cache.referenceLinks(book, 3, endIndex: 8)!.single.index1, 4);
    },
  );

  test('מטמון טווח אינו מחליף מקור של פסקה או של ספר אחר באותו שם', () async {
    final cache = ParagraphCommentatorsCache();
    addTearDown(cache.dispose);
    final repository = _Repository([_link(5), _link(8)]);
    await cache.prefetch(
      repository: repository,
      book: book,
      paragraphIndex: 3,
      endIndex: 8,
    );
    await cache.prefetch(
      repository: repository,
      book: book,
      paragraphIndex: 7,
    );
    expect(cache.firstSourceIndex(book, 3, 'מפרש', endIndex: 8), 4);
    expect(cache.firstSourceIndex(book, 7, 'מפרש'), 7);
    expect(cache.firstSourceIndex(book, 3, 'מפרש'), isNull);
    expect(
      cache.firstSourceIndex(
        TextBook(id: 2, title: 'ספר'),
        3,
        'מפרש',
        endIndex: 8,
      ),
      isNull,
    );
  });

  test('שם ומקור מתפרסמים יחד אחרי השלמת בקשת הטווח', () async {
    final gate = Completer<List<Link>>();
    final cache = ParagraphCommentatorsCache();
    addTearDown(cache.dispose);
    final repository = _Repository(const [], gate: gate);
    final loading = cache.prefetch(
      repository: repository,
      book: book,
      paragraphIndex: 0,
      endIndex: 10,
    );
    expect(cache.isLoading(book, 0, endIndex: 10), isTrue);
    expect(cache.value(book, 0, endIndex: 10), isNull);
    expect(cache.firstSourceIndex(book, 0, 'מפרש', endIndex: 10), isNull);
    gate.complete([_link(9)]);
    await loading;
    expect(cache.value(book, 0, endIndex: 10), ['מפרש']);
    expect(cache.firstSourceIndex(book, 0, 'מפרש', endIndex: 10), 8);
    expect(cache.isLoading(book, 0, endIndex: 10), isFalse);
  });

  test('כשל שאילתה אינו משאיר מקור שגוי ומאפשר ניסיון נוסף', () async {
    final cache = ParagraphCommentatorsCache();
    addTearDown(cache.dispose);
    final repository = _Repository([_link(2)])..failNext = true;
    await expectLater(
      cache.prefetch(
        repository: repository,
        book: book,
        paragraphIndex: 0,
        endIndex: 4,
      ),
      throwsStateError,
    );
    expect(cache.firstSourceIndex(book, 0, 'מפרש', endIndex: 4), isNull);
    await cache.prefetch(
      repository: repository,
      book: book,
      paragraphIndex: 0,
      endIndex: 4,
    );
    expect(cache.firstSourceIndex(book, 0, 'מפרש', endIndex: 4), 1);
    expect(repository.calls, 2);
  });

  test('מקור מהשאילתה מחוץ לטווח אינו מוכנס למטמון היחידה', () async {
    final cache = ParagraphCommentatorsCache();
    addTearDown(cache.dispose);
    final repository = _Repository([_link(1), _link(10)], filterRange: false);
    await cache.prefetch(
      repository: repository,
      book: book,
      paragraphIndex: 3,
      endIndex: 8,
    );
    expect(cache.value(book, 3, endIndex: 8), isEmpty);
    expect(cache.firstSourceIndex(book, 3, 'מפרש', endIndex: 8), isNull);
  });

  test('פתרון המקור בוחר את המוקדם מבין השאילתה וחלון הקישורים', () {
    final links = {
      6: [_link(6)],
    };
    expect(_resolve(links: links, queried: 7), 5);
    expect(_resolve(links: links, queried: 4), 4);
    expect(_resolve(links: links), 5);
  });

  test('מקור חסר או מחוץ ליחידה אינו נופל לכותרת או למפרש אחר', () {
    expect(_resolve(queried: 2), isNull);
    expect(_resolve(queried: 9), isNull);
    expect(
      _resolve(
        links: {
          5: [_link(5, title: 'מפרש אחר')],
        },
      ),
      isNull,
    );
    expect(
      _resolve(
        links: {
          5: [_link(5, type: LinkTypes.reference)],
        },
      ),
      isNull,
    );
    expect(
      _resolve(
        links: {
          5: [_link(6)],
        },
      ),
      isNull,
    );
  });

  test('הערות inline ומסד מתחרות לפי שורת המקור בתוך היחידה בלבד', () {
    final notes = BookNotesBuilder()
      ..add(2, 0, null, 'מחוץ ליחידה')
      ..add(7, 0, null, 'הערת מסד');
    final content = List<String>.filled(10, 'שורה');
    content[5] = '<i class="footnote">הערת שורה</i>';
    expect(
      firstCommentatorSourceIndex(
        title: kNotesCommentatorTitle,
        content: content,
        paragraphIndex: 3,
        endIndex: 8,
        linksByLine: const {},
        bookNotes: notes.build(),
      ),
      5,
    );
    content[5] = 'בלי הערה';
    expect(
      firstCommentatorSourceIndex(
        title: kNotesCommentatorTitle,
        content: content,
        paragraphIndex: 3,
        endIndex: 8,
        linksByLine: const {},
        bookNotes: notes.build(),
      ),
      7,
    );
  });

  test('טווח לא תקין אינו מחזיר מקור ואף אינו קורא את התוכן', () {
    for (final (start, end) in [(-1, 3), (5, 4)]) {
      expect(
        firstCommentatorSourceIndex(
          title: 'מפרש',
          content: const [],
          paragraphIndex: start,
          endIndex: end,
          linksByLine: const {},
          queriedSourceIndex: 2,
        ),
        isNull,
      );
    }
  });
}

int? _resolve({
  Map<int, List<Link>> links = const {},
  int? queried,
}) => firstCommentatorSourceIndex(
  title: 'מפרש',
  content: List<String>.filled(10, 'שורה'),
  paragraphIndex: 3,
  endIndex: 8,
  linksByLine: links,
  queriedSourceIndex: queried,
);

Link _link(
  int source, {
  String title = 'מפרש',
  String type = LinkTypes.commentary,
}) => Link(
  heRef: title,
  index1: source,
  path2: '$title.txt',
  index2: 1,
  connectionType: type,
);

class _Repository implements TextBookRepository {
  _Repository(this.links, {this.gate, this.filterRange = true});

  final List<Link> links;
  final Completer<List<Link>>? gate;
  final bool filterRange;
  bool failNext = false;
  int calls = 0;

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async {
    calls++;
    if (failNext) {
      failNext = false;
      throw StateError('controlled range query failure');
    }
    final result = gate == null ? links : await gate!.future;
    return [
      for (final link in result)
        if (!filterRange ||
            (link.index1 > startIndex && link.index1 <= endIndex + 1))
          link,
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
