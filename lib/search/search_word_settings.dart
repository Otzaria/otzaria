import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/search/search_query_builder.dart';

typedef _WordRange = (int start, int end);
typedef _WordAnchor = ({String word, _WordRange range, int? index});
typedef _Edit = ({int start, int oldEnd, int newEnd});

/// מחזיק חלופות ומרווחים של שדה חיפוש ועוקב אחר טווחי המילים בעריכה.
class SearchWordSettings {
  SearchWordSettings(this._controller, this._queryPart)
    : _previousValue = _controller.value {
    _controller.addListener(_onTextChanged);
  }

  final TextEditingController _controller;
  final String Function(String) _queryPart;
  final alternatives = <int, List<String>>{};
  final spacing = <String, String>{};
  final alternativesChanged = ValueNotifier(0);
  final spacingChanged = ValueNotifier(0);

  static const _equality = DeepCollectionEquality();
  TextEditingValue _previousValue;
  List<QueryWordSpan>? _previousWords;
  Map<int, List<String>> _visibleAlternatives = {};
  Map<String, String> _visibleSpacing = {};
  Map<int, List<String>> _anchorAlternatives = {};
  Map<(int, int), String> _anchorSpacing = {};
  var _anchors = <int, _WordAnchor>{};

  /// מחליף יחד את השאילתה והאפשרויות ששמורות איתה.
  void replace(
    String query,
    Map<int, List<String>> alternatives,
    Map<String, String> spacing,
  ) {
    _clearAnchors();
    final changed = _apply(_copyAlternatives(alternatives), Map.of(spacing));
    _previousValue = TextEditingValue(text: query);
    _controller.value = _previousValue;
    _notify(changed);
  }

  void _clearAnchors() {
    _anchors.clear();
    _anchorAlternatives = {};
    _anchorSpacing = {};
    _previousWords = null;
  }

  void _capture(List<QueryWordSpan> words) {
    _anchors.clear();
    _anchorAlternatives = _copyAlternatives(alternatives);
    _anchorSpacing = {};
    for (final entry in spacing.entries) {
      final parts = entry.key.split('-');
      if (parts.length != 2) continue;
      final left = int.tryParse(parts.first);
      final right = int.tryParse(parts.last);
      if (left != null && right == left + 1) {
        _anchorSpacing[(left, left + 1)] = entry.value;
      }
    }
    final indices = {
      ..._anchorAlternatives.keys,
      for (final (left, right) in _anchorSpacing.keys) ...[left, right],
    };
    for (final index in indices) {
      if (index >= 0 && index < words.length) {
        final span = words[index];
        _anchors[index] = (
          word: span.word,
          range: (span.start, span.end),
          index: index,
        );
      }
    }
  }

  void _onTextChanged() {
    final before = _previousValue;
    final after = _previousValue = _controller.value;
    if (before.text == after.text) return;
    if (_anchors.isEmpty && alternatives.isEmpty && spacing.isEmpty) return;

    final previousQuery = _queryPart(before.text);
    final query = _queryPart(after.text);
    if (previousQuery == query) return;
    final previous =
        _previousWords ?? SearchQueryBuilder.queryWordSpans(previousQuery);
    if (_previousWords == null ||
        !_equality.equals(alternatives, _visibleAlternatives) ||
        !_equality.equals(spacing, _visibleSpacing)) {
      _capture(previous);
    }

    final words = SearchQueryBuilder.queryWordSpans(query);
    _previousWords = words;
    final sameWords =
        previous.length == words.length &&
        Iterable<int>.generate(words.length).every(
          (index) => previous[index].word == words[index].word,
        );
    final byRange = <_WordRange, QueryWordSpan?>{};
    for (final word in words) {
      final range = (word.start, word.end);
      byRange[range] = byRange.containsKey(range) ? null : word;
    }
    final edit = _editBetween(before, after);
    final moved = <int, _WordAnchor>{};
    for (final entry in _anchors.entries) {
      final anchor = entry.value;
      final index = anchor.index;
      final next = sameWords && index != null
          ? (
              word: anchor.word,
              range: (words[index].start, words[index].end),
              index: index,
            )
          : _move(anchor, edit, byRange);
      if (next != null) moved[entry.key] = next;
    }
    _anchors = moved;

    final remappedAlternatives = <int, List<String>>{
      for (final entry in _anchorAlternatives.entries)
        if (_anchors[entry.key]?.index case final int index) index: entry.value,
    };
    final remappedSpacing = <String, String>{};
    _anchorSpacing.removeWhere((indices, value) {
      final (left, right) = indices;
      final leftAnchor = _anchors[left];
      final rightAnchor = _anchors[right];
      if (leftAnchor == null || rightAnchor == null) return true;
      final newLeft = leftAnchor.index;
      final newRight = rightAnchor.index;
      if (newLeft == null || newRight == null) return false;
      if (newRight != newLeft + 1) return true;
      remappedSpacing['$newLeft-$newRight'] = value;
      return false;
    });
    _anchorAlternatives.removeWhere((index, _) => !_anchors.containsKey(index));
    final usedIndices = {
      ..._anchorAlternatives.keys,
      for (final (left, right) in _anchorSpacing.keys) ...[left, right],
    };
    _anchors.removeWhere((index, _) => !usedIndices.contains(index));
    if (_anchors.isEmpty) _clearAnchors();
    _notify(_apply(remappedAlternatives, remappedSpacing));
  }

