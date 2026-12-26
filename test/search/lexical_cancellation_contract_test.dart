import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/search/search_repository.dart';

void main() {
  test(
    'repository waits for cancellation and propagates its failure',
    () async {
      final operations = _Operations();
      final repository = SearchRepository(
        engineProvider: () async => operations,
      );
      var completed = false;
      final cancellation = repository.cancelLexicalSearch(17);
      final failure = expectLater(cancellation, throwsStateError);
      unawaited(cancellation.then((_) => completed = true, onError: (_) {}));
      await Future<void>.delayed(Duration.zero);
      expect(completed, isFalse);
      operations.pending.completeError(StateError('cancel failed'));
      await failure;
    },
  );

  group('provider cancellation through the engine seam', () {
    tearDown(() => SearchRepository.debugEngine = null);

    test('waits for the engine and returns its errors', () async {
      final opening = Completer<SearchEngineOperations>();
      SearchRepository.debugEngine = () => opening.future;
      final provider = TantivyDataProvider.forTesting(open: false);
      final operations = _Operations();
      var completed = false;
      final cancellation = provider.cancelLexicalSearch(31);
      final failure = expectLater(cancellation, throwsStateError);
      unawaited(cancellation.then((_) => completed = true, onError: (_) {}));
      await Future<void>.delayed(Duration.zero);
      expect(completed, isFalse);
      opening.complete(operations);
      await Future<void>.delayed(Duration.zero);
      expect(operations.cancelled, [31]);
      expect(completed, isFalse);
      operations.pending.completeError(StateError('cancel failed'));
      await failure;
    });

    test(
      'repository without its own engine cancels through the provider',
      () async {
        final operations = _Operations()..pending.complete();
        SearchRepository.debugEngine = () async => operations;
        await const SearchRepository().cancelLexicalSearch(32);
        expect(operations.cancelled, [32]);
      },
    );
  });

  group('dictionary replacement ordering', () {
    for (final failReplacement in [false, true]) {
      test(
        'runs the replacement; replacement fails=$failReplacement',
        () async {
          final provider = TantivyDataProvider.forTesting(open: false);
          var replaced = false;
          final replacing = provider.replaceMagicDictionaryDetached(() async {
            replaced = true;
            if (failReplacement) throw StateError('replace failed');
          });
          if (failReplacement) {
            await expectLater(replacing, throwsStateError);
          } else {
            await expectLater(replacing, completes);
          }
          expect(replaced, isTrue);
        },
      );
    }
  });
}

class _Operations implements SearchEngineOperations {
  final pending = Completer<void>();
  final cancelled = <int>[];

  @override
  Future<void> cancelLexicalSearch(int requestId) {
    cancelled.add(requestId);
    return pending.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
