import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

class _Engine extends Fake implements SearchEngine {
  final calls = <(Symbol, int?)>[];
  final gates = <Completer<HighlightPattern?>>[];

  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName == #generateIndexFuzzyHighlightPattern ||
        call.memberName == #generateIndexSmartHighlightPattern ||
        call.memberName == #generateIndexHighlightPattern) {
      calls.add((
        call.memberName,
        call.namedArguments[#cancelRequestId] as int?,
      ));
      final gate = Completer<HighlightPattern?>();
      gates.add(gate);
      return gate.future;
    }
    return super.noSuchMethod(call);
  }
}

SearchEngineRequest _request(
  String query,
  int id, [
  SearchMode mode = SearchMode.fuzzy,
]) => SearchEngineRequest(
  query: query,
  facets: const [],
  searchMode: mode,
  cancelRequestId: id,
);

void main() {
  test('50 speculative primes retain only the latest waiting request; a visible reader starts immediately', () async {
    final engine = _Engine();
    final ops = RustSearchEngineOperations(engine);
    for (var id = 1; id <= 50; id++) {
      ops.primeHighlightPattern(_request('speculative-$id', id));
    }
    expect(engine.calls, [(#generateIndexFuzzyHighlightPattern, 1)]);
    ops.primeReaderHighlightPattern(
      _request('visible', 51),
      SearchQuerySemantics.smart,
      isVisible: () => true,
    );
    expect(engine.calls.last, (#generateIndexSmartHighlightPattern, 51));
    engine.gates[0].complete(null);
    await pumpEventQueue();
    expect(engine.calls, [
      (#generateIndexFuzzyHighlightPattern, 1),
      (#generateIndexSmartHighlightPattern, 51),
      (#generateIndexFuzzyHighlightPattern, 50),
    ]);
    engine.gates[1].complete(null);
    engine.gates[2].complete(null);
    await pumpEventQueue();
  });

  for (final visible in [false, true]) {
    test(
      'cancelled shared prime retries only for a still-visible reader: $visible',
      () async {
        final engine = _Engine();
        final ops = RustSearchEngineOperations(engine);
        final request = _request('shared-$visible', 10, SearchMode.advanced);
        ops.primeHighlightPattern(request);
        var isVisible = true;
        ops.primeReaderHighlightPattern(
          request.copyWith(cancelRequestId: 11),
          SearchQuerySemantics.regular,
          isVisible: () => isVisible,
        );
        expect(engine.calls, [(#generateIndexHighlightPattern, 10)]);
        isVisible = visible;
        engine.gates.first.completeError(
          StateError('lexical search cancelled'),
        );
        await pumpEventQueue();
        expect(engine.calls, [
          (#generateIndexHighlightPattern, 10),
          if (visible) (#generateIndexHighlightPattern, 11),
        ]);
        if (visible) engine.gates.last.complete(null);
        await pumpEventQueue();
      },
    );
  }
}
