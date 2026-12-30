import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/search/reader_highlight_pattern.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;

import '../support/recording_search_engine.dart';

/// מנוע שכל הבאת תבנית בו ממתינה להכרעת הבדיקה.
class _Engine extends RecordingSearchEngine {
  final attempts = <Completer<HighlightPattern?>>[];
  final requestIds = <int>[];
  final cancelled = <int>[];

  @override
  Future<bool> primeReaderHighlightPattern(
    SearchEngineRequest request,
    SearchQuerySemantics semantics, {
    bool Function()? isVisible,
  }) => text_utils.primeHighlightPattern(
    searchQuery: request.query,
    searchOptions: request.searchOptions,
    alternativeWords: request.alternativeWords,
    spacingValues: request.customSpacing,
    searchDistance: request.distance,
    isFuzzy: request.searchMode == SearchMode.fuzzy,
    anyOrder: request.anyOrder,
    querySemantics: semantics,
    retryIfWaiting: isVisible,
    fetch: () {
      requestIds.add(request.cancelRequestId!);
      final attempt = Completer<HighlightPattern?>();
      attempts.add(attempt);
      return attempt.future;
    },
  );

  @override
  Future<void> cancelLexicalSearch(int requestId) async =>
      cancelled.add(requestId);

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
  tearDown(() => SearchRepository.debugEngine = null);

  testWidgets('כל ניסיון חוזר מקבל את המנוע הנוכחי אחרי ההשהיה', (
    tester,
  ) async {
    var engine = _Engine();
    SearchRepository.debugEngine = () async => engine;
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
    SearchRepository.debugEngine = () async => engine;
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
    SearchRepository.debugEngine = () async => engine;
    final first = _retain('קוראים במקביל');
    final second = _retain('קוראים במקביל');
    await tester.pump();
    expect(engine.attempts, hasLength(1));
    first();
    await tester.pump();
    expect(engine.cancelled, [engine.requestIds.single]);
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
    SearchRepository.debugEngine = () async => engine;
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
    SearchRepository.debugEngine = () async => engine;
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
    SearchRepository.debugEngine = () async {
      engineReads++;
      throw StateError('engine closed');
    };
    final release = _retain('מנוע חסר');
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(engineReads, 1);
    release();
  });
}
