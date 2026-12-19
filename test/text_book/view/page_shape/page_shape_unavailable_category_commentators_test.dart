// בחירת מפרשים שנשמרה לקטגוריה מספר אחד לא "מוצמדת" בספר אחר
// שאין בו קישורים לאותם מפרשים (issue #7699).
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/page_shape_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_commentary_selection.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_navigation_bloc.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_tabs_bloc.dart';

const _content = ['שורה א', 'שורה ב'];
const _category = 'הלכה, שולחן ערוך';
const _orachChaim = 'שולחן ערוך אורח חיים';
const _evenHaezer = 'שולחן ערוך אבן העזר';
const _orachChaimChoice = {
  'left': 'מגן אברהם',
  'right': null,
  'bottom': 'ביאור הלכה',
  'bottomRight': 'משנה ברורה',
};
const _evenHaezerCommentators = ['חלקת מחוקק', 'בית שמואל', 'באר היטב'];
const _evenHaezerDefaults = {
  'left': 'חלקת מחוקק',
  'right': 'בית שמואל',
  'bottom': 'בית שמואל',
  'bottomRight': 'באר היטב',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    final root = Directory.systemTemp.createTempSync('page-shape-7699-');
    AppPaths.debugOverrideDataRootPath(root.path);
    addTearDown(() async {
      AppPaths.debugOverrideDataRootPath(null);
      await root.delete(recursive: true);
    });
    await Settings.init(cacheProvider: MemoryCacheProvider());
    LibraryProviderManager.instance.resetForTesting();
  });

  tearDown(LibraryProviderManager.instance.resetForTesting);

  Finder viewerFor(String title) => find.byWidgetPredicate(
    (widget) =>
        widget is SimpleTextViewer &&
        !widget.isMainText &&
        widget.bookTitle == title,
  );

  // תרחיש אחד לקובץ: אתחול המסד שמתחיל בבדיקת צורת הדף נשאר תלוי באזור
  // הזמן שלה, ובדיקה נוספת בקובץ הייתה ממתינה לו לנצח.
  testWidgets('מפרשי או"ח שנשמרו לקטגוריה לא מוצגים באבן העזר; '
      'הטורים מקבלים את ברירת המחדל של הספר (issue #7699)', (tester) async {
    tester.view.physicalSize = const Size(2400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // ספרי המפרשים של או"ח קיימים בספרייה, רק אין להם קישורים לאבן העזר.
    final library = [
      ..._evenHaezerCommentators,
      ..._orachChaimChoice.values.whereType<String>(),
    ];
    final provider = _FakeLibraryProvider(library);
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {
        for (final title in library)
          BookCompositeKey.create(
            title: title,
            categoryId: 1,
            fileType: 'txt',
          ): provider,
      },
      providers: [provider],
    );

    // הבחירה באו"ח נשמרה לקטגוריה "שולחן ערוך".
    await PageShapeSettingsManager.saveConfiguration(
      _orachChaim,
      _orachChaimChoice,
      saveToCategory: _category,
      columnVisibility: const {
        'left': true,
        'right': false,
        'bottom': true,
        'bottomRight': true,
      },
    );

    final book = TextBook(title: _evenHaezer, heCategories: _category);
    final repository = _LinkRepository();
    final bloc = TextBookBloc(
      initialState: TextBookInitial.named(book, 0, false, const []),
      repository: repository,
    )..emit(_state(book, loaded: false));
    final settings = StubSettingsBloc(SettingsState.initial());
    final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
    final tab = TextBookTab(book: book, index: 0, blocOverride: bloc);
    final tabs = StubTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
    final openSettings = ValueNotifier<int>(0);
    addTearDown(openSettings.dispose);
    final navigation = StubNavigationBloc(
      const NavigationState(currentScreen: Screen.reading),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await bloc.close();
      await settings.close();
      await notes.close();
      await tabs.close();
      await navigation.close();
      tab.dispose();
    });

    final defaultsStarted = Completer<void>();
    final releaseDefaults = Completer<void>();
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<TextBookBloc>.value(value: bloc),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<PersonalNotesBloc>.value(value: notes),
          BlocProvider<TabsBloc>.value(value: tabs),
          BlocProvider<NavigationBloc>.value(value: navigation),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: PageShapeScreen(
              openBookCallback: (_) {},
              tab: tab,
              openSettingsNotifier: openSettings,
              defaultsLoader: (book, available) async {
                if (!defaultsStarted.isCompleted) defaultsStarted.complete();
                await releaseDefaults.future;
                return (
                  commentators: Map<String, String?>.of(_evenHaezerDefaults),
                  visibility: const <String, bool>{},
                );
              },
            ),
          ),
        ),
      ),
    );

    // רשימת המפרשים נטענת אחרי הגדרת הטורים, כמו בפתיחת ספר.
    final orachChaimTitles = _orachChaimChoice.values.whereType<String>();
    await tester.pump();
    bloc.emit(_state(book, loaded: true));
    await _pumpUntil(tester, () => defaultsStarted.isCompleted);
    expect(defaultsStarted.isCompleted, isTrue);
    await tester.pump();
    releaseDefaults.complete();
    await _pumpUntil(
      tester,
      () => _evenHaezerCommentators
          .take(2)
          .every(
            (title) => viewerFor(title).evaluate().isNotEmpty,
          ),
    );

    expect(repository.targets.last, unorderedEquals(_evenHaezerCommentators));
    expect(
      (bloc.state as TextBookLoaded).links.map((link) => link.path2).toSet(),
      unorderedEquals(_evenHaezerCommentators.map((title) => '$title.txt')),
    );

    for (final title in orachChaimTitles) {
      expect(find.text(title), findsNothing, reason: title);
      expect(viewerFor(title), findsNothing, reason: title);
    }
    for (final title in _evenHaezerCommentators.take(2)) {
      expect(viewerFor(title), findsOneWidget, reason: title);
    }

    // הבחירה השמורה לא השתנתה: או"ח ממשיך לקבל את המפרשים שלו.
    final saved = PageShapeSettingsManager.loadConfiguration(
      _orachChaim,
      heCategories: _category,
    );
    for (final column in ['left', 'bottom', 'bottomRight']) {
      expect(
        decodePageShapeCommentatorsSelection(saved?[column]),
        [_orachChaimChoice[column]],
        reason: column,
      );
    }

    // ההחלפה היא לתצוגה בלבד: כל שמירה מאבן העזר כותבת לקטגוריה את המפרשים
    // של או"ח בטורים שהמשתמש לא החליף.
    void expectSavedChoice(
      String step, {
      Map<String, String> changed = const {},
    }) {
      final saved = PageShapeSettingsManager.loadConfiguration(
        _orachChaim,
        heCategories: _category,
      );
      for (final column in ['left', 'bottom', 'bottomRight']) {
        expect(
          decodePageShapeCommentatorsSelection(saved?[column]),
          [changed[column] ?? _orachChaimChoice[column]],
          reason: '$step: $column',
        );
      }
    }

    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    // הבחירה של או"ח נכתבת שוב לקטגוריה, כדי שכל שלב ייבדק בנפרד.
    Future<void> chooseInOrachChaimAgain() async {
      await tester.runAsync(
        () => PageShapeSettingsManager.saveConfiguration(
          _orachChaim,
          _orachChaimChoice,
          saveToCategory: _category,
        ),
      );
      await settle();
    }

    // חלונית ההגדרות: הסתרת טור אינה משנה את המפרשים השמורים.
    openSettings.value++;
    await settle();
    await tester.tap(find.byTooltip('הסתר טור').first);
    await settle();
    expectSavedChoice('settings panel');

    // בחירה חוזרת ב"צורת הדף" מחזירה את הטור שהוסתר (#3262).
    await chooseInOrachChaimAgain();
    (tester.state(find.byType(PageShapeScreen)) as PageShapeColumnsControl)
        .showHiddenColumns();
    await settle();
    expectSavedChoice('showHiddenColumns');
    expect(tab.pageShapeLayout.shown?.commentators['right'], isNull);
    expect(tab.pageShapeLayout.shown?.visibility['right'], isFalse);

    // החלפת מפרש בטור אחד משנה רק אותו.
    await chooseInOrachChaimAgain();
    tester
        .widget<SimpleTextViewer>(viewerFor('חלקת מחוקק'))
        .onSwitchCommentator!('בית שמואל');
    await settle();
    expectSavedChoice('switch left', changed: {'left': 'בית שמואל'});
  });
}

