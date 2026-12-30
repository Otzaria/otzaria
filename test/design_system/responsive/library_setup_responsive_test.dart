// Responsive: חלונית הספרייה ומסכי ההתקנה בכל המטריצה (שלב 1/6/10 של סבב
// השלמת מערכת העיצוב). ספרייה (עץ, תוצאות, סינון, הגדרות, ריקה, גדולה, שמות
// ארוכים, שגיאה), ומסכי ההתקנה, העדכון והייבוא.
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' hide Category;
import 'package:otzaria/android_update/bloc/android_update_bloc.dart';
import 'package:otzaria/android_update/bloc/android_update_event.dart';
import 'package:otzaria/android_update/bloc/android_update_state.dart';
import 'package:otzaria/android_update/models/android_update.dart';
import 'package:otzaria/android_update/view/android_update_host.dart';
import 'package:otzaria/android_update/view/android_update_view.dart';
import 'package:otzaria/attached_libraries/bloc/attached_libraries_bloc.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/models/attached_library_update_source.dart';
import 'package:otzaria/attached_libraries/models/attached_library_update_status.dart';
import 'package:otzaria/attached_libraries/models/attached_update_manifest.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_library_update_service.dart';
import 'package:otzaria/attached_libraries/repository/external_link_repository.dart';
import 'package:otzaria/attached_libraries/view/attached_libraries_panel.dart';
import 'package:otzaria/attached_libraries/view/external_link_index_tile.dart';
import 'package:otzaria/attached_libraries/view/attached_library_update_view.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/empty_library/bloc/empty_library_bloc.dart';
import 'package:otzaria/empty_library/bloc/empty_library_event.dart';
import 'package:otzaria/empty_library/bloc/empty_library_state.dart';
import 'package:otzaria/library/view/book_versions_dialog.dart';
import 'package:otzaria/library/view/category_details_dialog.dart';
import 'package:otzaria/library_update/changes_notes/library_changes_dialog.dart';
import 'package:otzaria/models/book_version.dart';
import 'package:otzaria/update/hebrew_update_widgets.dart';
import 'package:otzaria/update/updat_compat.dart';
import 'package:otzaria/widgets/controls/status_chip.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';
import 'package:otzaria/widgets/feedback/indexing_warning.dart';
import 'package:otzaria/library_update/changes_notes/library_changes_store.dart';
import 'package:otzaria/settings/dialogs/library_setup_dialog.dart';

import '../../android_update/support.dart';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_panel_memory.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/side_panels/side_panels_controller.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:provider/provider.dart';

import '../../library/view/library_panel_harness.dart';
import '../../support/golden_fonts.dart';
import '../../support/side_panel_harness.dart';
import '../../test_helpers/memory_cache_provider.dart';
import 'responsive_harness.dart';

class _MockAndroidUpdateBloc
    extends MockBloc<AndroidUpdateEvent, AndroidUpdateState>
    implements AndroidUpdateBloc {}

const _longTitle =
    'שו"ת מחכמי ספרד ואשכנז בדורות האחרונים עם הערות והארות ומראי מקומות לכל הדעות';
const _longAuthor = 'הרב רבי אברהם בן רבי יצחק בן רבי יעקב מקראקא ומלבוב';

Category _category(
  String title,
  Category parent, {
  List<Book> books = const [],
}) {
  final category = Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 0,
    subCategories: [],
    books: List.of(books),
    parent: parent,
  );
  parent.subCategories.add(category);
  return category;
}

Book _book(String title, {String author = 'מחבר'}) =>
    TextBook(title: title, author: author);

/// ספרייה קטנה: כמה קטגוריות וספרים ברמה הראשית.
Library _smallLibrary() {
  final library = Library(categories: []);
  for (final name in ['תנ"ך', 'משנה', 'תלמוד בבלי']) {
    _category(name, library, books: [_book('ספר של $name')]);
  }
  library.books = [for (var i = 0; i < 6; i++) _book('ספר $i')];
  return library;
}

/// ספרייה גדולה: 40 קטגוריות, ובכל אחת עץ עמוק ו-12 ספרים; בשורש 300 ספרים.
Library _bigLibrary() {
  final library = Library(categories: []);
  for (var i = 0; i < 40; i++) {
    var parent = _category(
      'קטגוריה $i',
      library,
      books: [
        for (var b = 0; b < 12; b++) _book('ספר $i-$b'),
      ],
    );
    for (var depth = 0; depth < 6; depth++) {
      parent = _category(
        'רמה ${depth + 1} של $i',
        parent,
        books: [_book('ספר עמוק $depth')],
      );
    }
  }
  library.books = [
    for (var i = 0; i < 300; i++) _book('ספר בשורש $i', author: 'מחבר $i'),
  ];
  return library;
}

/// ספרייה עם שמות ארוכים מאוד של קטגוריות, ספרים ומחברים.
Library _longNamesLibrary() {
  final library = Library(categories: []);
  _category(_longTitle, library, books: [_book('ספר')]);
  _category('קטגוריה ללא רווחים ${'א' * 80}', library, books: [_book('ספר')]);
  library.books = [
    _book(_longTitle, author: _longAuthor),
    _book('${'ב' * 90} English${'X' * 60}', author: _longAuthor),
    _book('ספר רגיל'),
  ];
  return library;
}

typedef _Setup = ({
  LibraryState library,
  bool isLibraryEmpty,
  bool hebrewBooks,
});

/// חלונית ספרייה פתוחה, כמו בפתיחה ראשונה של התוכנה.
void _openLibraryPanel() {
  resetTestSidePanels();
  LibraryPanelMemory.forWindow(AppWindowKeys.current).reset();
  testSidePanels.open(SidePanel.library);
  addTearDown(() {
    resetTestSidePanels();
    FocusRepository().librarySearchController.clear();
  });
}

