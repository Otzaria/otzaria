import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';

import '../support/search_engine_test_init.dart';
import '../support/seforim_test_library.dart';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();

  test('ייצוא מקוטלג ממשיך מעבר למטמון 20,000 בתוצאות מנוע אמיתי', () async {
    const count = 20201;
    final fixture = await SeforimTestLibrary.create([
      TestLibraryBook(
        1,
        'ספר בדיקה',
        List.filled(count, 'שלום עולם בדיקת איחוד הטקסט'),
      ),
    ]);
    addTearDown(fixture.dispose);
    final search = SearchBloc(
      repository: fixture.repository,
      initialConfiguration: const SearchConfiguration(
        sortBy: ResultsOrder.catalogue,
        resultGrouping: ResultGroupingMode.identicalText,
      ),
    );
    addTearDown(search.close);

    final completed = search.stream.firstWhere((state) => !state.isLoading);
    search.add(UpdateSearchQuery('שלום'));
    await completed;
    expect(search.state.totalResults, count);
    expect(search.state.results, hasLength(1));

    final export = search.createResultsExport(
      formatResult: (result) async => result.segment.toString(),
    )!;
    addTearDown(export.close);
    await export.load();

    expect(export.state.warnings, isEmpty);
    final segments = export.state.text.split('\n\n').map(int.parse).toList();
    expect(segments, hasLength(count));
    expect(segments, List.generate(count, (i) => segments.first + i));
  }, skip: ready ? false : searchEngineSkipReason);
}
