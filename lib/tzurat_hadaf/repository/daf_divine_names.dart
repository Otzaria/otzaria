import 'package:flutter/foundation.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/divine_names/models/divine_name_forms.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../utils/daf_page_text_profile.dart';

/// ביטול טעינה של עמוד שכבר אינו נחוץ (מטמון שהוחלף, לשונית שנסגרה).
class DafLoadToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

/// [page] לפי [profile]. מופעי שאר שמות הקודש נטענים מ-[names] רק כשההגדרה
/// פעילה; כשל בטעינתם מציג את השמות ככתבם.
Future<DafPage> prepareDafPageText(
  DafPage page,
  TextDisplayProfile profile, {
  DafDivineNamesRepository? names,
  DafLoadToken? token,
}) async {
  if (!dafTextProfileChangesText(profile)) return page;
  var divine = const <int, List<DafDivineWord>>{};
  if (profile.substituteDivineNames && names != null) {
    try {
      divine = await names.forPage(page, token: token);
    } catch (error, stackTrace) {
      debugPrint('DafDivineNames: $error\n$stackTrace');
    }
  }
  return applyDafTextProfile(page, profile, divineNames: divine);
}

/// מופעי השמות ב-[storedLine] (השורה כפי שנשמרה, HTML), לפי מילה ואות.
/// האופסטים של [spans] הם תווים גלויים: תג אינו נספר, ישות נספרת כתו אחד.
List<DafDivineWord> divineNameWords(
  String storedLine,
  List<DivineNameSpan> spans,
) {
  final word = <int>[], letterInWord = <int>[];
  final isLetter = <bool>[];
  var ordinal = -1, letters = 0;
  var inWord = false;
  void add(bool space, bool letter) {
    if (space) {
      inWord = false;
    } else if (!inWord) {
      inWord = true;
      ordinal++;
      letters = 0;
    }
    word.add(space ? -1 : ordinal);
    letterInWord.add(letters);
    isLetter.add(letter);
    if (letter) letters++;
  }

  for (var i = 0; i < storedLine.length;) {
    final c = storedLine.codeUnitAt(i);
    if (c == 0x3C) {
      final gt = storedLine.indexOf('>', i);
      if (gt < 0) break;
      if (_breakTag.matchAsPrefix(storedLine, i) != null) inWord = false;
      i = gt + 1;
    } else if (c == 0x26) {
      final semi = storedLine.indexOf(';', i + 1);
      final entity = semi > 0 && semi < i + 10
          ? storedLine.substring(i, semi + 1)
          : null;
      add(entity == '&nbsp;' || entity == '&#160;', false);
      i = entity == null ? i + 1 : semi + 1;
    } else {
      add(_space.hasMatch(storedLine[i]), isHebrewLetter(c));
      i++;
    }
  }
  return [
    for (final span in spans)
      if (span.start >= 0 &&
          span.start < span.end &&
          span.end <= word.length &&
          word[span.start] >= 0)
        (
          word: word[span.start],
          letter: letterInWord[span.start],
          letters: [
            for (var i = span.start; i < span.end; i++)
              if (isLetter[i]) i,
          ].length,
          kind: span.kind,
        ),
  ];
}

final RegExp _breakTag = RegExp(
  r'<\/?(?:br|p|div|li|h[1-6])\b',
  caseSensitive: false,
);
final RegExp _space = RegExp(r'\s');

typedef DafSpansLoader = Future<DivineNameSpans> Function(String title);
typedef DafLinesLoader = Future<Map<int, String>> Function(
  String title,
  List<int> lines,
);

/// מופעי שמות הקודש לשורות המקור של עמודי צורת הדף, ממטמון לפי (ספר, שורה).
class DafDivineNamesRepository {
  DafDivineNamesRepository({DafSpansLoader? spans, DafLinesLoader? lines})
    : _spans = spans ?? _officialSpans,
      _lines = lines ?? _officialLines;

  static final DafDivineNamesRepository instance = DafDivineNamesRepository();

  static const int _maxLines = 4096;
  final DafSpansLoader _spans;
  final DafLinesLoader _lines;
  final _cache = <(String, int), List<DafDivineWord>>{};

  /// המופעים בשורות המקור שהריצות של [page] מצביעות עליהן, לפי אינדקס המקור.
  /// אחרי [DafLoadToken.cancel] לא נטען דבר נוסף ומוחזר מיפוי ריק.
  Future<DafPageDivineNames> forPage(
    DafPage page, {
    DafLoadToken? token,
  }) async {
    final byTitle = <String, Map<int, List<int>>>{};
    for (final element in page.elements) {
      for (final run in element.runs) {
        final index = run.source?.sourceIndex;
        if (index == null || index >= page.sourceDetails.length) continue;
        final source = page.sourceDetails[index];
        final title = source.title, line = source.lineIndex;
        if (title == null || line == null) continue;
        final indices = (byTitle[title] ??= {})[line] ??= [];
        if (!indices.contains(index)) indices.add(index);
      }
    }
    final result = <int, List<DafDivineWord>>{};
    for (final MapEntry(key: title, value: lines) in byTitle.entries) {
      if (token?.isCancelled ?? false) return const {};
      final missing = [
        for (final line in lines.keys)
          if (!_cache.containsKey((title, line))) line,
      ];
      if (missing.isNotEmpty) {
        final spans = await _spans(title);
        if (token?.isCancelled ?? false) return const {};
        final wanted = [
          for (final line in missing)
            if (spans.spansAt(line).isNotEmpty) line,
        ];
        final texts = wanted.isEmpty
            ? const <int, String>{}
            : await _lines(title, wanted);
        if (token?.isCancelled ?? false) return const {};
        for (final line in missing) {
          final stored = texts[line];
          _remember(
            (title, line),
            stored == null
                ? const []
                : List.unmodifiable(
                    divineNameWords(stored, spans.spansAt(line)),
                  ),
          );
        }
      }
      for (final MapEntry(key: line, value: indices) in lines.entries) {
        final words = _cache[(title, line)] ?? const [];
        if (words.isEmpty) continue;
        for (final index in indices) {
          result[index] = words;
        }
      }
    }
    return result;
  }

  void _remember((String, int) key, List<DafDivineWord> words) {
    _cache.remove(key);
    _cache[key] = words;
    while (_cache.length > _maxLines) {
      _cache.remove(_cache.keys.first);
    }
  }

  /// מרוקן את המטמון — חובה כשמסד הספרייה מוחלף.
  void clear() => _cache.clear();

  static Future<DivineNameSpans> _officialSpans(String title) =>
      DivineNamesRepository.instance.spansFor(title);

  static Future<Map<int, String>> _officialLines(
    String title,
    List<int> lines,
  ) async {
    final repository = SqliteDataProvider.instance.repository;
    final book = await repository?.getBookByTitle(title);
    if (repository == null || book == null) return const {};
    final sorted = [...lines]..sort();
    final first = sorted.first, last = sorted.last;
    // טווח רחוק נקרא שורה אחר שורה, כדי לא לקרוא שורות שאין בהן צורך.
    if (last - first + 1 <= 2 * sorted.length) {
      return {
        for (final line in await repository.getLines(book.id, first, last))
          line.lineIndex: line.content,
      };
    }
    final out = <int, String>{};
    for (final index in sorted) {
      final line = await repository.getLineByIndex(book.id, index);
      if (line != null) out[index] = line.content;
    }
    return out;
  }
}