/// ה-blocs של חלונית הספרייה סביב ה-MaterialApp של התשתית.
Widget Function(Widget) _libraryApp(_Setup s) =>
    (app) => MultiProvider(
      providers: [
        BlocProvider<LibraryBloc>(
          create: (_) => RecordingLibraryBloc(s.library),
        ),
        BlocProvider<SettingsBloc>(
          create: (_) => RecordingSettingsBloc(
            SettingsState.initial().copyWith(
              hebrewBooksPath: s.hebrewBooks ? 'C:/hebrewbooks' : '',
            ),
          ),
        ),
        BlocProvider<NavigationBloc>(
          create: (_) => RecordingNavigationBloc(
            NavigationState(
              currentScreen: Screen.reading,
              isLibraryEmpty: s.isLibraryEmpty,
            ),
          ),
        ),
        BlocProvider<TabsBloc>(create: (_) => RecordingTabsBloc()),
        BlocProvider<HistoryBloc>(create: (_) => RecordingHistoryBloc()),
        BlocProvider<CustomFoldersBloc>(
          create: (_) => CustomFoldersBloc(addLibraryEvent: (_) {}),
        ),
      ],
      child: app,
    );

_Setup _setup(
  Library library, {
  bool isLibraryEmpty = false,
  bool hebrewBooks = false,
  List<Book>? searchResults,
  List<Category>? searchCategoryResults,
  Map<Book, int>? searchMatchKinds,
  String? searchQuery,
  String? error,
  bool isLoading = false,
  bool isSearching = false,
}) => (
  library: LibraryState(
    library: library,
    searchResults: searchResults,
    searchCategoryResults: searchCategoryResults,
    searchMatchKinds: searchMatchKinds,
    searchQuery: searchQuery,
    error: error,
    isLoading: isLoading,
    isSearching: isSearching,
  ),
  isLibraryEmpty: isLibraryEmpty,
  hebrewBooks: hebrewBooks,
);

/// שדה החיפוש, ההגדרות והסגירה נגישים בחלונית בכל רוחב.
///
/// גיליון ההגדרות מכסה את השדה, ואז [hasField] הוא false.
void _libraryBarChecks(
  WidgetTester tester,
  ResponsiveRun run, {
  bool hasField = true,
}) {
  if (hasField) {
    final field = find.byType(TextField).first;
    expectVisible(tester, run, field, name: 'שדה החיפוש בספרייה');
    final fieldWidth = tester.getSize(field).width;
    if (fieldWidth < 240) {
      run.add(
        ResponsiveIssue('tap-target', 'שדה החיפוש צר מדי: ${fieldWidth}px'),
      );
    }
  }
  for (final tooltip in ['הגדרות הספרייה', 'סגור']) {
    expectVisible(
      tester,
      run,
      find.byTooltip(tooltip),
      name: 'כפתור "$tooltip"',
    );
  }
}

