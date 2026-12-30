import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_event.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/search/view/search_dialog.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';

import '../support/search_engine_test_init.dart';
import '../test_helpers/memory_cache_provider.dart';

class _MockHistoryBloc extends MockBloc<HistoryEvent, HistoryState>
    implements HistoryBloc {}

class _MockIndexingBloc extends MockBloc<IndexingEvent, IndexingState>
    implements IndexingBloc {}

class _MockNavigationBloc extends MockBloc<NavigationEvent, NavigationState>
    implements NavigationBloc {}

class _MockLibraryBloc extends MockBloc<LibraryEvent, LibraryState>
    implements LibraryBloc {}

const _deferredText = 'האינדקס ייבנה אוטומטית בסיום עדכון הספרייה.';

/// פותח את דיאלוג החיפוש במצב "אין אינדקס" ומחזיר את ה-IndexingBloc המדומה.
Future<_MockIndexingBloc> _pumpMissingIndexDialog(
  WidgetTester tester, {
  required Library fullLibrary,
  required Library visibleLibrary,
  IndexingState? indexingState,
}) async {
  final previousLibrary = DataRepository.instance.cachedLibraryFutureForTesting;
  DataRepository.instance.library = Future.value(fullLibrary);
  final provider = TantivyDataProvider.instance;
  final previousInitialized = provider.isInitialized.value;
  final previousPaths = {...provider.indexedFilePaths};
  provider.indexedFilePaths.clear();
  provider.isInitialized.value = true;

  final historyBloc = _MockHistoryBloc();
  final indexingBloc = _MockIndexingBloc();
  final navigationBloc = _MockNavigationBloc();
  final libraryBloc = _MockLibraryBloc();
  whenListen(
    historyBloc,
    const Stream<HistoryState>.empty(),
    initialState: HistoryLoaded([]),
  );
  whenListen(
    indexingBloc,
    const Stream<IndexingState>.empty(),
    initialState: indexingState ?? IndexingInitial(),
  );
  whenListen(
    navigationBloc,
    const Stream<NavigationState>.empty(),
    initialState: const NavigationState(currentScreen: Screen.search),
  );
  whenListen(
    libraryBloc,
    const Stream<LibraryState>.empty(),
    initialState: LibraryState(library: visibleLibrary),
  );
  addTearDown(() async {
    provider.isInitialized.value = previousInitialized;
    provider.isIndexingDeferred.value = false;
    provider.indexedFilePaths
      ..clear()
      ..addAll(previousPaths);
    if (previousLibrary != null) {
      DataRepository.instance.library = previousLibrary;
    } else {
      DataRepository.instance.invalidateLibraryCache();
    }
    await tester.binding.setSurfaceSize(null);
    await historyBloc.close();
    await indexingBloc.close();
    await navigationBloc.close();
    await libraryBloc.close();
  });

  await tester.binding.setSurfaceSize(const Size(1400, 900));
  await tester.pumpWidget(
    MaterialApp(
      home: MultiBlocProvider(
        providers: [
          BlocProvider<HistoryBloc>.value(value: historyBloc),
          BlocProvider<IndexingBloc>.value(value: indexingBloc),
          BlocProvider<NavigationBloc>.value(value: navigationBloc),
          BlocProvider<LibraryBloc>.value(value: libraryBloc),
        ],
        child: const Scaffold(body: SearchDialog()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return indexingBloc;
}

Future<void> main() async {
  final engineReady = await tryInitSearchEngine();

  setUpAll(() => registerFallbackValue(CancelIndexing()));

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  // העץ של LibraryBloc מסונן מהסתרות; אינדוקס עליו בנה סדר קטלוגי אחר
  // מזה של העלייה, ומזהי המסמכים החדשים התנגשו בקיימים.
  testWidgets('"בנה אינדקס" מאנדקס את העץ המלא ולא את העץ המסונן', (
    tester,
  ) async {
    final fullLibrary = Library(categories: [])
      ..books.addAll([
        TextBook(id: 1, title: 'גלוי'),
        TextBook(id: 2, title: 'מוסתר'),
      ]);
    final visibleLibrary = Library(categories: [])
      ..books.add(TextBook(id: 1, title: 'גלוי'));
    final indexingBloc = await _pumpMissingIndexDialog(
      tester,
      fullLibrary: fullLibrary,
      visibleLibrary: visibleLibrary,
    );

    await tester.tap(find.text('בנה אינדקס'));
    await tester.pumpAndSettle();

    final added = verify(() => indexingBloc.add(captureAny())).captured;
    final start = added.whereType<StartIndexing>().single;
    expect(start.library, same(fullLibrary));
  }, skip: !engineReady);

  testWidgets('החלונית שכבר פתוחה מגיבה לספר הראשון באינדקס', (tester) async {
    final library = Library(categories: [])
      ..books.add(TextBook(id: 1, title: 'ספר'));
    final provider = TantivyDataProvider.instance;
    addTearDown(() => provider.isIndexing.value = false);
    provider.isIndexing.value = true;
    await _pumpMissingIndexDialog(
      tester,
      fullLibrary: library,
      visibleLibrary: library,
      indexingState: const IndexingInProgress(totalBooks: 60),
    );

    final submit = find.byKey(const ValueKey('search-dialog-submit'));
    expect(tester.widget<ActionButton>(submit).onPressed, isNull);
    expect(find.text('אינדקס החיפוש בבנייה'), findsOneWidget);

    // An index commit need not coincide with a progress event from the bloc.
    provider.addBuiltLibraryKeys(['id:1']);
    await tester.pumpAndSettle();

    expect(find.text('אינדקס החיפוש בבנייה'), findsNothing);
    expect(tester.widget<ActionButton>(submit).onPressed, isNotNull);
  }, skip: !engineReady);

  // עדכון הספרייה סוגר ומחליף את המסד שהאינדוקס היה קורא ממנו.
  testWidgets('בזמן שהאינדוקס ממתין לעדכון הספרייה אין כפתור "בנה אינדקס"', (
    tester,
  ) async {
    final library = Library(categories: [])
      ..books.add(TextBook(id: 1, title: 'ספר'));
    TantivyDataProvider.instance.isIndexingDeferred.value = true;
    await _pumpMissingIndexDialog(
      tester,
      fullLibrary: library,
      visibleLibrary: library,
    );

    expect(find.text('בנה אינדקס'), findsNothing);
    expect(find.text(_deferredText), findsOneWidget);

    TantivyDataProvider.instance.isIndexingDeferred.value = false;
    await tester.pumpAndSettle();
    expect(find.text('בנה אינדקס'), findsOneWidget);
    expect(find.text(_deferredText), findsNothing);
  }, skip: !engineReady);

  testWidgets('כשל בפתיחת אינדקס אחרי איפוס מציג ניסיון חוזר', (tester) async {
    final library = Library(categories: [])
      ..books.add(TextBook(id: 1, title: 'ספר'));
    final indexing = await _pumpMissingIndexDialog(
      tester,
      fullLibrary: library,
      visibleLibrary: library,
    );
    expect(find.text('בנה אינדקס'), findsOneWidget);

    final provider = TantivyDataProvider.instance;
    final failure = provider.indexResetFailed;
    addTearDown(() => failure.value = false);
    provider.isInitialized.value = false;
    failure.value = true;
    await tester.pumpAndSettle();

    expect(find.text(LibraryMessages.searchIndexResetFailed), findsOneWidget);
    await tester.tap(find.text('אפס ובנה מחדש'));
    await tester.pumpAndSettle();
    expect(
      verify(
        () => indexing.add(captureAny()),
      ).captured.whereType<ResetAndIndex>().single.library,
      same(library),
    );
  }, skip: !engineReady);
}
