import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';

import '../../test_helpers/memory_cache_provider.dart';

const _commentator = 'מגן אברהם על ספר בדיקה';

/// ספר שבשורה [anchoredLine] יש ציון מפרש (עוגן-מילה), כמו בשולחן ערוך.
/// רשימת המפרשים והקישורים נטענות מהמסד, אחרי התוכן.
class _Repository extends TextBookRepository {
  _Repository({
    required this.anchoredLine,
    this.commentatorsDelay = const Duration(milliseconds: 40),
    this.failSelectedLinks = false,
    this.noCommentators = false,
  }) : super(fileSystem: FileSystemData.instance);

  final int anchoredLine;
  final Duration commentatorsDelay;

  /// כשל רק בטעינת הקישורים של המפרשים שנבחרו (הטעינה האמיתית).
  final bool failSelectedLinks;
  final bool noCommentators;

  /// היעדים שבהם נטענו הקישורים, לפי הסדר.
  final linkRequests = <List<String>?>[];

  final _lines = List.generate(400, (i) => 'שורה $i');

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
  Future<({List<String> all, Set<String> rare, Set<String> unresolved})>
  getCommentatorsWithRarity(TextBook book) async {
    await Future<void>.delayed(commentatorsDelay);
    return (
      all: noCommentators ? const <String>[] : const [_commentator],
      rare: const <String>{},
      unresolved: const <String>{},
    );
  }

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async {
    linkRequests.add(targetBookTitles?.toList());
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (failSelectedLinks && targetBookTitles != null) {
      throw StateError('links db closed');
    }
    final wanted =
        targetBookTitles == null || targetBookTitles.contains(_commentator);
    if (!wanted || anchoredLine < startIndex || anchoredLine > endIndex) {
      return const [];
    }
    return [
      Link(
        heRef: '$_commentator, א',
        index1: anchoredLine + 1,
        path2: _commentator,
        index2: 1,
        connectionType: 'commentary',
        anchorStart: 2,
        anchorLabel: 'א',
      ),
    ];
  }
}

bool _hasAnchorMarker(TextBookLoaded state, int line) =>
    state.bodyAnchorLinksAt(line).isNotEmpty;