/// כמו [testResponsive] למצבי טעינה: ספינר אינסופי, ולכן בלי `pumpAndSettle`.
void testResponsiveAnimating(
  String description, {
  required Widget Function(BuildContext context) build,
  required Widget Function(Widget app) wrapApp,
  required ResponsiveAct verify,
}) => testResponsive(
  description,
  build: build,
  wrapApp: wrapApp,
  settle: false,
  act: (tester, run) => tester.pump(const Duration(milliseconds: 300)),
  verify: verify,
);

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  void libraryScene(
    String name,
    _Setup Function() setup, {
    ResponsiveAct? act,
    ResponsiveAct? verify,
    bool bar = true,
    bool hasField = true,
    bool animating = false,
  }) {
    Widget wrap(Widget app) {
      _openLibraryPanel();
      return _libraryApp(setup())(app);
    }

    Future<void> check(WidgetTester tester, ResponsiveRun run) async {
      if (bar) _libraryBarChecks(tester, run, hasField: hasField);
      await verify?.call(tester, run);
    }

    if (animating) {
      testResponsiveAnimating(
        name,
        build: (_) => const SidePanelTestArea(),
        wrapApp: wrap,
        verify: check,
      );
    } else {
      testResponsive(
        name,
        build: (_) => const SidePanelTestArea(),
        wrapApp: wrap,
        scaffold: false,
        act: act,
        verify: check,
      );
    }
  }

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  libraryScene(
    'חלונית הספרייה: עץ עם תיקייה פתוחה',
    () => _setup(_smallLibrary()),
    act: (tester, _) => tapAndSettle(tester, panelRow('משנה')),
    verify: (tester, run) async {
      expectVisible(tester, run, find.text('תנ"ך'), name: 'תיקייה');
      await expectReachable(
        tester,
        run,
        find.text('ספר של משנה'),
        name: 'ספר בתיקייה הפתוחה',
      );
    },
  );
  libraryScene(
    'חלונית הספרייה: גדולה מאוד, תיקייה עמוקה פתוחה',
    () => _setup(_bigLibrary()),
    act: (tester, _) async {
      for (final title in ['קטגוריה 0', 'רמה 1 של 0', 'רמה 2 של 0']) {
        await tapAndSettle(tester, panelRow(title));
      }
    },
    verify: (tester, run) async {
      expectVisible(tester, run, find.text('רמה 2 של 0'), name: 'תיקייה עמוקה');
    },
  );
  libraryScene(
    'חלונית הספרייה: שמות ארוכים מאוד',
    () => _setup(_longNamesLibrary()),
  );
  libraryScene('חלונית הספרייה: תוצאות חיפוש ארוכות', () {
    final library = _bigLibrary();
    return _setup(library, searchResults: library.books, searchQuery: 'ספר');
  });
  libraryScene(
    'חלונית הספרייה: תוצאות עם סינון פתוח ונתיבים ארוכים',
    () {
      final library = _longNamesLibrary();
      final folder = library.subCategories.first;
      final books = [
        TextBook(
          title: _longTitle,
          author: _longAuthor,
          topics: 'הלכה, ראשונים',
          category: folder,
        ),
        TextBook(title: 'ספר', topics: 'חסידות, אחרונים', category: folder),
      ];
      return _setup(
        library,
        searchResults: books,
        searchCategoryResults: library.subCategories,
        searchMatchKinds: {
          books[0]: BookMatchKind.title.bit | BookMatchKind.author.bit,
          books[1]: BookMatchKind.folder.bit,
        },
        searchQuery: 'ספר',
      );
    },
    act: (tester, _) => tapAndSettle(tester, find.byTooltip('סינון תוצאות')),
    verify: (tester, run) async {
      for (final label in ['שם הספר (1)', 'תיקיות (2)', 'חסידות']) {
        expectVisible(tester, run, find.text(label), name: "צ'יפ $label");
      }
    },
  );
  libraryScene(
    'חלונית הספרייה: חיפוש בלי תוצאות',
    () => _setup(
      _smallLibrary(),
      searchResults: const [],
      searchQuery: 'xyzxyz',
    ),
    verify: (tester, run) => expectReachable(
      tester,
      run,
      find.text('איתור מקור'),
      name: 'מעבר לאיתור',
    ),
  );
  libraryScene(
    'חלונית הספרייה: הגדרות פתוחות',
    () => _setup(_smallLibrary(), hebrewBooks: true),
    hasField: false,
    act: (tester, _) => tapAndSettle(tester, find.byTooltip('הגדרות הספרייה')),
    verify: (tester, run) => expectReachable(
      tester,
      run,
      find.text('טעינת הספרייה מחדש'),
      name: 'טעינה מחדש',
      scrollable: find
          .ancestor(
            of: find.text('טעינת הספרייה מחדש', skipOffstage: false),
            matching: find.byType(Scrollable),
          )
          .first,
    ),
  );
  libraryScene(
    'חלונית הספרייה: חיפוש מתבצע',
    () => _setup(_smallLibrary(), searchQuery: 'ספר', isSearching: true),
    animating: true,
    verify: (tester, run) async {
      expectVisible(tester, run, find.text('מחפש...'), name: 'הודעת חיפוש');
    },
  );
  libraryScene(
    'חלונית הספרייה: טעינה ראשונה',
    () {
      final library = Library(categories: []);
      _category('תנ"ך', library);
      return _setup(library, isLoading: true);
    },
    animating: true,
    verify: (tester, run) async {
      expectVisible(
        tester,
        run,
        find.text('טוען את הספרייה'),
        name: 'הודעת טעינה',
      );
    },
  );
  libraryScene(
    'חלונית הספרייה: ריקה (מסך הגדרה)',
    () => _setup(Library(categories: []), isLibraryEmpty: true),
    bar: false,
    verify: (tester, run) async {
      // טקסט הכפתור נשבר לשתי שורות ('\n' במחרוזת) כשהוא רחב מהכפתור, ולכן לא
      // find.text. המסך גולל, ובחלון נמוך הכפתור מגיע אליו בגלילה.
      await expectReachable(
        tester,
        run,
        find.byWidgetPredicate(
          (w) =>
              w is Text &&
              w.data?.replaceAll('\n', ' ') == 'בחר מיקום או הורד ספרייה',
        ),
        name: 'כפתור הגדרת הספרייה',
      );
    },
  );
  libraryScene(
    'חלונית הספרייה: שגיאת טעינה ארוכה',
    () => _setup(_smallLibrary(), error: 'שגיאה בקריאת מסד הנתונים ' * 6),
  );
  for (final (name, setup) in <(String, _Setup Function())>[
    (
      'שגיאת טעינה',
      () => _setup(_smallLibrary(), error: 'שגיאה בקריאת מסד הנתונים'),
    ),
    (
      'אין נתוני ספרייה',
      () => (
        library: const LibraryState(),
        isLibraryEmpty: false,
        hebrewBooks: false,
      ),
    ),
  ]) {
    libraryScene(
      'חלונית הספרייה: $name, "נסה שוב" טוען את הספרייה מחדש',
      setup,
      verify: (tester, run) async {
        final retry = find.text('נסה שוב');
        await expectReachable(tester, run, retry, name: 'כפתור נסה שוב');
        final bloc =
            tester.element(find.byType(OtzariaErrorState)).read<LibraryBloc>()
                as RecordingLibraryBloc;
        await tester.tap(retry);
        await tester.pump();
        expect(bloc.events.whereType<RefreshLibrary>(), hasLength(1));
      },
    );
  }

  // ── עדכון אפליקציה באנדרואיד ────────────────────────────────────────────
  final androidStates = <String, AndroidUpdateState>{
    'ממתין': const AndroidUpdateState(),
    'גרסה זמינה': AndroidUpdateState(
      phase: AndroidUpdatePhase.available,
      environment: directEnvironment,
      release: fakeRelease,
    ),
    'הורדה בהתקדמות': AndroidUpdateState(
      phase: AndroidUpdatePhase.downloading,
      environment: directEnvironment,
      release: fakeRelease,
      bytesDownloaded: 3,
      totalBytes: 4,
    ),
    'ממתין ל-WiFi': AndroidUpdateState(
      phase: AndroidUpdatePhase.downloading,
      environment: directEnvironment,
      release: fakeRelease,
      waitingForWifi: true,
    ),
    'מוכן להתקנה': AndroidUpdateState(
      phase: AndroidUpdatePhase.ready,
      environment: directEnvironment,
      release: fakeRelease,
      prepared: fakePrepared,
    ),
    'כשל: חתימה שונה': AndroidUpdateState(
      phase: AndroidUpdatePhase.failed,
      environment: directEnvironment,
      release: fakeRelease,
      failure: AndroidUpdateFailure.signatureMismatch,
    ),
    'כשל: חסרים פרטי אימות': AndroidUpdateState(
      phase: AndroidUpdatePhase.failed,
      environment: directEnvironment,
      failure: AndroidUpdateFailure.metadataMissing,
    ),
    'Play: אין שירות': AndroidUpdateState(
      phase: AndroidUpdatePhase.failed,
      environment: playEnvironment,
      failure: AndroidUpdateFailure.playUnavailable,
    ),
    'מחכה להרשאה': AndroidUpdateState(
      phase: AndroidUpdatePhase.awaitingPermission,
      environment: directEnvironment,
      release: fakeRelease,
    ),
  };

  Widget Function(Widget) androidApp(AndroidUpdateState state) =>
      (app) => BlocProvider<AndroidUpdateBloc>(
        create: (_) {
          final bloc = _MockAndroidUpdateBloc();
          whenListen(
            bloc,
            const Stream<AndroidUpdateState>.empty(),
            initialState: state,
          );
          return bloc;
        },
        child: Builder(
          builder: (context) => AndroidUpdateScope(
            bloc: context.read<AndroidUpdateBloc>(),
            child: app,
          ),
        ),
      );

  for (final entry in androidStates.entries) {
    testResponsiveAnimating(
      'עדכון אנדרואיד, לוח: ${entry.key}',
      build: (context) => SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: AndroidUpdatePanel(bloc: context.read<AndroidUpdateBloc>()),
      ),
      wrapApp: androidApp(entry.value),
      verify: (tester, run) async {
        final scrollable = find.byType(Scrollable).first;
        for (final label in const [
          'המתן',
          'התקן עדכון',
          'הורד עדכון',
          'בדוק עדכונים',
          'בטל הורדה',
          'בדוק שוב',
          'פתח את דף ההורדה',
          'פתח את Google Play',
        ]) {
          if (find.text(label).evaluate().isEmpty) continue;
          await expectReachable(
            tester,
            run,
            find.text(label),
            name: 'כפתור "$label"',
            scrollable: scrollable,
          );
        }
      },
    );
    testResponsiveAnimating(
      'עדכון אנדרואיד, דיאלוג: ${entry.key}',
      build: (context) => Center(
        child: TextButton(
          onPressed: () => showAndroidUpdateDialog(
            context,
            context.read<AndroidUpdateBloc>(),
          ),
          child: const Text('פתח'),
        ),
      ),
      wrapApp: androidApp(entry.value),
      verify: (tester, run) async {
        await tester.tap(find.text('פתח'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expectInsideViewport(tester, run, find.byType(Dialog), name: 'הדיאלוג');
        expectVisible(tester, run, find.text('סגור'), name: 'כפתור "סגור"');
      },
    );
  }

  testResponsiveAnimating(
    'עדכון אנדרואיד: שורת ההגדרות והסמן',
    build: (_) => const SingleChildScrollView(
      child: Column(
        children: [
          AndroidUpdateSettingsTile(),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: AndroidUpdateIndicator(),
          ),
        ],
      ),
    ),
    wrapApp: androidApp(androidStates['הורדה בהתקדמות']!),
    verify: (tester, run) async {
      await expectReachable(
        tester,
        run,
        find.text('בדוק ועדכן'),
        name: 'כפתור "בדוק ועדכן"',
        scrollable: find.byType(Scrollable).first,
      );
    },
  );

  // ── מסדים מצורפים ───────────────────────────────────────────────────────
  final longDb =
      'מסד ספרים אישי עם שם ארוך מאוד שממשיך ועוד ממשיך ${'ארוך' * 12}';
  final attachedLibraries = <AttachedLibrary>[
    _attachedLibrary('מסד רגיל', source: _attachedSource),
    _attachedLibrary(longDb, source: _attachedSource),
    _attachedLibrary('שונה מקור', source: _attachedSource, mismatch: true),
    _attachedLibrary('ללא מקור'),
    _attachedLibrary(
      'כונן מנותק',
      status: AttachedLibraryStatus.unreachable,
    ),
    _attachedLibrary(
      'מסד פגום',
      status: AttachedLibraryStatus.invalid,
      problem: AttachedLibraryProblem.notSqlite,
    ),
    _attachedLibrary('מוסתר', hidden: true),
    _attachedLibrary('מועתק', mode: AttachedLibraryMode.copy),
  ];
  final updateStatuses = <String, AttachedUpdateStatus>{
    'C:/dbs/מסד רגיל.db': AttachedUpdateAvailable(_attachedOffer()),
    'C:/dbs/$longDb.db': AttachedUpdateInProgress(
      _attachedOffer(),
      phase: AttachedUpdatePhase.download,
      received: 5 * 1024 * 1024,
      total: 12 * 1024 * 1024,
    ),
    'C:/dbs/שונה מקור.db': const AttachedUpdateFailed(
      AttachedUpdateError.verifyFailed,
    ),
  };

  Widget Function(Widget) attachedApp(
    List<AttachedLibrary> libraries,
    Map<String, AttachedUpdateStatus> statuses,
  ) =>
      (app) => BlocProvider<AttachedLibrariesBloc>(
        create: (_) => AttachedLibrariesBloc(
          addLibraryEvent: (_) {},
          repository: _FakeAttachedRepository(libraries),
          updates: _FakeAttachedUpdates()..notifier.value = statuses,
        ),
        child: app,
      );

  testResponsive(
    'מסדים מצורפים: רשימה ארוכה בכל המצבים',
    build: (_) => const SingleChildScrollView(
      padding: EdgeInsets.all(16),
      child: AttachedLibrariesPanel(supportsLinking: true),
    ),
    wrapApp: attachedApp(attachedLibraries, updateStatuses),
    verify: (tester, run) async {
      await expectReachable(
        tester,
        run,
        find.text('עדכן').first,
        name: 'כפתור "עדכן"',
        scrollable: find.byType(Scrollable).first,
      );
    },
  );
  testResponsive(
    'מסדים מצורפים: רשימה ריקה',
    build: (_) => const SingleChildScrollView(
      padding: EdgeInsets.all(16),
      child: AttachedLibrariesPanel(supportsLinking: true),
    ),
    wrapApp: attachedApp(const [], const {}),
  );
  testResponsive(
    'מסדים מצורפים: מובייל בלי קישור, 40 מסדים',
    build: (_) => const SingleChildScrollView(
      padding: EdgeInsets.all(16),
      child: AttachedLibrariesPanel(supportsLinking: false),
    ),
    wrapApp: attachedApp([
      for (var i = 0; i < 40; i++)
        _attachedLibrary('מסד $i', source: _attachedSource),
    ], const {}),
  );

  // שורת העדכון בכל מצביה.
  final rowStatuses = <String, AttachedUpdateStatus>{
    'בדיקה': const AttachedUpdateIdle(),
    'בודק': const AttachedUpdateChecking(),
    'מעודכן': const AttachedUpdateUpToDate(),
    'זמין': AttachedUpdateAvailable(_attachedOffer()),
    'הורדה': AttachedUpdateInProgress(
      _attachedOffer(),
      phase: AttachedUpdatePhase.download,
      received: 1024 * 1024 * 700,
      total: 1024 * 1024 * 1024 * 3,
    ),
    'WiFi': AttachedUpdateInProgress(
      _attachedOffer(),
      phase: AttachedUpdatePhase.waitingForWifi,
    ),
    'התקנה': AttachedUpdateInProgress(
      _attachedOffer(),
      phase: AttachedUpdatePhase.install,
    ),
    'הותקן': const AttachedUpdateInstalled(7),
    'שגיאה עם הצעה': AttachedUpdateFailed(
      AttachedUpdateError.verifyFailed,
      offer: _attachedOffer(),
    ),
    'אין מקום': const AttachedUpdateFailed(
      AttachedUpdateError.noSpace,
      requiredBytes: 1024 * 1024 * 1024 * 8,
    ),
  };
  for (final entry in rowStatuses.entries) {
    testResponsiveAnimating(
      'שורת עדכון מסד: ${entry.key}',
      build: (_) => Padding(
        padding: const EdgeInsets.all(16),
        child: AttachedLibraryUpdateRow(
          status: entry.value,
          onCheck: () {},
          onInstall: (_) {},
          onCancel: () {},
        ),
      ),
      wrapApp: (app) => app,
      verify: (tester, run) async {
        for (final label in const ['בדוק עדכונים', 'עדכן', 'ביטול']) {
          if (find.text(label).evaluate().isEmpty) continue;
          expectVisible(tester, run, find.text(label), name: 'כפתור "$label"');
        }
        expectNoClippedText(tester, run, within: find.byType(Padding).first);
      },
    );
  }

  testResponsive(
    'מסדים מצורפים: דיאלוג אישור עדכון עם הערות ארוכות',
    build: (_) => Builder(
      builder: (context) => Center(
        child: TextButton(
          onPressed: () => confirmAttachedUpdate(
            context,
            _attachedLibrary(longDb, source: _attachedSource),
            _attachedOffer(notes: List.filled(60, 'שורת הערות ארוכה. ').join()),
          ),
          child: const Text('פתח'),
        ),
      ),
    ),
    act: (tester, run) async {
      await tester.tap(find.text('פתח'));
      await tester.pumpAndSettle();
    },
    verify: (tester, run) async {
      expectInsideViewport(tester, run, find.byType(Dialog), name: 'הדיאלוג');
      expectVisible(tester, run, find.text('עדכן'), name: 'כפתור "עדכן"');
      expectVisible(tester, run, find.text('ביטול'), name: 'כפתור "ביטול"');
    },
  );

  // ── "מה חדש בספרים" ────────────────────────────────────────────────────
  String changesNotes(int version, int books) {
    final buffer = StringBuffer()
      ..write('# גרסת ספרייה $version\n\n**עדכון א\' חשון תשפ"ז**\n')
      ..write('\n## התווספו הספרים הבאים:\n');
    for (var i = 0; i < books; i++) {
      buffer.write('* ספרות/הלכה/ספר $i\n');
    }
    buffer
      ..write('\n## השתנו הספרים הבאים:\n')
      ..write('* $_longTitle - שינוי מהדורה ל-מהדורה ב (שונה גם מיקומו)\n');
    return buffer.toString();
  }

  for (final (name, notes) in [
    (
      'קטן',
      [
        LibraryChangesNote(
          releaseTag: 'v1',
          markdown: changesNotes(1, 3),
          path: 'v1.md',
        ),
      ],
    ),
    (
      'מאות פריטים בכמה גרסאות',
      [
        for (var v = 0; v < 4; v++)
          LibraryChangesNote(
            releaseTag: 'v$v',
            markdown: changesNotes(v, 150),
            path: 'v$v.md',
          ),
      ],
    ),
    ('ריק', <LibraryChangesNote>[]),
  ]) {
    testResponsive(
      'מה חדש בספרים: $name',
      build: (_) => Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => showLibraryChangesDialog(context, notes),
            child: const Text('פתח'),
          ),
        ),
      ),
      act: (tester, run) async {
        await tester.tap(find.text('פתח'));
        await tester.pumpAndSettle();
      },
      verify: (tester, run) async {
        expectInsideViewport(tester, run, find.byType(Dialog), name: 'הדיאלוג');
        expectVisible(tester, run, find.text('סגור'), name: 'כפתור "סגור"');
        // בלי הערות עדכון נפתח דיאלוג הודעה פשוט, בלי חיפוש.
        if (notes.isNotEmpty) {
          expectVisible(
            tester,
            run,
            find.byType(TextField),
            name: 'שדה חיפוש ספר ברשימה',
          );
        }
      },
    );
  }
  // ── הגדרת ספרייה (התקנה ראשונית ועדכון מיקום) ───────────────────────────
  final longPath =
      r'C:\Users\Someone\Documents\Otzaria\ספרייה עם נתיב ארוך מאוד\תת תיקייה\עוד תת תיקייה\ספריית אוצריא';
  final setupStates = <String, EmptyLibraryState>{
    'התחלה': const EmptyLibraryInitial(),
    'הורדה חסומה עם סיבה ארוכה': EmptyLibraryInitial(
      downloadDisabledReason: 'ההורדה אינה זמינה כעת. ' * 6,
    ),
    'נתיב נבחר': EmptyLibraryDirectorySelected(selectedPath: longPath),
    'שגיאה': EmptyLibraryError(
      errorMessage: 'לא ניתן לפתוח את התיקייה שנבחרה. ' * 5,
      selectedPath: longPath,
    ),
    'הורדה': const EmptyLibraryDownloading(
      progress: 0.4,
      message: 'מוריד את הספרייה, נשארו כ-12 דקות (3.2GB מתוך 8.0GB)',
      cancellable: true,
    ),
    'חילוץ': EmptyLibraryExtracting(
      selectedPath: longPath,
      progress: 0.7,
      message: 'מחלץ קבצים מהארכיון ומעתיק אותם ליעד, אנא המתן',
      cancellable: true,
    ),
    'טעינה': EmptyLibraryLoading(selectedPath: longPath),
  };
  for (final hasLibrary in const [false, true]) {
    for (final entry in setupStates.entries) {
      testResponsiveAnimating(
        '${hasLibrary ? 'עדכון' : 'הגדרת'} ספרייה, דיאלוג: ${entry.key}',
        build: (_) => Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () {
                debugCreateLibrarySetupBloc = () {
                  final bloc = _MockEmptyLibraryBloc();
                  whenListen(
                    bloc,
                    const Stream<EmptyLibraryState>.empty(),
                    initialState: entry.value,
                  );
                  return bloc;
                };
                showLibrarySetupDialog(
                  context: context,
                  defaultTargetPath: longPath,
                  currentLibraryPath: hasLibrary ? '$longPath/books' : null,
                );
              },
              child: const Text('פתח'),
            ),
          ),
        ),
        wrapApp: (app) => app,
        verify: (tester, run) async {
          addTearDown(() => debugCreateLibrarySetupBloc = null);
          await tester.tap(find.text('פתח'));
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expectInsideViewport(
            tester,
            run,
            find.byType(Dialog),
            name: 'הדיאלוג',
          );
          final working = entry.value.isLoading;
          if (!working) {
            expectVisible(tester, run, find.text('ביטול'), name: 'ביטול');
            expectVisible(tester, run, find.text('אישור'), name: 'אישור');
          } else if (entry.value is EmptyLibraryExtracting ||
              entry.value is EmptyLibraryDownloading) {
            expectVisible(tester, run, find.text('ביטול'), name: 'ביטול');
          }
        },
      );
    }
  }
  // ── שינוי גודל וצפיפות תוך כדי עבודה ─────────────────────────────────────
  // הטקסט שבשדה, התיקייה הפתוחה והמיקום בעץ נשמרים כשהחלון משתנה, ושדה
  // החיפוש והכפתורים נשארים נגישים אחרי כל צעד.
  void resizeScene(String name, List<ResponsiveViewport> steps) {
    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      await loadGoldenFonts();
      final roboto = FontLoader('Roboto')
        ..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'));
      await roboto.load();
    });
    testWidgets('$name [${steps.map((s) => s.label).join(' -> ')}]', (
      tester,
    ) async {
      _openLibraryPanel();
      final wrap = _libraryApp(_setup(_bigLibrary()));
      Widget build(BuildContext _) => const SidePanelTestArea();
      final run = await pumpResponsive(
        tester,
        steps.first,
        build,
        wrapApp: wrap,
        scaffold: false,
      );
      final memory = LibraryPanelMemory.forWindow(AppWindowKeys.current);
      final query = FocusRepository().librarySearchController;
      try {
        await tapAndSettle(tester, panelRow('קטגוריה 0'));
        await tester.drag(panelTree, const Offset(0, -600));
        await tester.pumpAndSettle();
        query.text = 'בר';
        await tester.pump();
        final topRow = memory.topRow;
        expect(topRow, greaterThan(0));

        for (final step in steps.skip(1)) {
          tester.view.physicalSize = step.size;
          tester.platformDispatcher.textScaleFactorTestValue = step.textScale;
          DeviceChrome.debugMobileOverride = step.touch;
          final before = run.issues.length;
          await tester.pumpWidget(
            buildResponsiveApp(step, build, wrapApp: wrap, scaffold: false),
          );
          await tester.pumpAndSettle();
          for (var i = before; i < run.issues.length; i++) {
            run.issues[i] = ResponsiveIssue(
              run.issues[i].kind,
              '[${step.label}] ${run.issues[i].detail}',
            );
          }
          if (query.text != 'בר' ||
              memory.topRow != topRow ||
              memory.expandedPaths.length != 1) {
            run.add(
              ResponsiveIssue(
                'state-lost',
                'מצב החלונית השתנה ב-${step.label}: "${query.text}", '
                    'שורה ${memory.topRow} במקום $topRow, '
                    '${memory.expandedPaths.length} תיקיות פתוחות',
              ),
            );
          }
          final stepRun = ResponsiveRun(step);
          _libraryBarChecks(tester, stepRun);
          run.issues.addAll(stepRun.issues);
        }
        run.release();
        run.expectClean();
      } finally {
        run.release();
      }
    });
  }

  resizeScene('חלונית הספרייה: שינוי גודל חלון', const [
    ResponsiveViewport(1280, 800),
    ResponsiveViewport(320, 640, touch: true),
    ResponsiveViewport(800, 500),
    ResponsiveViewport(1280, 800),
  ]);
  resizeScene('חלונית הספרייה: הגדלת טקסט בחלון צר', const [
    ResponsiveViewport(320, 640),
    ResponsiveViewport(320, 640, textScale: 1.3),
    ResponsiveViewport(320, 640, textScale: 1.5),
    ResponsiveViewport(320, 640, textScale: 2.0),
    ResponsiveViewport(320, 640),
  ]);
  resizeScene('חלונית הספרייה: מעבר צפיפות', const [
    ResponsiveViewport(360, 640),
    ResponsiveViewport(360, 640, compact: true),
    ResponsiveViewport(1280, 800, compact: true),
    ResponsiveViewport(1280, 800),
  ]);

  // ── דיאלוגים ולוחות של הספרייה ──────────────────────────────────────────
  testResponsive(
    'פרטי קטגוריה: שם ותיאור ארוכים',
    build: (_) => Center(
      child: Builder(
        builder: (context) => TextButton(
          onPressed: () => showCategoryDetails(
            context,
            Category(
              title: _longTitle,
              description: List.filled(40, 'תיאור מורחב ארוך מאוד. ').join(),
              shortDescription: 'תיאור קצר של הקטגוריה. ' * 4,
              order: 0,
              subCategories: [],
              books: [],
              parent: null,
            ),
          ),
          child: const Text('פתח'),
        ),
      ),
    ),
    act: (tester, run) async {
      await tester.tap(find.text('פתח'));
      await tester.pumpAndSettle();
    },
    verify: (tester, run) async {
      expectInsideViewport(
        tester,
        run,
        find.byKey(const ValueKey('anchored-popover')),
        name: 'חלון המידע',
      );
      expectVisible(tester, run, find.byTooltip('סגור'), name: 'לחצן הסגירה');
    },
  );

  testResponsive(
    'גרסאות ספר: רשימה ארוכה והסבר',
    build: (_) => Builder(
      builder: (context) => Center(
        child: TextButton(
          onPressed: () {
            bookVersionsListProbeForTesting = (_) async => [
              for (var i = 0; i < 25; i++)
                BookVersionInfo(
                  versionTitle: 'Version $i',
                  heVersionTitle: 'מהדורה $i - $_longTitle',
                  versionNotes: 'הערות על המהדורה. ' * 6,
                  hasContent: i.isEven,
                ),
            ];
            showBookVersionsDialog(
              context,
              TextBook(title: _longTitle),
              hint: 'בחירת מהדורה פותחת את הספר בנוסח שלה. ' * 3,
            );
          },
          child: const Text('פתח'),
        ),
      ),
    ),
    act: (tester, run) async {
      addTearDown(() => bookVersionsListProbeForTesting = null);
      await tester.tap(find.text('פתח'));
      await tester.pumpAndSettle();
    },
    verify: (tester, run) async {
      expectInsideViewport(tester, run, find.byType(Dialog), name: 'הדיאלוג');
      expectVisible(tester, run, find.text('סגור'), name: 'כפתור "סגור"');
    },
  );

  // ── אזהרת אינדקס ────────────────────────────────────────────────────────
  for (final mode in IndexingWarningMode.values) {
    testResponsive(
      'אזהרת אינדקס: ${mode.name}',
      build: (_) => Padding(
        padding: const EdgeInsets.all(8),
        child: IndexingWarning(mode: mode, onDismiss: () {}),
      ),
      verify: (tester, run) async {
        expectNoClippedText(tester, run, within: find.byType(IndexingWarning));
        if (mode == IndexingWarningMode.inProgress) {
          expectVisible(
            tester,
            run,
            find.byTooltip('סגור'),
            name: 'סגירת האזהרה',
          );
        }
      },
    );
  }
  // ── אינדקס קישורים חיצוניים (הגדרות הספרייה) ─────────────────────────────
  final linkStates = <String, void Function(_FakeLinks)>{
    'מעודכן': (_) {},
    'בנייה': (l) => l.buildProgress.value = const {
      'dbA': ExternalLinkBuildProgress(done: 1520000, total: 2167384),
    },
    'מושהה': (l) {
      l.buildProgress.value = const {
        'dbA': ExternalLinkBuildProgress(done: 1520000, total: 2167384),
      };
      l.buildPaused.value = true;
    },
    'לא הושלם': (l) => l.incompleteSlugs.value = {'dbA'},
    'יותר מדי שורות': (l) => l.tooLargeSlugs.value = {'dbA'},
  };
  for (final entry in linkStates.entries) {
    final links = _FakeLinks()..let(entry.value);
    testResponsive(
      'אינדקס קישורים: ${entry.key}',
      build: (_) => SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: ExternalLinkIndexTile(
          slugs: const ['dbA'],
          links: links,
        ),
      ),
      verify: (tester, run) async {
        for (final label in const [
          'המשך',
          'עצור',
          'המשך בנייה',
          'בנה מחדש',
          'איפוס',
        ]) {
          if (find.text(label).evaluate().isEmpty) continue;
          await expectReachable(
            tester,
            run,
            find.text(label),
            name: 'כפתור "$label"',
            scrollable: find.byType(Scrollable).first,
          );
        }
      },
    );
  }

  // ── עדכון התוכנה: שבב וחלון (Windows, Linux, macOS) ──────────────────────
  for (final status in const [
    UpdatStatus.available,
    UpdatStatus.downloading,
    UpdatStatus.readyToInstall,
  ]) {
    testResponsiveAnimating(
      'עדכון תוכנה, שבב: ${status.name}',
      build: (context) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: hebrewFlatChip(
          context: context,
          latestVersion: '0.9.99.12',
          appVersion: '0.9.98',
          status: status,
          checkForUpdate: () {},
          openDialog: () {},
          startUpdate: () {},
          launchInstaller: () async {},
          dismissUpdate: () {},
        ),
      ),
      wrapApp: (app) => app,
      verify: (tester, run) async {
        expectVisible(tester, run, find.byType(StatusChip), name: 'השבב');
      },
    );
  }

  testResponsive(
    'עדכון תוכנה, חלון: יומן שינויים ארוך',
    build: (_) => Builder(
      builder: (context) => Center(
        child: TextButton(
          onPressed: () => hebrewDefaultDialog(
            context: context,
            latestVersion: '0.9.99.12',
            appVersion: '0.9.98',
            status: UpdatStatus.availableWithChangelog,
            changelog: [
              '## מה חדש',
              for (var i = 0; i < 40; i++)
                '* שינוי מספר $i עם תיאור ארוך שממשיך ועוד ממשיך וכולל ${'מילים ' * 8}',
            ].join('\n'),
            checkForUpdate: () {},
            openDialog: () {},
            startUpdate: () {},
            launchInstaller: () async {},
            dismissUpdate: () {},
          ),
          child: const Text('פתח'),
        ),
      ),
    ),
    act: (tester, run) async {
      await tester.tap(find.text('פתח'));
      await tester.pumpAndSettle();
    },
    verify: (tester, run) async {
      expectInsideViewport(tester, run, find.byType(Dialog), name: 'הדיאלוג');
      expectVisible(tester, run, find.text('עדכן כעת'), name: 'עדכן כעת');
      expectVisible(tester, run, find.text('מאוחר יותר'), name: 'מאוחר יותר');
    },
  );
}

