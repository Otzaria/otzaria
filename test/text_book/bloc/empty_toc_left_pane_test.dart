import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/user_content_import/repository/user_content_repository.dart';
import 'package:otzaria/user_content_import/services/user_headings_builder.dart';

import '../../test_helpers/memory_cache_provider.dart';

/// ספר של שלוש שורות, עם תוכן עניינים או בלעדיו.
class _Repository extends TextBookRepository {
  _Repository({required this.hasToc})
    : super(fileSystem: FileSystemData.instance);

  final bool hasToc;

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async => const BookContentRange(
    startLine: 0,
    endLine: 2,
    totalLines: 3,
    lines: ['א', 'ב', 'ג'],
  );

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async =>
      hasToc ? [TocEntry(text: 'פרק א', index: 0)] : const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDataRoot;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() async {
    tempDataRoot = Directory.systemTemp.createTempSync('empty-toc-pane-');
    AppPaths.debugOverrideDataRootPath(tempDataRoot.path);
    await Settings.setValue(
      SettingsRepository.keyDatabasesPath,
      tempDataRoot.path,
    );
  });

  tearDown(() async {
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(null);
    if (tempDataRoot.existsSync()) tempDataRoot.deleteSync(recursive: true);
  });

  final book = TextBook(title: 'ספר בלי ניווט', source: BookSource.user);

  /// חלונית הניווט אחרי הטעינה, כשהטאב נוצר ב-[tab] והתוכן מ-[hasToc].
  Future<bool> loadedLeftPane(TextBookTab tab, {required bool hasToc}) async {
    addTearDown(tab.dispose);
    final bloc = TextBookBloc(
      repository: _Repository(hasToc: hasToc),
      initialState: tab.blocState as TextBookInitial,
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
    final loaded = await bloc.stream
        .firstWhere((s) => s is TextBookLoaded)
        .timeout(const Duration(seconds: 10));
    return (loaded as TextBookLoaded).showLeftPane;
  }

  test('פתיחה חדשה של ספר בלי תוכן עניינים אינה פותחת את חלונית הניווט '
      '(issue #6155)', () async {
    final tab = TextBookTab(book: book, index: 0, openLeftPane: true);
    expect(await loadedLeftPane(tab, hasToc: false), isFalse);
  });

  test('פתיחה חדשה של ספר עם תוכן עניינים פותחת את החלונית כרגיל', () async {
    final tab = TextBookTab(book: book, index: 0, openLeftPane: true);
    expect(await loadedLeftPane(tab, hasToc: true), isTrue);
  });

  test('כותרות מיובאות פותחות את החלונית גם בלי תוכן עניינים', () async {
    final userDb = (await UserBooksDatabaseHolder.instance.repository).database;
    final raw = await userDb.database;
    raw.execute("INSERT INTO source (name) VALUES ('external')");
    raw.execute(
      'INSERT INTO book (categoryId, sourceId, title) VALUES (7, 1, ?)',
      [book.title],
    );
    await UserContentRepository(userDb)
        .replaceBookHeadings(raw.lastInsertRowId, const [
          UserAltTocStructureData(
            key: 'Chapters',
            heTitle: 'פרקים',
            entries: [
              UserAltTocEntryData(
                level: 0,
                text: 'פרק א',
                lineIndex: 1,
                parentIndex: null,
                hasChildren: false,
                isLastChild: true,
              ),
            ],
          ),
        ], source: UserContentRepository.manualImportSource);
    final tab = TextBookTab(book: book, index: 0, openLeftPane: true);
    expect(await loadedLeftPane(tab, hasToc: false), isTrue);
  });

  test('פתיחה מחיפוש פותחת את החלונית גם בלי תוכן עניינים', () async {
    final tab = TextBookTab(
      book: book,
      index: 0,
      searchText: 'מילה',
      openLeftPane: true,
    );
    expect(await loadedLeftPane(tab, hasToc: false), isTrue);
  });

  test('שחזור טאב שומר את מצב החלונית השמור גם בלי תוכן עניינים', () async {
    final tab = TextBookTab.fromJson({
      'title': book.title,
      'book': book.toJson(),
      'initalIndex': 0,
      'showLeftPane': true,
    });
    expect(await loadedLeftPane(tab, hasToc: false), isTrue);
    final clone = tab.clone() as TextBookTab;
    expect(await loadedLeftPane(clone, hasToc: false), isTrue);
  });
}
