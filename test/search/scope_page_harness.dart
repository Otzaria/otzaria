import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/view/search_scope_page.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show SuperListView;

class ScopeLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

Category scopeCategory(
  String title, {
  List<Category> children = const [],
  List<Book> books = const [],
}) {
  final category = Category(
    title: title,
    description: '',
    shortDescription: '',
    order: 10,
    subCategories: [...children],
    books: [...books],
    parent: null,
  );
  for (final child in children) {
    child.parent = category;
  }
  return category;
}

Library scopeLibrary(List<Category> categories) {
  final library = Library(categories: categories);
  for (final category in categories) {
    category.parent = library;
  }
  return library;
}

/// דף בחירת הספרים כרכיב נשלט: כל שינוי חוזר אליו, כמו בחלונית.
class ScopePageHarness {
  ScopePageHarness(this.selection);

  Set<String> selection;
  int closes = 0;
  late StateSetter _setState;

  void select(Set<String> next) => _setState(() => selection = next);

  static Future<ScopePageHarness> pump(
    WidgetTester tester, {
    required Library? library,
    Set<String> selected = const {'/'},
    Size size = const Size(440, 900),
    ValueNotifier<Set<String>?>? coverage,
    Stream<LibraryState> libraryStates = const Stream.empty(),
    bool settle = true,
  }) async {
    final harness = ScopePageHarness(selected);
    final bloc = ScopeLibraryBloc();
    whenListen(
      bloc,
      libraryStates,
      initialState: LibraryState(library: library),
    );
    addTearDown(bloc.close);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: BlocProvider<LibraryBloc>.value(
          value: bloc,
          child: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                harness._setState = setState;
                Widget page(Set<String>? covered) => SearchScopePage(
                  selected: harness.selection,
                  onChanged: harness.select,
                  onClose: () => harness.closes++,
                  officialBooksOnly: coverage != null,
                  coveredFilePaths: covered,
                );
                return coverage == null
                    ? page(null)
                    : ValueListenableBuilder(
                        valueListenable: coverage,
                        builder: (_, covered, _) => page(covered),
                      );
              },
            ),
          ),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
    return harness;
  }
}

/// טקסט ברשימה עצמה, ולא בכותרת, בשדה או בסיכום.
Finder scopeText(String label) => find.descendant(
  of: find.byType(SuperListView),
  matching: find.text(label),
);

/// השורה כולה, עם הכפתורים שבסופה.
Finder scopeRow(String label) => find
    .ancestor(of: scopeText(label), matching: find.byType(MouseRegion))
    .at(1);

Finder scopeCheckbox(String label) => find.descendant(
  of: scopeRow(label),
  matching: find.byType(Checkbox),
);

bool? scopeCheck(WidgetTester tester, String label) =>
    tester.widget<Checkbox>(scopeCheckbox(label)).value;

Future<void> tapScope(WidgetTester tester, String label) async {
  await tester.tap(scopeText(label));
  await tester.pumpAndSettle();
}

/// נכנס לתוך שורה בחץ שבסופה.
Future<void> openScope(WidgetTester tester, String label) async {
  await tester.tap(find.byTooltip('פתיחת $label'));
  await tester.pumpAndSettle();
}

Future<void> filterScope(WidgetTester tester, String query) async {
  await tester.enterText(find.byType(TextField), query);
  await tester.pumpAndSettle();
}

String scopeSummary(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const ValueKey('search-scope-summary')))
    .data!;

/// שורת "ספרים" בחלונית החיפוש, שפותחת את דף הבחירה.
final searchScopeRow = find.byKey(const ValueKey('search-scope-row'));

Future<SearchScopePage> openScopePage(WidgetTester tester) async {
  await tester.ensureVisible(searchScopeRow);
  await tester.pump();
  await tester.tap(searchScopeRow);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return tester.widget<SearchScopePage>(find.byType(SearchScopePage));
}

Future<void> closeScopePage(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('search-scope-done')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

/// מה שחלונית החיפוש מוסרת לדף הבחירה; נפתח ונסגר לשם הקריאה.
Future<SearchScopePage> readScopePage(WidgetTester tester) async {
  final page = await openScopePage(tester);
  await closeScopePage(tester);
  return page;
}

Future<void> setSearchScope(WidgetTester tester, Set<String> scope) async {
  (await openScopePage(tester)).onChanged(scope);
  await tester.pump();
  await closeScopePage(tester);
}
