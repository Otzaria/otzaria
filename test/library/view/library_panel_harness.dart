import 'dart:async';

import 'package:bloc/bloc.dart' show BlocBase, Cubit;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart' show BlocProvider;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/repository/book_chronology_repository.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/ui_snack.dart' show navigatorKey;
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_panel_memory.dart';
import 'package:otzaria/library/view/library_panel.dart';
import 'package:otzaria/library/view/library_rows.dart';
import 'package:otzaria/library/view/library_sticky_headers.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:provider/provider.dart';

import '../../support/side_panel_harness.dart';

/// bloc שמצבו נקבע מהבדיקה, ואירועיו נאספים ולא מטופלים.
abstract class _RecordingBloc<E, S> extends Cubit<S> {
  _RecordingBloc(super.initialState);

  final events = <E>[];

  void add(E event) => events.add(event);

  void show(S state) => emit(state);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class RecordingLibraryBloc extends _RecordingBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {
  RecordingLibraryBloc(super.initialState);
}

class RecordingSettingsBloc extends _RecordingBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  RecordingSettingsBloc(super.initialState);
}

class RecordingNavigationBloc
    extends _RecordingBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {
  RecordingNavigationBloc(super.initialState);
}

class RecordingTabsBloc extends _RecordingBloc<TabsEvent, TabsState>
    implements TabsBloc {
  RecordingTabsBloc() : super(const TabsState(tabs: [], currentTabIndex: 0));
}

class RecordingHistoryBloc extends _RecordingBloc<HistoryEvent, HistoryState>
    implements HistoryBloc {
  RecordingHistoryBloc() : super(HistoryInitial());
}

typedef PanelSearch = FutureOr<BooksAndCategoriesSearch> Function(String query);

BooksAndCategoriesSearch panelResults(
  List<Book> books, {
  List<Category> categories = const [],
  Map<Book, int> kinds = const {},
}) => (books: books, categories: categories, bookMatchKinds: kinds);

/// מאגר שמחזיר עץ קבוע, והחיפוש בו מוכרע בבדיקה.
class PanelRepository extends DataRepository {
  PanelRepository(Library library, this.search) {
    this.library = Future.value(library);
    localHebrewBooks = Future.value(const []);
  }

  PanelSearch search;
  final queries = <String>[];

  @override
  Future<BooksAndCategoriesSearch> findBooksAndCategories(
    String query,
    Category? category, {
    List<String>? topics,
    bool includeOtzar = false,
    bool includeHebrewBooks = false,
    bool includeLocalHebrewBooks = true,
    List<Book> extraBooks = const [],
    bool extraBooksOnly = false,
    Set<String> hiddenHebrewBookIds = const {},
    bool sortByRatio = true,
    Object? supersedeKey,
    bool reuseCatalog = false,
  }) async {
    queries.add(query);
    return search(query);
  }
}

Category panelCategory(
  String title, {
  Category? parent,
  List<Book> Function(Category self)? books,
  int order = 1,
  bool isOfficial = false,
  String description = '',
  String shortDescription = '',
}) {
  final category = Category(
    title: title,
    description: description,
    shortDescription: shortDescription,
    order: order,
    subCategories: [],
    books: [],
    parent: parent,
    isOfficial: isOfficial,
  );
  if (books != null) category.books.addAll(books(category));
  parent?.subCategories.add(category);
  return category;
}

Library panelLibrary(List<Category> categories) {
  final library = Library(categories: [...categories]);
  for (final category in categories) {
    category.parent = library;
  }
  return library;
}

/// חלונית הספרייה האמיתית בתוך החלון הצדדי, מעל אזור תוכן ריק.
class LibraryPanelHarness {
  LibraryPanelHarness._({
    required this.library,
    required this.settings,
    required this.navigation,
    required this.folders,
    required this.repository,
  });

  final LibraryBloc library;
  final RecordingSettingsBloc settings;
  final RecordingNavigationBloc navigation;
  final CustomFoldersBloc folders;

  /// קיים רק במצב [live].
  final PanelRepository? repository;
  final tabs = RecordingTabsBloc();
  final history = RecordingHistoryBloc();

  /// ה-bloc של [pump]; ב-[live] ה-bloc אמיתי.
  RecordingLibraryBloc get stub => library as RecordingLibraryBloc;

  SidePanelsController get panels => testSidePanels;

