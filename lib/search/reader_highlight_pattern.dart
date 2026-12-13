import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;

/// Waits before each retry of a failed preparation (the first attempt has none).
/// Only a fetch that threw is retried; a request this reader cancelled stops
/// at once because it is no longer visible.
@visibleForTesting
const List<Duration> readerHighlightRetryDelays = [
  Duration(seconds: 1),
  Duration(seconds: 3),
];

/// Runs [attempt] until it reports a settled result, waiting [delays] between
/// failed attempts, and stops once the reader is no longer visible.
@visibleForTesting
Future<void> retryWhileVisible({
  required Future<bool> Function() attempt,
  required bool Function() isVisible,
  List<Duration> delays = readerHighlightRetryDelays,
}) async {
  for (var tried = 0; isVisible(); tried++) {
    if (await attempt()) return;
    if (tried >= delays.length) return;
    await Future<void>.delayed(delays[tried]);
  }
}

/// Each visible reader or preview owns its highlight request. The returned
/// callback unpins it and cancels native preparation still running.
///
/// A failed fetch is retried against the engine that is current then: without
/// the index pattern the reader paints only the typed word, so spelling,
/// prefix and partial-word matches stay unhighlighted although the results list
/// shows them.
VoidCallback? retainReaderHighlightPattern(
  SearchEngineRequest request,
  SearchQuerySemantics semantics,
) {
  final indexed = RustSearchEngineOperations.indexHighlightRequest(request);
  if (indexed == null) return null;
  final release = text_utils.retainHighlightPattern(
    searchQuery: indexed.query,
    searchOptions: indexed.searchOptions,
    alternativeWords: indexed.alternativeWords,
    spacingValues: indexed.customSpacing,
    searchDistance: indexed.distance,
    isFuzzy: indexed.searchMode == SearchMode.fuzzy,
    anyOrder: indexed.anyOrder,
    querySemantics: semantics,
  );
  final id = LexicalSearchRequestIds.next();
  final owned = indexed.copyWith(cancelRequestId: id);
  var visible = true;
  RustSearchEngineOperations? active;

  Future<bool> attempt() async {
    try {
      final engine = await TantivyDataProvider.instance.engineForSearch(owned);
      if (!visible) return true;
      final operations = active = RustSearchEngineOperations(engine);
      return await operations.primeReaderHighlightPattern(
        owned,
        semantics,
        isVisible: () => visible,
      );
    } catch (error) {
      debugPrint('Reader highlight preparation failed: $error');
      return true;
    } finally {
      active = null;
    }
  }

  unawaited(retryWhileVisible(attempt: attempt, isVisible: () => visible));
  return () {
    if (!visible) return;
    visible = false;
    release();
    final operations = active;
    if (operations != null) {
      unawaited(
        operations.cancelLexicalSearch(id).catchError((Object error) {
          debugPrint('Reader highlight cancellation failed: $error');
        }),
      );
    }
  };
}
