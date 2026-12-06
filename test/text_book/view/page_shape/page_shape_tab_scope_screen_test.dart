// issue #5642: שתי לשוניות של אותו ספר באותו שולחן עבודה. לשונית בתחום
// "לשונית זו" שומרת לעצמה בלבד, ושמירה משותפת אינה דורסת את מפרשיה.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/tab_page_shape_layout.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';
import 'package:otzaria/text_book/view/page_shape/page_shape_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_commentary_selection.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_personal_notes_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';

const _content = ['שורה א', 'שורה ב'];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    final root = Directory.systemTemp.createTempSync('page-shape-tab-scope-');
    AppPaths.debugOverrideDataRootPath(root.path);
    addTearDown(() async {
      AppPaths.debugOverrideDataRootPath(null);
      try {
        await root.delete(recursive: true);
      } on FileSystemException catch (_) {}
    });
    final cache = _NotifyingCache();
    addTearDown(cache.close);
    await Settings.init(cacheProvider: cache);
    LibraryProviderManager.instance.resetForTesting();
  });

  tearDown(LibraryProviderManager.instance.resetForTesting);

  // כל התרחיש בבדיקה אחת, כמו בשאר בדיקות המסך עם טעינת טורים אמיתית.
  testWidgets('לשונית בתחום שלה אינה כותבת להגדרה המשותפת ואינה נדרסת ממנה', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(2400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const bookTitle = 'שולחן ערוך אורח חיים';
    const names = ['מגן אברהם', 'ט"ז', 'משנה ברורה'];
    final provider = _FakeLibraryProvider(names);
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {
        for (final title in names)
          BookCompositeKey.create(title: title, categoryId: 1, fileType: 'txt'):
              provider,
      },
      providers: [provider],
    );
    const sharedColumns = {
      'left': true,
      'right': false,
      'bottom': false,
      'bottomRight': false,
    };
    await PageShapeSettingsManager.saveConfiguration(bookTitle, {
      'left': names[2],
      'right': null,
      'bottom': null,
      'bottomRight': null,
    }, columnVisibility: sharedColumns);

    final book = TextBook(title: bookTitle);
    final bloc = _TestTextBookBloc(_state(book, names));
    final settings = StubSettingsBloc(SettingsState.initial());
    final notes = StubPersonalNotesBloc(const PersonalNotesState.initial());
    final ownTab = TextBookTab(book: book, index: 0, blocOverride: bloc)
      ..pageShapeLayout.setOverride(
        PageShapeTabLayout(
          commentators: {'left': names[0], 'right': names[1]},
          visibility: const {
            'right': false,
            'bottom': false,
            'bottomRight': false,
          },
        ),
      );
    final otherTab = TextBookTab(book: book, index: 0);
    final tabs = _TestTabsBloc(
      TabsState(tabs: [ownTab, otherTab], currentTabIndex: 0),
    );
    final navigation = _TestNavigationBloc(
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
      ownTab.dispose();
      otherTab.dispose();
    });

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
            body: PageShapeScreen(openBookCallback: (_) {}, tab: ownTab),
          ),
        ),
      ),
    );

    Finder commentaryViewers() => find.byWidgetPredicate(
      (widget) => widget is SimpleTextViewer && !widget.isMainText,
    );
    Set<String?> shown() => tester
        .widgetList<SimpleTextViewer>(commentaryViewers())
        .map((viewer) => viewer.bookTitle)
        .toSet();

    await _pumpUntil(tester, () => shown().contains(names[0]));
    expect(shown(), {names[0]}, reason: 'בחירת הלשונית גוברת על המשותפת');

    // שמירה חיה בלשונית: נכתבת ללשונית בלבד ומבקשת שמירת לשוניות.
    (tester.state(find.byType(PageShapeScreen)) as PageShapeColumnsControl)
        .showHiddenColumns();
    await _pumpUntil(tester, () => shown().length == 2);
    expect(shown(), {names[0], names[1]});
    expect(ownTab.pageShapeLayout.localLayout?.visibility['right'], isTrue);
    expect(otherTab.pageShapeLayout.localLayout, isNull);
    expect(
      PageShapeSettingsManager.loadConfiguration(bookTitle)?['left'],
      names[2],
    );
    expect(
      PageShapeSettingsManager.getColumnVisibility(bookTitle),
      sharedColumns,
    );
    expect(tabs.events.whereType<SaveTabs>(), isNotEmpty);

    // שמירה משותפת מלשונית אחרת אינה דורסת את מפרשי הלשונית.
    await PageShapeSettingsManager.saveConfiguration(bookTitle, {
      'left': names[1],
      'right': null,
      'bottom': null,
      'bottomRight': null,
    }, columnVisibility: sharedColumns);
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(shown(), {names[0], names[1]});
    expect(ownTab.pageShapeLayout.localLayout?.commentators['left'], names[0]);

    // יציאה מתחום הלשונית טוענת מיד את ההגדרה המשותפת.
    ownTab.pageShapeLayout.setOverride(null);
    await _pumpUntil(tester, () => shown().length == 1);
    expect(shown(), {names[1]});

    ownTab.pageShapeLayout.setOverride(
      PageShapeTabLayout(
        commentators: const {'right': pageShapeMultipleCommentatorsModeValue},
        visibility: const {
          'left': false,
          'bottom': false,
          'bottomRight': false,
        },
      ),
    );
    final list = find.byType(CommentaryListBase);
    await _pumpUntil(tester, () => list.evaluate().isNotEmpty);
    expect(
      tester.widget<CommentaryListBase>(list).selectedCommentatorsOverride,
      isEmpty,
    );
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

TextBookLoaded _state(TextBook book, List<String> names) => TextBookLoaded(
  book: book,
  showLeftPane: false,
  content: _content,
  fontSize: 18,
  showSplitView: false,
  showPageShapeView: true,
  activeCommentators: names,
  commentatorGroups: const [],
  availableCommentators: names,
  commentatorsLoaded: true,
  links: [
    for (var line = 0; line < _content.length; line++)
      for (final title in names) _link(title, line),
  ],
  visibleLinks: const [],
  linksByLine: {
    for (var line = 0; line < _content.length; line++)
      line + 1: [for (final title in names) _link(title, line)],
  },
  tableOfContents: const [],
  visibleIndices: const [0],
  selectedIndex: 0,
  searchText: '',
);

class _TestTextBookBloc extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _TestTextBookBloc(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NotifyingCache extends MemoryCacheProvider {
  final _changes = StreamController<String>.broadcast();

  @override
  Stream<String> get changes => _changes.stream;

  @override
  Future<void> setObject<T>(String key, T? value) async {
    await super.setObject(key, value);
    _changes.add(key);
  }

  Future<void> close() => _changes.close();
}

class _TestTabsBloc extends Bloc<TabsEvent, TabsState> implements TabsBloc {
  _TestTabsBloc(super.initialState) {
    on<TabsEvent>((event, emit) => events.add(event));
  }

  final events = <TabsEvent>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestNavigationBloc extends Bloc<NavigationEvent, NavigationState>
    implements NavigationBloc {
  _TestNavigationBloc(super.initialState) {
    on<NavigationEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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
