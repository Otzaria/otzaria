import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/text_book/utils/commentators_context_menu.dart';

import '../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  test('שאילתת כותרת טוענת את כל הטווח ללא סינון מפרשים', () async {
    final repository = _Repository();
    final cache = ParagraphCommentatorsCache();
    addTearDown(cache.dispose);
    final book = TextBook(title: 'ספר');

    await cache.prefetch(
      repository: repository,
      book: book,
      paragraphIndex: 0,
      endIndex: 4002,
    );

    expect(repository.calls, [(start: 0, end: 4002, targets: null)]);
    expect(cache.value(book, 0, endIndex: 4002), ['ראשון', 'אחרון']);
    expect(cache.value(book, 0), isNull);
  });

  test('בקשות זהות מתאחדות אך הפסקה והטווח אינם אותו מטמון', () async {
    final repository = _Repository()..gate = Completer<void>();
    final cache = ParagraphCommentatorsCache();
    addTearDown(cache.dispose);
    final book = TextBook(title: 'ספר');

    final range = cache.prefetch(
      repository: repository,
      book: book,
      paragraphIndex: 0,
      endIndex: 4002,
    );
    await cache.prefetch(
      repository: repository,
      book: book,
      paragraphIndex: 0,
      endIndex: 4002,
    );
    final paragraph = cache.prefetch(
      repository: repository,
      book: book,
      paragraphIndex: 0,
    );
    expect(repository.calls, hasLength(2));
    expect(cache.isLoading(book, 0), isTrue);
    expect(cache.isLoading(book, 0, endIndex: 4002), isTrue);

    repository.gate!.complete();
    await Future.wait([range, paragraph]);

    expect(cache.value(book, 0), isEmpty);
    expect(cache.value(book, 0, endIndex: 4002), ['ראשון', 'אחרון']);
    expect(cache.isLoading(book, 0), isFalse);
    expect(cache.isLoading(book, 0, endIndex: 4002), isFalse);
    expect(cache.pendingReferenceLinks(book, 0), isNull);
  });

  test('שגיאת טווח אינה הופכת כותרת ריקה לתוצאה שמורה', () async {
    final repository = _Repository()..fail = true;
    final cache = ParagraphCommentatorsCache();
    addTearDown(cache.dispose);
    final book = TextBook(title: 'ספר');
    Future<void> load() => cache.prefetch(
      repository: repository,
      book: book,
      paragraphIndex: 0,
      endIndex: 4002,
    );

    await expectLater(load(), throwsStateError);
    expect(cache.value(book, 0, endIndex: 4002), isNull);
    expect(cache.isLoading(book, 0, endIndex: 4002), isFalse);
    repository.fail = false;
    await load();
    expect(cache.value(book, 0, endIndex: 4002), ['ראשון', 'אחרון']);
  });

  test('המפרשים וההערות נאספים רק מתוך גבולות הקטע ובסדר המקור', () {
    final result = paragraphCommentators(
      availableCommentators: const [
        'ראשון',
        'אחרון',
        'בחוץ',
        kNotesCommentatorTitle,
      ],
      content: const [
        '<h2>כותרת ללא קישור</h2>',
        'פסקה ראשונה',
        'עם <sup>1</sup><i class="footnote">הערה</i>',
        'פסקה אחרונה',
        '<h2>פרק הבא</h2>',
      ],
      paragraphIndex: 0,
      endIndex: 3,
      bookNotes:
          (BookNotesBuilder()
                ..add(2, 0, 'ב', 'הערת מסד')
                ..add(3, 0, null, 'הערת מסד אחרונה')
                ..add(4, 0, null, 'מחוץ לקטע'))
              .build(),
      linksByLine: {
        2: [_link(2, 'ראשון', 'commentary')],
        4: [_link(4, 'אחרון', 'commentary')],
        5: [_link(5, 'בחוץ', 'commentary')],
      },
    );
    expect(result.commentators, ['ראשון', 'אחרון', kNotesCommentatorTitle]);
    expect(result.notes, [
      (lineIndex: 2, html: '<sup>1</sup> הערה'),
      (lineIndex: 2, html: '<sup class="footnote-marker">ב</sup> הערת מסד'),
      (lineIndex: 3, html: 'הערת מסד אחרונה'),
    ]);
  });

  test('בבחירת כותרת אותו יעד משורות מקור שונות מוצג פעם אחת (#7156)', () {
    final first = _link(2, 'יעד', 'reference');
    final last = _link(4, 'יעד', 'reference');
    final other = _link(4, 'אחר', 'reference');
    final outside = _link(5, 'בחוץ', 'reference');
    final links = paragraphReferenceLinks(
      paragraphIndex: 0,
      endIndex: 3,
      linksByLine: {
        2: [first, _link(2, 'מפרש', 'commentary')],
        4: [last, other],
        5: [outside],
      },
      queriedLinks: [first, last, other],
    );

    expect(links, hasLength(2));
    expect(links, containsAll([same(first), same(other)]));
    expect(links, isNot(contains(same(last))));
    expect(links, isNot(contains(outside)));
  });

  test('שאילתת פסקה רגילה אינה אוספת פסקאות שכנות', () {
    final first = _link(2, 'ראשון', 'reference');
    final last = _link(4, 'אחרון', 'reference');
    expect(
      paragraphReferenceLinks(
        paragraphIndex: 1,
        linksByLine: {
          2: [first],
          4: [last],
        },
      ),
      [first],
    );
  });
}

Link _link(int sourceLine, String title, String type) => Link(
  heRef: title,
  index1: sourceLine,
  path2: title,
  index2: 7,
  connectionType: type,
);

class _Repository implements TextBookRepository {
  final calls = <({int start, int end, List<String>? targets})>[];
  Completer<void>? gate;
  bool fail = false;

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async {
    calls.add((
      start: startIndex,
      end: endIndex,
      targets: targetBookTitles?.toList(),
    ));
    await gate?.future;
    if (fail) throw StateError('בדיקת ניסיון חוזר');
    return [
      for (final link in [
        _link(2, 'ראשון', 'commentary'),
        _link(4003, 'אחרון', 'commentary'),
      ])
        if (link.index1 >= startIndex + 1 && link.index1 <= endIndex + 1) link,
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
