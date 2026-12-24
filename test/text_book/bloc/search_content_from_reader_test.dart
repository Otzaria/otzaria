import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';

import '../../test_helpers/memory_cache_provider.dart';

const _totalLines = 2400;

String _line(int index) => 'שורה $index';

/// ספר במסד: הקורא טוען טווחים, החיפוש טוען את הספר כולו. סופר כמה פעמים
/// הספר כולו נקרא מהמסד.
class _CountingRepository extends TextBookRepository {
  _CountingRepository() : super(fileSystem: FileSystemData.instance);

  int wholeBookReads = 0;

  @override
  Future<String> getBookContent(TextBook book) async {
    wholeBookReads++;
    return [for (var i = 0; i < _totalLines; i++) _line(i)].join('\n');
  }

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async {
    final start = startLine.clamp(0, _totalLines - 1);
    final end = endLine.clamp(start, _totalLines - 1);
    return BookContentRange(
      startLine: start,
      endLine: end,
      totalLines: _totalLines,
      lines: [for (var i = start; i <= end; i++) _line(i)],
    );
  }
}

void main() {
  late _CountingRepository repository;
  late TextBookBloc bloc;
  final book = TextBook(title: 'ספר בטווחים');

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    repository = _CountingRepository();
    bloc = TextBookBloc(
      repository: repository,
      initialState: TextBookInitial.named(book, 0, true, const []),
    );
    bloc.emit(
      TextBookLoaded(
        book: book,
        content: List<String>.filled(_totalLines, ''),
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
        visibleIndices: const [0],
        searchText: '',
      ),
    );
  });

  tearDown(() => bloc.close());

  Future<void> applyLines(int start, int end) async {
    bloc.add(
      ApplyBookContentRanges(
        bookTitle: book.title,
        ranges: [
          (
            startLine: start,
            totalLines: _totalLines,
            lines: [for (var i = start; i <= end; i++) _line(i)],
          ),
        ],
      ),
    );
    await Future<void>.delayed(Duration.zero);
  }

  test(
    'חיפוש בספר שהקורא מחזיק את כל שורותיו אינו קורא אותו שוב מהמסד',
    () async {
      await applyLines(0, _totalLines - 1);

      final lines = await bloc.loadSearchContent(book);

      expect(repository.wholeBookReads, 0);
      expect(identical(lines, (bloc.state as TextBookLoaded).content), isTrue);
      expect(lines, [for (var i = 0; i < _totalLines; i++) _line(i)]);
    },
  );

  test('כשרק חלק מהשורות נטען, החיפוש קורא את הספר כולו כמקודם', () async {
    await applyLines(0, 99);

    final lines = await bloc.loadSearchContent(book);

    expect(repository.wholeBookReads, 1);
    expect(lines, [for (var i = 0; i < _totalLines; i++) _line(i)]);
  });

  test('אחרי שחרור התוכן של טאב רקע החיפוש קורא שוב מהמסד', () async {
    await applyLines(0, _totalLines - 1);
    bloc.add(const SetTabVisibility(false));
    await Future<void>.delayed(Duration.zero);
    expect(
      (bloc.state as TextBookLoaded).content.where((l) => l.isEmpty),
      isNotEmpty,
    );

    final lines = await bloc.loadSearchContent(book);

    expect(repository.wholeBookReads, 1);
    expect(lines, [for (var i = 0; i < _totalLines; i++) _line(i)]);
  });

  test('ספר אחר מזה שבקורא נקרא מהמסד', () async {
    await applyLines(0, _totalLines - 1);

    await bloc.loadSearchContent(TextBook(title: 'ספר בטווחים'));

    expect(repository.wholeBookReads, 1);
  });
}
