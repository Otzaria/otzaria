import 'dart:async';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';

import '../../test_helpers/memory_cache_provider.dart';

const _commentator = 'מגן אברהם על ספר בדיקה';
const _anchoredLine = 10;

/// ספר שבשורה [_anchoredLine] יש ציון מפרש (עוגן-מילה), כמו בשולחן ערוך.
/// רשימת המפרשים והקישורים נטענות מהמסד, אחרי התוכן.
class _Repository extends TextBookRepository {
  _Repository({this.failLinks = false, this.noCommentators = false})
    : super(fileSystem: FileSystemData.instance);

  final bool failLinks;
  final bool noCommentators;

  final _lines = List.generate(40, (i) => 'שורה $i');

  @override
  Future<String> getBookContent(TextBook book) async => _lines.join('\n');

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async {
    final start = startLine.clamp(0, _lines.length - 1);
    final end = endLine.clamp(start, _lines.length - 1);
    return BookContentRange(
      startLine: start,
      endLine: end,
      totalLines: _lines.length,
      lines: _lines.sublist(start, end + 1),
    );
  }

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async => const [];

  @override
  Future<({List<String> all, Set<String> rare})> getCommentatorsWithRarity(
    TextBook book,
  ) async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    return (
      all: noCommentators ? const <String>[] : const [_commentator],
      rare: const <String>{},
    );
  }

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (failLinks) throw StateError('links db closed');
    final wanted =
        targetBookTitles == null || targetBookTitles.contains(_commentator);
    if (!wanted || _anchoredLine < startIndex || _anchoredLine > endIndex) {
      return const [];
    }
    return [
      Link(
        heRef: '$_commentator, א',
        index1: _anchoredLine + 1,
        path2: _commentator,
        index2: 1,
        connectionType: 'commentary',
        anchorStart: 2,
        anchorLabel: 'א',
      ),
    ];
  }
}

bool _hasAnchorMarker(TextBookLoaded state) =>
    (state.linksByLine[_anchoredLine + 1] ?? const <Link>[]).any(
      (link) => link.anchorStart != null,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  test('פתיחת ספר עם ציוני מפרשים: הטקסט מוצג פעם אחת, כבר עם הציונים '
      '(issue #6610)', () async {
    final book = TextBook(title: 'ספר בדיקה', source: BookSource.user);
    final bloc = TextBookBloc(
      repository: _Repository(),
      initialState: TextBookInitial.named(book, _anchoredLine, false, const []),
    );
    addTearDown(bloc.close);

    final shownStates = <TextBookLoaded>[];
    final done = Completer<void>();
    final sub = bloc.stream.listen((state) {
      if (state is! TextBookLoaded) return;
      // כל עוד הקורא ממתין לקישורים הראשונים, הטקסט אינו מוצג למשתמש.
      if (!state.awaitingInitialLinks) shownStates.add(state);
      if (!done.isCompleted && _hasAnchorMarker(state)) done.complete();
    });
    addTearDown(sub.cancel);

    bloc.add(
      const LoadContent(
        fontSize: 20,
        showSplitView: false,
        removeNikud: false,
        loadCommentators: true,
      ),
    );
    await done.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => fail('ציון המפרש לא נטען כלל'),
    );

    expect(shownStates, isNotEmpty, reason: 'הטקסט לא הוצג כלל');
    expect(
      shownStates.first.content[_anchoredLine],
      'שורה $_anchoredLine',
      reason: 'התוכן לא נטען לפני הצגת הקורא',
    );
    expect(
      _hasAnchorMarker(shownStates.first),
      isTrue,
      reason:
          'הטקסט הוצג בלי ציוני המפרשים, ורגע אחר כך נבנה מחדש עם הציונים '
          'והשורות זזו (issue #6610)',
    );
  });

  test('כשל בטעינת הקישורים לא משאיר את הקורא מוסתר (issue #6610)', () async {
    final book = TextBook(title: 'ספר בדיקה', source: BookSource.user);
    final bloc = TextBookBloc(
      repository: _Repository(failLinks: true),
      initialState: TextBookInitial.named(book, _anchoredLine, false, const []),
    );
    addTearDown(bloc.close);

    final shown = bloc.stream
        .where((s) => s is TextBookLoaded && !s.awaitingInitialLinks)
        .first;
    bloc.add(
      const LoadContent(
        fontSize: 20,
        showSplitView: false,
        removeNikud: false,
        loadCommentators: true,
      ),
    );
    // מתחת לגבול ההמתנה (2 שניות): הכשל עצמו מציג את הטקסט.
    await shown.timeout(
      const Duration(milliseconds: 1500),
      onTimeout: () => fail('הקורא נשאר מוסתר אחרי כשל בטעינת הקישורים'),
    );
  });

  test('ספר בלי מפרשים מוצג בלי להמתין לגבול ההמתנה (issue #6610)', () async {
    final book = TextBook(title: 'ספר בדיקה', source: BookSource.user);
    final bloc = TextBookBloc(
      repository: _Repository(noCommentators: true),
      initialState: TextBookInitial.named(book, _anchoredLine, false, const []),
    );
    addTearDown(bloc.close);

    final shown = bloc.stream
        .where((s) => s is TextBookLoaded && !s.awaitingInitialLinks)
        .first;
    bloc.add(
      const LoadContent(
        fontSize: 20,
        showSplitView: false,
        removeNikud: false,
        loadCommentators: true,
      ),
    );
    await shown.timeout(
      const Duration(milliseconds: 1500),
      onTimeout: () => fail('ספר בלי מפרשים המתין לגבול ההמתנה'),
    );
  });
}