  LibraryPanelMemory get memory =>
      LibraryPanelMemory.forWindow(AppWindowKeys.current);

  FocusRepository get focus => FocusRepository();

  TextEditingController get query => focus.librarySearchController;

  List<OpenOrFocusTab> get opened =>
      tabs.events.whereType<OpenOrFocusTab>().toList();

  List<String> get openedTitles => [
    for (final event in opened) event.tab.title,
  ];

  /// חלונית עם מצב קבוע מראש; שינויי מצב דרך [show].
  static Future<LibraryPanelHarness> pump(
    WidgetTester tester, {
    required LibraryState state,
    PanelOptions options = const PanelOptions(),
  }) => _pump(tester, RecordingLibraryBloc(state), null, options);

  /// חלונית עם [LibraryBloc] אמיתי מעל [library].
  static Future<LibraryPanelHarness> live(
    WidgetTester tester, {
    required Library library,
    PanelSearch? search,
    PanelOptions options = const PanelOptions(),
  }) {
    final repository = PanelRepository(
      library,
      search ?? (_) => panelResults(const []),
    );
    final bloc = LibraryBloc(repository: repository)
      ..emit(LibraryState(library: library));
    return _pump(tester, bloc, repository, options);
  }

  static Future<LibraryPanelHarness> _pump(
    WidgetTester tester,
    LibraryBloc library,
    PanelRepository? repository,
    PanelOptions options,
  ) async {
    final harness = LibraryPanelHarness._(
      library: library,
      repository: repository,
      settings: RecordingSettingsBloc(
        options.settings ?? SettingsState.initial(),
      ),
      navigation: RecordingNavigationBloc(
        NavigationState(
          currentScreen: Screen.reading,
          isLibraryEmpty: options.isLibraryEmpty,
        ),
      ),
      folders: options.folders ?? CustomFoldersBloc(addLibraryEvent: (_) {}),
    );
    EditableText.debugDeterministicCursor = true;
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = options.size;
    harness.focus.resetForTesting();
    harness.query.text = options.query;
    harness.memory.reset();
    resetTestSidePanels();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      resetTestSidePanels();
      harness.memory.reset();
      harness.query.clear();
      harness.focus.resetForTesting();
      tester.view.reset();
      EditableText.debugDeterministicCursor = false;
      // ה-blocs נבנו בשעון המדומה: המתנה לסגירתם כאן לא הייתה מסתיימת.
      for (final bloc in <BlocBase<Object?>>[
        library,
        harness.settings,
        harness.navigation,
        harness.tabs,
        harness.history,
      ]) {
        unawaited(bloc.close());
      }
      if (options.folders == null) unawaited(harness.folders.close());
    });

    final chronology = options.chronology;
    harness.panels.open(SidePanel.library);
    final wrap = options.wrap ?? (Widget app) => app;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          BlocProvider<LibraryBloc>.value(value: library),
          BlocProvider<SettingsBloc>.value(value: harness.settings),
          BlocProvider<NavigationBloc>.value(value: harness.navigation),
          BlocProvider<CustomFoldersBloc>.value(value: harness.folders),
          BlocProvider<TabsBloc>.value(value: harness.tabs),
          BlocProvider<HistoryBloc>.value(value: harness.history),
        ],
        child: wrap(
          MaterialApp(
            navigatorKey: navigatorKey,
            debugShowCheckedModeBanner: false,
            theme: options.theme ?? panelTheme(),
            locale: const Locale('he', 'IL'),
            supportedLocales: const [Locale('he', 'IL')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(options.textScale),
              ),
              child: SettingsTextScope(
                language: options.language,
                child: RepaintBoundary(key: options.captureKey, child: child),
              ),
            ),
            home: chronology == null
                ? const SidePanelTestArea()
                : SidePanelTestSurface(
                    child: LibraryPanel(chronologyRepository: chronology),
                  ),
          ),
        ),
      ),
    );
    await harness.settle(tester);
    return harness;
  }

  /// פריימים קצובים: מחוון טעינה שמסתובב לא היה מאפשר `pumpAndSettle`.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> show(WidgetTester tester, LibraryState state) async {
    stub.show(state);
    await settle(tester);
  }

  /// מקליד בשדה ומחכה שההשהיה תסתיים והתוצאות יוצגו.
  Future<void> search(WidgetTester tester, String query) async {
    await tester.enterText(panelSearchField, query);
    await tester.pump(const Duration(milliseconds: 300));
    await settle(tester);
  }

  Future<void> submit(WidgetTester tester) async {
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settle(tester);
  }

  Future<void> tapRow(
    WidgetTester tester,
    String title, {
    LogicalKeyboardKey? holding,
    int buttons = kPrimaryButton,
  }) async {
    if (holding != null) await tester.sendKeyDownEvent(holding);
    await tester.tap(
      panelRow(title),
      buttons: buttons,
      kind: PointerDeviceKind.mouse,
    );
    if (holding != null) await tester.sendKeyUpEvent(holding);
    await settle(tester);
  }
}

