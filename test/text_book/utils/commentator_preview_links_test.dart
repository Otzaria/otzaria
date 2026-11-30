import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/utils/commentators_context_menu.dart';

import '../../test_helpers/memory_cache_provider.dart';

Link _link({
  String title = 'מפרש',
  int target = 1,
  int? end,
  BookSource source = BookSource.official,
  String type = 'COMMENTARY',
}) => Link(
  heRef: '$title, $target',
  index1: 1,
  path2: title,
  index2: target,
  index2End: end,
  targetSource: source,
  connectionType: type,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  test('preview keeps distinct passages, ranges and sources and removes duplicates', () {
    final local = _link(target: 8, end: 10);
    final first = _link();
    final differentRange = _link(target: 8, end: 12);
    final user = _link(source: BookSource.user);
    final translation = _link(title: 'תרגום', type: 'TARGUM');
    final result = paragraphCommentatorLinks(
      paragraphIndex: 0,
      linksByLine: {
        1: [local],
        2: [_link(title: 'פסקה אחרת')],
      },
      queriedLinks: [
        _link(target: 8, end: 10),
        first,
        _link(end: 1),
        differentRange,
        user,
        translation,
        _link(title: 'הפניה', type: 'REFERENCE'),
      ],
    );
    expect(result.keys, ['מפרש', 'תרגום']);
    expect(
      result['מפרש'],
      unorderedEquals([first, user, local, differentRange]),
    );
    expect(result['מפרש']!.map((link) => link.index2), [1, 1, 8, 8]);
    expect(result['תרגום'], [translation]);
    expect(local.index2End, 10);
    expect(differentRange.index2End, 12);
  });

  test(
    'cache retains every dependent link from the existing single query',
    () async {
      final first = _link();
      final second = _link(target: 8, end: 10);
      final cache = ParagraphCommentatorsCache();
      addTearDown(cache.dispose);
      final repository = _Repository((_, _) async => [first, second]);
      final book = TextBook(title: 'מקור');
      await cache.prefetch(
        repository: repository,
        book: book,
        paragraphIndex: 0,
      );
      await cache.prefetch(
        repository: repository,
        book: book,
        paragraphIndex: 0,
      );

      expect(repository.calls, 1);
      expect(cache.value(book, 0), ['מפרש']);
      expect(cache.commentaryLinks(book, 0), [first, second]);
      expect(cache.referenceLinks(book, 0), isEmpty);
    },
  );

  test(
    'late cache results remain isolated by paragraph and source identity',
    () async {
      final cache = ParagraphCommentatorsCache();
      addTearDown(cache.dispose);
      final pending = <(BookSource, int), Completer<List<Link>>>{};
      final repository = _Repository(
        (book, index) =>
            (pending[(book.source, index)] = Completer<List<Link>>()).future,
      );
      final official = TextBook(title: 'אותה כותרת', id: 7);
      final user = TextBook(
        title: 'אותה כותרת',
        id: 7,
        source: BookSource.user,
      );
      final firstLoad = cache.prefetch(
        repository: repository,
        book: official,
        paragraphIndex: 0,
      );
      final nextLoad = cache.prefetch(
        repository: repository,
        book: official,
        paragraphIndex: 1,
      );
      final userLoad = cache.prefetch(
        repository: repository,
        book: user,
        paragraphIndex: 0,
      );
      final nextLink = _link(title: 'הפסקה השנייה');
      final userLink = _link(title: 'פירוש משתמש', source: BookSource.user);
      pending[(BookSource.official, 1)]!.complete([nextLink]);
      pending[(BookSource.user, 0)]!.complete([userLink]);
      await Future.wait([nextLoad, userLoad]);
      expect(cache.commentaryLinks(official, 0), isNull);
      expect(cache.commentaryLinks(official, 1), [nextLink]);
      expect(cache.commentaryLinks(user, 0), [userLink]);
      final oldLink = _link(title: 'הפסקה הראשונה');
      pending[(BookSource.official, 0)]!.complete([oldLink]);
      await firstLoad;
      expect(cache.commentaryLinks(official, 0), [oldLink]);
      expect(cache.commentaryLinks(official, 1), [nextLink]);
      expect(cache.commentaryLinks(user, 0), [userLink]);
      expect(repository.calls, 3);
    },
  );
}

class _Repository implements TextBookRepository {
  _Repository(this.load);
  final Future<List<Link>> Function(TextBook, int) load;
  int calls = 0;

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) {
    calls++;
    expect(endIndex, startIndex);
    expect(targetBookTitles, isNull);
    return load(book, startIndex);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