  static _WordAnchor? _move(
    _WordAnchor anchor,
    _Edit edit,
    Map<_WordRange, QueryWordSpan?> words,
  ) {
    final (start, end) = anchor.range;
    final delta = edit.newEnd - edit.oldEnd;
    final _WordRange range;
    if (end <= edit.start) {
      range = (start, end);
    } else if (start >= edit.oldEnd) {
      range = (start + delta, end + delta);
    } else if (start < edit.start || end > edit.oldEnd) {
      range = (
        start < edit.start ? start : edit.start,
        end > edit.oldEnd ? end + delta : edit.newEnd,
      );
    } else {
      return null;
    }

    var span = words[range];
    // הקלדה בגבול יכולה להאריך את המילה או להוסיף מילה נפרדת.
    if (span == null &&
        edit.start == edit.oldEnd &&
        (end == edit.start || start == edit.start)) {
      span = words[(start, end + delta)];
    }
    if (span == null) return null;
    return (
      word: anchor.word,
      range: (span.start, span.end),
      index: span.word == anchor.word ? span.index : null,
    );
  }

  static _Edit _editBetween(TextEditingValue before, TextEditingValue after) {
    final oldText = before.text;
    final newText = after.text;
    final delta = newText.length - oldText.length;
    _Edit? at(int start, int oldEnd) {
      final newEnd = oldEnd + delta;
      if (start < 0 ||
          oldEnd > oldText.length ||
          newEnd < start ||
          !newText.startsWith(oldText.substring(0, start)) ||
          !newText.endsWith(oldText.substring(oldEnd))) {
        return null;
      }
      return (start: start, oldEnd: oldEnd, newEnd: newEnd);
    }

    // הבחירה מזהה את מופע המילה שנערך גם כשהטקסט חוזר על עצמו.
    final selection = before.selection;
    if (selection.isValid) {
      final selected = at(selection.start, selection.end);
      if (selected != null) return selected;
      if (selection.isCollapsed && delta < 0 && after.selection.isValid) {
        final caret = selection.start;
        final deletion = after.selection.extentOffset < caret
            ? at(caret + delta, caret)
            : at(caret, caret - delta);
        if (deletion != null) return deletion;
      }
    }

    var start = 0;
    while (start < oldText.length &&
        start < newText.length &&
        oldText.codeUnitAt(start) == newText.codeUnitAt(start)) {
      start++;
    }
    var oldEnd = oldText.length;
    var newEnd = newText.length;
    while (oldEnd > 0 &&
        newEnd > 0 &&
        oldText.codeUnitAt(oldEnd - 1) == newText.codeUnitAt(newEnd - 1)) {
      oldEnd--;
      newEnd--;
    }
    // חפיפה בין התחילית לסיומת מצביעה על יותר מטווח עריכה אפשרי אחד.
    final earliestStart = oldEnd < newEnd ? oldEnd : newEnd;
    if (earliestStart < start) {
      final overlap = start - earliestStart;
      return (
        start: earliestStart,
        oldEnd: oldEnd + overlap,
        newEnd: newEnd + overlap,
      );
    }
    return (start: start, oldEnd: oldEnd, newEnd: newEnd);
  }

  static Map<int, List<String>> _copyAlternatives(
    Map<int, List<String>> source,
  ) => {for (final entry in source.entries) entry.key: List.of(entry.value)};

  (bool, bool) _apply(
    Map<int, List<String>> newAlternatives,
    Map<String, String> newSpacing,
  ) {
    final changed = (
      !_equality.equals(alternatives, newAlternatives),
      !_equality.equals(spacing, newSpacing),
    );
    _visibleAlternatives = newAlternatives;
    _visibleSpacing = newSpacing;
    if (changed.$1) {
      alternatives
        ..clear()
        ..addAll(_copyAlternatives(newAlternatives));
    }
    if (changed.$2) {
      spacing
        ..clear()
        ..addAll(newSpacing);
    }
    return changed;
  }

  void _notify((bool, bool) changed) {
    if (changed.$1) alternativesChanged.value++;
    if (changed.$2) spacingChanged.value++;
  }
}
