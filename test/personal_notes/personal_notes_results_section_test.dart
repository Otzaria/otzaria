import 'dart:async';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/bookmarks/models/bookmark.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/sqlite/sqlite3_api.dart' show sqlite3;
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/search/personal_notes_search.dart';
import 'package:otzaria/personal_notes/services/personal_notes_service.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_editor_dialog.dart';
import 'package:otzaria/personal_notes/widgets/personal_note_view_dialog.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_query_snapshot.dart';
import 'package:otzaria/search/view/full_text_settings_widgets.dart';
import 'package:otzaria/search/view/personal_notes_results_section.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:path/path.dart' as p;

import '../support/golden_fonts.dart';
import '../test_helpers/memory_cache_provider.dart';

class _LibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

class _TabsBloc extends MockBloc<TabsEvent, TabsState> implements TabsBloc {
  final events = <TabsEvent>[];

  @override
  void add(TabsEvent event) => events.add(event);
}

class _HistoryBloc extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc {}

class _NavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {
  final events = <NavigationEvent>[];

  @override
  void add(NavigationEvent event) => events.add(event);
}

class _Repository extends PersonalNotesRepository {
  final reconciledBooks = <String>[];
  String bookContent = 'לפני מילה אחרי';
  Completer<void>? blockFirstQuery;
  Completer<void>? blockQueries;
  Completer<void>? blockLookup;
  int queryPreparations = 0;
  int lookups = 0;

  @override
  PersonalNotesSearch createSearch() => PersonalNotesSearch(
    initializeNormalizer: () async {
      if (++queryPreparations == 1) await blockFirstQuery?.future;
      await blockQueries?.future;
    },
  );

  @override
  Future<PersonalNote?> loadStoredNote(String noteId) async {
    lookups++;
    await blockLookup?.future;
    return super.loadStoredNote(noteId);
  }

  @override
  Future<List<PersonalNote>> loadNotes(String bookId, {int? categoryId}) {
    reconciledBooks.add(bookId);
    return PersonalNotesService().loadNotes(
      bookId: bookId,
      bookContent: bookContent,
    );
  }
}

PersonalNote _note(
  String id,
  String text, {
  String book = PersonalNote.generalBookId,
}) => PersonalNote(
  id: id,
  bookId: book,
  lineNumber: null,
  lastKnownLineNumber: null,
  status: PersonalNoteStatus.book,
  content: text,
  contentPlain: text,
  contentFormat: PersonalNoteContentFormat.plain,
  createdAt: DateTime.utc(2025),
  updatedAt: DateTime.utc(2026),
);

