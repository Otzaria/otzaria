import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/plugins/repository/plugin_correction_draft_repository.dart';
import 'package:otzaria/plugins/services/plugin_correction_session_service.dart';
import 'package:otzaria/plugins/view/plugin_correction_paragraph.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/user_content_import/repository/user_content_repository.dart';
import 'package:otzaria/user_content_import/services/user_headings_builder.dart';

import '../../../test_helpers/activate_correction_paragraph.dart';
import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';

/// כמו תחילת ספר שמות ב-v44: שם הספר, כותרת פרק, פסוק — וכותרת הנושא מעוגנת
/// בפסוק ומוזרקת מעל כותרת הפרק.
const _content = [
  '<h1>ספר</h1>',
  '<h2>פרק א</h2>',
  '(א) ואלה שמות בני ישראל',
  '(ב) ראובן שמעון לוי ויהודה',
  '<h2>פרק ב</h2>',
  '(א) וילך איש מבית לוי',
];

class _TestTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TestTextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }

  @override
  final TextBookRepository repository = _Repository();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repository implements TextBookRepository {
  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => const [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    tempDir = await Directory.systemTemp.createTemp('otzaria_heading_gap');
    AppPaths.debugOverrideDataRootPath(tempDir.path);
    final db = MyDatabase.withPath(await AppPaths.resolveUserBooksDbPath());
    final raw = await db.database;
    raw.execute("INSERT INTO source (name) VALUES ('external')");
    raw.execute(
      'INSERT INTO book (categoryId, sourceId, title, filePath, fileType) '
      "VALUES (7, 1, 'ספר', '/books/ספר.txt', 'txt')",
    );
    await UserContentRepository(db).replaceBookHeadings(raw.lastInsertRowId, [
      const UserAltTocStructureData(
        key: 'Topic',
        heTitle: 'נושאים',
        entries: [
          UserAltTocEntryData(
            level: 1,
            text: 'פרשת שמות',
            lineIndex: 2,
            parentIndex: null,
            hasChildren: false,
            isLastChild: true,
          ),
        ],
      ),
    ], source: 'test');
    db.close();
    await UserBooksDatabaseHolder.instance.repository;
  });

  tearDown(() async {
    await UserBooksDatabaseHolder.instance.close();
    AppPaths.debugOverrideDataRootPath(null);
    await tempDir.delete(recursive: true);
  });

  Future<TextBookTab> pumpBook(WidgetTester tester) async {
    final book = TextBook(
      title: 'ספר',
      categoryId: 7,
      filePath: '/books/ספר.txt',
      source: BookSource.user,
    );
    final textBookBloc = _TestTextBookBloc(
      TextBookLoaded(
        book: book,
        showLeftPane: false,
        content: _content,
        fontSize: 18,
        showSplitView: false,
        showPageShapeView: false,
        activeCommentators: const [],
        commentatorGroups: const [],
        availableCommentators: const [],
        links: const [],
        visibleLinks: const [],
        linksByLine: const {},
        tableOfContents: const [],
        removeNikud: false,
        visibleIndices: const [0],
        selectedIndices: const {},
        searchText: '',
      ),
    );
    final personalNotesBloc = StubPersonalNotesBloc(
      const PersonalNotesState.initial(),
    );
    final settingsBloc = StubSettingsBloc(SettingsState.initial());
    final tab = TextBookTab(book: book, index: 0);
    addTearDown(textBookBloc.close);
    addTearDown(personalNotesBloc.close);
    addTearDown(settingsBloc.close);
    addTearDown(tab.dispose);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('he', 'IL'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('he', 'IL')],
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: textBookBloc),
            BlocProvider<PersonalNotesBloc>.value(value: personalNotesBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
          ],
          child: Scaffold(
            body: CombinedView(
              data: _content,
              openBookCallback: (_) {},
              openLeftPaneTab: (_, {searchText}) {},
              textSize: 18,
              showCommentaryAsExpansionTiles: false,
              tab: tab,
              onSelectedTextChanged: (_, _, _) {},
            ),
          ),
        ),
      ),
    );
    // טעינת הכותרות קוראת את user_books.db — I/O אמיתי.
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    return tab;
  }

  Rect rectOf(WidgetTester tester, String text) {
    final paragraph = tester.allRenderObjects
        .whereType<RenderParagraph>()
        .singleWhere((p) => p.text.toPlainText().trim() == text);
    return paragraph.localToGlobal(Offset.zero) & paragraph.size;
  }

  testWidgets(
    'a book heading right under the injected heading is as close to it as '
    'the book title is (issue #8496)',
    (tester) async {
      await pumpBook(tester);
      final title = rectOf(tester, 'ספר');
      final parasha = rectOf(tester, 'פרשת שמות');
      final chapter = rectOf(tester, 'פרק א');
      expect(parasha.top, greaterThan(title.bottom));
      expect(chapter.top, greaterThan(parasha.bottom));
      final titleGap = parasha.top - title.bottom;
      // ב-dev: 20 פיקסלים (הרווח שלפני h2, 18, ועוד ריפוד השורה) מול 10.
      expect(chapter.top - parasha.bottom, closeTo(titleGap, 0.5));
    },
  );

  testWidgets('a heading after text keeps its space above', (tester) async {
    await pumpBook(tester);
    final verse = rectOf(tester, '(ב) ראובן שמעון לוי ויהודה');
    final chapter = rectOf(tester, 'פרק ב');
    // ריפוד שתי השורות (2 + 2) ועוד הרווח שלפני h2 (18).
    expect(chapter.top - verse.bottom, closeTo(22, 0.5));
  });

  testWidgets('editing the chapter heading keeps the first verse in place', (
    tester,
  ) async {
    final tab = await pumpBook(tester);
    final db = sqlite3.openInMemory();
    final service = PluginCorrectionSessionService.instance
      ..draftRepository = PluginCorrectionDraftRepository.direct(db);
    addTearDown(db.close);
    const owner = 'heading-gap';
    final session = (await tester.runAsync(
      () => service.begin(
        owner: owner,
        tabId: PluginCorrectionSessionService.tabIdFor(tab),
        bookId: tab.book.title,
        bookUid: 'id:1',
        libraryVersion: '1',
        loadSource: (index) async => _content[index],
      ),
    ))!;
    try {
      await tester.pumpAndSettle();
      const verse = '(א) ואלה שמות בני ישראל';
      final before = rectOf(tester, verse);
      await activateCorrectionParagraph(
        tester,
        find.byWidgetPredicate(
          (widget) =>
              widget is PluginCorrectionParagraph && widget.sectionIndex == 1,
        ),
      );
      expect(find.byType(EditableText), findsOneWidget);
      expect(rectOf(tester, verse).top, closeTo(before.top, 0.5));
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      await tester.runAsync(() => service.end(owner, session['sessionId'], 0));
    }
  });
}
