import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/view/search_navigation_tree.dart';
import 'package:otzaria/search/view/tantivy_search_results.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../support/golden_fonts.dart';
import '../test_helpers/memory_cache_provider.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _StaticSearchBloc extends SearchBloc {
  _StaticSearchBloc(SearchState initialState) {
    emit(initialState);
  }

  @override
  void add(SearchEvent event) {}
}

/// תוצאות החיפוש ועץ הניווט כשהצפיפות משתנה תוך כדי שימוש: מקום הגלילה,
/// התוצאה שבתצוגה המקדימה, והתאמה לעץ עמוק, לחלונית צרה ולהגדלת טקסט.
ThemeData _theme(bool compact) => AppThemeData.light(
  AppThemeData.createColorScheme(AppSeedColors.defaultLight, Brightness.light),
  compactMenuMode: compact,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const resultCount = 200;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    // גופן אמיתי: הגלישה תלויה ברוחב הטקסט.
    await loadGoldenFonts();
    final roboto = FontLoader('Roboto')
      ..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'));
    await roboto.load();
  });

  group('תוצאות', () {
    late _StaticSearchBloc searchBloc;
    late _MockSettingsBloc settingsBloc;
    late SearchingTab tab;

    setUp(() {
      final library = Library(categories: const []);
      library.books.add(TextBook(id: 1, title: 'בראשית'));
      DataRepository.instance.library = Future.value(library);
      searchBloc = _StaticSearchBloc(
        SearchState(
          searchQuery: 'תדע',
          totalResults: resultCount,
          results: [
            for (var i = 0; i < resultCount; i++)
              SearchResult(
                id: BigInt.from(i + 1),
                title: 'בראשית',
                reference: 'בראשית, קטע $i',
                text: 'ידע תדע כי־גר יהיה זרעך בארץ לא להם ועבדום',
                segment: BigInt.from(100 + i),
                isPdf: false,
                filePath: 'id:1',
                mergedCount: 1,
                merged: const [],
                textStatus: TextStatus.ok,
                continuesToNextLine: false,
              ),
          ],
        ),
      );
      settingsBloc = _MockSettingsBloc();
      whenListen(
        settingsBloc,
        const Stream<SettingsState>.empty(),
        initialState: SettingsState.initial().copyWith(
          searchShowPreview: false,
        ),
      );
      tab = SearchingTab('חיפוש', 'תדע', searchBloc: searchBloc);
    });

    tearDown(() async {
      tab.dispose();
      await searchBloc.close();
      await settingsBloc.close();
    });

    Future<void> pump(
      WidgetTester tester, {
      required bool compact,
      double width = 1000,
      double textScale = 1,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          themeAnimationDuration: Duration.zero,
          theme: _theme(compact),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: child!,
            ),
          ),
          home: MultiBlocProvider(
            providers: [
              BlocProvider<SearchBloc>.value(value: searchBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: width,
                  height: 600,
                  child: TantivySearchResults(tab: tab, showPreviewPane: false),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    List<int> visible(WidgetTester tester) {
      final list = tester.getRect(find.byType(CustomScrollView).first);
      final result = <int>[];
      for (final e in find.byType(EngineResultCard).evaluate()) {
        final r = tester.getRect(find.byWidget(e.widget));
        if (r.bottom > list.top && r.top < list.bottom) {
          final ref = (e.widget as EngineResultCard).result.reference;
          result.add(int.parse(ref.split(' ').last));
        }
      }
      return result..sort();
    }

    testWidgets('החלפת הצפיפות באמצע הרשימה משאירה את התוצאות שנראו', (
      tester,
    ) async {
      await pump(tester, compact: false);
      final state = tester.state(find.byType(TantivySearchResults));
      final position = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(CustomScrollView),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      position.jumpTo(8000);
      await tester.pump();
      await tester.pump();
      final before = visible(tester);
      await pump(tester, compact: true);
      final after = visible(tester);
      expect(
        identical(tester.state(find.byType(TantivySearchResults)), state),
        isTrue,
      );
      expect(after, contains(before.first));
    });

    for (final width in [320.0, 440.0, 600.0]) {
      for (final textScale in [1.0, 1.3, 2.0]) {
        testWidgets('מצומצם: רוחב $width, טקסט $textScale, בלי גלישה', (
          tester,
        ) async {
          await pump(
            tester,
            compact: true,
            width: width,
            textScale: textScale,
          );
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('עץ ניווט עמוק', () {
    const depth = 6;
    late Library library;
    late Map<String, bool> expansion;
    late Map<String, int> counts;

    setUp(() {
      Category cat(String title, List<Category> subs, List<Book> books) =>
          Category(
            title: title,
            description: '',
            shortDescription: '',
            order: 1,
            subCategories: subs,
            books: books,
            parent: null,
          );
      var inner = cat('רמה $depth', [], [
        TextBook(id: 1, title: 'ספר עמוק עם שם ארוך מאוד שלא נכנס בשורה'),
      ]);
      final all = [inner];
      for (var i = depth - 1; i >= 1; i--) {
        final parent = cat('רמה $i', [inner], []);
        inner.parent = parent;
        inner = parent;
        all.add(inner);
      }
      library = Library(categories: [inner]);
      inner.parent = library;
      expansion = {for (final c in all) FacetHelper.categoryFacet(c): true};
      counts = {
        library.path: 1,
        for (final c in all) FacetHelper.categoryFacet(c): 1,
        FacetHelper.buildBookFacet(
          FacetHelper.categoryFacet(all.first),
          all.first.books.single,
        ): 1,
      };
    });

    for (final direction in TextDirection.values) {
      for (final textScale in [1.0, 1.3, 2.0]) {
        testWidgets('חלונית 240, ${direction.name}, טקסט $textScale: בלי '
            'גלישה, והשם העמוק נראה', (tester) async {
          await tester.binding.setSurfaceSize(const Size(800, 1000));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final widths = <bool, double>{};
          for (final compact in [false, true]) {
            await tester.pumpWidget(
              MaterialApp(
                themeAnimationDuration: Duration.zero,
                theme: _theme(compact),
                home: MediaQuery(
                  data: MediaQueryData(
                    size: const Size(800, 1000),
                    textScaler: TextScaler.linear(textScale),
                  ),
                  child: Directionality(
                    textDirection: direction,
                    child: Scaffold(
                      body: Align(
                        alignment: AlignmentDirectional.topStart,
                        child: SizedBox(
                          width: 240,
                          height: 1000,
                          child: SearchNavigationTree(
                            library: library,
                            facetCounts: counts,
                            selectedFacets: const [],
                            expansion: expansion,
                            filterQuery: '',
                            isLoading: false,
                            hasResults: true,
                            onSetFacet: (_) {},
                            onToggleFacet: (_) {},
                            onToggleExpand: (_, _) {},
                            onClearAll: () {},
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: compact ? 'מצומצם' : 'רגיל',
            );
            final row = find.ancestor(
              of: find.textContaining('ספר עמוק', findRichText: true),
              matching: find.byType(NavTreeTile),
            );
            expect(row, findsOneWidget);
            widths[compact] = tester
                .getSize(find.textContaining('ספר עמוק', findRichText: true))
                .width;
          }
          expect(widths[true], greaterThanOrEqualTo(widths[false]!));
          expect(widths[true], greaterThan(40));
        });
      }
    }
  });
}
