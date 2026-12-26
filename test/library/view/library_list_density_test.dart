import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/library/models/library_navigation_history.dart';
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
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/utils/ui/book_format_icon.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/memory_cache_provider.dart';

/// שורות תצוגת הרשימה של הספרייה בצפיפות "מצומצם": ריפוד אנכי 4 במקום 8,
/// ריפוד צד 8 במקום 12 והזחה 12 במקום 18. ברגיל המידות הקודמות בדיוק.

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

class _StubCalendarCubit extends Cubit<CalendarState> implements CalendarCubit {
  _StubCalendarCubit(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ThemeData _theme(bool compact) => AppThemeData.light(
  AppThemeData.createColorScheme(AppSeedColors.defaultLight, Brightness.light),
  compactMenuMode: compact,
);

({Library library, Category halacha}) _library() {
  Category cat(String title, int order, List<Book> books) => Category(
    title: title,
    description: '',
    shortDescription: '',
    order: order,
    subCategories: [],
    books: books,
    parent: null,
  );
  final halacha = cat('הלכה', 1, [
    TextBook(title: 'שולחן ערוך', author: 'רבי יוסף קארו'),
    TextBook(title: 'משנה תורה', author: 'רמב"ם'),
    TextBook(title: 'ערוך השולחן', author: 'רבי יחיאל מיכל'),
  ]);
  final chasidut = cat('חסידות', 2, [TextBook(title: 'תניא')]);
  final library = Library(categories: [halacha, chasidut]);
  halacha.parent = library;
  chasidut.parent = library;
  return (library: library, halacha: halacha);
}

Future<void> _pump(
  WidgetTester tester,
  ThemeData theme,
  LibraryState Function(Library library, Category halacha) state,
) async {
  final (:library, :halacha) = _library();
  final libraryBloc = _MockLibraryBloc();
  final settingsBloc = _MockSettingsBloc();
  final navigationBloc = _MockNavigationBloc();
  final updateBloc = _MockLibraryUpdateBloc();
  final calendarCubit = _StubCalendarCubit(CalendarState.initial());
  whenListen(
    libraryBloc,
    const Stream<LibraryState>.empty(),
    initialState: state(library, halacha),
  );
  whenListen(
    settingsBloc,
    const Stream<SettingsState>.empty(),
    initialState: SettingsState.initial().copyWith(libraryViewMode: 'list'),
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

  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1400, 900);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    tester.view.reset();
    await libraryBloc.close();
    await settingsBloc.close();
    await navigationBloc.close();
    await updateBloc.close();
    await calendarCubit.close();
  });

  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: MultiProvider(
        providers: [
          Provider<FocusRepository>.value(value: FocusRepository()),
          BlocProvider<LibraryBloc>.value(value: libraryBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<NavigationBloc>.value(value: navigationBloc),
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
}

/// השורה (ה-InkWell הקרוב לכותרת) ותוכנה (ה-Row הקרוב לכותרת).
({Rect row, Rect content}) _rowRects(WidgetTester tester, String title) {
  final text = find.text(title);
  return (
    row: tester.getRect(
      find.ancestor(of: text, matching: find.byType(InkWell)).first,
    ),
    content: tester.getRect(
      find.ancestor(of: text, matching: find.byType(Row)).first,
    ),
  );
}

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  // הערכים הרגילים הם המידות הקודמות: ריפוד אנכי 8, צד 12 והזחה 18.
  for (final (compact, verticalPadding, startInset) in [
    (false, 8.0, 12.0 + 18.0),
    (true, 4.0, 8.0 + 12.0),
  ]) {
    final name = compact ? 'מצומצם' : 'רגיל';

    testWidgets('$name: שורת תיקייה ושורת ספר מקובצת', (tester) async {
      await _pump(
        tester,
        _theme(compact),
        (library, halacha) =>
            LibraryState(library: library, currentCategory: library),
      );
      final header = _rowRects(tester, 'הלכה');
      expect(
        header.row.height - header.content.height,
        closeTo(2 * verticalPadding, 0.5),
      );

      await tester.tap(find.text('הלכה'));
      await tester.pumpAndSettle();
      tester.takeException();

      final book = _rowRects(tester, 'משנה תורה');
      expect(
        book.row.height - book.content.height,
        closeTo(2 * verticalPadding, 0.5),
      );
      // RTL: ההזחה והריפוד מימין, עד תג האייקון.
      final icon = tester.getRect(
        find
            .ancestor(
              of: find.descendant(
                of: find
                    .ancestor(
                      of: find.text('משנה תורה'),
                      matching: find.byType(InkWell),
                    )
                    .first,
                matching: find.byType(BookFormatIcon),
              ),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(book.row.right - icon.right, closeTo(startInset, 0.5));
    });
  }
}
