import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/library_browser.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:provider/provider.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';

import '../../support/golden_fonts.dart';
import '../../test_helpers/memory_cache_provider.dart';

const _label = 'דיווח על בעיה בספרייה';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGoldenFonts);
  late _Launcher launcher;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    launcher = _Launcher();
    final original = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = original);
  });

  Future<LibraryBloc> pumpBrowser(
    WidgetTester tester, {
    double width = 1200,
    double scale = 1,
    String theme = 'light',
    List<Book> books = const [],
    bool preview = false,
    SettingsLanguage language = SettingsLanguage.hebrew,
  }) async {
    final libraryBloc = (await tester.runAsync(() async {
      final library = Library(categories: [])..books.addAll(books);
      final repository = DataRepository()..library = Future.value(library);
      addTearDown(repository.invalidateLibraryCache);
      return LibraryBloc(repository: repository)..emit(
        LibraryState(
          library: library,
          currentCategory: library,
          searchResults: books,
        ),
      );
    }))!;
    final settings = _SettingsBloc();
    whenListen(
      settings,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(
        libraryShowPreview: preview,
      ),
    );
    final navigation = _NavigationBloc();
    whenListen(
      navigation,
      const Stream<NavigationState>.empty(),
      initialState: const NavigationState(currentScreen: Screen.library),
    );
    final update = _UpdateBloc();
    whenListen(
      update,
      const Stream<LibraryUpdateState>.empty(),
      initialState: const LibraryUpdateState(),
    );
    final folders = _FoldersBloc();
    whenListen(
      folders,
      const Stream<CustomFoldersState>.empty(),
      initialState: const CustomFoldersState(),
    );
    final calendar = _Calendar(
      CalendarState.initial().copyWith(
        todayGregorianDate: DateTime(2026, 11, 29),
      ),
    );
    final window = AppWindowKeys();
    AppWindowKeys.activate(window);
    final focus = FocusRepository.forWindow(window);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 850);
    final seed = theme == 'white' ? Colors.white : Colors.blue;
    final brightness = theme == 'dark' ? Brightness.dark : Brightness.light;
    final appTheme = AppThemeData.light(
      AppThemeData.createColorScheme(seed, brightness),
      compactMenuMode: false,
      variant: AppThemeVariant.ofSeed(seed),
    ).copyWith(platform: goldenPlatform);

    addTearDown(() async {
      UiSnack.hide(window: window);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      for (final bloc in [
        libraryBloc,
        settings,
        navigation,
        update,
        folders,
        calendar,
      ]) {
        await bloc.close();
      }
      focus.resetForTesting();
      focus.librarySearchFocusNode.dispose();
      focus.findRefSearchFocusNode.dispose();
      focus.librarySearchController.dispose();
      focus.findRefSearchController.dispose();
      tester.view.reset();
      AppWindowKeys.resetForTest();
    });
    await tester.pumpWidget(
      SettingsTextScope(
        language: language,
        child: MaterialApp(
          navigatorKey: window.navigator,
          theme: appTheme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: child!,
            ),
          ),
          home: MultiProvider(
            providers: [
              Provider<FocusRepository>.value(value: focus),
              BlocProvider<LibraryBloc>.value(value: libraryBloc),
              BlocProvider<SettingsBloc>.value(value: settings),
              BlocProvider<NavigationBloc>.value(value: navigation),
              BlocProvider<LibraryUpdateBloc>.value(value: update),
              BlocProvider<CustomFoldersBloc>.value(value: folders),
              BlocProvider<CalendarCubit>.value(value: calendar),
            ],
            child: const LibraryBrowser(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return libraryBloc;
  }

  Future<void> expectDraftOpened(WidgetTester tester) async {
    for (var i = 0; i < 100 && launcher.urls.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    expect(launcher.urls, hasLength(1));
    expect(
      Uri.parse(launcher.urls.single).path,
      '/Otzaria/otzaria-library/issues/new',
    );
    expect(tester.takeException(), isNull);
  }

  Future<void> openReport(
    WidgetTester tester, {
    String label = _label,
    String overflow = 'עוד פעולות',
  }) async {
    final button = find.byTooltip(label);
    if (button.evaluate().isNotEmpty) {
      await tester.tap(button);
    } else {
      await tester.tap(find.byTooltip(overflow));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
    }
    await expectDraftOpened(tester);
  }

  for (final theme in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1200.0]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets(
          'פעולה נגישה ללא גלישה: $theme, width=$width, scale=$scale',
          (tester) async {
            await pumpBrowser(tester, theme: theme, width: width, scale: scale);
            expect(tester.takeException(), isNull);
            await openReport(tester);
            expect(
              Uri.parse(launcher.urls.single).queryParameters['body'],
              contains('הספרייה כולה'),
            );
          },
        );
      }
    }
  }

  for (final count in [1, 2]) {
    testWidgets('בחירה מפורשת של $count ספרים כשהתצוגה המקדימה סגורה', (
      tester,
    ) async {
      final books = [
        TextBook(title: 'ספר ראשון', id: 7),
        TextBook(title: 'ספר שני', id: 8),
      ];
      final bloc = await pumpBrowser(tester, books: books);
      for (final book in books.take(count)) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.tap(find.text(book.title));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect(bloc.state.previewBook, isNull);
      expect(
        find.text(count == 1 ? 'ספר אחד נבחר' : '2 ספרים נבחרו'),
        findsOneWidget,
      );
      await openReport(tester);
      expect(
        Uri.parse(launcher.urls.single).queryParameters['title'],
        count == 1 ? 'בעיה בספר: ספר ראשון' : 'בעיה בספרייה',
      );
    });
  }

  Future<void> search(
    WidgetTester tester,
    LibraryBloc bloc,
    String query,
  ) async {
    await tester.runAsync(() async {
      final updated = bloc.stream.firstWhere(
        (state) => state.searchQuery == query,
      );
      bloc.add(UpdateSearchQuery(query));
      await updated;
      final finished = bloc.stream
          .skipWhile((state) => !state.isSearching)
          .firstWhere((state) => !state.isSearching);
      bloc.add(const SearchBooks(showLocalHebrewBooks: false));
      await finished;
    });
    await tester.pumpAndSettle();
  }

  testWidgets('תוצאה אוטומטית בחלונית סגורה אינה מצורפת לדיווח', (
    tester,
  ) async {
    final book = TextBook(title: 'ספר אישי', id: 7, source: BookSource.user);
    final bloc = await pumpBrowser(tester, books: [book]);
    await search(tester, bloc, 'אישי');
    expect(bloc.state.searchResults, [book]);
    expect(bloc.state.previewBook, same(book));
    await openReport(tester);
    final draft = Uri.parse(launcher.urls.single).queryParameters;
    expect(draft['title'], 'בעיה בספרייה');
    expect(draft['body'], isNot(contains(book.title)));
  });

  for (final stale in [false, true]) {
    testWidgets('דיווח מחלונית תצוגה פתוחה: תוצאה מיושנת=$stale', (
      tester,
    ) async {
      final book = ExternalLibraryBook(title: 'קטלוג חיצוני', id: 7, link: '');
      final bloc = await pumpBrowser(tester, books: [book], preview: true);
      await search(tester, bloc, 'קטלוג');
      expect(bloc.state.searchResults, [book]);
      if (stale) {
        await search(tester, bloc, 'אין התאמה');
        expect(bloc.state.searchResults, isEmpty);
      }
      expect(bloc.state.previewBook, same(book));
      await openReport(tester);
      expect(
        Uri.parse(launcher.urls.single).queryParameters['title'],
        stale ? 'בעיה בספרייה' : 'בעיה בספר: קטלוג חיצוני',
      );
    });
  }

  testWidgets('הפעולה וה־overflow מתורגמים באנגלית', (tester) async {
    await pumpBrowser(tester, width: 360, language: SettingsLanguage.english);
    await openReport(
      tester,
      label: 'Report a library problem',
      overflow: 'More Actions',
    );
  });

  Future<void> tabTo(WidgetTester tester, Finder finder) async {
    final action = finder.evaluate().single;
    bool isFocused() {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused == null) return false;
      var found = identical(focused, action);
      focused.visitAncestorElements((ancestor) {
        if (identical(ancestor, action)) found = true;
        return !found;
      });
      return found;
    }

    for (var i = 0; i < 30 && !isFocused(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(isFocused(), isTrue);
  }

  testWidgets('Tab מגיע לפעולה ו־Enter פותח טיוטה אחת', (tester) async {
    await pumpBrowser(tester);
    await tabTo(tester, find.byTooltip(_label));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await expectDraftOpened(tester);
  });

  testWidgets('מקלדת פותחת טיוטה מתוך תפריט הפעולות בחלון צר', (tester) async {
    await pumpBrowser(tester, width: 360, scale: 1.3);
    await tabTo(tester, find.byTooltip('עוד פעולות'));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tabTo(
      tester,
      find.ancestor(
        of: find.text(_label),
        matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await expectDraftOpened(tester);
  });
}

class _SettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _NavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _UpdateBloc extends MockBloc<LibraryUpdateEvent, LibraryUpdateState>
    implements LibraryUpdateBloc {}

class _FoldersBloc extends MockBloc<CustomFoldersEvent, CustomFoldersState>
    implements CustomFoldersBloc {}

class _Calendar extends Cubit<CalendarState> implements CalendarCubit {
  _Calendar(super.initialState);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Launcher extends UrlLauncherPlatform {
  final urls = <String>[];
  @override
  LinkDelegate? get linkDelegate => null;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    urls.add(url);
    return true;
  }
}
