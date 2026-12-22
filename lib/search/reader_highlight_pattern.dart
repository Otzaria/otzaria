import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:otzaria/search/search_repository.dart';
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
  final indexed = IndexHighlightRequests.indexHighlightRequest(request);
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
  var visible = true;
  Timer? retry;

  // The engine paints the book with the index terms the search matched
  // (SeforimHighlightPrime); a failed preparation is retried while visible.
  Future<void> attempt(int tried) async {
    try {
      final operations = await SearchRepository.engineOperations();
      if (!visible) return;
      if (semantics == SearchQuerySemantics.smart) {
        operations.primeSmartHighlightPattern(indexed);
      } else {
        operations.primeHighlightPattern(indexed);
      }
    } catch (error) {
      debugPrint('Reader highlight preparation failed: $error');
      if (visible && tried < _retryDelays.length) {
        retry = Timer(_retryDelays[tried], () {
          retry = null;
          unawaited(attempt(tried + 1));
        });
      }
    }
  }

  unawaited(attempt(0));
  return () {
    if (!visible) return;
    visible = false;
    retry?.cancel();
    retry = null;
    release();
  };
}
