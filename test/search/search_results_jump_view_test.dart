import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/view/tantivy_search_results.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _Bloc extends SearchBloc {
  _Bloc(SearchState initial) {
    emit(initial);
  }

  final received = <SearchEvent>[];
  int run = 0;

  @override
  int get searchRunId => run;

  void publish(SearchState state) => emit(state);

  @override
  void add(SearchEvent event) => received.add(event);
}

/// #7625: הקפיצה לקטגוריה בתצוגה. חלון מאמצע הרשימה ממוספר מהמקום שלו,
/// "טען תוצאות קודמות" מעליו, והגלילה חלה רק על ההרצה שבה נלחצה.
void main() {
  late _Bloc bloc;
  late SearchingTab tab;
  late _MockSettingsBloc settings;

  SearchState window(int start, int count, {SearchJump? jump}) => SearchState(
    searchQuery: 'אמר',
    totalResults: 1000,
    resultsStart: start,
    jump: jump,
    configuration: const SearchConfiguration(numResults: 50),
    results: [for (var i = 0; i < count; i++) _result(start + i)],
  );

  Future<void> mount(WidgetTester tester, SearchState state) async {
    bloc = _Bloc(state);
    tab = SearchingTab('חיפוש', 'אמר');
    settings = _MockSettingsBloc();
    whenListen(
      settings,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial(),
    );
    addTearDown(() async {
      tab.dispose();
      await bloc.close();
      await settings.close();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SearchBloc>.value(value: bloc),
            BlocProvider<SettingsBloc>.value(value: settings),
          ],
          child: Scaffold(
            body: SizedBox(height: 600, child: TantivySearchResults(tab: tab)),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('חלון מאמצע הרשימה: טעינת הקודמות מעליו', (tester) async {
    await mount(tester, window(700, 50));
    expect(find.text('טען תוצאות קודמות (700)'), findsOneWidget);
    await tester.tap(find.text('טען תוצאות קודמות (700)'));
    expect(bloc.received.whereType<LoadEarlierResults>(), hasLength(1));
  });

  testWidgets('קפיצה לשורה בתוך החלון גוללת אליה', (tester) async {
    await mount(tester, window(0, 50));
    expect(find.text('אמר 0', findRichText: true), findsOneWidget);
    bloc.publish(window(0, 50, jump: const SearchJump(30, 0)));
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(find.text('אמר 30', findRichText: true), findsOneWidget);
    expect(find.text('אמר 0', findRichText: true), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('קפיצה של הרצה קודמת אינה גוללת', (tester) async {
    await mount(tester, window(0, 50));
    bloc.run = 1;
    bloc.publish(window(0, 50, jump: const SearchJump(30, 0)));
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(find.text('אמר 0', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('הרשימה מתחלפת לפני הפריים: אין קפיצה ואין חריגה', (
    tester,
  ) async {
    await mount(tester, window(0, 50));
    bloc.publish(window(0, 50, jump: const SearchJump(30, 0)));
    // הרצה חדשה מחליפה את הקפיצה ואת הרשימה לפני הבנייה הבאה
    bloc.run = 1;
    bloc.publish(window(0, 5));
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(find.text('אמר 0', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

SearchResult _result(int line) => SearchResult(
  title: 'ספר',
  reference: 'ספר $line',
  text: 'אמר $line',
  id: BigInt.from(line),
  segment: BigInt.from(line),
  isPdf: false,
  filePath: 'id:1',
  mergedCount: 0,
  merged: const [],
  textStatus: TextStatus.ok,
  continuesToNextLine: false,
);