/// טעינת טור מפרש עוברת דרך Isolate.run, ולכן ממתינים בזמן אמת עד לתנאי.
Future<void> _pumpUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Link _link(String title, int line) => Link(
  heRef: '$title ${line + 1}',
  index1: line + 1,
  path2: '$title.txt',
  index2: line + 1,
  connectionType: LinkTypes.commentary,
  targetCategoryId: 1,
  targetFileType: 'txt',
);

TextBookLoaded _state(TextBook book, {required bool loaded}) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: _content,
  fontSize: 18,
  showSplitView: false,
  showPageShapeView: true,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: loaded ? _evenHaezerCommentators : const [],
  commentatorsLoaded: loaded,
  links: const [],
  visibleLinks: const [],
  linksByLine: const {},
  tableOfContents: const [],
  visibleIndices: const [0],
  selectedIndex: 0,
  searchText: '',
);

class _LinkRepository extends TextBookRepository {
  _LinkRepository() : super(fileSystem: FileSystemData.instance);

  final targets = <List<String>?>[];

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async {
    targets.add(targetBookTitles?.toList());
    return [
      for (var line = startIndex; line <= endIndex; line++)
        for (final title in _evenHaezerCommentators)
          if ((targetBookTitles?.contains(title) ?? true) &&
              (title != 'באר היטב' || line > 0))
            _link(title, line),
    ];
  }
}

class _FakeLibraryProvider implements LibraryProvider {
  _FakeLibraryProvider(this.titles);

  final List<String> titles;

  @override
  String get displayName => 'Fake';

  @override
  bool get isInitialized => true;

  @override
  int get priority => 0;

  @override
  String get providerId => 'fake';

  @override
  String get sourceIndicator => 'T';

  @override
  Future<Library> buildLibraryCatalog(
    Map<String, Map<String, dynamic>> metadata,
    String rootPath,
  ) async => throw UnimplementedError();

  @override
  Future<List<Link>> getAllLinksForBook(
    String title,
    int categoryId,
    String fileType,
  ) async => const [];

  @override
  Future<Set<String>> getAvailableBookTitles() async => {
    for (final title in titles) '$title|1|txt',
  };

  @override
  Future<String?> getBookText(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => '$title שורה 1\n$title שורה 2';

  @override
  Future<List<TocEntry>?> getBookToc(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => const [];

  @override
  Future<String> getLinkContent(Link link) async => '';

  @override
  Future<bool> hasBook(String title, int categoryId, String fileType) async =>
      true;

  @override
  Future<void> initialize() async {}

  @override
  Future<Map<String, List<Book>>> loadBooks(
    Map<String, Map<String, dynamic>> metadata,
  ) async => const {};
}
