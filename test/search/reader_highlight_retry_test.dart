import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/reader_highlight_pattern.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

class _Provider extends TantivyDataProvider {
  _Provider(this.load) : super.forTesting(Future.value(_Engine()));

  final Future<SearchEngine> Function() load;

  @override
  Future<SearchEngine> engineForSearch(SearchEngineRequest request) => load();
}

class _Cancellation extends Fake implements LexicalCancellationHandle {
  final ids = <int>[];

  @override
  void cancel({required int requestId}) => ids.add(requestId);
}

class _Engine extends Fake implements SearchEngine {
  final attempts = <Completer<HighlightPattern?>>[];
  final _cancellation = _Cancellation();
  final requestIds = <int>[];

  @override
  bool get isDisposed => false;

  @override
  Future<LexicalCancellationHandle> lexicalCancellationHandle() async =>
      _cancellation;

  @override
  Future<HighlightPattern?> generateIndexHighlightPattern({
    required String query,
    required int distance,
    required Map<String, String> customSpacing,
    required Map<int, List<String>> alternativeWords,
    required Map<String, Map<String, bool>> searchOptions,
    bool? anyOrder,
    bool? boldOnly,
    int? cancelRequestId,
  }) {
    requestIds.add(cancelRequestId!);
    final attempt = Completer<HighlightPattern?>();
    attempts.add(attempt);
    return attempt.future;
  }

  void fail() => attempts.last.completeError(StateError('engine unavailable'));
}

void Function() _retain(String query) => retainReaderHighlightPattern(
  SearchEngineRequest(
    query: query,
    facets: const [],
    searchMode: SearchMode.advanced,
  ),
  SearchQuerySemantics.regular,
)!;

void main() {
  testWidgets('כל ניסיון חוזר מקבל את המנוע הנוכחי אחרי ההשהיה', (
    tester,
  ) async {
    var engine = _Engine();
    TantivyDataProvider.instance = _Provider(() async => engine);
    final release = _retain('התאוששות');
    await tester.pump();
    expect(engine.attempts, hasLength(1));
    engine.fail();
    engine = _Engine();

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 999));
    expect(engine.attempts, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(engine.attempts, hasLength(1));
    engine.fail();
    engine = _Engine();

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2999));
    expect(engine.attempts, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(engine.attempts, hasLength(1));
    engine.attempts.single.complete(
      const HighlightPattern(
        combinedPattern: 'התאושש',
        wordPatterns: ['התאושש'],
        wordBoundaryEligible: [true],
      ),
    );
    await tester.pump();
    release();
  });

  testWidgets('כשלי הבאה נעצרים אחרי שלושה ניסיונות', (tester) async {
    final engine = _Engine();
    TantivyDataProvider.instance = _Provider(() async => engine);
    final release = _retain('כשל מתמשך');
    await tester.pump();
    for (final delay in [1, 3]) {
      engine.fail();
      await tester.pump();
      await tester.pump(Duration(seconds: delay));
    }
    expect(engine.attempts, hasLength(3));
    engine.fail();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(engine.attempts, hasLength(3));
    release();
  });

  testWidgets('סגירה במהלך הבאה מעבירה את ההכנה לקורא הממתין', (
    tester,
  ) async {
    final engine = _Engine();
    TantivyDataProvider.instance = _Provider(() async => engine);
    final first = _retain('קוראים במקביל');
    final second = _retain('קוראים במקביל');
    await tester.pump();
    expect(engine.attempts, hasLength(1));
    first();
    await tester.pump();
    expect(engine._cancellation.ids, [engine.requestIds.single]);
    engine.fail();
    await tester.pump();
    expect(engine.attempts, hasLength(2));
    expect(engine.requestIds.toSet(), hasLength(2));
    engine.attempts.last.complete(null);
    await tester.pump();
    second();
  });

  testWidgets('סגירה בזמן ההשהיה מנקה את הטיימר מיד', (tester) async {
    final engine = _Engine();
    TantivyDataProvider.instance = _Provider(() async => engine);
    final release = _retain('סגירה בהשהיה');
    await tester.pump();
    engine.fail();
    await tester.pump();
    release();
    // הבדיקה נכשלת אם נשאר טיימר תלוי, בלי לקדם את השעון עד למועד שלו.
    expect(engine.attempts, hasLength(1));
  });

  testWidgets('הבאה שהסתיימה בלי תבנית אינה מנוסה שוב', (tester) async {
    final engine = _Engine();
    TantivyDataProvider.instance = _Provider(() async => engine);
    final release = _retain('תבנית חסרה');
    await tester.pump();
    engine.attempts.single.complete(null);
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(engine.attempts, hasLength(1));
    release();
  });

  testWidgets('כשל בעת השגת מנוע אינו מנוסה שוב', (tester) async {
    var engineReads = 0;
    TantivyDataProvider.instance = _Provider(() async {
      engineReads++;
      throw StateError('engine closed');
    });
    final release = _retain('מנוע חסר');
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(engineReads, 1);
    release();
  });
}
