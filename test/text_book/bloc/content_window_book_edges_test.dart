import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';

import '../../test_helpers/memory_cache_provider.dart';

/// מסד מדומה שסופר כל קריאת טווח.
class _CountingRepository extends TextBookRepository {
  _CountingRepository(this.totalLines)
    : super(fileSystem: FileSystemData.instance);

  final int totalLines;
  int requests = 0;

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async {
    requests++;
    final start = startLine.clamp(0, totalLines - 1);
    final end = endLine.clamp(start, totalLines - 1);
    return BookContentRange(
      startLine: start,
      endLine: end,
      totalLines: totalLines,
      lines: [for (var i = start; i <= end; i++) 'שורה $i'],
    );
  }
}

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  Future<void> settle(WidgetTester tester) async {
    // הבלוק נוצר מחוץ ל-FakeAsync, ולכן ההשהיות שבו רצות בזמן אמיתי.
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  /// טוען את החלון סביב [firstLine], גולל [lines] וסופר קריאות מהמסד בגלילה.
  Future<int> readsWhileScrolling(
    WidgetTester tester, {
    required int totalLines,
    required int firstLine,
    required List<int> lines,
    bool allowBackgroundWarming = false,
  }) async {
    final repository = _CountingRepository(totalLines);
    final book = TextBook(title: 'ספר $totalLines');
    final bloc = TextBookBloc(
      repository: repository,
      initialState: TextBookInitial.named(book, 0, true, const []),
    );
    addTearDown(bloc.close);
    bloc.emit(
      TextBookLoaded(
        book: book,
        content: List<String>.filled(totalLines, ''),
        fontSize: 20,
        showLeftPane: true,
        showSplitView: false,
        activeCommentators: const [],
        commentatorGroups: const [],
        availableCommentators: const [],
        links: const [],
        linksByLine: const {},
        tableOfContents: const [],
        removeNikud: false,
        visibleIndices: [firstLine],
        searchText: '',
      ),
    );
    bloc.add(const SetTabVisibility(false));
    bloc.add(
      SetTabVisibility(true, allowBackgroundWarming: allowBackgroundWarming),
    );
    await settle(tester);
    final loaded = bloc.state as TextBookLoaded;
    expect(loaded.loadedLineFlags, hasLength(totalLines));
    expect(
      List.generate(totalLines, loaded.isContentLineLoaded).every((l) => l),
      isTrue,
    );

    final requestsAfterLoad = repository.requests;
    for (final line in lines) {
      bloc.add(UpdateVisibleIndecies([line, line + 1, line + 2]));
      await settle(tester);
    }
    return repository.requests - requestsAfterLoad;
  }

  testWidgets('ספר קצר שנטען כולו אינו נקרא שוב מהמסד בגלילה', (tester) async {
    final reads = await readsWhileScrolling(
      tester,
      totalLines: 90,
      firstLine: 0,
      lines: const [10, 30, 50, 70, 50, 30, 10],
    );
    expect(reads, 0);
  });

  testWidgets('גלילה בסוף ספר ארוך שחומם כולו אינה קוראת שוב מהמסד', (
    tester,
  ) async {
    final reads = await readsWhileScrolling(
      tester,
      totalLines: 2000,
      firstLine: 1900,
      lines: const [1700, 1800, 1900, 1990, 1900, 1800, 1700],
      allowBackgroundWarming: true,
    );
    expect(reads, 0);
  });
}
