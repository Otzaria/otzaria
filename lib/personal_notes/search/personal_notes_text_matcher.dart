import 'dart:math' as math;

import 'package:otzaria_search_engine/otzaria_search_engine.dart' as engine;

import 'personal_notes_search_normalizer.dart';
import 'personal_notes_text_query.dart';

typedef PersonalNotesTextRange = ({int start, int end});
typedef PersonalNotesMatchSnippet = ({
  String text,
  List<PersonalNotesTextRange> ranges,
});

/// נוצר ונשאר ב־worker. משתמש בטוקניזציה ובמתאם המילים של החיפוש הקיים,
/// בלי לפתוח אינדקס ספרים או להעביר ידית נייטיבית בין isolate-ים.
class PersonalNotesTextMatcher {
  PersonalNotesTextMatcher(String text, PersonalNotesTextQuery query)
    : _positive = _TextPredicate(text, query.policy, isRegex: query.isRegex),
      _negative = query.negativeText.trim().isEmpty
          ? null
          : _TextPredicate(
              query.negativeText,
              query.negativePolicy,
            );

  final _TextPredicate _positive;
  final _TextPredicate? _negative;

  Iterable<String> _units(String plain) sync* {
    if (_positive.policy.scope == PersonalNotesTextScope.paragraph) {
      for (final paragraph in _paragraphs.allMatches(plain)) {
        yield paragraph.group(0)!;
      }
    } else {
      yield plain;
    }
  }

  bool _matchesUnit(String unit) =>
      _positive.matches(unit) && !(_negative?.matches(unit) ?? false);

  // המנוע מנרמל את הטקסט המקורי ושומר את מיקומי ההתאמות. שדה החיפוש
  // הנגזר עשוי להישאר ישן אחרי כתיבה מגרסה שאין בה חיפוש הערות.
  bool matches(String plain) => _units(plain).any(_matchesUnit);

  PersonalNotesMatchSnippet snippet(String plain) {
    final unit = _units(plain).firstWhere(_matchesUnit);
    final source = _positive.displaySource(unit);
    final ranges = _positive.ranges(source);
    final first = ranges.isEmpty ? 0 : ranges.first.start;
    var start = math.max(0, first - 24);
    var end = math.min(source.length, start + 220);
    if (start > 0 && _lowSurrogate(source.codeUnitAt(start))) start--;
    if (end < source.length &&
        end > 0 &&
        _highSurrogate(source.codeUnitAt(end - 1))) {
      end++;
    }
    final prefix = start > 0 ? '…' : '';
    return (
      text:
          '$prefix${source.substring(start, end)}${end < source.length ? '…' : ''}',
      ranges: [
        for (final range in ranges)
          if (range.end > start && range.start < end)
            (
              start: math.max(range.start, start) - start + prefix.length,
              end: math.min(range.end, end) - start + prefix.length,
            ),
      ],
    );
  }
}

final _paragraphs = RegExp(r'[^\r\n\u2028\u2029]+');
final _whitespace = RegExp(r'\s+');

class _TextPredicate {
  _TextPredicate(String rawQuery, this.policy, {bool isRegex = false}) {
    if (isRegex) {
      _regex = engine.prepareUserRegexMatcher(raw: rawQuery);
      if (_regex == null) throw StateError('Note regex matcher is unavailable');
      return;
    }
    final query = normalizePersonalNotesSearchText(rawQuery);
    final words = engine.splitQueryWords(query: query);
    if (words.isEmpty) return;
    if (policy.mode == PersonalNotesWordMatch.window) {
      final phrase = engine.generateHighlightPattern(
        query: query,
        distance: math.max(0, policy.distance),
        customSpacing: policy.customSpacing,
        alternativeWords: policy.alternativeWords,
        searchOptions: policy.searchOptions,
        anyOrder: policy.anyOrder,
      );
      if (phrase?.matcher == null) {
        throw StateError('Note matcher is unavailable');
      }
      _patterns.add(phrase!);
      _groups.add([phrase]);
      _required = 1;
    } else {
      final groups = <String, List<engine.HighlightPattern>>{};
      for (var index = 0; index < words.length; index++) {
        final word = words[index];
        final pattern = engine.generateHighlightPattern(
          query: word,
          distance: 0,
          customSpacing: const {},
          alternativeWords: {
            0: ?policy.alternativeWords[index],
          },
          searchOptions: {
            '${word}_0': ?policy.searchOptions['${word}_$index'],
          },
        );
        if (pattern?.matcher == null) {
          throw StateError('Note matcher is unavailable');
        }
        _patterns.add(pattern!);
        // אותו מקור נספר פעם אחת, אך כל הענפים של מופעיו נשמרים.
        groups.putIfAbsent(word, () => []).add(pattern);
      }
      _groups.addAll(groups.values);
      _required = switch (policy.mode) {
        PersonalNotesWordMatch.all => groups.length,
        PersonalNotesWordMatch.any => 1,
        PersonalNotesWordMatch.most => groups.length ~/ 2 + 1,
        PersonalNotesWordMatch.atLeast => math.max(
          1,
          math.min(policy.minimumWords, groups.length),
        ),
        PersonalNotesWordMatch.window => 1,
      };
    }
  }

  final PersonalNotesTextPolicy policy;
  final List<engine.HighlightPattern> _patterns = [];
  final List<List<engine.HighlightPattern>> _groups = [];
  engine.UserRegexMatcher? _regex;
  int _required = 1;

  bool _matchesText(String text) {
    var count = 0;
    for (final group in _groups) {
      if (group.any((pattern) => _matches(pattern, text).isNotEmpty) &&
          ++count >= _required) {
        return true;
      }
    }
    return false;
  }

  bool matches(String plain) {
    if (_regex case final regex?) {
      return regex.findMatches(data: plain).isNotEmpty;
    }
    if (policy.scope == PersonalNotesTextScope.note) {
      return _matchesText(plain);
    }
    return _paragraphs
        .allMatches(plain)
        .any((paragraph) => _matchesText(paragraph.group(0)!));
  }

  String displaySource(String plain) =>
      _regex != null ? plain : plain.replaceAll(_whitespace, ' ').trim();

  List<PersonalNotesTextRange> ranges(String text) {
    final ranges = <PersonalNotesTextRange>[];
    if (_regex case final regex?) {
      return [
        for (final match in regex.findMatches(data: text))
          (start: match.start, end: match.end),
      ];
    }
    for (final pattern in _patterns) {
      for (final match in _matches(pattern, text)) {
        for (final range in match.wordRanges) {
          ranges.add((
            start: match.start + range.start,
            end: match.start + range.end,
          ));
        }
      }
    }
    ranges.sort((a, b) => a.start.compareTo(b.start));
    final merged = <PersonalNotesTextRange>[];
    for (final range in ranges) {
      if (merged.isNotEmpty && range.start <= merged.last.end) {
        final previous = merged.removeLast();
        merged.add((
          start: previous.start,
          end: math.max(previous.end, range.end),
        ));
      } else {
        merged.add(range);
      }
    }
    return merged;
  }

  List<engine.HighlightMatch> _matches(
    engine.HighlightPattern pattern,
    String text,
  ) =>
      pattern.matcher?.findMatches(
        data: text,
        requireTokenBoundaries: pattern.wordBoundaryEligible,
      ) ??
      const [];
}

bool _lowSurrogate(int code) => code >= 0xDC00 && code <= 0xDFFF;
bool _highSurrogate(int code) => code >= 0xD800 && code <= 0xDBFF;
