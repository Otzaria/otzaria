import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/seforim/seforim_backend.dart';
import 'package:otzaria/search/seforim/seforim_highlight_prime.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;

import '../../support/search_engine_test_init.dart';
import '../../support/seforim_test_library.dart';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final ready = await tryInitSearchEngine();

  test('of 50 searches in a row the first and the newest are warmed', () async {
    final started = <int>[];
    final gates = <int, Completer<void>>{
      for (final id in [1, 50]) id: Completer<void>(),
    };
    for (var id = 1; id <= 50; id++) {
      SeforimHighlightPrime.warmUp(() {
        started.add(id);
        return gates[id]!.future;
      });
    }
    expect(started, [1]);
    gates[1]!.complete();
    await pumpEventQueue();
    expect(started, [1, 50]);
    gates[50]!.complete();
    await pumpEventQueue();
    expect(started, [1, 50]);
  });

  group('a small library', () {
    late SeforimTestLibrary fixture;
    setUpAll(() async {
      fixture = await SeforimTestLibrary.create([
        const TestLibraryBook(1, 'ספר', ['ויאמר משה אל העם']),
      ]);
    });
    tearDownAll(() => fixture.dispose());

    SearchEngineRequest request(int id) => SearchEngineRequest(
      query: 'ויאמר משה',
      facets: const ['/'],
      searchMode: SearchMode.fuzzy,
      distance: 1,
      cancelRequestId: id,
    );

    test('a cancelled preparation fails, and the next one succeeds', () async {
      final ops = await SeforimBackend.instance.operations();
      final cancelled = LexicalSearchRequestIds.next();
      await ops.cancelLexicalSearch(cancelled);
      const semantics = SearchQuerySemantics.regular;
      final revision = text_utils.highlightPatternRevision.value;
      expect(
        await ops.primeReaderHighlightPattern(request(cancelled), semantics),
        isFalse,
      );
      expect(text_utils.highlightPatternRevision.value, revision);
      expect(
        await ops.primeReaderHighlightPattern(
          request(LexicalSearchRequestIds.next()),
          semantics,
        ),
        isTrue,
      );
      expect(text_utils.highlightPatternRevision.value, revision + 1);
    });
  }, skip: ready ? false : searchEngineSkipReason);
}
