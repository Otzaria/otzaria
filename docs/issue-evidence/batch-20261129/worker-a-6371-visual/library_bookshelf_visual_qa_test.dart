import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/library/models/library_navigation_history.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/library_browser.dart';
import 'package:otzaria/library/view/grid_items.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:provider/provider.dart';

import '../test_helpers/memory_cache_provider.dart';
import '../support/golden_fonts.dart';

import 'package:otzaria/theme/theme_exports.dart';

class _MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {
  @override
  final navigationHistory = LibraryNavigationHistory();
}

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _MockNavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _MockLibraryUpdateBloc
    extends MockBloc<LibraryUpdateEvent, LibraryUpdateState>
    implements LibraryUpdateBloc {}

class _MockTabsBloc extends MockBloc<TabsEvent, TabsState>
    implements TabsBloc {}

class _MockHistoryBloc extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc {}

class _StubCalendarCubit extends Cubit<CalendarState> implements CalendarCubit {
  _StubCalendarCubit(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _visualRoot = ValueKey('bookshelf-visual-root');

class _Harness {
  final settingsBloc = _MockSettingsBloc();
  final settingsStates = StreamController<SettingsState>.broadcast();
  final libraryBloc = _MockLibraryBloc();
  final libraryStates = StreamController<LibraryState>.broadcast();
  final navigationBloc = _MockNavigationBloc();
  final tabsBloc = _MockTabsBloc();
  final historyBloc = _MockHistoryBloc();
}

Future<_Harness> _pumpBrowser(
  WidgetTester tester, {
  required List<Book> books,
  required String viewMode,
  List<OpenedTab> openTabs = const [],
  List<Book>? searchResults,
  bool previewEnabled = false,
  required double width,
  required double scale,
  required String theme,
}) async {
  final h = _Harness();
  final categories = [
    for (final title in ['הלכה', 'פרשנות', 'מחשבת ישראל'])
      Category(
        title: title,
        description: 'מדף בדיקה',
        shortDescription: '',
        order: 0,
        subCategories: [],
        books: [],
        parent: null,
      ),
  ];
  final library = Library(categories: categories)..books.addAll(books);
  for (final category in categories) {
    category.parent = library;
    category.books.add(TextBook(title: '${category.title} — ספר בדיקה'));
  }
  final settingsBloc = h.settingsBloc;
  final libraryUpdateBloc = _MockLibraryUpdateBloc();
  final calendarCubit = _StubCalendarCubit(CalendarState.initial());

  whenListen(
    h.libraryBloc,
    h.libraryStates.stream,
    initialState: LibraryState(
      library: library,
      currentCategory: library,
      searchResults: searchResults,
    ),
  );
  whenListen(
    settingsBloc,
    h.settingsStates.stream,
    initialState: SettingsState.initial().copyWith(
      libraryViewMode: viewMode,
      libraryShowPreview: previewEnabled,
    ),
  );
  whenListen(
    h.navigationBloc,
    const Stream<NavigationState>.empty(),
    initialState: const NavigationState(currentScreen: Screen.library),
  );
  whenListen(
    libraryUpdateBloc,
    const Stream<LibraryUpdateState>.empty(),
    initialState: const LibraryUpdateState(),
  );
  whenListen(
    h.tabsBloc,
    const Stream<TabsState>.empty(),
    initialState: TabsState(tabs: openTabs, currentTabIndex: 0),
  );
  whenListen(
    h.historyBloc,
    const Stream<HistoryState>.empty(),
    initialState: HistoryInitial(),
  );

  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 900);
  addTearDown(() async {
    try {
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      tester.view.reset();
      await Future.wait([
        h.libraryStates.close(),
        h.settingsStates.close(),
        settingsBloc.close(),
        h.navigationBloc.close(),
        libraryUpdateBloc.close(),
        h.tabsBloc.close(),
        h.historyBloc.close(),
        calendarCubit.close(),
      ]);
    }
  });

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<FocusRepository>.value(value: FocusRepository()),
        BlocProvider<LibraryBloc>(create: (_) => h.libraryBloc),
        BlocProvider<SettingsBloc>.value(value: settingsBloc),
        BlocProvider<NavigationBloc>.value(value: h.navigationBloc),
        BlocProvider<LibraryUpdateBloc>.value(value: libraryUpdateBloc),
        BlocProvider<CalendarCubit>.value(value: calendarCubit),
        BlocProvider<TabsBloc>.value(value: h.tabsBloc),
        BlocProvider<HistoryBloc>.value(value: h.historyBloc),
        BlocProvider<CustomFoldersBloc>(
          create: (_) => CustomFoldersBloc(addLibraryEvent: (_) {}),
        ),
      ],
      child: RepaintBoundary(
        key: _visualRoot,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _theme(theme),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: child!,
            ),
          ),
          home: const LibraryBrowser(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return h;
}