@immutable
class PanelOptions {
  const PanelOptions({
    this.size = const Size(1200, 900),
    this.textScale = 1,
    this.theme,
    this.query = '',
    this.settings,
    this.folders,
    this.chronology,
    this.isLibraryEmpty = false,
    this.language = SettingsLanguage.hebrew,
    this.wrap,
    this.captureKey,
  });

  final Size size;
  final double textScale;
  final ThemeData? theme;

  /// הטקסט שכבר כתוב בשדה כשהחלונית נפתחת.
  final String query;
  final SettingsState? settings;

  /// נסגר בידי הבדיקה שמסרה אותו.
  final CustomFoldersBloc? folders;
  final BookChronologyRepository? chronology;
  final bool isLibraryEmpty;
  final SettingsLanguage language;

  /// מפתח ל-RepaintBoundary של כל החלון, לצילום.
  final Key? captureKey;

  /// ספקים נוספים מעל האפליקציה.
  final Widget Function(Widget app)? wrap;
}

ThemeData panelTheme({
  Color seed = AppSeedColors.blue,
  Brightness brightness = Brightness.light,
}) {
  final scheme = AppThemeData.createColorScheme(seed, brightness);
  final variant = AppThemeVariant.ofSeed(seed);
  return brightness == Brightness.dark
      ? AppThemeData.dark(scheme, compactMenuMode: false, variant: variant)
      : AppThemeData.light(scheme, compactMenuMode: false, variant: variant);
}

final Finder panelSearchField = find.byType(TextField);

final Finder panelTree = find.byKey(const ValueKey('library-tree'));
final Finder panelResultsList = find.byKey(const ValueKey('library-results'));

/// השורה ששמה [title]; כשיש כמה — הראשונה.
Finder panelRow(String title) =>
    find.byWidgetPredicate((w) => w is LibraryRow && w.title == title).first;

LibraryRow panelRowWidget(WidgetTester tester, String title) =>
    tester.widget<LibraryRow>(panelRow(title));

/// עותק של כותרת דבוקה, שמוכן מעל הרשימה גם כשאינו מצויר.
bool isStickyCopy(Element row) {
  var isCopy = false;
  row.visitAncestorElements((ancestor) {
    isCopy = ancestor.widget is LibraryStickyTree;
    return !isCopy && ancestor.widget is! Scrollable;
  });
  return isCopy;
}

/// שמות השורות שברשימה, מלמעלה למטה.
List<String> panelRowTitles(WidgetTester tester) {
  final rows = [
    for (final element in find.byType(LibraryRow).evaluate())
      if (!isStickyCopy(element))
        (
          (element.widget as LibraryRow).title,
          (element.renderObject! as RenderBox).localToGlobal(Offset.zero).dy,
        ),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  return [for (final row in rows) row.$1];
}

/// שם השורה שהמקלדת עומדת עליה, או null.
String? panelMarkedRow(WidgetTester tester) {
  // תיקייה מסומנת מופיעה גם בעותק הדבוק שלה.
  final marked = {
    for (final row in tester.widgetList<LibraryRow>(find.byType(LibraryRow)))
      if (row.isMarked) row.title,
  };
  return marked.isEmpty ? null : marked.single;
}

/// התפריט שנפתח בלחיצה ימנית על השורה [title].
List<AppContextMenuEntry> panelRowMenu(WidgetTester tester, String title) {
  final finder = find
      .ancestor(
        of: panelRow(title),
        matching: find.byType(AppContextMenuRegion),
      )
      .first;
  return tester
      .widget<AppContextMenuRegion>(finder)
      .menuBuilder(tester.element(finder), tester.getCenter(finder));
}
