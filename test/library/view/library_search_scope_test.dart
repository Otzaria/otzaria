import 'dart:convert';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/library_browser.dart';
import 'package:otzaria/library/view/grid_items.dart';
import 'package:otzaria/library_update/bloc/library_update_bloc.dart';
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
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _SettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _NavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _UpdateBloc extends MockBloc<LibraryUpdateEvent, LibraryUpdateState>
    implements LibraryUpdateBloc {}

class _CalendarCubit extends Cubit<CalendarState> implements CalendarCubit {
  _CalendarCubit() : super(CalendarState.initial());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _query = 'בראשית';
const _author = 'רש"י';
const _primaryTitle = 'ביאור לבראשית';
const _sameAuthorTitle = 'עיונים בבראשית';
const _descendantTitle = 'חידושים לבראשית';
const _otherTitle = 'דרשות לבראשית';

Category _category(String title, Category parent) {
  final category = Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 0,
    subCategories: [],
    books: [],
    parent: parent,
  );
  parent.subCategories.add(category);
  return category;
}

Future<
  ({
    LibraryBloc bloc,
    List<Book> books,
    FocusRepository focus,
    Future<void> Function() dispose,
  })
>
_pump(
  WidgetTester tester,
  String viewMode, {
  Size size = const Size(1200, 800),
  ThemeData? theme,
  String? author = _author,
  List<String>? authorNames,
  String categoryTitle = 'פירושים',
  bool includeCategories = false,
  bool search = true,
  SettingsLanguage language = SettingsLanguage.hebrew,
}) async {
  final library = Library(categories: []);
  final first = _category(categoryTitle, _category('תנ״ך', library));
  final descendant = _category('הרחבות', first);
  final other = _category('פירושים', _category('מדרש', library));
  final books = <Book>[
    TextBook(
      title: _primaryTitle,
      category: first,
      author: author,
      authorNames: authorNames,
    ),
    TextBook(title: _sameAuthorTitle, category: other, author: _author),
    TextBook(title: _descendantTitle, category: descendant, author: 'רמב״ן'),
    TextBook(title: _otherTitle, category: other, author: 'אבן עזרא'),
  ];
  for (final book in books) {
    book.category!.books.add(book);
  }
  final repository = DataRepository()
    ..library = Future.value(library)
    ..localHebrewBooks = Future.value(const []);
  // Construct and close the real bloc in the same async zone.
  final bloc =
      (await tester.runAsync(
        () async => LibraryBloc(repository: repository),
      ))!..emit(
        LibraryState(
          library: library,
          currentCategory: search ? library : first,
          searchQuery: search ? _query : '',
          searchResults: search ? books : null,
          searchCategoryResults: !search
              ? null
              : includeCategories
              ? [first, descendant, other]
              : const [],
          searchMatchKinds: includeCategories
              ? {
                  books[0]: BookMatchKind.title.bit,
                  books[1]: BookMatchKind.author.bit,
                  books[2]: BookMatchKind.title.bit,
                  books[3]: BookMatchKind.title.bit,
                }
              : null,
        ),
      );
  final settings = _SettingsBloc();
  final navigation = _NavigationBloc();
  final update = _UpdateBloc();
  final calendar = _CalendarCubit();
  final focus = FocusRepository()..resetForTesting();
  focus.librarySearchController.text = search ? _query : '';
  whenListen(
    settings,
    const Stream<SettingsState>.empty(),
    initialState: SettingsState.initial().copyWith(
      libraryViewMode: viewMode,
      libraryShowPreview: false,
    ),
  );
  whenListen(
    navigation,
    const Stream<NavigationState>.empty(),
    initialState: const NavigationState(currentScreen: Screen.library),
  );
  whenListen(
    update,
    const Stream<LibraryUpdateState>.empty(),
    initialState: const LibraryUpdateState(),
  );
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  Future<void> dispose() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => bloc.close());
    expect(bloc.isClosed, isTrue);
    final closing = Future.wait<void>([
      settings.close(),
      navigation.close(),
      update.close(),
      calendar.close(),
    ]);
    await _settle(tester);
    await closing;
    focus.librarySearchController.clear();
    focus.resetForTesting();
    tester.view.reset();
  }

  await tester.pumpWidget(
    MaterialApp(
      theme:
          theme ??
          AppThemeData.light(
            ColorScheme.fromSeed(seedColor: Colors.blue),
            compactMenuMode: false,
          ),
      locale: const Locale('he', 'IL'),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(1.3)),
        child: Directionality(textDirection: TextDirection.rtl, child: child!),
      ),
      home: MultiProvider(
        providers: [
          Provider<FocusRepository>.value(value: focus),
          BlocProvider<LibraryBloc>.value(value: bloc),
          BlocProvider<SettingsBloc>.value(value: settings),
          BlocProvider<NavigationBloc>.value(value: navigation),
          BlocProvider<LibraryUpdateBloc>.value(value: update),
          BlocProvider<CalendarCubit>.value(value: calendar),
          BlocProvider<CustomFoldersBloc>(
            create: (_) => CustomFoldersBloc(addLibraryEvent: (_) {}),
          ),
        ],
        child: SettingsTextScope(
          language: language,
          child: const LibraryBrowser(),
        ),
      ),
    ),
  );
  await _settle(tester);
  expect(tester.takeException(), isNull);
  return (
    bloc: bloc,
    books: books,
    focus: focus,
    dispose: dispose,
  );
}