TextBookBloc _open(_Repository repository, {required int index}) {
  final book = TextBook(title: 'ספר בדיקה', source: BookSource.user);
  final bloc = TextBookBloc(
    repository: repository,
    initialState: TextBookInitial.named(book, index, false, const []),
  );
  bloc.add(
    const LoadContent(
      fontSize: 20,
      showSplitView: false,
      removeNikud: false,
      loadCommentators: true,
    ),
  );
  return bloc;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  test('פתיחת ספר עם ציוני מפרשים: הטקסט מוצג פעם אחת, כבר עם הציונים '
      '(issue #6610)', () async {
    final repository = _Repository(anchoredLine: 10);
    final shownStates = <TextBookLoaded>[];
    final done = Completer<void>();
    final book = TextBook(title: 'ספר בדיקה', source: BookSource.user);
    final bloc = TextBookBloc(
      repository: repository,
      initialState: TextBookInitial.named(book, 10, false, const []),
    );
    addTearDown(bloc.close);
    final sub = bloc.stream.listen((state) {
      if (state is! TextBookLoaded) return;
      // כל עוד הקורא ממתין לקישורים הראשונים, הטקסט אינו מוצג למשתמש.
      if (!state.awaitingInitialLinks) shownStates.add(state);
      if (!done.isCompleted && _hasAnchorMarker(state, 10)) done.complete();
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
    expect(shownStates.first.content[10], 'שורה 10');
    expect(
      _hasAnchorMarker(shownStates.first, 10),
      isTrue,
      reason:
          'הטקסט הוצג בלי ציוני המפרשים, ורגע אחר כך נבנה מחדש עם הציונים '
          'והשורות זזו (issue #6610)',
    );
  });

  test('טאב שברירת המחדל של הדף הקבוע בו עוד לא הוכרעה (כל פתיחה רגילה '
      'מהספרייה) ממתין לציונים כמו כל קורא רגיל (issue #6610)', () async {
    final book = TextBook(title: 'ספר בדיקה', source: BookSource.user);
    final bloc = TextBookBloc(
      repository: _Repository(anchoredLine: 10),
      initialState: TextBookInitial.named(
        book,
        10,
        false,
        const [],
        resolveFixedPageDefault: true,
      ),
    );
    addTearDown(bloc.close);
    bloc.add(
      const LoadContent(
        fontSize: 20,
        showSplitView: false,
        removeNikud: false,
        loadCommentators: true,
      ),
    );

    final first = await bloc.stream
        .where((s) => s is TextBookLoaded)
        .cast<TextBookLoaded>()
        .first
        .timeout(const Duration(seconds: 10));
    expect(first.isPagedView, isFalse);
    expect(
      first.awaitingInitialLinks,
      isTrue,
      reason: 'הטקסט מוצג בלי הציונים וקופץ כשהם מגיעים',
    );
  });

  test('קישורים שנטענו לפני שבחירת המפרשים הסופית ידועה אינם מסיימים את '
      'ההמתנה (issue #6610)', () async {
    // רשימת המפרשים איטית; בינתיים הקורא מדווח שורות נראות, וזה מפעיל טעינת
    // קישורים בלי יעדים — תשובה מוקדמת, בלי הציון.
    final repository = _Repository(
      anchoredLine: 10,
      commentatorsDelay: const Duration(milliseconds: 300),
    );
    final bloc = _open(repository, index: 10);
    addTearDown(bloc.close);

    final shownStates = <TextBookLoaded>[];
    final done = Completer<void>();
    var reported = false;
    final sub = bloc.stream.listen((state) {
      if (state is! TextBookLoaded) return;
      if (!reported) {
        reported = true;
        bloc.add(const UpdateVisibleIndecies([10, 11, 12]));
      }
      if (!state.awaitingInitialLinks) shownStates.add(state);
      if (!done.isCompleted && _hasAnchorMarker(state, 10)) done.complete();
    });
    addTearDown(sub.cancel);

    await done.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => fail('ציון המפרש לא נטען כלל'),
    );
    expect(
      repository.linkRequests.any((targets) => targets?.isEmpty ?? false),
      isTrue,
      reason: 'התרחיש דורש טעינה מוקדמת בלי יעדים',
    );
    expect(shownStates, isNotEmpty);
    expect(
      _hasAnchorMarker(shownStates.first, 10),
      isTrue,
      reason: 'הקורא נחשף לפי התשובה המוקדמת, לפני בחירת המפרשים הסופית',
    );
  });

  test(
    'אין ציונים בשורות הפתיחה: הקורא אינו מוסתר כלל (issue #6610)',
    () async {
      // הציון היחיד רחוק מנקודת הפתיחה.
      final repository = _Repository(anchoredLine: 390);
      final bloc = _open(repository, index: 0);
      addTearDown(bloc.close);

      final first = await bloc.stream
          .where((s) => s is TextBookLoaded)
          .cast<TextBookLoaded>()
          .first
          .timeout(const Duration(seconds: 10));
      expect(
        first.awaitingInitialLinks,
        isFalse,
        reason: 'ספר בלי ציונים בשורות הנראות מוסתר לשווא',
      );
    },
  );

  test('השורות הנראות בפועל בלי ציונים: ההמתנה מסתיימת מיד, בלי לחכות '
      'לקישורים (issue #6610)', () async {
    // ציון קרוב לפתיחה (בטווח הסיכום) אבל לא בשורות שהקורא מדווח כנראות.
    final repository = _Repository(
      anchoredLine: 60,
      commentatorsDelay: const Duration(seconds: 1),
    );
    final bloc = _open(repository, index: 0);
    addTearDown(bloc.close);

    final first = await bloc.stream
        .where((s) => s is TextBookLoaded)
        .cast<TextBookLoaded>()
        .first
        .timeout(const Duration(seconds: 10));
    expect(first.awaitingInitialLinks, isTrue);

    final shown = bloc.stream
        .where((s) => s is TextBookLoaded && !s.awaitingInitialLinks)
        .first;
    bloc.add(const UpdateVisibleIndecies([0, 1, 2, 3, 4, 5]));
    await shown.timeout(
      const Duration(milliseconds: 500),
      onTimeout: () => fail('הקורא המתין לשורות שאינן נראות'),
    );
  });

  test('כשל בטעינת הקישורים לא משאיר את הקורא מוסתר (issue #6610)', () async {
    final repository = _Repository(anchoredLine: 10, failSelectedLinks: true);
    final bloc = _open(repository, index: 10);
    addTearDown(bloc.close);

    final first = await bloc.stream
        .where((s) => s is TextBookLoaded)
        .cast<TextBookLoaded>()
        .first
        .timeout(const Duration(seconds: 10));
    expect(first.awaitingInitialLinks, isTrue);
    // מתחת לגבול ההמתנה (3 שניות): הכשל עצמו מציג את הטקסט.
    await bloc.stream
        .where((s) => s is TextBookLoaded && !s.awaitingInitialLinks)
        .first
        .timeout(
          const Duration(milliseconds: 1500),
          onTimeout: () => fail('הקורא נשאר מוסתר אחרי כשל בטעינת הקישורים'),
        );
  });

  test('ספר בלי מפרשים מוצג בלי להמתין לגבול ההמתנה (issue #6610)', () async {
    final repository = _Repository(anchoredLine: 10, noCommentators: true);
    final bloc = _open(repository, index: 10);
    addTearDown(bloc.close);

    await bloc.stream
        .where((s) => s is TextBookLoaded && !s.awaitingInitialLinks)
        .first
        .timeout(
          const Duration(milliseconds: 1500),
          onTimeout: () => fail('ספר בלי מפרשים המתין לגבול ההמתנה'),
        );
  });

  test('סגירת הקורא בזמן ההמתנה: שום טיימר אינו פועל אחרי הסגירה '
      '(issue #6610)', () async {
    final repository = _Repository(
      anchoredLine: 10,
      commentatorsDelay: const Duration(seconds: 30),
    );
    final bloc = _open(repository, index: 10);

    final first = await bloc.stream
        .where((s) => s is TextBookLoaded)
        .cast<TextBookLoaded>()
        .first
        .timeout(const Duration(seconds: 10));
    expect(first.awaitingInitialLinks, isTrue);
    await bloc.close();

    // אחרי גבול ההמתנה: טיימר שנשאר היה מוסיף אירוע ל-bloc סגור וזורק.
    await Future<void>.delayed(const Duration(milliseconds: 3300));
  });
}
