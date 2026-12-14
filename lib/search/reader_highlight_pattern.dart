import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/search_engine_gateway.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text_utils;

const _retryDelays = [Duration(seconds: 1), Duration(seconds: 3)];

/// מצמיד תבנית הדגשה לקורא או לתצוגה מקדימה בזמן שהם גלויים.
/// כשל בהבאה גורר ניסיון חוזר מול המנוע העדכני. הפעולה המוחזרת משחררת את
/// ההצמדה ומבטלת את ההכנה או ההמתנה לניסיון חוזר.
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
  Timer? retry;

  Future<void> attempt(int tried) async {
    try {
      final engine = await TantivyDataProvider.instance.engineForSearch(owned);
      if (!visible) return;
      final operations = active = RustSearchEngineOperations(engine);
      final settled = await operations.primeReaderHighlightPattern(
        owned,
        semantics,
        isVisible: () => visible,
      );
      if (!settled && visible && tried < _retryDelays.length) {
        retry = Timer(_retryDelays[tried], () {
          retry = null;
          unawaited(attempt(tried + 1));
        });
      }
    } catch (error) {
      debugPrint('Reader highlight preparation failed: $error');
    } finally {
      active = null;
    }
  }

  unawaited(attempt(0));
  return () {
    if (!visible) return;
    visible = false;
    retry?.cancel();
    retry = null;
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