List<AppContextMenuEntry> _menu(WidgetTester tester) {
  final finder = find
      .ancestor(
        of: find.text(_primaryTitle),
        matching: find.byType(AppContextMenuRegion),
      )
      .first;
  return tester
      .widget<AppContextMenuRegion>(finder)
      .menuBuilder(
        tester.element(finder),
        tester.getCenter(finder),
      );
}

Future<void> _settle(WidgetTester tester) async {
  // Let the real bloc process its stream events before rebuilding the widgets.
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Roboto',
    )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
    final manifest =
        jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    for (final entry in manifest.cast<Map<String, dynamic>>()) {
      final family = entry['family'] as String;
      if (family.contains('FluentSystemIcons') ||
          family.contains('OtzariaIcons') ||
          family == 'MaterialIcons') {
        final loader = FontLoader(family);
        for (final font in (entry['fonts'] as List).cast<Map>()) {
          loader.addFont(rootBundle.load(font['asset'] as String));
        }
        await loader.load();
      }
    }
  });
  setUp(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  testWidgets('multi-author choice uses complete distinct metadata names', (
    tester,
  ) async {
    final fixture = await _pump(
      tester,
      'list',
      authorNames: [_author, 'לוי, משה', _author],
    );
    try {
      final entry = _menu(tester)
          .singleWhere((entry) => entry.label == 'צמצם לפי מחבר');
      expect(entry.onTap, isNull);
      expect(entry.children!.map((child) => child.label), [
        _author,
        'לוי, משה',
      ]);
      entry.children!.last.onTap!();
      await _settle(tester);
      expect(fixture.bloc.state.searchScope.author, 'לוי, משה');
      expect(find.text(_primaryTitle), findsOneWidget);
      expect(find.text(_sameAuthorTitle), findsNothing);
      expect(fixture.focus.librarySearchController.text, _query);
    } finally {
      await fixture.dispose();
    }
  });

  testWidgets('missing author metadata does not offer an author constraint', (
    tester,
  ) async {
    final fixture = await _pump(tester, 'list', author: null);
    try {
      expect(
        _menu(tester).where((entry) => entry.label == 'צמצם לפי מחבר'),
        isEmpty,
      );
      expect(
        _menu(tester).where((entry) => entry.label == 'צמצם לפי קטגוריה'),
        hasLength(1),
      );
    } finally {
      await fixture.dispose();
    }
  });

  testWidgets('browsing a category keeps its existing menu', (tester) async {
    final fixture = await _pump(tester, 'grid', search: false);
    try {
      expect(
        _menu(tester)
            .where((entry) => entry.label?.startsWith('צמצם לפי') ?? false),
        isEmpty,
      );
      expect(
        _menu(tester).where((entry) => entry.label == 'הוסף לבחירה'),
        hasLength(1),
      );
    } finally {
      await fixture.dispose();
    }
  });

  testWidgets(
    'match counts, category cards and keyboard focus follow author scope',
    (tester) async {
      final fixture = await _pump(tester, 'grid', includeCategories: true);
      try {
        expect(find.text('שם הספר (3)'), findsOneWidget);
        expect(find.text('מחבר (1)'), findsOneWidget);
        expect(find.text('תיקיות (3)'), findsOneWidget);
        _menu(tester)
            .singleWhere((entry) => entry.label == 'צמצם לפי מחבר')
            .onTap!();
        await _settle(tester);
        expect(find.text('שם הספר (1)'), findsOneWidget);
        expect(find.text('מחבר (1)'), findsOneWidget);
        expect(find.text('תיקיות (3)'), findsNothing);
        expect(find.byType(CategoryGridItem), findsNothing);
        fixture.focus.librarySearchFocusNode.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        final focused = FocusManager.instance.primaryFocus!.context!;
        expect(
          focused.findAncestorWidgetOfExactType<BookGridItem>()?.book,
          same(fixture.books.first),
        );
        tester
            .widget<Chip>(find.widgetWithText(Chip, 'מחבר: $_author'))
            .onDeleted!();
        await _settle(tester);
        _menu(tester)
            .singleWhere((entry) => entry.label == 'צמצם לפי קטגוריה')
            .onTap!();
        await _settle(tester);
        expect(find.text('שם הספר (2)'), findsOneWidget);
        expect(find.text('תיקיות (2)'), findsOneWidget);
        expect(find.byType(CategoryGridItem), findsNWidgets(2));
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose();
      }
    },
  );

  testWidgets(
    'scope remains removable when the next query returns no results',
    (tester) async {
      final fixture = await _pump(tester, 'list');
      try {
        _menu(tester)
            .singleWhere((entry) => entry.label == 'צמצם לפי קטגוריה')
            .onTap!();
        await _settle(tester);
        fixture.bloc.emit(
          fixture.bloc.state.copyWith(
            searchResults: const [],
            searchCategoryResults: const [],
          ),
        );
        await _settle(tester);
        final chip = find.widgetWithText(Chip, 'קטגוריה: /תנ״ך/פירושים');
        expect(chip, findsOneWidget);
        tester.widget<Chip>(chip).onDeleted!();
        await _settle(tester);
        expect(fixture.bloc.state.searchScope.isActive, isFalse);
        expect(fixture.focus.librarySearchController.text, _query);
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose();
      }
    },
  );

  testWidgets(
    'search constraint actions and chips use the selected UI language',
    (tester) async {
      final fixture = await _pump(
        tester,
        'list',
        language: SettingsLanguage.english,
      );
      try {
        final entries = _menu(tester);
        expect(
          entries.where((entry) => entry.label == 'Filter by this category'),
          hasLength(1),
        );
        entries
            .singleWhere((entry) => entry.label == 'Filter by this author')
            .onTap!();
        await _settle(tester);
        expect(find.textContaining('Author:'), findsOneWidget);
        _menu(tester)
            .singleWhere((entry) => entry.label == 'Filter by this category')
            .onTap!();
        await _settle(tester);
        expect(find.textContaining('Category:'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose();
      }
    },
  );

  for (final mode in ['list', 'grid']) {
    for (final variant in ['light', 'dark', 'white']) {
      testWidgets('scope chips fit $mode / $variant at 360 px and text x1.3', (
        tester,
      ) async {
        final brightness = variant == 'dark'
            ? Brightness.dark
            : Brightness.light;
        final colors = AppThemeData.createColorScheme(
          variant == 'white' ? Colors.white : Colors.blue,
          brightness,
        );
        final fixture = await _pump(
          tester,
          mode,
          size: const Size(360, 760),
          author: 'מחבר עם שם ארוך במיוחד שנשאר קריא באמצעות התיאור המלא',
          categoryTitle:
              'פירושים והרחבות בעלי שם ארוך במיוחד שנמצא בתוך הנתיב המלא',
          theme: variant == 'dark'
              ? AppThemeData.dark(colors, compactMenuMode: false)
              : AppThemeData.light(colors, compactMenuMode: false),
        );
        try {
          _menu(tester)
              .singleWhere((entry) => entry.label == 'צמצם לפי מחבר')
              .onTap!();
          await _settle(tester);
          _menu(tester)
              .singleWhere((entry) => entry.label == 'צמצם לפי קטגוריה')
              .onTap!();
          await _settle(tester);
          expect(find.byType(Chip), findsNWidgets(2));
          for (final chip in find.byType(Chip).evaluate()) {
            final bounds = tester.getRect(find.byWidget(chip.widget));
            expect(bounds.left, greaterThanOrEqualTo(0));
            expect(bounds.right, lessThanOrEqualTo(360));
            expect(
              tester.widget<Chip>(find.byWidget(chip.widget)).onDeleted,
              isNotNull,
            );
          }
          expect(tester.takeException(), isNull);
        } finally {
          await fixture.dispose();
        }
      });
    }
  }

  for (final mode in ['list', 'grid']) {
    testWidgets('a scope excluding all results shows an empty state in $mode', (
      tester,
    ) async {
      final fixture = await _pump(tester, mode);
      try {
        _menu(tester)
            .singleWhere((entry) => entry.label == 'צמצם לפי קטגוריה')
            .onTap!();
        await _settle(tester);
        fixture.bloc.emit(
          fixture.bloc.state.copyWith(
            searchResults: [fixture.books.last],
            searchCategoryResults: const [],
          ),
        );
        await _settle(tester);

        expect(find.text('אין תוצאות עבור "$_query"'), findsOneWidget);
        final chip = find.widgetWithText(Chip, 'קטגוריה: /תנ״ך/פירושים');
        tester.widget<Chip>(chip).onDeleted!();
        await _settle(tester);
        expect(find.text(_otherTitle), findsOneWidget);
        expect(fixture.focus.librarySearchController.text, _query);
      } finally {
        await fixture.dispose();
      }
    });

    testWidgets(
      'a menu for replaced results cannot change the scope in $mode',
      (
        tester,
      ) async {
        final fixture = await _pump(tester, mode);
        try {
          final action = _menu(tester)
              .singleWhere((entry) => entry.label == 'צמצם לפי קטגוריה')
              .onTap!;
          fixture.bloc.emit(
            fixture.bloc.state.copyWith(
              searchResults: [fixture.books.last],
              searchCategoryResults: const [],
            ),
          );
          await _settle(tester);
          action();
          await _settle(tester);
          expect(fixture.bloc.state.searchScope.isActive, isFalse);
          expect(find.text(_otherTitle), findsOneWidget);
        } finally {
          await fixture.dispose();
        }
      },
    );

    testWidgets('צמצום לפי מחבר וביטולו משמרים את השאילתה ב־$mode (#2856)', (
      tester,
    ) async {
      final fixture = await _pump(tester, mode);
      try {
        final entries = _menu(tester)
            .where((entry) => entry.label == 'צמצם לפי מחבר')
            .toList();
        expect(entries, hasLength(1));
        entries.single.onTap!();
        await _settle(tester);
        expect(find.text(_primaryTitle), findsOneWidget);
        expect(find.text(_sameAuthorTitle), findsOneWidget);
        expect(find.text(_descendantTitle), findsNothing);
        expect(find.text(_otherTitle), findsNothing);
        expect(fixture.bloc.state.searchQuery, _query);
        expect(fixture.focus.librarySearchController.text, _query);
        expect(fixture.bloc.state.searchResults, same(fixture.books));
        final chip = find.widgetWithText(Chip, 'מחבר: $_author');
        expect(chip, findsOneWidget);
        tester.widget<Chip>(chip).onDeleted!();
        await _settle(tester);
        for (final book in fixture.books) {
          expect(find.text(book.title), findsOneWidget);
        }
        expect(fixture.bloc.state.searchQuery, _query);
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose();
      }
    });

    testWidgets('צמצום קטגוריה כולל צאצאים ומבדיל נתיבים ב־$mode (#2856)', (
      tester,
    ) async {
      final fixture = await _pump(tester, mode);
      try {
        final entries = _menu(tester)
            .where((entry) => entry.label == 'צמצם לפי קטגוריה')
            .toList();
        expect(entries, hasLength(1));
        entries.single.onTap!();
        await _settle(tester);
        expect(find.text(_primaryTitle), findsOneWidget);
        expect(find.text(_descendantTitle), findsOneWidget);
        expect(find.text(_sameAuthorTitle), findsNothing);
        expect(find.text(_otherTitle), findsNothing);
        expect(fixture.bloc.state.searchResults, same(fixture.books));
        expect(fixture.bloc.state.searchQuery, _query);
        expect(fixture.focus.librarySearchController.text, _query);
        final chip = find.widgetWithText(Chip, 'קטגוריה: /תנ״ך/פירושים');
        expect(chip, findsOneWidget);
        tester.widget<Chip>(chip).onDeleted!();
        await _settle(tester);
        for (final book in fixture.books) {
          expect(find.text(book.title), findsOneWidget);
        }
        expect(fixture.bloc.state.searchQuery, _query);
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose();
      }
    });
  }
}
