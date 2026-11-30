import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/view/bold_text_search_rebuild_notice.dart';
import 'package:otzaria/search/view/full_text_settings_widgets.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';

import '../test_helpers/memory_cache_provider.dart';

class _IndexingBloc extends MockBloc<IndexingEvent, IndexingState>
    implements IndexingBloc {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => registerFallbackValue(CancelIndexing()));
  setUp(() async => Settings.init(cacheProvider: MemoryCacheProvider()));

  testWidgets(
    'source scope supports keyboard and pointer in narrow scaled RTL',
    (tester) async {
      final bloc = SearchBloc();
      addTearDown(bloc.close);
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: BlocProvider.value(
                value: bloc,
                child: const Scaffold(
                  body: Center(
                    child: BoldTextSearchCheckbox(triggerSearch: false),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(bloc.state.configuration.boldOnly, isTrue);
      expect(bloc.state.isLoading, isFalse);
      await tester.tap(find.text('בטקסט מודגש בלבד'));
      await tester.pump();
      expect(bloc.state.configuration.boldOnly, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('an old index is rebuilt only on request with the full library', (
    tester,
  ) async {
    final library = Library(categories: [])
      ..books.addAll([
        TextBook(id: 1, title: 'גלוי'),
        TextBook(id: 2, title: 'מוסתר'),
      ]);
    final previous = DataRepository.instance.cachedLibraryFutureForTesting;
    DataRepository.instance.library = Future.value(library);
    final bloc = _IndexingBloc();
    whenListen(
      bloc,
      const Stream<IndexingState>.empty(),
      initialState: IndexingInitial(),
    );
    when(() => bloc.isClosed).thenReturn(false);
    addTearDown(() async {
      if (previous == null) {
        DataRepository.instance.invalidateLibraryCache();
      } else {
        DataRepository.instance.library = previous;
      }
      await bloc.close();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<IndexingBloc>.value(
          value: bloc,
          child: const Scaffold(body: BoldTextSearchRebuildNotice()),
        ),
      ),
    );
    expect(
      find.text(LibraryMessages.boldTextSearchRequiresRebuild),
      findsOneWidget,
    );
    verifyNever(() => bloc.add(any()));
    await tester.tap(find.text('אפס ובנה מחדש'));
    await tester.pump();
    final event =
        verify(() => bloc.add(captureAny())).captured.single as ResetAndIndex;
    expect(event.library, same(library));
  });

  testWidgets(
    'deferred indexing explains availability and disables the rebuild action',
    (tester) async {
      final provider = TantivyDataProvider.instance;
      final previous = provider.isIndexingDeferred.value;
      provider.isIndexingDeferred.value = true;
      addTearDown(() => provider.isIndexingDeferred.value = previous);
      final bloc = _IndexingBloc();
      whenListen(
        bloc,
        const Stream<IndexingState>.empty(),
        initialState: IndexingInitial(),
      );
      addTearDown(bloc.close);
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider<IndexingBloc>.value(
            value: bloc,
            child: const Scaffold(body: BoldTextSearchRebuildNotice()),
          ),
        ),
      );
      expect(
        find.textContaining('האינדקס ייבנה אוטומטית בסיום עדכון הספרייה.'),
        findsOneWidget,
      );
      expect(
        tester.widget<ActionButton>(find.byType(ActionButton)).onPressed,
        isNull,
      );
      verifyNever(() => bloc.add(any()));
    },
  );
}
