import 'dart:convert';

import 'package:characters/characters.dart';
import 'package:crypto/crypto.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/models/plugin_text_normalization.dart';
import 'package:otzaria/plugins/services/plugin_section_text_map_service.dart'
    show decodePluginTextCursor, encodePluginTextCursor;
import 'package:otzaria/plugins/services/reader_selection_service.dart';
import 'package:otzaria/plugins/utils/grapheme_occurrences.dart';

class PluginTextOccurrenceService {
  static const int defaultLimit = 50;
  static const int maxLimit = 200;
  static const int maxSectionGraphemes = 50000;

  final PluginTextNormalizationService _normalizationService;
  final ReaderSelectionService _selectionService;

  const PluginTextOccurrenceService({
    this._normalizationService = const PluginTextNormalizationService(),
    this._selectionService = const ReaderSelectionService(),
  });

  PluginFindTextOccurrencesResult find({
    required String bookId,
    required int sectionIndex,
    required String layer,
    required String text,
    required String textHash,
    required String query,
    required PluginNormalizeOptions normalize,
    String? currentRef,
    int limit = defaultLimit,
    String? cursor,
    String? bookUid,
  }) {
    if (layer != 'source' && layer != 'rendered') {
      throw const PluginTextOccurrenceException(
        'error.unsupported_layer',
        'layer must be source or rendered',
      );
    }
    if (sectionIndex < 0 || limit < 1 || limit > maxLimit) {
      throw const PluginTextOccurrenceException(
        'error.invalid_params',
        'sectionIndex or limit is invalid',
      );
    }
    // UTF-16 length bounds the grapheme count; longer inputs need segmentation
    // only until the limit is exceeded.
    if (text.length > maxSectionGraphemes &&
        text.characters.iterator.moveNext(maxSectionGraphemes + 1)) {
      throw const PluginTextOccurrenceException(
        'error.section_too_large',
        'section exceeds the supported size',
      );
    }
    final normalizedText = _normalizationService.normalize(text, normalize);
    final normalizedQuery = _normalizationService.normalize(query, normalize);
    final needle = normalizedQuery.text.characters.toList(growable: false);
    if (needle.isEmpty) {
      throw const PluginTextOccurrenceException(
        'error.selection_empty',
        'query is empty after normalization',
      );
    }

    final fingerprint = _fingerprint(
      bookId: bookId,
      sectionIndex: sectionIndex,
      layer: layer,
      textHash: textHash,
      query: normalizedQuery.text,
      normalizationKey: [
        normalize.profile.name,
        normalize.ignoreNikud,
        normalize.ignoreTeamim,
        normalize.ignorePunctuation,
        normalize.normalizeWhitespace,
        normalize.normalizeFinalLetters,
      ].join(':'),
    );
    final offset = cursor == null ? 0 : _decodeCursor(cursor, fingerprint);
    final haystack = normalizedText.text.characters.toList(growable: false);
    final matches = findGraphemeOccurrences(haystack, needle);
    if (offset > matches.length) {
      throw const PluginTextOccurrenceException(
        'error.invalid_params',
        'cursor offset is no longer valid',
      );
    }
    final page = matches.skip(offset).take(limit).toList(growable: false);
    final ranges = [
      for (final normalizedStart in page)
        (
          startGrapheme: normalizedText.sourceBoundary(normalizedStart),
          endGrapheme: normalizedText.sourceEndBoundary(
            normalizedStart + needle.length,
          ),
        ),
    ];
    final anchors = _selectionService.buildRangeAnchors(
      text: text,
      ranges: ranges,
      layer: layer,
      sourceTextHash: layer == 'source' ? textHash : null,
      renderedTextHash: layer == 'rendered' ? textHash : null,
      normalizationProfile: normalize.profile.name,
      bookUid: bookUid,
    );
    final results = <PluginTextOccurrence>[];
    for (var i = 0; i < ranges.length; i++) {
      final start = ranges[i].startGrapheme;
      final end = ranges[i].endGrapheme;
      final range = anchors[i];
      if (range == null) continue;
      results.add(
        PluginTextOccurrence(
          occurrenceId: _occurrenceId(
            bookId,
            sectionIndex,
            layer,
            start,
            end,
            textHash,
          ),
          bookId: bookId,
          sectionIndex: sectionIndex,
          currentRef: currentRef,
          layer: layer,
          text: range.exactText,
          normalizedText: normalizedQuery.text,
          range: range,
        ),
      );
    }
    final nextOffset = offset + page.length;
    final hasMore = nextOffset < matches.length;
    return PluginFindTextOccurrencesResult(
      results: List.unmodifiable(results),
      hasMore: hasMore,
      nextCursor: hasMore
          ? encodePluginTextCursor(nextOffset, fingerprint)
          : null,
      totalCount: matches.length,
    );
  }

  String _fingerprint({
    required String bookId,
    required int sectionIndex,
    required String layer,
    required String textHash,
    required String query,
    required String normalizationKey,
  }) => sha256
      .convert(
        utf8.encode(
          '$bookId\u0000$sectionIndex\u0000$layer\u0000$textHash\u0000$query\u0000$normalizationKey',
        ),
      )
      .toString()
      .substring(0, 24);

  String _occurrenceId(
    String bookId,
    int sectionIndex,
    String layer,
    int start,
    int end,
    String textHash,
  ) => sha256
      .convert(
        utf8.encode(
          '$bookId:$sectionIndex:$layer:$start:$end:$textHash',
        ),
      )
      .toString()
      .substring(0, 24);

  int _decodeCursor(String cursor, String fingerprint) =>
      decodePluginTextCursor(cursor, fingerprint) ??
      (throw const PluginTextOccurrenceException(
        'error.invalid_params',
        'cursor is invalid for this query',
      ));
}

class PluginTextOccurrence {
  final String occurrenceId;
  final String bookId;
  final int sectionIndex;
  final String? currentRef;
  final String layer;
  final String text;
  final String normalizedText;
  final PluginTextRangeAnchor range;

  const PluginTextOccurrence({
    required this.occurrenceId,
    required this.bookId,
    required this.sectionIndex,
    required this.currentRef,
    required this.layer,
    required this.text,
    required this.normalizedText,
    required this.range,
  });

  Map<String, dynamic> toJson() => {
    'occurrenceId': occurrenceId,
    'bookId': bookId,
    'sectionIndex': sectionIndex,
    'currentRef': currentRef,
    'layer': layer,
    'text': text,
    'normalizedText': normalizedText,
    'range': range.toJson(),
  };
}

class PluginFindTextOccurrencesResult {
  final List<PluginTextOccurrence> results;
  final bool hasMore;
  final String? nextCursor;
  final int totalCount;

  const PluginFindTextOccurrencesResult({
    required this.results,
    required this.hasMore,
    required this.nextCursor,
    required this.totalCount,
  });

  Map<String, dynamic> toJson() => {
    'schemaVersion': 1,
    'results': results.map((result) => result.toJson()).toList(),
    'hasMore': hasMore,
    if (nextCursor != null) 'nextCursor': nextCursor,
    'totalCount': totalCount,
  };
}

class PluginTextOccurrenceException implements Exception {
  final String code;
  final String message;

  const PluginTextOccurrenceException(this.code, this.message);

  @override
  String toString() => '$code: $message';
}
