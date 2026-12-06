// Portable across both engine versions: the matrix copies this same workload
// into each checkout. The timer stops only after pumping a hit-testable card.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/view/tantivy_search_results.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import '../../support/search_engine_test_init.dart';
import '../../test_helpers/memory_cache_provider.dart';

class _Settings extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final output = Platform.environment['OTZARIA_SEARCH_PROBE_OUTPUT'];
  if (output == null) return;

  const query = 'שלום';
  const title = 'ספר בדיקה';
  const count = 48;
  late Directory dir;
  late SearchEngine engine;
  final samples = <Map<String, Object>>[];
  setUpAll(() async {
    expect(await tryInitSearchEngine(), isTrue, reason: searchEngineSkipReason);
    await Settings.init(cacheProvider: MemoryCacheProvider());
    dir = await Directory.systemTemp.createTemp('otz-search-probe-');
    engine = await SearchEngine.newInstance(path: dir.path);
    await engine.addTextBook(
      title: title,
      topics: '/בדיקה',
      filePath: 'id:1',
      text: List.generate(count, (i) => 'שלום עולם שורה $i').join('\n'),
      textStorage: TextStorage.inIndex,
    );
    await engine.commit();
  });
  tearDownAll(() async {
    engine.dispose();
    if (!Platform.isWindows) await dir.delete(recursive: true);
  });

  // The delay is a controlled cold catalogue, never reported as engine time.
  for (final delayMs in [150, 0]) {
    late SearchBloc bloc;
    late SearchingTab tab;
    late _Settings settings;
    testWidgets('first result frame with ${delayMs}ms catalogue', (
      tester,
    ) async {
      final library = Library(categories: [])
        ..books.add(TextBook(id: 1, title: title));
      settings = _Settings();
      whenListen(
        settings,
        const Stream<SettingsState>.empty(),
        initialState: SettingsState.initial(),
      );
      // Create the native stream listener in the real async zone.
      await tester.runAsync(() async {
        bloc = SearchBloc(
          repository: SearchRepository(
            engineProvider: () async => RustSearchEngineOperations(engine),
          ),
          initialConfiguration: const SearchConfiguration(
            searchMode: SearchMode.exact,
            sortBy: ResultsOrder.catalogue,
            numResults: 50,
            resultGrouping: ResultGroupingMode.none,
          ),
        );
        tab = SearchingTab('חיפוש', query, searchBloc: bloc);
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
      final watch = Stopwatch()..start();
      final catalog = Completer<Library>();
      await tester.runAsync(() async {
        DataRepository.instance.library = catalog.future;
        Timer(Duration(milliseconds: delayMs), () => catalog.complete(library));
        bloc.add(UpdateSearchQuery(query));
      });
      int? firstFrame;
      final cards = find.byType(EngineResultCard).hitTestable();
      while (watch.elapsed < const Duration(seconds: 20)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
        await tester.pump();
        if (cards.evaluate().isNotEmpty)
          firstFrame ??= watch.elapsedMicroseconds;
        if (firstFrame != null && !bloc.state.isLoading) break;
      }
      expect(firstFrame, isNotNull);
      expect(bloc.state.isLoading, isFalse);
      expect(bloc.state.totalResults, count);
      expect(bloc.state.results, hasLength(count));
      final rows = [
        for (final r in bloc.state.results)
          [r.filePath, r.segment.toString(), r.text],
      ];
      samples.add({
        'catalogDelayMs': delayMs,
        'firstFrameUs': firstFrame!,
        'count': count,
        'digest': sha256.convert(utf8.encode(jsonEncode(rows))).toString(),
      });
      await tester.runAsync(() async {
        await catalog.future;
      });
      await tester.pumpWidget(const SizedBox.shrink());
      tab.dispose();
      await settings.close();
      DataRepository.instance.invalidateLibraryCache();
    });
  }
  tearDownAll(() async {
    final binary = File(searchEngineLoadedLibraryPath!);
    if (samples.length == 2) {
      await File(output).writeAsString(
        jsonEncode({
          'mode': 'flutter_test',
          'os': Platform.operatingSystem,
          'dart': Platform.version,
          'processors': Platform.numberOfProcessors,
          'binarySha256': (await sha256.bind(binary.openRead()).first)
              .toString(),
          'samples': samples,
        }),
      );
    }
  });
}
