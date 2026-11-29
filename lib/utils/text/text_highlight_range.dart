import 'package:equatable/equatable.dart';

/// טווח קישור במקטעי המקור; ההיסטים הם גבולות grapheme, והסוף בלעדי.
class TextHighlightRange extends Equatable {
  const TextHighlightRange({
    required this.startLine,
    required this.endLine,
    required this.startOffset,
    required this.endOffset,
  });

  final int startLine;
  final int endLine;
  final int startOffset;
  final int endOffset;

  bool get isValid =>
      startLine >= 0 &&
      endLine >= startLine &&
      startOffset >= 0 &&
      endOffset > 0 &&
      (endLine > startLine || endOffset > startOffset);

  bool containsLine(int index) =>
      isValid && index >= startLine && index <= endLine;

  Map<String, int> toJson() => {
    'startLine': startLine,
    'endLine': endLine,
    'startOffset': startOffset,
    'endOffset': endOffset,
  };

  Map<String, String> get queryParameters => {
    'index': '$startLine',
    'endIndex': '$endLine',
    'startOffset': '$startOffset',
    'endOffset': '$endOffset',
  };

  static TextHighlightRange? fromQueryParameters(Map<String, String> query) =>
      tryFromJson({
        'startLine': int.tryParse(query['index'] ?? ''),
        'endLine': int.tryParse(query['endIndex'] ?? ''),
        'startOffset': int.tryParse(query['startOffset'] ?? ''),
        'endOffset': int.tryParse(query['endOffset'] ?? ''),
      });

  static TextHighlightRange? tryFromJson(Object? value) {
    if (value case {
      'startLine': final int start,
      'endLine': final int end,
      'startOffset': final int from,
      'endOffset': final int to,
    }) {
      final range = TextHighlightRange(
        startLine: start,
        endLine: end,
        startOffset: from,
        endOffset: to,
      );
      return range.isValid ? range : null;
    }
    return null;
  }

  @override
  List<Object?> get props => [startLine, endLine, startOffset, endOffset];
}

typedef TextMarkSelection = ({
  String text,
  int index,
  TextHighlightRange? range,
});
