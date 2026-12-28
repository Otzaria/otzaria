import 'package:otzaria/book_common/text_anchor/anchor_matcher.dart';
import 'package:otzaria/book_common/text_anchor/range_anchor_locator.dart';
import 'package:otzaria/plugins/models/plugin_reader_selection.dart';
import 'package:otzaria/plugins/models/plugin_text_normalization.dart';
import 'package:otzaria/plugins/models/text_source_map.dart';
import 'package:otzaria/plugins/utils/grapheme_occurrences.dart';

class PluginHighlightAnchorResult {
  final String status;
  final PluginTextRangeAnchor? range;
  final String strategy;
  final double confidence;

  const PluginHighlightAnchorResult({
    required this.status,
    required this.range,
    required this.strategy,
    required this.confidence,
  });
}

class PluginHighlightAnchorService {
  final PluginTextNormalizationService _normalizationService;

  const PluginHighlightAnchorService({
    this._normalizationService = const PluginTextNormalizationService(),
  });

  /// המקום של [anchor] ב-[sourceText], לפי אותה הכרעה שמאתרת הערות ומרקר:
  /// `stale` — הטקסט שם ואין ראיה שזה המקום שסומן; `failed_to_anchor` — אינו שם.
  PluginHighlightAnchorResult resolve({
    required PluginTextRangeAnchor anchor,
    required String sourceText,
  }) {
    if (anchor.layer != 'source' || anchor.exactText.isEmpty) {
      return const PluginHighlightAnchorResult(
        status: 'failed_to_anchor',
        range: null,
        strategy: 'unsupported-anchor',
        confidence: 0,
      );
    }

    // פרופיל לא מוכר נדחה לפני האיתור, גם כשההדגשה אינה נמצאת.
    PluginNormalizationProfile.parse(anchor.normalizationProfile);
    final location = locateRangeAnchor(anchor, sourceText);
    final located = location.range;
    if (located == null) {
      return location.status == AnchorMatchStatus.uncertain
          ? const PluginHighlightAnchorResult(
              status: 'stale',
              range: null,
              strategy: 'context-changed',
              confidence: 0.5,
            )
          : const PluginHighlightAnchorResult(
              status: 'failed_to_anchor',
              range: null,
              strategy: 'text-not-found',
              confidence: 0,
            );
    }
    final text = RangeAnchorText.of(sourceText);
    final range = _rebuildAnchor(
      anchor: anchor,
      source: text.graphemes,
      start: located.start.grapheme,
      end: located.end.grapheme,
      sourceHash: text.hash,
    );
    final sameSource = anchor.sourceTextHash == text.hash;
    final sameText = range.exactText == anchor.exactText;
    return PluginHighlightAnchorResult(
      status: 'active',
      range: range,
      strategy: sameSource
          ? 'source-hash-offset'
          : sameText
          ? 'exact-text-and-context'
          : 'letters-and-context',
      confidence: sameSource
          ? 1
          : sameText
          ? 0.95
          : 0.85,
    );
  }

  PluginTextRangeAnchor _rebuildAnchor({
    required PluginTextRangeAnchor anchor,
    required List<String> source,
    required int start,
    required int end,
    required String sourceHash,
  }) {
    final selected = source.sublist(start, end);
    final matches = findGraphemeOccurrences(source, selected);
    final offsets = _rangeOffsets(source, start, end);
    return PluginTextRangeAnchor(
      layer: 'source',
      sourceTextHash: sourceHash,
      start: offsets.start,
      end: offsets.end,
      exactText: selected.join(),
      beforeText: _context(source, start, before: true, anchor: anchor),
      afterText: _context(source, end, before: false, anchor: anchor),
      occurrenceIndexInSection: matches.indexOf(start),
      occurrenceCountInSection: matches.length,
      normalizationProfile: anchor.normalizationProfile,
      bookUid: anchor.bookUid,
    );
  }

  PluginAnchorContext _context(
    List<String> source,
    int boundary, {
    required bool before,
    required PluginTextRangeAnchor anchor,
  }) {
    final max = before
        ? anchor.beforeText.maxGraphemes
        : anchor.afterText.maxGraphemes;
    final start = before
        ? (boundary - max).clamp(0, boundary).toInt()
        : boundary;
    final end = before
        ? boundary
        : (boundary + max).clamp(boundary, source.length).toInt();
    final raw = source.sublist(start, end).join();
    final profile = PluginNormalizationProfile.parse(
      anchor.normalizationProfile,
    );
    return PluginAnchorContext(
      raw: raw,
      normalized: _normalizationService
          .normalize(raw, PluginNormalizeOptions.forProfile(profile))
          .text,
      maxGraphemes: max,
      actualGraphemes: end - start,
      truncatedAtBoundary: before ? start == 0 : end == source.length,
    );
  }

  ({PluginTextOffset start, PluginTextOffset end}) _rangeOffsets(
    List<String> source,
    int start,
    int end,
  ) {
    var codePoint = 0;
    var utf16 = 0;
    for (var index = 0; index < start; index++) {
      final grapheme = source[index];
      utf16 += grapheme.length;
      codePoint += grapheme.length == 1 ? 1 : grapheme.runes.length;
    }
    final startOffset = PluginTextOffset(
      grapheme: start,
      codePoint: codePoint,
      utf16: utf16,
    );
    for (var index = start; index < end; index++) {
      final grapheme = source[index];
      utf16 += grapheme.length;
      codePoint += grapheme.length == 1 ? 1 : grapheme.runes.length;
    }
    return (
      start: startOffset,
      end: PluginTextOffset(grapheme: end, codePoint: codePoint, utf16: utf16),
    );
  }
}
