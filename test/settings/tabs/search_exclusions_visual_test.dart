import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/attached_libraries/bloc/attached_libraries_bloc.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/hidden/hidden_library_store.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/settings/tabs/library_settings_tab.dart';
import 'package:otzaria/settings/widgets/settings_card.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../../goldens/golden_harness.dart';
import '../../helpers/memory_settings_cache.dart';
import '../../support/golden_fonts.dart';

class _OpenEngine implements SearchEngine {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('$invocation');
}

class _LibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

class _SettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _NavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _AttachedLibrariesBloc
    extends MockBloc<AttachedLibrariesEvent, AttachedLibrariesState>
    implements AttachedLibrariesBloc {}

class _IndexingBloc extends MockBloc<IndexingEvent, IndexingState>
    implements IndexingBloc {}

class _CustomFoldersBloc
    extends MockBloc<CustomFoldersEvent, CustomFoldersState>
    implements CustomFoldersBloc {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final before = Platform.environment['ISSUE4003_CAPTURE'] == 'before';
  late Directory root;

  setUpAll(() async {
    await loadGoldenFonts();
    root = await Directory.systemTemp.createTemp('search_exclusions_visual_');
    File('${root.path}/${AppPaths.portableMarkerFileName}').createSync();
    AppPaths.debugOverrideResolvedExecutable('${root.path}/otzaria.exe');
    AppPaths.debugOverrideDataRootPath(root.path);
  });

  tearDownAll(() async {
    AppPaths.debugOverrideResolvedExecutable(null);
    AppPaths.debugOverrideDataRootPath(null);
    await root.delete(recursive: true);
  });

  for (final scenario in [
    (
      name: 'desktop',
      size: const Size(1400, 900),
      brightness: Brightness.light,
      white: false,
    ),
    (
      name: 'mobile-light',
      size: const Size(360, 640),
      brightness: Brightness.light,
      white: false,
    ),
    (
      name: 'mobile-dark',
      size: const Size(360, 640),
      brightness: Brightness.dark,
      white: false,
    ),
    (
      name: 'mobile-white',
      size: const Size(360, 640),
      brightness: Brightness.light,
      white: true,
    ),
  ]) {
    testWidgets(
      'החרגות חיפוש: כרטיס ובורר קריאים ב-${scenario.name}',
      (tester) async {
        tester.view.physicalSize = scenario.size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await Settings.init(cacheProvider: MemorySettingsCache());
        await const HiddenLibraryStore().resetRuntimeStateForAppRestart();
        await Settings.setValue<String>(
          SettingsRepository.keyLibraryPath,
          '${root.path}/books',
        );
        final library = _library();
        DataRepository.instance.library = Future.value(library);
        addTearDown(DataRepository.instance.invalidateLibraryCache);
        final books = library.getAllBooks();
        final hiddenKey = PerBookSettings.bookKey(books.last);
        await const HiddenLibraryStore().save(
          HiddenLibrarySelection(bookKeys: {hiddenKey}),
        );
        // שמות מפתחות מפורשים מאפשרים להריץ אותו fixture גם על בסיס ללא הפיצ׳ר.
        await Settings.setValue<String>(
          'key-search-excluded-book-keys',
          jsonEncode([PerBookSettings.bookKey(books[1])]),
        );
        await Settings.setValue<String>(
          'key-search-excluded-category-paths',
          jsonEncode(['/מפרשים']),
        );

        final blocs = <BlocBase<Object?>>[];
        T mock<T extends BlocBase<S>, S>(T bloc, S state) {
          whenListen(bloc, Stream<S>.empty(), initialState: state);
          blocs.add(bloc);
          return bloc;
        }

        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          for (final bloc in blocs) {
            await bloc.close();
          }
        });
        TantivyDataProvider.instance = TantivyDataProvider.forTesting(
          Future.value(_OpenEngine()),
        );
        final theme = scenario.white
            ? AppThemeData.light(
                AppThemeData.createColorScheme(Colors.white, Brightness.light),
                compactMenuMode: false,
                variant: AppThemeVariant.white,
              )
            : goldenTheme(scenario.brightness);
        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<LibraryBloc>.value(
                value: mock(
                  _LibraryBloc(),
                  LibraryState(library: library, currentCategory: library),
                ),
              ),
              BlocProvider<SettingsBloc>.value(
                value: mock(
                  _SettingsBloc(),
                  SettingsState.initial().copyWith(
                    libraryPath: '${root.path}/books',
                  ),
                ),
              ),
              BlocProvider<NavigationBloc>.value(
                value: mock(
                  _NavigationBloc(),
                  const NavigationState(currentScreen: Screen.settings),
                ),
              ),
              BlocProvider<AttachedLibrariesBloc>.value(
                value: mock(
                  _AttachedLibrariesBloc(),
                  const AttachedLibrariesState(),
                ),
              ),
              BlocProvider<IndexingBloc>.value(
                value: mock<_IndexingBloc, IndexingState>(
                  _IndexingBloc(),
                  IndexingInitial(),
                ),
              ),
              BlocProvider<CustomFoldersBloc>.value(
                value: mock(_CustomFoldersBloc(), const CustomFoldersState()),
              ),
            ],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: theme,
              builder: (context, child) => RepaintBoundary(
                key: const ValueKey('search-exclusions-capture'),
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: const TextScaler.linear(1.3),
                  ),
                  child: Directionality(
                    textDirection: TextDirection.rtl,
                    child: child!,
                  ),
                ),
              ),
              home: const Scaffold(body: LibrarySettingsTab()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final generalCard = find.byWidgetPredicate(
          (widget) =>
              widget is SettingsCard && widget.cardId == 'library.hidden_books',
        );
        final searchCard = find.byWidgetPredicate(
          (widget) =>
              widget is SettingsCard &&
              widget.cardId == 'library.search_exclusions',
        );
        await Scrollable.ensureVisible(
          tester.element(
            before || scenario.name == 'desktop' ? generalCard : searchCard,
          ),
          alignment: 0,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (before) {
          expect(searchCard, findsNothing);
          await _capture(tester, 'before');
          return;
        }
        expect(
          find.text('החרגה מחיפוש טקסט בלבד').hitTestable(),
          findsOneWidget,
        );
        expect(find.text('בחירות החרגה מחיפוש: 2'), findsOneWidget);
        if (scenario.name == 'desktop' || scenario.name == 'mobile-light') {
          await _capture(
            tester,
            scenario.name == 'desktop' ? 'after' : 'mobile-settings',
          );
        }

        final openPicker = find.descendant(
          of: searchCard,
          matching: find.text('פתח רשימה'),
        );
        await tester.ensureVisible(openPicker);
        await tester.tap(openPicker);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.text('בחירת ספרים וקטגוריות להחרגה מחיפוש'),
          ),
          findsOneWidget,
        );
        final filter = find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        );
        await tester.enterText(filter, 'בראשית');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('בראשית – מהדורה עיקרית'), findsOneWidget);
        expect(find.text('בראשית – מהדורה נוספת'), findsOneWidget);
        expect(find.text('שמור').hitTestable(), findsOneWidget);
        expect(find.text('ביטול').hitTestable(), findsOneWidget);
        await _capture(
          tester,
          scenario.name == 'desktop' ? 'picker' : scenario.name,
        );
        if (scenario.name != 'desktop') {
          // בנתיב קצר הרמז של שורת הפרטים אינו מופיע; הכותרת החתוכה
          // עצמה חייבת לחשוף את ההבדל בין שתי המהדורות גם במגע.
          final title = find.text('בראשית – מהדורה עיקרית');
          expect(
            tester.renderObject<RenderParagraph>(title).didExceedMaxLines,
            isTrue,
          );
          await tester.longPress(title);
          await tester.pumpAndSettle();
          expect(title, findsNWidgets(2));
          expect(
            tester
                .widget<CheckboxListTile>(
                  find.ancestor(
                    of: title.first,
                    matching: find.byType(CheckboxListTile),
                  ),
                )
                .value,
            isFalse,
          );
          expect(
            tester.renderObject<RenderParagraph>(title.last).didExceedMaxLines,
            isFalse,
          );
          if (scenario.name == 'mobile-light') {
            await _capture(tester, 'mobile-edition-details');
          }
          Tooltip.dismissAllToolTips();
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('ביטול'));
        await tester.pumpAndSettle();
        expect(const HiddenLibraryStore().load().bookKeys, {hiddenKey});
        expect(tester.takeException(), isNull);
      },
      skip: before && scenario.name != 'desktop',
      variant: TargetPlatformVariant.only(goldenPlatform),
    );
  }
}

Library _library() {
  final library = Library(categories: []);
  for (final entry in {
    'תורה': ['בראשית – מהדורה עיקרית', 'בראשית – מהדורה נוספת', 'שמות'],
    'מפרשים': ['רש״י על התורה', 'רמב״ן על התורה'],
  }.entries) {
    library.subCategories.add(
      Category(
        title: entry.key,
        description: '',
        shortDescription: '',
        order: 0,
        subCategories: [],
        books: [
          for (var index = 0; index < entry.value.length; index++)
            TextBook(
              id: library.subCategories.length * 10 + index + 1,
              title: entry.value[index],
              categoryId: library.subCategories.length + 1,
            ),
        ],
        parent: library,
      ),
    );
  }
  return library;
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (Platform.environment['ISSUE4003_CAPTURE'] == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('search-exclusions-capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('docs/screenshots/issue-4003/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