SearchQuerySnapshot _input(String query) => SearchQuerySnapshot(
  query: query,
  configuration: const SearchConfiguration(searchMode: SearchMode.exact),
);

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  final watch = Stopwatch()..start();
  while (!ready()) {
    if (watch.elapsed > const Duration(seconds: 20)) {
      fail('Notes UI did not settle');
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  await tester.pump();
}

Finder _card(String id) => find.byKey(ValueKey('personal-note-result-$id'));
Finder _tapTarget(String id) =>
    find.descendant(of: _card(id), matching: find.byType(InkWell));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = PersonalNotesDatabase.instance;
  late Directory root;
  late ValueNotifier<SearchQuerySnapshot?> input;
  late ValueNotifier<bool> foreground;
  late ValueNotifier<PersonalNotesSearchCount?> notesCount;
  late SettingsBloc settings;
  late _Repository repository;
  late _TabsBloc tabs;
  late _NavigationBloc navigation;
  late bool previousHitTestPolicy;

  setUpAll(() async {
    await loadGoldenFonts();
    previousHitTestPolicy = WidgetController.hitTestWarningShouldBeFatal;
    WidgetController.hitTestWarningShouldBeFatal = true;
  });
  tearDownAll(
    () => WidgetController.hitTestWarningShouldBeFatal = previousHitTestPolicy,
  );

  setUp(() async {
    expect(
      AppPaths.debugProfileDataRootPath,
      startsWith(p.join(Directory.systemTemp.path, 'otzaria_test_data_')),
    );
    await database.close();
    await Settings.init(cacheProvider: MemoryCacheProvider());
    root = await Directory.systemTemp.createTemp('notes_results_ui_');
    AppPaths.debugOverrideDataRootPath(root.path);
    final databases = p.join(root.path, 'databases');
    await Settings.setValue(SettingsRepository.keyDatabasesPath, databases);
    await Settings.setValue(
      SettingsRepository.keyLibraryPath,
      p.join(root.path, 'library'),
    );
    expect(await AppPaths.getDataRootPath(), root.path);
    expect(await AppPaths.getDatabasesPath(), databases);
    expect(
      await AppPaths.resolveNotesDbPath('personal_notes.db'),
      p.join(databases, 'personal_notes.db'),
    );
    await database.database;
    repository = _Repository();
  });

  tearDown(() async {
    await database.close();
    AppPaths.debugOverrideDataRootPath(null);
    await Settings.setValue(SettingsRepository.keyDatabasesPath, '');
    await root.delete(recursive: true);
  });

  Future<void> mount(
    WidgetTester tester, {
    String query = 'תורה',
    SearchQuerySnapshot? second,
    List<Book>? sourceBooks,
    List<Bookmark> historyEntries = const [],
    bool initiallyForeground = true,
    void Function(PersonalNotesSearchCount?)? onCountChanged,
  }) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    input = ValueNotifier(_input(query));
    foreground = ValueNotifier(initiallyForeground);
    notesCount = ValueNotifier(null);
    final publishCount =
        onCountChanged ??
        (PersonalNotesSearchCount? count) => notesCount.value = count;
    final settingsRepository = SettingsRepository();
    settings = SettingsBloc(repository: settingsRepository);
    final bloc = _LibraryBloc();
    tabs = _TabsBloc();
    navigation = _NavigationBloc();
    final history = _HistoryBloc();
    whenListen(
      tabs,
      const Stream<TabsState>.empty(),
      initialState: const TabsState(tabs: [], currentTabIndex: 0),
    );
    whenListen(
      navigation,
      const Stream<NavigationState>.empty(),
      initialState: const NavigationState(currentScreen: Screen.search),
    );
    whenListen(
      history,
      const Stream<HistoryState>.empty(),
      initialState: HistoryLoaded(historyEntries),
    );
    final category = Category(
      title: 'מדף',
      description: '',
      shortDescription: '',
      order: 0,
      books: [],
      subCategories: [],
      parent: null,
    );
    final library = Library(categories: [category]);
    category.parent = library;
    category.books =
        sourceBooks ?? [TextBook(title: 'ספר א', category: category)];
    whenListen(
      bloc,
      const Stream<LibraryState>.empty(),
      initialState: LibraryState(library: library),
    );
    addTearDown(() async {
      if (repository.blockFirstQuery case final gate? when !gate.isCompleted) {
        gate.complete();
      }
      if (repository.blockQueries case final gate? when !gate.isCompleted) {
        gate.complete();
      }
      if (repository.blockLookup case final gate? when !gate.isCompleted) {
        gate.complete();
      }
      UiSnack.hide();
      await tester.pumpWidget(const SizedBox.shrink());
      var closed = false;
      final close = database.close().whenComplete(() => closed = true);
      await _until(tester, () => closed);
      await close;
      await settings.close();
      await bloc.close();
      for (final event in tabs.events.whereType<OpenOrFocusTab>()) {
        event.tab.dispose();
      }
      await tabs.close();
      await history.close();
      await navigation.close();
      input.dispose();
      foreground.dispose();
      notesCount.dispose();
    });
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<LibraryBloc>.value(value: bloc),
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<HistoryBloc>.value(value: history),
          BlocProvider<NavigationBloc>.value(value: navigation),
        ],
        child: RepositoryProvider<SettingsRepository>.value(
          value: settingsRepository,
          child: MaterialApp(
            navigatorKey: navigatorKey,
            locale: const Locale('he', 'IL'),
            supportedLocales: const [Locale('he', 'IL')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            builder: (context, child) => Directionality(
              textDirection: TextDirection.rtl,
              child: MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(1.3)),
                child: child!,
              ),
            ),
            home: Scaffold(
              body: Column(
                children: [
                  const PersonalNotesResultsControl(),
                  Expanded(
                    child: Row(
                      children: [
                        Expanded(
                          child: ValueListenableBuilder<bool>(
                            valueListenable: foreground,
                            builder: (context, visible, child) =>
                                TickerMode(enabled: visible, child: child!),
                            child: ValueListenableBuilder<SearchQuerySnapshot?>(
                              valueListenable: input,
                              builder: (context, snapshot, _) =>
                                  BlocBuilder<SettingsBloc, SettingsState>(
                                    builder: (context, state) =>
                                        CustomScrollView(
                                          key: const ValueKey('notes-scroll'),
                                          slivers: [
                                            if (state
                                                    .showPersonalNotesInSearch &&
                                                snapshot != null)
                                              PersonalNotesResultsSection(
                                                key: const ValueKey(
                                                  'section-a',
                                                ),
                                                snapshot: snapshot,
                                                repository: repository,
                                                onCountChanged: publishCount,
                                              ),
                                          ],
                                        ),
                                  ),
                            ),
                          ),
                        ),
                        if (second != null)
                          Expanded(
                            child: CustomScrollView(
                              slivers: [
                                PersonalNotesResultsSection(
                                  key: const ValueKey('section-b'),
                                  snapshot: second,
                                  repository: repository,
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets(
    'paging keeps distinct note IDs and does not resolve book content',
    (tester) async {
      await database.batchInsertNotes([
        for (var i = 0; i < 7; i++)
          _note('same-book-$i', 'תורה הערה $i', book: 'ספר א'),
      ]);
      await mount(tester);
      await _until(
        tester,
        () => notesCount.value?.total == 7,
      );
      expect(_card('same-book-0'), findsOneWidget);
      expect(_card('same-book-5'), findsNothing);
      expect(repository.reconciledBooks, isEmpty);
      final more = find.byKey(const ValueKey('personal-notes-search-more'));
      await tester.ensureVisible(more);
      await tester.tap(more);
      await _until(tester, () => _card('same-book-6').evaluate().isNotEmpty);
      expect(notesCount.value?.total, 7);
      expect(repository.reconciledBooks, isEmpty);

      final reads = repository.queryPreparations;
      await tester.ensureVisible(_tapTarget('same-book-6'));
      await tester.tap(_tapTarget('same-book-6'));
      await _until(
        tester,
        () => find.byType(PersonalNoteViewDialog).evaluate().isNotEmpty,
      );
      await tester.tap(find.text('סגור'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(repository.reconciledBooks, ['ספר א']);
      expect(repository.queryPreparations, reads);
      expect(_card('same-book-6'), findsOneWidget);
    },
  );

  testWidgets('view action resolves a moved anchor before opening the dialog', (
    tester,
  ) async {
    final note = await PersonalNotesService().createNote(
      bookId: 'ספר א',
      bookContent: 'לפני מילה אחרי',
      lineNumber: 1,
      selectedText: 'מילה',
      content: 'תורה מעוגנת',
      contentPlain: 'תורה מעוגנת',
      contentFormat: PersonalNoteContentFormat.plain,
    );
    repository.bookContent = 'הקדמה\nפתיחה\nלפני מילה אחרי';
    await mount(tester);
    await _until(tester, () => _card(note.id).evaluate().isNotEmpty);
    expect(repository.reconciledBooks, isEmpty);
    expect(find.byType(PersonalNoteViewDialog), findsNothing);
    await tester.tap(_tapTarget(note.id));
    await _until(
      tester,
      () => find.byType(PersonalNoteViewDialog).evaluate().isNotEmpty,
    );
    expect(
      tester
          .widget<PersonalNoteViewDialog>(find.byType(PersonalNoteViewDialog))
          .note
          .lineNumber,
      3,
    );
    expect(
      (await tester.runAsync(() => database.getNote(note.id)))!.lineNumber,
      3,
    );
    expect(repository.reconciledBooks, ['ספר א']);
    await _until(tester, () => repository.queryPreparations == 2);
  });

  testWidgets(
    'general note editor receives every linkable note and save refreshes results',
    (tester) async {
      await database.batchInsertNotes([
        _note('general', 'תורה כללית').copyWith(tags: ['נושא מקורי']),
        _note('missing', 'מקור חסר', book: 'ספר שנמחק'),
        for (var i = 0; i < 75; i++) _note('link-$i', 'הערה לקישור $i'),
      ]);
      await mount(tester);
      await _until(tester, () => _card('general').evaluate().isNotEmpty);
      await tester.tap(_tapTarget('general'));
      await _until(
        tester,
        () => find.byType(PersonalNoteViewDialog).evaluate().isNotEmpty,
      );
      expect(find.text('פתח בספר'), findsNothing);
      await tester.tap(find.text('עריכה'));
      await _until(
        tester,
        () => find.byType(PersonalNoteEditorDialog).evaluate().isNotEmpty,
      );
      final editor = tester.widget<PersonalNoteEditorDialog>(
        find.byType(PersonalNoteEditorDialog),
      );
      expect(editor.linkableNotes, hasLength(77));
      expect(editor.initialTags, ['נושא מקורי']);
      expect(
        editor.linkableNotes.map((note) => note.id),
        containsAll(['missing', 'link-74']),
      );
      await tester.runAsync(() async {
        final current = (await database.getNote('general'))!;
        await database.updateNote(current.copyWith(tags: ['נושא מעודכן']));
      });
      final controller = tester
          .widget<quill.QuillEditor>(find.byType(quill.QuillEditor))
          .controller;
      controller.replaceText(
        0,
        controller.document.length - 1,
        'הלכה חדשה',
        const TextSelection.collapsed(offset: 9),
      );
      await tester.pump();
      await tester.tap(find.text('שמור'));
      try {
        await _until(tester, () {
          final errors = find.textContaining('שגיאה בשמירת ההערה:');
          if (errors.evaluate().isNotEmpty) {
            fail(tester.widget<Text>(errors.first).data!);
          }
          return find.byType(PersonalNoteEditorDialog).evaluate().isEmpty &&
              notesCount.value?.total == 0;
        });
      } catch (_) {
        final stored = await tester.runAsync(() => database.getNote('general'));
        debugPrint(
          'Save diagnostic: stored=${stored?.contentPlain}, '
          'editor=${find.byType(PersonalNoteEditorDialog).evaluate().length}, '
          'texts=${tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).whereType<String>().toList()}',
        );
        rethrow;
      }
      expect(
        (await tester.runAsync(() => database.getNote('general')))!.contentPlain
            .trim(),
        'הלכה חדשה',
      );
      expect(
        (await tester.runAsync(() => database.getNote('general')))!.tags,
        ['נושא מעודכן'],
      );
      UiSnack.hide();
      await tester.pump();
    },
  );

  testWidgets('missing source remains viewable in unfiltered results', (
    tester,
  ) async {
    await database.insertNote(
      _note('missing', 'תורה בלי מקור', book: 'ספר שנמחק'),
    );
    await mount(tester);
    await _until(tester, () => _card('missing').evaluate().isNotEmpty);
    expect(find.textContaining('המקור אינו זמין'), findsOneWidget);
    await tester.tap(_tapTarget('missing'));
    await _until(
      tester,
      () => find.byType(PersonalNoteViewDialog).evaluate().isNotEmpty,
    );
    expect(
      tester
          .widget<PersonalNoteViewDialog>(find.byType(PersonalNoteViewDialog))
          .note
          .id,
      'missing',
    );
    expect(repository.reconciledBooks, isEmpty);
  });

  testWidgets(
    'visible results react to delete and batch import notifications',
    (tester) async {
      await database.insertNote(_note('first', 'תורה ראשונה'));
      await mount(tester);
      await _until(tester, () => _card('first').evaluate().isNotEmpty);
      await tester.runAsync(() => database.deleteNote('first'));
      await _until(
        tester,
        () => notesCount.value?.total == 0,
      );
      await tester.runAsync(
        () => database.batchInsertNotes([
          _note('import-a', 'תורה א'),
          _note('import-b', 'תורה ב'),
        ]),
      );
      await _until(
        tester,
        () => notesCount.value?.total == 2,
      );
      expect(_card('import-a'), findsOneWidget);
      expect(_card('import-b'), findsOneWidget);
    },
  );

  testWidgets(
    'visibility preference persists and hidden results do not read changes',
    (tester) async {
      await database.insertNote(_note('first', 'תורה'));
      await mount(tester);
      await _until(tester, () => _card('first').evaluate().isNotEmpty);
      await tester.tap(
        find.byKey(const ValueKey('personal-notes-search-toggle')),
      );
      await _until(tester, () => !settings.state.showPersonalNotesInSearch);
      expect(find.byType(PersonalNotesResultsSection), findsNothing);
      expect(
        SettingsRepository().readSettings()['showPersonalNotesInSearch'],
        isFalse,
      );
      final prepared = repository.queryPreparations;
      await tester.runAsync(() => database.insertNote(_note('second', 'תורה')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.queryPreparations, prepared);
      await tester.tap(
        find.byKey(const ValueKey('personal-notes-search-toggle')),
      );
      await _until(
        tester,
        () => notesCount.value?.total == 2,
      );
      expect(
        SettingsRepository().readSettings()['showPersonalNotesInSearch'],
        isTrue,
      );
    },
  );

  testWidgets('replacing a query prevents a late note dialog from opening', (
    tester,
  ) async {
    await database.batchInsertNotes([
      _note('old', 'תורה'),
      _note('new', 'הלכה'),
    ]);
    await mount(tester);
    await _until(tester, () => _card('old').evaluate().isNotEmpty);
    final gate = repository.blockLookup = Completer<void>();
    await tester.tap(_tapTarget('old'));
    await _until(tester, () => repository.lookups == 1);
    input.value = _input('הלכה');
    await tester.pump();
    gate.complete();
    await _until(tester, () => _card('new').evaluate().isNotEmpty);
    expect(find.byType(PersonalNoteViewDialog), findsNothing);
  });

  testWidgets('filtered notes publish the global count after one search read', (
    tester,
  ) async {
    await database.batchInsertNotes([
      _note('book', 'תורה', book: 'ספר א'),
      _note('general', 'תורה'),
    ]);
    await mount(tester);
    await _until(tester, () => _card('general').evaluate().isNotEmpty);
    final readsBeforeFiltering = repository.queryPreparations;

    input.value = SearchQuerySnapshot(
      query: 'תורה',
      configuration: const SearchConfiguration(
        searchMode: SearchMode.exact,
        currentFacets: ['/מדף'],
      ),
    );
    await tester.pump();
    await _until(
      tester,
      () =>
          _card('book').evaluate().isNotEmpty &&
          _card('general').evaluate().isEmpty,
    );

    expect(notesCount.value?.total, 2);
    expect(repository.queryPreparations, readsBeforeFiltering + 1);
  });

  testWidgets('hiding then showing notes discards the waiting query', (
    tester,
  ) async {
    await database.batchInsertNotes([
      _note('old', 'תורה'),
      _note('new', 'הלכה'),
    ]);
    final release = repository.blockFirstQuery = Completer<void>();
    await mount(tester);
    await _until(tester, () => repository.queryPreparations == 1);
    final toggle = find.byKey(const ValueKey('personal-notes-search-toggle'));

    await tester.tap(toggle);
    await _until(tester, () => !settings.state.showPersonalNotesInSearch);
    expect(find.byType(PersonalNotesResultsSection), findsNothing);
    input.value = _input('הלכה');
    await tester.pump();
    expect(repository.queryPreparations, 1);

    await tester.tap(toggle);
    await _until(tester, () => _card('new').evaluate().isNotEmpty);
    release.complete();
    await tester.pump(const Duration(milliseconds: 150));
    expect(_card('new'), findsOneWidget);
    expect(_card('old'), findsNothing);
    expect(repository.queryPreparations, 2);
  });

  testWidgets('closing one waiting section does not cancel another section', (
    tester,
  ) async {
    await database.batchInsertNotes([_note('a', 'תורה'), _note('b', 'הלכה')]);
    repository.blockFirstQuery = Completer<void>();
    await mount(tester, second: _input('הלכה'));
    await _until(tester, () => _card('b').evaluate().isNotEmpty);
    expect(_card('a'), findsNothing);
    input.value = null;
    await tester.pump();
    repository.blockFirstQuery!.complete();
    repository.blockFirstQuery = null;
    await tester.pump(const Duration(milliseconds: 100));
    expect(_card('b'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a late note count does not write to a disposed search tab', (
    tester,
  ) async {
    await database.insertNote(_note('found', 'תורה'));
    final tab = SearchingTab('חיפוש', 'תורה');
    final release = repository.blockFirstQuery = Completer<void>();
    try {
      await mount(tester, onCountChanged: tab.publishPersonalNotesCount);
      await _until(tester, () => repository.queryPreparations == 1);
    } finally {
      tab.dispose();
    }
    expect(tab.searchBloc.isClosed, isTrue);
    expect(
      find.byKey(const ValueKey('section-a'), skipOffstage: false),
      findsOneWidget,
    );

    release.complete();
    Object? error;
    await _until(tester, () {
      error ??= tester.takeException();
      return error != null || _card('found').evaluate().isNotEmpty;
    });

    expect(error, isNull);
    expect(tab.personalNotesCount.value, isNull);
  });

  testWidgets('notes refresh once when a background tab becomes visible', (
    tester,
  ) async {
    await database.insertNote(_note('first', 'תורה'));
    await mount(tester, second: _input('תורה'));
    final firstSection = find.byKey(const ValueKey('section-a'));
    Finder inFirst(Finder child) =>
        find.descendant(of: firstSection, matching: child);
    await _until(tester, () => _card('first').evaluate().length == 2);
    final reads = repository.queryPreparations;

    foreground.value = false;
    await tester.pump();
    for (final (index, id) in ['second', 'third'].indexed) {
      await tester.runAsync(() => database.insertNote(_note(id, 'תורה')));
      await tester.pump(const Duration(milliseconds: 180));
      await _until(tester, () => _card(id).evaluate().isNotEmpty);
      expect(repository.queryPreparations, reads + index + 1);
      expect(inFirst(_card(id)), findsNothing);
    }

    foreground.value = true;
    await _until(tester, () => inFirst(_card('third')).evaluate().isNotEmpty);
    expect(repository.queryPreparations, reads + 3);

    foreground.value = false;
    await tester.pump();
    final path = p.join(root.path, 'databases', 'personal_notes.db');
    final external = sqlite3.open(path);
    try {
      external.execute('DELETE FROM personal_notes WHERE id = ?', ['third']);
    } finally {
      external.close();
    }
    await tester.pump(const Duration(milliseconds: 200));
    expect(repository.queryPreparations, reads + 3);
    foreground.value = true;
    await _until(
      tester,
      () => notesCount.value?.total == 2,
    );
    expect(inFirst(_card('third')), findsNothing);
    expect(repository.queryPreparations, reads + 4);
  });

  testWidgets('a background tab can cancel and dispose a waiting query', (
    tester,
  ) async {
    await database.insertNote(_note('old', 'תורה'));
    final release = repository.blockFirstQuery = Completer<void>();
    await mount(tester, initiallyForeground: false);
    await tester.pump(const Duration(milliseconds: 160));
    expect(repository.queryPreparations, 0);

    foreground.value = true;
    await _until(tester, () => repository.queryPreparations == 1);
    foreground.value = false;
    await tester.pump();
    input.value = _input('הלכה');
    await tester.pump();
    release.complete();
    await tester.pump(const Duration(milliseconds: 160));
    expect(_card('old'), findsNothing);
    expect(notesCount.value, isNull);
    expect(repository.queryPreparations, 1);

    input.value = null;
    await tester.pump();
    await tester.runAsync(() => database.insertNote(_note('new', 'הלכה')));
    await tester.pump(const Duration(milliseconds: 160));
    expect(find.byType(PersonalNotesResultsSection), findsNothing);
    expect(repository.queryPreparations, 1);
  });

  testWidgets(
    'action review: editor survives the anchor refresh replacing its card',
    (tester) async {
      final note = await PersonalNotesService().createNote(
        bookId: 'ספר א',
        bookContent: 'לפני מילה אחרי',
        lineNumber: 1,
        selectedText: 'מילה',
        content: 'תורה מעוגנת',
        contentPlain: 'תורה מעוגנת',
        contentFormat: PersonalNoteContentFormat.plain,
      );
      repository.bookContent = 'הקדמה\nפתיחה\nלפני מילה אחרי';
      await mount(tester);
      await _until(tester, () => _card(note.id).evaluate().isNotEmpty);
      final oldCard = tester.element(_card(note.id));
      final gate = repository.blockQueries = Completer<void>();
      await tester.tap(_tapTarget(note.id));
      await _until(
        tester,
        () => find.byType(PersonalNoteViewDialog).evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 160));
      await _until(tester, () => repository.queryPreparations >= 2);
      expect(
        oldCard.mounted,
        isFalse,
        reason: 'The action must outlive the actual removed result element.',
      );
      gate.complete();
      await _until(tester, () => _card(note.id).evaluate().isNotEmpty);
      expect(find.byType(PersonalNoteEditorDialog), findsNothing);
      await tester.tap(find.text('עריכה'));
      await _until(
        tester,
        () => find.byType(PersonalNoteEditorDialog).evaluate().isNotEmpty,
      );
      expect(
        tester
            .widget<PersonalNoteEditorDialog>(
              find.byType(PersonalNoteEditorDialog),
            )
            .draftNoteId,
        note.id,
      );
      expect(
        (await tester.runAsync(() => database.getNote(note.id)))!.lineNumber,
        3,
      );
      await tester.tap(find.text('ביטול'));
      await _until(
        tester,
        () => find.byType(PersonalNoteEditorDialog).evaluate().isEmpty,
      );
    },
  );

  testWidgets(
    'action review: an obsolete dialog cannot restart editing after a new query',
    (tester) async {
      await database.batchInsertNotes([
        _note('old', 'תורה'),
        _note('new', 'הלכה'),
      ]);
      await mount(tester);
      await _until(tester, () => _card('old').evaluate().isNotEmpty);
      await tester.tap(_tapTarget('old'));
      await _until(
        tester,
        () => find.byType(PersonalNoteViewDialog).evaluate().isNotEmpty,
      );
      input.value = _input('הלכה');
      await tester.pump();
      await _until(tester, () => _card('new').evaluate().isNotEmpty);
      final before = repository.lookups;
      await tester.tap(find.text('עריכה'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        repository.lookups,
        before,
        reason:
            'An obsolete callback must not begin another action generation.',
      );
      expect(find.byType(PersonalNoteEditorDialog), findsNothing);
    },
  );

  testWidgets(
    'action review: an obsolete dialog cannot restart opening a book',
    (tester) async {
      final note = await PersonalNotesService().createNote(
        bookId: 'ספר א',
        bookContent: 'לפני מילה אחרי',
        lineNumber: 1,
        selectedText: 'מילה',
        content: 'תורה',
        contentPlain: 'תורה',
        contentFormat: PersonalNoteContentFormat.plain,
      );
      await database.insertNote(_note('new', 'הלכה'));
      await mount(tester);
      await _until(tester, () => _card(note.id).evaluate().isNotEmpty);
      await tester.tap(_tapTarget(note.id));
      await _until(
        tester,
        () => find.byType(PersonalNoteViewDialog).evaluate().isNotEmpty,
      );
      input.value = _input('הלכה');
      await tester.pump();
      await _until(tester, () => _card('new').evaluate().isNotEmpty);
      final before = repository.lookups;
      await tester.tap(find.text('פתח בספר'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        repository.lookups,
        before,
        reason: 'The original dialog generation is no longer active.',
      );
      expect(tabs.events, isEmpty);
      expect(navigation.events, isEmpty);
    },
  );

  testWidgets(
    'book action opens the resolved text line with existing history choices',
    (tester) async {
      final book = TextBook(title: 'ספר א');
      final note = await PersonalNotesService().createNote(
        bookId: personalNotesBookKey(book),
        bookContent: 'לפני מילה אחרי',
        lineNumber: 1,
        selectedText: 'מילה',
        content: 'תורה',
        contentPlain: 'תורה',
        contentFormat: PersonalNoteContentFormat.plain,
      );
      repository.bookContent = 'הקדמה\nפתיחה\nלפני מילה אחרי';
      await mount(
        tester,
        sourceBooks: [book],
        historyEntries: [
          Bookmark(
            ref: 'מקום קודם',
            book: book,
            index: 20,
            commentatorsToShow: ['פירוש'],
            historySlot: 'existing-place',
          ),
        ],
      );
      await _until(tester, () => _card(note.id).evaluate().isNotEmpty);
      await tester.tap(_tapTarget(note.id));
      await _until(
        tester,
        () => find.byType(PersonalNoteViewDialog).evaluate().isNotEmpty,
      );
      await tester.tap(find.text('פתח בספר'));
      await _until(
        tester,
        () => tabs.events.whereType<OpenOrFocusTab>().isNotEmpty,
      );
      final event = tabs.events.single as OpenOrFocusTab;
      final opened = event.tab as TextBookTab;
      expect(opened.book, same(book));
      expect(opened.index, 2);
      expect(opened.linkSelectedLine, 2);
      expect(opened.commentators, ['פירוש']);
      expect(opened.historySlot, 'existing-place');
      expect(event.navigateToPositionIfReused, isTrue);
      expect(navigation.events, [const NavigateToScreen(Screen.reading)]);
    },
  );

  testWidgets('book action preserves the PDF page and physical note anchor', (
    tester,
  ) async {
    final book = PdfBook(
      title: 'מקור סרוק',
      path: p.join(root.path, 'fixture.pdf'),
    );
    final anchor = PdfNoteAnchor(
      pageNumber: 7,
      x: .2,
      y: .8,
      documentId: pdfPersonalNoteDocumentId(book),
    );
    final note = await PersonalNotesService().createNote(
      bookId: personalNotesBookKey(book),
      bookContent: '',
      lineNumber: 7,
      pdfAnchor: anchor,
      content: 'תורה',
      contentPlain: 'תורה',
      contentFormat: PersonalNoteContentFormat.plain,
    );
    await mount(tester, sourceBooks: [book]);
    await _until(tester, () => _card(note.id).evaluate().isNotEmpty);
    await tester.tap(_tapTarget(note.id));
    await _until(
      tester,
      () => find.byType(PersonalNoteViewDialog).evaluate().isNotEmpty,
    );
    expect(find.textContaining('המקור אינו זמין'), findsNothing);
    await tester.tap(find.text('פתח בספר'));
    await _until(
      tester,
      () => tabs.events.whereType<OpenOrFocusTab>().isNotEmpty,
    );
    final event = tabs.events.single as OpenOrFocusTab;
    final opened = event.tab as PdfBookTab;
    expect(opened.book, same(book));
    expect(opened.pageNumber, 7);
    expect(opened.requiresStableLayout, isTrue);
    expect(opened.takePersonalNoteNavigationRequest(), anchor);
    expect(event.navigateToPositionIfReused, isTrue);
  });

  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
    testWidgets('note result exposes a button and opens with ${key.keyLabel}', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      try {
        await database.insertNote(_note('keyboard', 'תורה'));
        await mount(tester);
        await _until(tester, () => _card('keyboard').evaluate().isNotEmpty);
        expect(
          tester
              .getSemantics(
                find.byKey(const ValueKey('personal-note-action-keyboard')),
              )
              .flagsCollection
              .isButton,
          isTrue,
        );
        final title = find.descendant(
          of: _card('keyboard'),
          matching: find.text('הערה כללית'),
        );
        final focus = Focus.of(tester.element(title));
        focus.requestFocus();
        await tester.pump();
        expect(focus.hasFocus, isTrue);
        expect(find.byType(PersonalNoteViewDialog), findsNothing);
        await tester.sendKeyEvent(key);
        await _until(
          tester,
          () => find.byType(PersonalNoteViewDialog).evaluate().isNotEmpty,
        );
        expect(
          tester
              .widget<PersonalNoteViewDialog>(
                find.byType(PersonalNoteViewDialog),
              )
              .note
              .id,
          'keyboard',
        );
      } finally {
        semantics.dispose();
      }
    });
  }
}
