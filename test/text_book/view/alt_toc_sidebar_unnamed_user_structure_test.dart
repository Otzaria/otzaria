import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/alt_toc_sidebar_view.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/user_content_import/repository/user_content_repository.dart';
import 'package:otzaria/user_content_import/services/user_headings_builder.dart';
import 'package:otzaria/user_content_import/services/user_import_parser.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

const _title = 'ספר אישי';
const _filePath = '/books/ספר אישי.txt';
final _lines = List.generate(10, (i) => 'שורה $i');

/// #8278: קובץ כותרות בלי עמודת "מבנה" נקלט למבנה בשם 'כותרות'. בלשונית
/// 'כותרות' המבנה היחיד הזה הוצג כצומת-שורש בשם 'כותרות', ורמה 1 של המשתמש
/// הופיעה רק בתוכו.
void main() {
  late Directory tempDir;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    tempDir = await Directory.systemTemp.createTemp('otzaria-8278-');
    AppPaths.debugOverrideDataRootPath(tempDir.path);
    await Settings.setValue<String>(
      SettingsRepository.keyDatabasesPath,
      tempDir.path,
    );
    await UserBooksDatabaseHolder.instance.close();
  });

  tearDown(() async {
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(null);
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  /// קולט את [csv] כקובץ הכותרות של הספר, באותה דרך שהייבוא עושה.
  Future<void> importHeadings(String csv) async {
    final parsed = UserImportParser.parseHeadings(csv, requireBook: false);
    expect(parsed.errors, isEmpty);
    final built = UserHeadingsBuilder.build(parsed.rows, _lines);
    expect(built.errors, isEmpty);

    final userDb = (await UserBooksDatabaseHolder.instance.repository).database;
    final raw = await userDb.database;
    raw.execute("INSERT INTO source (name) VALUES ('external')");
    raw.execute(
      'INSERT INTO book (categoryId, sourceId, title, filePath, fileType) '
      "VALUES (7, 1, '$_title', '$_filePath', 'txt')",
    );
    await UserContentRepository(
      userDb,
    ).replaceBookHeadings(
      raw.lastInsertRowId,
      built.structures,
      source: 'test',
    );
  }

  Future<void> pumpSidebar(WidgetTester tester) async {
    final book = TextBook(
      title: _title,
      filePath: _filePath,
      source: BookSource.user,
    );
    final bloc = StubTextBookBloc(
      TextBookLoaded(
        book: book,
        showLeftPane: true,
        content: _lines,
        fontSize: 18,
        showSplitView: false,
        activeCommentators: const [],
        commentatorGroups: const [],
        availableCommentators: const [],
        links: const [],
        visibleLinks: const [],
        linksByLine: const {},
        tableOfContents: const [],
        removeNikud: false,
        visibleIndices: const [0],
        selectedIndex: null,
        searchText: '',
      ),
    );
    addTearDown(bloc.close);
    final lines = LineScrollController();
    addTearDown(lines.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlocProvider<TextBookBloc>.value(
            value: bloc,
            child: SizedBox(
              width: 400,
              height: 800,
              child: AltTocSidebarView(
                book: book,
                closeLeftPaneCallback: () {},
                lines: lines,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  List<String> tileTitles(WidgetTester tester) => [
    for (final tile in tester.widgetList<NavTreeTile>(find.byType(NavTreeTile)))
      tile.title,
  ];

  testWidgets('קובץ בלי עמודת מבנה: רמה 1 של המשתמש היא הראשונה בעץ', (
    tester,
  ) async {
    await tester.runAsync(
      () => importHeadings(
        'רמה,כותרת,שורה\n'
        '1,חלק ראשון,1\n'
        '2,פרק א,2\n'
        '3,סעיף א,3\n'
        '1,חלק שני,5\n',
      ),
    );
    await tester.runAsync(() => pumpSidebar(tester));
    await tester.pumpAndSettle();

    final titles = tileTitles(tester);
    expect(titles, isNot(contains(UserImportParser.defaultHeadingStructure)));
    expect(titles.take(2), ['חלק ראשון', 'חלק שני']);
  });

  testWidgets('מבנה יחיד ששמו נכתב בקובץ נשאר שורש העץ', (tester) async {
    await tester.runAsync(
      () => importHeadings(
        'מבנה,רמה,כותרת,שורה\n'
        'פרקים,1,פרק ראשון,1\n'
        'פרקים,1,פרק שני,5\n',
      ),
    );
    await tester.runAsync(() => pumpSidebar(tester));
    await tester.pumpAndSettle();

    expect(tileTitles(tester), ['פרקים', 'פרק ראשון', 'פרק שני']);
  });

  // המשך ל-#8305: השם 'כותרות' שהמשתמש כתב בעמודת "מבנה" הוא שם שבחר, ולא
  // שם ברירת המחדל של קובץ בלי העמודה.
  testWidgets('מבנה יחיד ששמו "כותרות" נכתב בקובץ נשאר שורש העץ', (
    tester,
  ) async {
    await tester.runAsync(
      () => importHeadings(
        'מבנה,רמה,כותרת,שורה\n'
        'כותרות,1,פרק ראשון,1\n'
        'כותרות,1,פרק שני,5\n',
      ),
    );
    await tester.runAsync(() => pumpSidebar(tester));
    await tester.pumpAndSettle();

    expect(tileTitles(tester), ['כותרות', 'פרק ראשון', 'פרק שני']);
  });

  testWidgets('עמודת מבנה ריקה בכל השורות: רמה 1 היא הראשונה בעץ', (
    tester,
  ) async {
    await tester.runAsync(
      () => importHeadings(
        'מבנה,רמה,כותרת,שורה\n'
        ',1,פרק ראשון,1\n'
        ',1,פרק שני,5\n',
      ),
    );
    await tester.runAsync(() => pumpSidebar(tester));
    await tester.pumpAndSettle();

    expect(tileTitles(tester).take(2), ['פרק ראשון', 'פרק שני']);
  });
}
