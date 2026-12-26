import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/db_read_worker.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/view/tantivy_search_results.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';

import '../support/search_engine_test_init.dart';
import '../support/seforim_test_library.dart';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();

  testWidgets('הזרם הנייטיבי מוצג דרך SearchBloc לפני השלמת החיפוש', (
    tester,
  ) async {
    final fixture = (await tester.runAsync(
      () => SeforimTestLibrary.create([
        TestLibraryBook(1, 'ספר בדיקת זרם', [
          for (var i = 0; i < 120; i++) 'שלום עולם שורה $i',
        ]),
      ]),
    ))!;
    final repository = _PausedRepository();
    final bloc = (await tester.runAsync(
      () async => SearchBloc(repository: repository),
    ))!;
    final settings = SettingsBloc(repository: SettingsRepository());
    final tab = SearchingTab('חיפוש', '', searchBloc: bloc);
    addTearDown(() async {
      if (!repository.resume.isCompleted) repository.resume.complete();
      await bloc.close();
      await settings.close();
      tab.dispose();
      await tester.runAsync(fixture.dispose);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SearchBloc>.value(value: bloc),
            BlocProvider<SettingsBloc>.value(value: settings),
          ],
          child: Scaffold(body: TantivySearchResults(tab: tab)),
        ),
      ),
    );
    await tester.runAsync(() async {
      final oldComplete = bloc.stream.firstWhere((s) => !s.isLoading);
      bloc.add(UpdateSearchQuery('עולם'));
      await oldComplete.timeout(const Duration(seconds: 30));
    });
    expect(bloc.state.results, isNotEmpty);
    repository.pauseNext = true;
    await tester.runAsync(() async {
      final started = bloc.stream.firstWhere((s) => s.isLoading);
      final firstChunk = bloc.stream.firstWhere((s) => s.results.isNotEmpty);
      bloc.add(UpdateSearchQuery('שלום'));
      final initial = await started.timeout(const Duration(seconds: 30));
      expect(initial.results, isEmpty);
      expect(initial.totalResults, 0);
      await firstChunk.timeout(const Duration(seconds: 30));
      if (bloc.state.totalResults == 0) {
        await bloc.stream
            .firstWhere((s) => s.totalResults > 0)
            .timeout(const Duration(seconds: 30));
      }
    });
    await tester.pump();
    await tester.pump();
    // המסך מציג את המנה הראשונה כשהזרם עדיין פתוח.
    expect(repository.firstBatch, isNotEmpty);
    expect(bloc.state.results, orderedEquals(repository.firstBatch));
    // הספירה המלאה מגיעה אחרי התוצאות הראשונות; עד אז היא לא פחותה מהן.
    expect(
      bloc.state.totalResults,
      greaterThanOrEqualTo(repository.firstBatch.length),
    );
    expect(bloc.state.isLoading, isTrue);
    expect(find.text('ספר בדיקת זרם'), findsWidgets);

    await tester.runAsync(() async {
      final complete = bloc.stream.firstWhere((s) => !s.isLoading);
      repository.resume.complete();
      await complete.timeout(const Duration(seconds: 30));
    });
    await tester.pump();
    expect(bloc.state.results, hasLength(bloc.state.numResults));
    expect(
      bloc.state.results.take(repository.firstBatch.length),
      orderedEquals(repository.firstBatch),
    );
    expect(bloc.state.totalResults, 120);
    expect(bloc.state.isLoading, isFalse);
    expect(tester.takeException(), isNull);

    // קריאות המסד של הכרטיסים מסתיימות בזמן אמת, ורק אז נסגר הטיימר שלהן.
    await tester.pumpWidget(const SizedBox.shrink());
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pump(DbReadWorker.admissionTimeout);
  }, skip: !ready);
}

// מעכב את הזרם האמיתי אחרי העדכון שבא אחרי התוצאות הראשונות.
class _PausedRepository extends SearchRepository {
  final resume = Completer<void>();
  List<SearchResult> firstBatch = const [];
  bool pauseNext = false;

  @override
  Stream<SearchStreamUpdate> searchTextsStreamWithCounts(
    SearchEngineRequest request, {
    int chunkSize = 100,
  }) async* {
    var pausing = pauseNext;
    await for (final update in super.searchTextsStreamWithCounts(
      request,
      chunkSize: chunkSize,
    )) {
      final pauseHere = pausing && firstBatch.isNotEmpty;
      if (pausing && firstBatch.isEmpty) firstBatch = update.results;
      yield update;
      if (pauseHere) {
        pausing = false;
        await resume.future;
      }
    }
  }
}