ThemeData _theme(String name) {
  final seed = name == 'white'
      ? AppSeedColors.white
      : AppSeedColors.defaultLight;
  final scheme = AppThemeData.createColorScheme(
    seed,
    name == 'dark' ? Brightness.dark : Brightness.light,
  );
  final base = name == 'dark'
      ? AppThemeData.dark(scheme, compactMenuMode: false)
      : AppThemeData.light(
          scheme,
          compactMenuMode: false,
          variant: AppThemeVariant.ofSeed(seed),
        );
  return base.copyWith(platform: TargetPlatform.windows);
}

Future<void> _capture(
  WidgetTester tester,
  String directory,
  String name,
  Map<String, Object> facts,
) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_visualRoot),
  );
  expect(boundary.debugNeedsPaint, isFalse);
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      expect(data, isNotNull);
      final bytes = data!.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final out = Directory(directory);
      await out.create(recursive: true);
      await File('${out.path}/$name.png').writeAsBytes(bytes, flush: true);
      await File('${out.path}/$name.json').writeAsString(
        const JsonEncoder.withIndent('  ').convert({
          ...facts,
          'width': image.width,
          'height': image.height,
          'bytes': bytes.length,
          'scope': 'Production LibraryBrowser and book/category cards in a widget-test host',
          'nativeManualRun': false,
          'font': 'Repository Rubik font; not native Segoe UI',
        }),
        flush: true,
      );
    } finally {
      image.dispose();
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final stage = Platform.environment['BOOKSHELF_QA_STAGE'];
  final directory = Platform.environment['BOOKSHELF_QA_OUTPUT_DIR'];
  if ((stage != 'before' && stage != 'after') || directory == null) {
    throw StateError(
      'Set BOOKSHELF_QA_STAGE=before/after and BOOKSHELF_QA_OUTPUT_DIR.',
    );
  }
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await loadGoldenFonts();
    await (FontLoader(
      'Roboto',
    )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
  });
  for (final width in [360.0, 1440.0]) {
    for (final scale in [1.0, 1.3]) {
      for (final theme in ['light', 'dark', 'white']) {
        testWidgets('$stage library $width/$scale/$theme', (tester) async {
          final books = [
            TextBook(title: 'משנה תורה — ספר אהבה', author: 'רבי משה בן מימון'),
            TextBook(title: 'שולחן ערוך אורח חיים', author: 'רבי יוסף קארו'),
            TextBook(
              title: 'משנה ברורה עם ביאור הלכה ושער הציון',
              author: 'רבי ישראל מאיר הכהן',
            ),
            TextBook(title: 'ערוך השולחן', author: 'רבי יחיאל מיכל אפשטיין'),
            TextBook(title: 'פרי מגדים משבצות זהב', author: 'רבי יוסף תאומים'),
            TextBook(title: 'פרי מגדים אשל אברהם', author: 'רבי יוסף תאומים'),
          ];
          final h = await _pumpBrowser(
            tester,
            books: books,
            viewMode: stage == 'after' ? 'bookshelf' : 'grid',
            width: width,
            scale: scale,
            theme: theme,
          );
          expect(find.byType(LibraryBrowser), findsOneWidget);
          expect(find.byType(BookGridItem), findsWidgets);
          final spines = find.byWidgetPredicate(
            (widget) => widget.runtimeType.toString() == 'BookSpineContent',
          );
          expect(spines, stage == 'after' ? findsWidgets : findsNothing);
          final browserState = tester.state(find.byType(LibraryBrowser));
          await _capture(
            tester,
            directory,
            '$stage-${width.toInt()}-${scale.toStringAsFixed(1)}-$theme',
            {
              'stage': stage!,
              'viewMode': h.settingsBloc.state.libraryViewMode,
              'scale': scale,
              'theme': theme,
            },
          );
          // The screenshot host retains the actual browser state while returning
          // to the existing horizontal cards; no fixture rebuild masks the change.
          if (stage == 'after') {
            h.settingsStates.add(
              h.settingsBloc.state.copyWith(libraryViewMode: 'grid'),
            );
            await tester.pumpAndSettle();
            expect(
              tester.state(find.byType(LibraryBrowser)),
              same(browserState),
            );
            expect(spines, findsNothing);
          }
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
