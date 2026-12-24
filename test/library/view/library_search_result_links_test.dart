import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/hidden/hidden_library_filter.dart';
import 'package:otzaria/library/hidden/hidden_library_selection.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/view/library_browser.dart';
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
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _MockNavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _MockLibraryUpdateBloc
    extends MockBloc<LibraryUpdateEvent, LibraryUpdateState>
    implements LibraryUpdateBloc {}

class _MockHistoryBloc extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc {}

class _MockTabsBloc extends MockBloc<TabsEvent, TabsState>
    implements TabsBloc {}

class _StubCalendarCubit extends Cubit<CalendarState> implements CalendarCubit {
  _StubCalendarCubit(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// החיפוש שרץ שוב בתיקיית היעד אחרי ניווט — בלי מנוע החיפוש האמיתי.
class _Repository extends Fake implements DataRepository {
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
  }) async => (
    books: const <Book>[],
    categories: const <Category>[],
    bookMatchKinds: const <Book, int>{},
  );
}

const _eliyahu = 'רבי אליהו';

/// שם מחבר אמיתי מהקטלוג שיש בו ", " — אינו שני מחברים.
const _teitelbaum = 'הרב יואל טייטלבוים, האדמו"ר מסאטמר';

/// קישורי הקטגוריה והמחבר בתוצאות האיתור בספרייה (issue #4231).
({Library library, Category halacha, Category tur, List<Book> books})
_library() {
  Category cat(String title, List<Book> books, Category? parent) => Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 1,
    subCategories: [],
    books: books,
    parent: parent,
  );
  final library = Library(categories: []);
  final halacha = cat('הלכה', [], library);
  final tur = cat('טור', [], halacha);
  final books = <Book>[
    TextBook(title: 'ארבעה טורים', author: 'רבי יעקב בן אשר', category: tur),
    TextBook(title: 'בית יוסף', author: 'רבי יוסף קארו', category: tur),
    TextBook(
      title: 'שולחן ערוך',
      author: 'רבי יוסף קארו',
      category: halacha,
    ),
    TextBook(title: 'ערוך השולחן', author: 'רבי יחיאל מיכל', category: halacha),
  ];
  books.addAll([
    TextBook(title: 'ספר א', author: _eliyahu, category: halacha),
    TextBook(
      title: 'ספר ב',
      author: '$_eliyahu, $_teitelbaum',
      authorNames: const [_eliyahu, _teitelbaum],
      category: halacha,
    ),
    TextBook(title: 'ספר ג', author: _teitelbaum, category: halacha),
  ]);
  tur.books.addAll(books.take(2));
  halacha.books.addAll(books.skip(2));
  halacha.subCategories.add(tur);
  library.subCategories.add(halacha);
  return (library: library, halacha: halacha, tur: tur, books: books);
}

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  late LibraryBloc libraryBloc;
  late _MockNavigationBloc navigationBloc;

  Future<({Library library, Category halacha, Category tur, List<Book> books})>
  pump(
    WidgetTester tester, {
    bool hideBook = false,
    bool multiAuthor = false,
    Size viewport = const Size(1400, 900),
    Color seed = AppSeedColors.defaultLight,
    Brightness brightness = Brightness.light,
    String viewMode = 'list',
    bool inShelf = false,
    List<Book>? searchResults,
    bool preview = true,
  }) async {
    final data = _library();
    final visibleLibrary = hideBook
        ? filterHiddenFromLibrary(
            data.library,
            HiddenLibrarySelection(
              bookKeys: {PerBookSettings.bookKey(data.books[0])},
            ),
          )
        : data.library;
    libraryBloc = LibraryBloc(repository: _Repository());
    final settingsBloc = _MockSettingsBloc();
    navigationBloc = _MockNavigationBloc();
    final historyBloc = _MockHistoryBloc();
    final tabsBloc = _MockTabsBloc();
    final updateBloc = _MockLibraryUpdateBloc();
    final calendarCubit = _StubCalendarCubit(CalendarState.initial());
    // תוצאות איתור: "בית יוסף" ו"ערוך השולחן".
    libraryBloc.emit(
      inShelf
          // מדף "טור" בלי איתור: כרטיסי הספרים של המדף עצמו.
          ? LibraryState(
              library: visibleLibrary,
              currentCategory:
                  visibleLibrary.subCategories.single.subCategories.single,
            )
          : LibraryState(
              library: visibleLibrary,
              currentCategory: visibleLibrary,
              searchQuery: 'יוסף',
              searchResults:
                  searchResults ??
                  (multiAuthor
                      ? [data.books[4], data.books[5]]
                      : [data.books[1], data.books[3]]),
            ),
    );
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(
        libraryViewMode: viewMode,
        libraryShowPreview: preview,
      ),
    );
    whenListen(
      navigationBloc,
      const Stream<NavigationState>.empty(),
      initialState: const NavigationState(currentScreen: Screen.library),
    );
    whenListen(
      updateBloc,
      const Stream<LibraryUpdateState>.empty(),
      initialState: const LibraryUpdateState(),
    );
    whenListen(
      historyBloc,
      const Stream<HistoryState>.empty(),
      initialState: HistoryInitial(),
    );
    whenListen(
      tabsBloc,
      const Stream<TabsState>.empty(),
      initialState: TabsState.initial(),
    );

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = viewport;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      tester.view.reset();
      // אירוע שממתין לטיימר של הבדיקה לא יסתיים; לא מחכים לסגירה.
      unawaited(libraryBloc.close());
      await settingsBloc.close();
      await navigationBloc.close();
      await updateBloc.close();
      await calendarCubit.close();
      await historyBloc.close();
      await tabsBloc.close();
    });

    final cs = AppThemeData.createColorScheme(seed, brightness);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeData.light(
          cs,
          compactMenuMode: false,
          variant: AppThemeVariant.ofSeed(seed),
        ),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: MultiProvider(
          providers: [
            Provider<FocusRepository>.value(value: FocusRepository()),
            BlocProvider<LibraryBloc>.value(value: libraryBloc),
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<NavigationBloc>.value(value: navigationBloc),
            BlocProvider<HistoryBloc>.value(value: historyBloc),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<LibraryUpdateBloc>.value(value: updateBloc),
            BlocProvider<CalendarCubit>.value(value: calendarCubit),
            BlocProvider<CustomFoldersBloc>(
              create: (_) => CustomFoldersBloc(addLibraryEvent: (_) {}),
            ),
          ],
          child: const Material(child: LibraryBrowser()),
        ),
      ),
    );
    await tester.pump();
    // כפתור הדף היומי גולש עם CalendarState מדומה — לא נושא הבדיקה.
    tester.takeException();
    return data;
  }

  /// הקישור בשורת הנתיב או המחבר של [bookTitle].
  Finder link(String bookTitle, String text) => find.descendant(
    of: find.ancestor(
      of: find.text(bookTitle),
      matching: find.byType(InkWell),
    ),
    matching: find.text(text),
  );

  /// השורה מחכה ללחיצה כפולה (פתיחה בקורא) לפני שהקישור מקבל את הלחיצה.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));
    await tester.pump();
    tester.takeException();
  }

  group(
    'category and author links in library search results (issue #4231)',
    () {
      testWidgets('לחיצה על "טור" בנתיב עוברת לקטגוריה ומסיימת את האיתור', (
        tester,
      ) async {
        final data = await pump(tester);

        await tester.tap(link('בית יוסף', 'טור'));
        await settle(tester);

        expect(libraryBloc.state.currentCategory, same(data.tur));
        expect(libraryBloc.state.searchResults, isNull);
      });

      testWidgets('קישור למדף משתמש בעץ המסונן ואינו מציג ספר מוסתר', (
        tester,
      ) async {
        final data = await pump(tester, hideBook: true);
        final visibleShelf = libraryBloc
            .state
            .library!
            .subCategories
            .single
            .subCategories
            .single;
        expect(visibleShelf.books, [data.books[1]]);

        await tester.tap(link('בית יוסף', 'טור'));
        await settle(tester);

        expect(libraryBloc.state.currentCategory, same(visibleShelf));
        expect(libraryBloc.state.searchQuery, isEmpty);
        expect(find.text(data.books[0].title), findsNothing);
      });

      testWidgets('לחיצה על "הלכה" בנתיב עוברת לקטגוריית האב', (tester) async {
        final data = await pump(tester);

        await tester.tap(link('בית יוסף', 'הלכה'));
        await settle(tester);

        expect(libraryBloc.state.currentCategory, same(data.halacha));
      });

      testWidgets('לחיצה על המחבר מציגה את כל ספריו, וצ\'יפ מנקה', (
        tester,
      ) async {
        final data = await pump(tester);

        expect(find.text('שולחן ערוך'), findsNothing);
        await tester.tap(link('בית יוסף', 'רבי יוסף קארו'));
        await settle(tester);

        expect(libraryBloc.state.authorFilter, 'רבי יוסף קארו');
        expect(
          libraryBloc.state.searchResults,
          unorderedEquals([data.books[1], data.books[2]]),
        );
        expect(find.text('מחבר: רבי יוסף קארו'), findsOneWidget);
        expect(find.text('שולחן ערוך'), findsOneWidget);
        expect(find.text('ערוך השולחן'), findsNothing);

        await tester.tap(find.byTooltip('נקה סינון'));
        await settle(tester);

        expect(libraryBloc.state.authorFilter, isNull);
        expect(libraryBloc.state.searchResults, isNull);
        expect(find.text('מחבר: רבי יוסף קארו'), findsNothing);
      });

      testWidgets('Enter על קישור ממוקד מפעיל אותו ולא את השורה', (
        tester,
      ) async {
        final data = await pump(tester);

        Focus.of(tester.element(link('בית יוסף', 'טור'))).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await settle(tester);

        expect(libraryBloc.state.currentCategory, same(data.tur));
      });

      testWidgets('Tab מהשורה מגיע לקישורי המחבר והקטגוריה, ו-Enter מפעיל', (
        tester,
      ) async {
        final data = await pump(tester);
        bool focusedOn(String text) =>
            FocusManager.instance.primaryFocus ==
            Focus.of(tester.element(link('בית יוסף', text)));

        Focus.of(tester.element(find.text('בית יוסף'))).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(focusedOn('רבי יוסף קארו'), isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(focusedOn('הלכה'), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(focusedOn('טור'), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await settle(tester);
        expect(libraryBloc.state.currentCategory, same(data.tur));
      });

      testWidgets('Enter על קישור המחבר שהגיעו אליו במקלדת מציג את ספריו', (
        tester,
      ) async {
        await pump(tester);

        Focus.of(tester.element(find.text('בית יוסף'))).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await settle(tester);

        expect(libraryBloc.state.authorFilter, 'רבי יוסף קארו');
      });

      testWidgets('לחיצה על השורה עצמה עדיין בוחרת את הספר', (tester) async {
        final data = await pump(tester);

        await tester.tap(find.text('ערוך השולחן'));
        await settle(tester);

        expect(libraryBloc.state.previewBook, same(data.books[3]));
        expect(libraryBloc.state.currentCategory, same(data.library));
        expect(libraryBloc.state.authorFilter, isNull);
        expect(libraryBloc.state.searchResults, isNotNull);
      });
    },
  );

  for (final viewMode in ['list', 'grid']) {
    testWidgets(
      'נתיב חתוך ב-$viewMode: הריחוף מציג את כל הנתיב (issue #7312)',
      (
        tester,
      ) async {
        final data = _library();
        final long = 'ראשונים על הטור ' * 20;
        final deep = Category(
          title: long,
          description: '',
          shortDescription: '',
          order: 1,
          subCategories: [],
          books: [],
          parent: data.tur,
        );
        final book = TextBook(title: 'ספר עמוק', category: deep);
        deep.books.add(book);
        await pump(tester, viewMode: viewMode, searchResults: [book]);

        expect(find.byTooltip('הלכה › טור › $long'), findsWidgets);
        expect(find.byTooltip(long), findsNothing);
      },
    );
  }

  group('multi-author books (issue #4231)', () {
    testWidgets('ספר של שני מחברים מציג קישור לכל מחבר', (tester) async {
      await pump(tester, multiAuthor: true);

      expect(link('ספר ב', _eliyahu), findsOneWidget);
      expect(link('ספר ב', _teitelbaum), findsOneWidget);
      expect(find.text('$_eliyahu, $_teitelbaum'), findsNothing);
      expect(find.byTooltip('כל ספרי המחבר'), findsNWidgets(3));
    });

    for (final (label, seed, brightness) in const [
      ('בהיר', AppSeedColors.defaultLight, Brightness.light),
      ('כהה', AppSeedColors.defaultDark, Brightness.dark),
      ('לבן', AppSeedColors.white, Brightness.light),
    ]) {
      testWidgets('שני המחברים נגישים במקלדת במסך צר ובערכת $label', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final data = await pump(
          tester,
          multiAuthor: true,
          viewport: const Size(360, 900),
          seed: seed,
          brightness: brightness,
        );

        final firstAuthor = link('ספר ב', _eliyahu);
        final secondAuthor = link('ספר ב', _teitelbaum);
        expect(firstAuthor.hitTestable(), findsOneWidget);
        expect(secondAuthor.hitTestable(), findsOneWidget);
        expect(
          tester.getRect(firstAuthor).left,
          greaterThan(tester.getRect(secondAuthor).right),
        );

        Focus.of(tester.element(find.text('ספר ב'))).requestFocus();
        await tester.pump();
        for (final author in [firstAuthor, secondAuthor]) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          expect(Focus.of(tester.element(author)).hasPrimaryFocus, isTrue);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await settle(tester);

        expect(libraryBloc.state.authorFilter, _teitelbaum);
        expect(
          libraryBloc.state.searchResults,
          unorderedEquals([
            data.books[5],
            data.books[6],
          ]),
        );
      });
    }

    testWidgets('המחבר של ספר יחיד מציג גם את הספר המשותף', (tester) async {
      final data = await pump(tester, multiAuthor: true);

      await tester.tap(link('ספר א', _eliyahu));
      await settle(tester);

      expect(libraryBloc.state.authorFilter, _eliyahu);
      expect(
        libraryBloc.state.searchResults,
        unorderedEquals([data.books[4], data.books[5]]),
      );
      expect(find.text('מחבר: $_eliyahu'), findsOneWidget);
    });

    testWidgets('קישור המחבר השני בספר המשותף מציג את ספריו', (tester) async {
      final data = await pump(tester, multiAuthor: true);

      await tester.tap(link('ספר ב', _teitelbaum));
      await settle(tester);

      expect(libraryBloc.state.authorFilter, _teitelbaum);
      expect(
        libraryBloc.state.searchResults,
        unorderedEquals([data.books[5], data.books[6]]),
      );
      expect(find.text('מחבר: $_teitelbaum'), findsOneWidget);
    });
  });

  group('grid cards — author and category links (issue #4231)', () {
    testWidgets('F2 נכנס לקישורים ו-Esc מחזיר לאותו כרטיס ותצוגה מקדימה', (
      tester,
    ) async {
      final data = await pump(tester, viewMode: 'grid');
      FocusNode focusOf(Finder finder) => Focus.of(tester.element(finder));
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pump();
      }

      final card = focusOf(find.text('בית יוסף'));
      final author = focusOf(link('בית יוסף', 'רבי יוסף קארו'));
      final parentCategory = focusOf(link('בית יוסף', 'הלכה'));
      final category = focusOf(link('בית יוסף', 'טור'));
      final searchFocus = tester
          .element(find.byType(LibraryBrowser))
          .read<FocusRepository>()
          .librarySearchFocusNode;

      card.requestFocus();
      await tester.pump();
      expect(libraryBloc.state.previewBook, same(data.books[1]));
      await press(LogicalKeyboardKey.f2);
      expect(author.hasPrimaryFocus, isTrue);
      await press(LogicalKeyboardKey.tab);
      expect(parentCategory.hasPrimaryFocus, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await press(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(author.hasPrimaryFocus, isTrue);
      await press(LogicalKeyboardKey.escape);
      expect(card.hasPrimaryFocus, isTrue);
      expect(libraryBloc.state.previewBook, same(data.books[1]));

      await press(LogicalKeyboardKey.f2);
      await press(LogicalKeyboardKey.arrowDown);
      await press(LogicalKeyboardKey.arrowDown);
      expect(category.hasPrimaryFocus, isTrue);
      await press(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(libraryBloc.state.currentCategory, same(data.tur));
      expect(searchFocus.hasPrimaryFocus, isTrue);
      verifyNever(
        () => navigationBloc.add(const NavigateToScreen(Screen.reading)),
      );
    });

    testWidgets('רווח על קישור מחבר במצב F2 שומר על הפוקוס בספרייה', (
      tester,
    ) async {
      final data = await pump(tester, viewMode: 'grid', multiAuthor: true);
      final searchFocus = tester
          .element(find.byType(LibraryBrowser))
          .read<FocusRepository>()
          .librarySearchFocusNode;

      Focus.of(tester.element(find.text('ספר ב'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      await tester.pump();
      final first = Focus.of(tester.element(link('ספר ב', _eliyahu)));
      expect(first.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final second = Focus.of(tester.element(link('ספר ב', _teitelbaum)));
      expect(second.hasPrimaryFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      await tester.pump();
      expect(libraryBloc.state.authorFilter, _teitelbaum);
      expect(
        libraryBloc.state.searchResults,
        unorderedEquals([same(data.books[5]), same(data.books[6])]),
      );
      expect(searchFocus.hasPrimaryFocus, isTrue);
      verifyNever(
        () => navigationBloc.add(const NavigateToScreen(Screen.reading)),
      );
    });

    testWidgets('לחיצה כפולה על קישור מחבר אינה פותחת את הספר', (
      tester,
    ) async {
      await pump(tester, viewMode: 'grid');
      final author = link('בית יוסף', 'רבי יוסף קארו');

      await tester.tap(author);
      await tester.pump(kDoubleTapMinTime);
      await tester.tap(author);
      await settle(tester);

      verifyNever(
        () => navigationBloc.add(const NavigateToScreen(Screen.reading)),
      );
      expect(libraryBloc.state.authorFilter, 'רבי יוסף קארו');
    });

    testWidgets('לחיצות סמוכות על הכותרת והמחבר מפעילות את הקישור', (
      tester,
    ) async {
      await pump(tester, viewMode: 'grid');

      final title = find.text('בית יוסף');
      final author = link('בית יוסף', 'רבי יוסף קארו');
      expect(
        (tester.getCenter(title) - tester.getCenter(author)).distance,
        lessThan(kDoubleTapSlop),
      );
      await tester.tap(title);
      await tester.pump(kDoubleTapMinTime);
      await tester.tap(author);
      await settle(tester);

      verifyNever(
        () => navigationBloc.add(const NavigateToScreen(Screen.reading)),
      );
      expect(libraryBloc.state.authorFilter, 'רבי יוסף קארו');
    });

    testWidgets('לחיצה כפולה על הכותרת פותחת את הספר בקורא', (tester) async {
      await pump(tester, viewMode: 'grid');

      final title = find.text('בית יוסף');
      await tester.tap(title);
      await tester.pump(kDoubleTapMinTime);
      await tester.tap(title);
      await settle(tester);

      verify(
        () => navigationBloc.add(const NavigateToScreen(Screen.reading)),
      ).called(1);
      expect(libraryBloc.state.authorFilter, isNull);
    });

    testWidgets('לחיצות סמוכות על המחבר והקטגוריה מפעילות את שני הקישורים', (
      tester,
    ) async {
      final data = await pump(tester, viewMode: 'grid');
      final author = link('בית יוסף', 'רבי יוסף קארו');
      final category = link('בית יוסף', 'הלכה');
      Offset startOf(Finder link) =>
          tester.getRect(link).centerRight.translate(-2, 0);
      expect(
        (startOf(author) - startOf(category)).distance,
        lessThan(kDoubleTapSlop),
      );

      await tester.tapAt(startOf(author));
      await tester.pump(kDoubleTapMinTime);
      expect(libraryBloc.state.authorFilter, 'רבי יוסף קארו');
      await tester.tapAt(startOf(category));
      await settle(tester);

      expect(libraryBloc.state.currentCategory, same(data.halacha));
      verifyNever(
        () => navigationBloc.add(const NavigateToScreen(Screen.reading)),
      );
    });

    testWidgets('לחיצה ארוכה במגע על קישור פותחת את תפריט הספר', (
      tester,
    ) async {
      await pump(tester, viewMode: 'grid');
      final author = link('בית יוסף', 'רבי יוסף קארו');

      await tester.longPress(author);
      await settle(tester);

      expect(find.text('הוסף לבחירה'), findsOneWidget);
      expect(libraryBloc.state.authorFilter, isNull);
    });

    testWidgets('לחיצה ימנית על קישור פותחת את תפריט הספר', (tester) async {
      await pump(tester, viewMode: 'grid');
      final author = link('בית יוסף', 'רבי יוסף קארו');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(author));
      await tester.pumpAndSettle();
      expect(find.text('כל ספרי המחבר'), findsOneWidget);
      await mouse.removePointer();

      await tester.tap(
        author,
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await settle(tester);

      expect(find.text('הוסף לבחירה'), findsOneWidget);
      expect(libraryBloc.state.authorFilter, isNull);
    });

    testWidgets('PDF מקומי מקטלוג היברובוקס אינו מקשר לספרי המחבר באוצריא', (
      tester,
    ) async {
      final results = FileSystemData.mapHebrewBooksToLocal(
        [
          ExternalLibraryBook(
            id: 42,
            title: 'בית יוסף מהיברובוקס',
            author: 'רבי יוסף קארו',
            topics: 'הלכה, טור',
            externalLibraryId: 'hb:42',
            link: 'https://hebrewbooks.org/42',
          ),
        ],
        {'42.pdf': '/hebrewbooks/42.pdf'},
      );
      expect(results.single, isA<PdfBook>());
      await pump(tester, viewMode: 'grid', searchResults: results);

      expect(link('בית יוסף מהיברובוקס', 'רבי יוסף קארו'), findsOneWidget);
      expect(link('בית יוסף מהיברובוקס', 'הלכה, טור'), findsOneWidget);
      expect(find.byTooltip('כל ספרי המחבר'), findsNothing);
      expect(find.byTooltip('עבור לקטגוריה'), findsNothing);
    });

    testWidgets('בכרטיס תוצאה ברשת: לחיצה על "טור" בנתיב עוברת לקטגוריה', (
      tester,
    ) async {
      final data = await pump(tester, viewMode: 'grid');

      await tester.tap(link('בית יוסף', 'טור'));
      await settle(tester);

      expect(libraryBloc.state.currentCategory, same(data.tur));
      expect(libraryBloc.state.searchResults, isNull);
    });

    testWidgets('בכרטיס תוצאה ברשת: לחיצה על "הלכה" עוברת לקטגוריית האב', (
      tester,
    ) async {
      final data = await pump(tester, viewMode: 'grid');

      await tester.tap(link('בית יוסף', 'הלכה'));
      await settle(tester);

      expect(libraryBloc.state.currentCategory, same(data.halacha));
    });

    testWidgets('בכרטיס תוצאה ברשת: לחיצה על המחבר מציגה את כל ספריו', (
      tester,
    ) async {
      final data = await pump(tester, viewMode: 'grid');

      await tester.tap(link('בית יוסף', 'רבי יוסף קארו'));
      await settle(tester);

      expect(libraryBloc.state.authorFilter, 'רבי יוסף קארו');
      expect(
        libraryBloc.state.searchResults,
        unorderedEquals([data.books[1], data.books[2]]),
      );
    });

    testWidgets('בכרטיס בתוך מדף: לחיצה על המחבר מציגה את כל ספריו', (
      tester,
    ) async {
      final data = await pump(tester, viewMode: 'grid', inShelf: true);

      await tester.tap(link('בית יוסף', 'רבי יוסף קארו'));
      await settle(tester);

      expect(libraryBloc.state.authorFilter, 'רבי יוסף קארו');
      expect(
        libraryBloc.state.searchResults,
        unorderedEquals([data.books[1], data.books[2]]),
      );
    });

    testWidgets('ספר של שני מחברים בכרטיס רשת: קישור לכל מחבר', (
      tester,
    ) async {
      final data = await pump(tester, viewMode: 'grid', multiAuthor: true);

      expect(link('ספר ב', _eliyahu), findsOneWidget);
      expect(link('ספר ב', _teitelbaum), findsOneWidget);
      await tester.tap(link('ספר ב', _teitelbaum));
      await settle(tester);

      expect(libraryBloc.state.authorFilter, _teitelbaum);
      expect(
        libraryBloc.state.searchResults,
        unorderedEquals([data.books[5], data.books[6]]),
      );
    });

    testWidgets('לחיצה על שם הספר בכרטיס עדיין בוחרת את הספר', (tester) async {
      final data = await pump(tester, viewMode: 'grid');

      await tester.tap(find.text('ערוך השולחן'));
      await settle(tester);

      expect(libraryBloc.state.previewBook, same(data.books[3]));
      expect(libraryBloc.state.currentCategory, same(data.library));
      expect(libraryBloc.state.authorFilter, isNull);
    });
  });

  group('לחיצה ראשונה ברשת פועלת מיד (btn-click300, #1692)', () {
    Future<void> openedInReader(int times) async {
      if (times == 0) {
        verifyNever(
          () => navigationBloc.add(const NavigateToScreen(Screen.reading)),
        );
      } else {
        verify(
          () => navigationBloc.add(const NavigateToScreen(Screen.reading)),
        ).called(times);
      }
    }

    /// מדף "הלכה", שבו "טור" הוא כרטיס תיקייה.
    Future<
      ({Library library, Category halacha, Category tur, List<Book> books})
    >
    inHalacha(WidgetTester tester) async {
      final data = await pump(tester, viewMode: 'grid');
      libraryBloc.emit(
        LibraryState(library: data.library, currentCategory: data.halacha),
      );
      await tester.pump();
      return data;
    }

    testWidgets('לחיצה על ספר מציגה אותו בלי לחכות ללחיצה שנייה', (
      tester,
    ) async {
      final data = await pump(tester, viewMode: 'grid');

      await tester.tap(find.text('בית יוסף'));
      await tester.pump();

      expect(libraryBloc.state.previewBook, same(data.books[1]));
      await settle(tester);
      await openedInReader(0);
    });

    testWidgets('לחיצה על תיקייה מציגה אותה בלי לחכות ללחיצה שנייה', (
      tester,
    ) async {
      final data = await inHalacha(tester);
      final folder = find.text('טור');
      expect(folder, findsOneWidget);

      await tester.tap(folder);
      await tester.pump();

      expect(libraryBloc.state.previewCategory, same(data.tur));
      await settle(tester);
      expect(libraryBloc.state.currentCategory, isNot(same(data.tur)));
    });

    testWidgets('לחיצה כפולה על תיקייה נכנסת אליה', (tester) async {
      final data = await inHalacha(tester);
      final folder = tester.getCenter(find.text('טור'));

      await tester.tapAt(folder);
      await tester.pump(kDoubleTapMinTime);
      await tester.tapAt(folder);
      await settle(tester);

      expect(libraryBloc.state.currentCategory, same(data.tur));
    });

    testWidgets('לחיצה משולשת על ספר: בחירה אחת ופתיחה אחת', (tester) async {
      final data = await pump(tester, viewMode: 'grid');
      final title = tester.getCenter(find.text('בית יוסף'));

      await tester.tapAt(title);
      await tester.pump(kDoubleTapMinTime);
      expect(libraryBloc.state.previewBook, same(data.books[1]));
      await tester.tapAt(title);
      await tester.pump(kDoubleTapMinTime);
      await tester.tapAt(title);
      await settle(tester);

      await openedInReader(1);
    });

    testWidgets('שתי לחיצות איטיות הן שתי בחירות, בלי פתיחה', (tester) async {
      final data = await pump(tester, viewMode: 'grid');
      final title = tester.getCenter(find.text('בית יוסף'));

      await tester.tapAt(title);
      // החלון הוא 300 מ"ש ועוד העבודה של הלחיצה הראשונה (במחשב איטי מאוחר
      // יותר); שנייה שלמה היא לחיצה איטית בכל מחשב.
      await tester.pump(const Duration(seconds: 1));
      await tester.tapAt(title);
      await settle(tester);

      expect(libraryBloc.state.previewBook, same(data.books[1]));
      await openedInReader(0);
    });

    testWidgets(
      'בלי תצוגה מקדימה הלחיצה ממתינה כמו קודם: כפולה פותחת פעם אחת',
      (
        tester,
      ) async {
        await pump(tester, viewMode: 'grid', preview: false);
        final title = tester.getCenter(find.text('בית יוסף'));

        await tester.tapAt(title);
        await tester.pump(kDoubleTapMinTime);
        // הלחיצה הראשונה עוד לא פתחה: השנייה לא תיפול על הקורא.
        await openedInReader(0);
        await tester.tapAt(title);
        await settle(tester);

        await openedInReader(1);
      },
    );

    testWidgets('כפתור קופץ: לחיצה שנייה מהר מ-kDoubleTapMinTime אינה כפולה', (
      tester,
    ) async {
      final data = await pump(tester, viewMode: 'grid');
      final title = tester.getCenter(find.text('בית יוסף'));

      await tester.tapAt(title);
      await tester.pump(const Duration(milliseconds: 10));
      await tester.tapAt(title);
      await settle(tester);

      expect(libraryBloc.state.previewBook, same(data.books[1]));
      await openedInReader(0);
    });

    testWidgets('כפתור קופץ על תיקייה אינו נכנס אליה', (tester) async {
      final data = await inHalacha(tester);
      final folder = tester.getCenter(find.text('טור'));

      await tester.tapAt(folder);
      await tester.pump(const Duration(milliseconds: 10));
      await tester.tapAt(folder);
      await settle(tester);

      expect(libraryBloc.state.previewCategory, same(data.tur));
      expect(libraryBloc.state.currentCategory, isNot(same(data.tur)));
    });

    testWidgets('לחיצה שנייה על ספר אחר אינה פותחת אף אחד', (tester) async {
      final data = await pump(tester, viewMode: 'grid');

      await tester.tap(find.text('בית יוסף'));
      await tester.pump(kDoubleTapMinTime);
      await tester.tap(find.text('ערוך השולחן'));
      await settle(tester);

      expect(libraryBloc.state.previewBook, same(data.books[3]));
      await openedInReader(0);
    });
  });
}