// ── עזרים של המסדים המצורפים ──────────────────────────────────────────────

const _attachedSource = AttachedLibraryUpdateSource(
  libraryId: 'lib-a',
  manifestUrl: 'https://updates.example.org/a/manifest.json',
  publicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
);

class _FakeAttachedRepository extends AttachedLibrariesRepository {
  _FakeAttachedRepository(this.items) : super(copyByDefault: false);

  final List<AttachedLibrary> items;

  @override
  List<AttachedLibrary> get libraries => items;

  @override
  List<String> get folders => const [r'D:\מסדים\תיקייה עם שם ארוך מאוד'];

  @override
  Stream<Set<String>> get changes => const Stream.empty();
}

class _FakeAttachedUpdates extends AttachedLibraryUpdateService {
  final notifier = ValueNotifier<Map<String, AttachedUpdateStatus>>({});

  @override
  ValueListenable<Map<String, AttachedUpdateStatus>> get statuses => notifier;

  @override
  AttachedUpdateStatus statusOf(AttachedLibrary library) =>
      notifier.value[library.path] ?? const AttachedUpdateIdle();

  @override
  Future<void> restorePending() async {}
}

AttachedLibrary _attachedLibrary(
  String name, {
  AttachedLibraryUpdateSource? source,
  bool mismatch = false,
  AttachedLibraryMode mode = AttachedLibraryMode.link,
  AttachedLibraryStatus status = AttachedLibraryStatus.ok,
  AttachedLibraryProblem? problem,
  bool hidden = false,
}) => AttachedLibrary(
  slug: name,
  displayName: name,
  path: 'C:/dbs/$name.db',
  mode: mode,
  status: status,
  problem: problem,
  hidden: hidden,
  bookCount: 12345,
  capabilities: AttachedLibraryCapability.values.toSet(),
  addedAt: DateTime(2026),
  updateSource: source,
  updateSourceMismatch: mismatch,
  fingerprint: const AttachedLibraryFingerprint(
    size: 1,
    modifiedMs: 1,
    dbVersion: '1',
  ),
);

AttachedUpdateOffer _attachedOffer({String notes = 'הערות שחרור'}) =>
    AttachedUpdateOffer(
      manifest: AttachedUpdateManifest(
        libraryId: 'lib-a',
        dbVersion: 2,
        releaseNotes: notes,
        full: const AttachedUpdateArtifact(
          compression: AttachedUpdateCompression.zstd,
          size: 3 * 1024 * 1024,
          sha256: '',
          parts: [
            AttachedUpdatePart(
              url: 'https://a.example.net/p1',
              size: 1024 * 1024,
              sha256: '',
            ),
          ],
        ),
      ),
      manifestBytes: Uint8List(0),
      signature: Uint8List(0),
      domain: 'updates.example.org',
    );

class _MockEmptyLibraryBloc
    extends MockBloc<EmptyLibraryEvent, EmptyLibraryState>
    implements EmptyLibraryBloc {}

class _FakeLinks extends ExternalLinkRepository {
  void let(void Function(_FakeLinks) configure) => configure(this);

  @override
  void cancelBuild() {}

  @override
  void resumeBuild() {}

  @override
  void requestResume(String slug) {}

  @override
  void requestRebuild(String slug) {}
}
