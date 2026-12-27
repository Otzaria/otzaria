import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/messages/text_book_messages.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/models/book_notes.dart';

import '../../test_helpers/memory_cache_provider.dart';

/// ספרייה שאין בה ספר בכותרת שנשמרה: כל מסלולי הטקסט מחזירים ריק.
class _MissingBookRepository extends TextBookRepository {
  _MissingBookRepository() : super(fileSystem: FileSystemData.instance);

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async => null;

  @override
  Future<String> getBookContent(TextBook book) async => '';

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async => const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDataRoot;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() {
    tempDataRoot = Directory.systemTemp.createTempSync('missing-book-test-');
    AppPaths.debugOverrideDataRootPath(tempDataRoot.path);
  });

  tearDown(() {
    AppPaths.debugOverrideDataRootPath(null);
    if (tempDataRoot.existsSync()) tempDataRoot.deleteSync(recursive: true);
  });

  test('ספר רשמי שלא נמצא בספרייה מציג שגיאה ולא דף לבן (#8220)', () async {
    final book = TextBook(id: 1984, title: 'ספר שאינו בספרייה', categoryId: 9);
    final bloc = TextBookBloc(
      repository: _MissingBookRepository(),
      quickPreviewLoader: (
        title,
        currentLine, {
        categoryId,
        fileType,
        preferSource = BookSource.official,
      }) async => null,
      bookNotesLoader: (_) async => BookNotes.empty,
      initialState: TextBookInitial.named(book, 0, false, const []),
    );
    addTearDown(bloc.close);

    bloc.add(
      const LoadContent(
        fontSize: 20,
        showSplitView: false,
        removeNikud: false,
        loadCommentators: false,
      ),
    );
    final settled = await bloc.stream
        .firstWhere((s) => s is TextBookLoaded || s is TextBookError)
        .timeout(const Duration(seconds: 10));

    expect(settled, isA<TextBookError>());
    // המסך מציג את ההודעה כמו שהיא: בלי קידומת באנגלית כמו "Bad state: ".
    expect(
      (settled as TextBookError).message,
      TextBookMessages.bookNotFoundInDatabase,
    );
  });
}
