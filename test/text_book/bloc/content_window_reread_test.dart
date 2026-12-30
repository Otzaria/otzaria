import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';

import '../../test_helpers/memory_cache_provider.dart';

const _totalLines = 6000;

/// מסד מדומה שסופר קריאות, ושורות שנקראו כבר קודם.
class _CountingRepository extends TextBookRepository {
  _CountingRepository({this.budgetedAheadLines})
    : super(fileSystem: FileSystemData.instance);

  final int? budgetedAheadLines;

  final _served = <int>{};
  int requests = 0;
  int rereadLines = 0;

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async {
    requests++;
    final start = startLine.clamp(0, _totalLines - 1);
    final budget = budgetedAheadLines;
    var end = endLine.clamp(start, _totalLines - 1);
    if (maxChars != null && !budgetFromEnd && budget != null) {
      end = end.clamp(start, start + budget - 1);
    }
    for (var i = start; i <= end; i++) {
      if (!_served.add(i)) rereadLines++;
    }
    return BookContentRange(
      startLine: start,
      endLine: end,
      totalLines: _totalLines,
      lines: [for (var i = start; i <= end; i++) 'שורה $i'],
    );
  }

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async => const [];
}

List<int> _visible(int first) => [for (var i = first; i < first + 8; i++) i];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dataRoot;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    dataRoot = Directory.systemTemp.createTempSync('content-reread-');
    AppPaths.debugOverrideDataRootPath(dataRoot.path);
  });

  tearDown(() {
    AppPaths.debugOverrideDataRootPath(null);
    if (dataRoot.existsSync()) dataRoot.deleteSync(recursive: true);
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 150));

  Future<(TextBookBloc, _CountingRepository)> open(
    int line, {
    int? budgetedAheadLines,
  }) async {
    final repository = _CountingRepository(
      budgetedAheadLines: budgetedAheadLines,
    );
    final bloc = TextBookBloc(
      repository: repository,
      initialState: TextBookInitial.named(
        TextBook(title: 'ספר ארוך'),
        line,
        false,
        const [],
      ),
    );
    addTearDown(bloc.close);
    // בלי חימום: נספר רק חלון התצוגה.
    bloc.add(const SetTabVisibility(true, allowBackgroundWarming: false));
    bloc.add(
      const LoadContent(
        fontSize: 20,
        showSplitView: false,
        removeNikud: false,
        loadCommentators: false,
      ),
    );
    await bloc.stream
        .firstWhere((s) => s is TextBookLoaded)
        .timeout(const Duration(seconds: 10));
    await settle();
    return (bloc, repository);
  }

  test('פתיחת ספר באמצע אינה קוראת שוב שורות שכבר נטענו', () async {
    final (bloc, repository) = await open(3000);
    // הקורא מדווח על השורות הגלויות אחרי הפריסה, ושוב אחרי גלילה קטנה.
    for (final first in const [3000, 3000, 3004, 3010]) {
      bloc.add(UpdateVisibleIndecies(_visible(first)));
      await settle();
    }

    expect(repository.rereadLines, 0);
    final state = bloc.state as TextBookLoaded;
    for (var line = 2950; line <= 3200; line++) {
      expect(state.isContentLineLoaded(line), isTrue, reason: 'line $line');
    }
  });

  test('גלילה של כמה שורות בתוך החלון הטעון אינה קוראת מהמסד', () async {
    final (bloc, repository) = await open(3000);
    bloc.add(UpdateVisibleIndecies(_visible(3000)));
    await settle();
    final requestsAfterOpen = repository.requests;

    for (final first in const [3005, 3012, 3020, 3030, 3020, 3005, 2990]) {
      bloc.add(UpdateVisibleIndecies(_visible(first)));
      await settle();
    }

    expect(repository.requests, requestsAfterOpen);
  });

  test('גלילה שמתקרבת לקצה החלון הטעון טוענת את ההמשך', () async {
    final (bloc, repository) = await open(3000);
    bloc.add(UpdateVisibleIndecies(_visible(3000)));
    await settle();
    final requestsAfterOpen = repository.requests;

    bloc.add(UpdateVisibleIndecies(_visible(3150)));
    await settle();

    expect(repository.requests, greaterThan(requestsAfterOpen));
    final state = bloc.state as TextBookLoaded;
    expect(state.isContentLineLoaded(3157 + 200), isTrue);
  });

  test('קפיצה לתחילת הספר טוענת את השורות הראשונות החסרות', () async {
    final (bloc, _) = await open(150);
    final initial = bloc.state as TextBookLoaded;
    expect(initial.isContentLineLoaded(0), isFalse);

    bloc.add(UpdateVisibleIndecies(_visible(0)));
    await settle();

    final visible = bloc.state as TextBookLoaded;
    expect(visible.isContentLineLoaded(0), isTrue);
    expect(visible.content[0], 'שורה 0');
  });

  test('חזרה לטאב אינה מסמנת שוליים שנקטעו כטעונים', () async {
    final (bloc, _) = await open(3000, budgetedAheadLines: 20);
    bloc.add(
      const ApplyBookContentRange(
        bookTitle: 'ספר ארוך',
        startLine: 100,
        totalLines: _totalLines,
        lines: ['שורה 100'],
      ),
    );
    await settle();

    bloc.add(const SetTabVisibility(false, allowBackgroundWarming: false));
    await settle();
    final hidden = bloc.state as TextBookLoaded;
    expect(hidden.isContentLineLoaded(100), isFalse);
    expect(hidden.isContentLineLoaded(3040), isFalse);

    bloc.add(const SetTabVisibility(true, allowBackgroundWarming: false));
    bloc.add(UpdateVisibleIndecies(_visible(3040)));
    await settle();

    final visible = bloc.state as TextBookLoaded;
    expect(visible.isContentLineLoaded(3040), isTrue);
    expect(visible.content[3040], 'שורה 3040');
  });
}
