import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart'
    show wrapDivineNameSpans;
import 'package:otzaria/divine_names/models/divine_name_forms.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/divine_names/utils/divine_name_markers.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text;
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import '../utils/daf_page_text_profile.dart';

/// ביטול טעינה של עמוד שכבר אינו נחוץ (מטמון שהוחלף, לשונית שנסגרה).
class DafLoadToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

/// [page] לפי [profile]; שמות הקודש מ-[names] רק כשההגדרה פעילה (כשל: ככתבם).
/// [apply] מעבד עמוד גדול ב-isolate של קורא המסד, במקום isolate חדש.
Future<DafPage> prepareDafPageText(
  DafPage page,
  TextDisplayProfile profile, {
  DafDivineNamesRepository? names,
  DafLoadToken? token,
  Future<DafPage> Function(
    TextDisplayProfile profile,
    Map<int, List<DafDivineWord>> divineNames,
  )?
  apply,
}) async {
  if (!dafTextProfileChangesText(profile)) return page;
  var divine = const <int, List<DafDivineWord>>{};
  if (profile.substituteDivineNames && names != null) {
    try {
      divine = await names.forPage(page, token: token);
    } catch (error, stackTrace) {
      debugPrint('DafDivineNames: $error\n$stackTrace');
    }
    // טעינה שבוטלה (העתקה באמצע החלפת פרופיל) נכשלת, ולא מציגה שמות ככתבם.
    if (token?.isCancelled ?? false) throw StateError('Page load cancelled');
  }
  if (page.elements.length < _isolateElements) {
    return applyDafTextProfile(page, profile, divineNames: divine);
  }
  if (apply != null) return apply(profile, divine);
  return Isolate.run(
    () => applyDafTextProfile(page, profile, divineNames: divine),
  );
}

/// עמוד גדול מעובד ב-isolate; בעמוד קטן המעבר יקר מהעבודה.
const int _isolateElements = 64;

/// מופעי השמות ב-[storedLine] (השורה כפי שנשמרה, HTML), לפי מילה ואות.
/// הסמנים והטקסט הגלוי הם של הקורא הרגיל, כמו ספירת המילים של DAF-FORMAT.
List<DafDivineWord> divineNameWords(
  String storedLine,
  List<DivineNameSpan> spans,
) {
  final marked = wrapDivineNameSpans(storedLine, spans);
  final out = <DafDivineWord>[];
  var open = marked.indexOf(kDivineNameMarkerPrefix);
  while (open >= 0) {
    final kindAt = open + kDivineNameMarkerPrefix.length;
    final tagEnd = marked.indexOf('>', kindAt);
    final close = marked.indexOf('</span>', tagEnd);
    final kind = int.parse(
      marked.substring(kindAt, marked.indexOf('"', kindAt)),
    );
    final before = text.stripHtmlIfNeeded(marked.substring(0, open));
    final inner = marked.substring(tagEnd + 1, close);
    final after = text.stripHtmlIfNeeded(marked.substring(close));
    final words = wordRanges(before);
    final head = words.isNotEmpty && words.last.$2 == before.length
        ? before.substring(words.last.$1)
        : '';
    final tail = after.isEmpty || isSpaceUnit(after.codeUnitAt(0))
        ? ''
        : after.substring(0, wordRanges(after).first.$2);
    out.add((
      word: words.length - (head.isEmpty ? 0 : 1),
      letter: _letters(head).length,
      letters: _letters(inner).length,
      kind: kind,
      skeleton: _letters('$head$inner$tail'),
    ));
    open = marked.indexOf(kDivineNameMarkerPrefix, close);
  }
  return out;
}

String _letters(String value) =>
    String.fromCharCodes(value.codeUnits.where(isHebrewLetter));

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
  int _generation = DivineNamesRepository.instance.generation.value;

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
    final generation = DivineNamesRepository.instance.generation.value;
    if (generation != _generation) {
      _cache.clear();
      _generation = generation;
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
        if (generation != DivineNamesRepository.instance.generation.value) {
          return forPage(page, token: token);
        }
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

  // אותו ספר שממנו נקראות השורות, ועם הקטגוריה שלו כמו בקורא הרגיל.
  static Future<DivineNameSpans> _officialSpans(String title) async {
    final repository = SqliteDataProvider.instance.repository;
    final book = await repository?.getBookByTitle(title);
    return DivineNamesRepository.instance.spansFor(
      title,
      categoryId: book?.categoryId,
    );
  }

  static Future<Map<int, String>> _officialLines(
    String title,
    List<int> lines,
  ) async {
    final repository = SqliteDataProvider.instance.repository;
    final book = await repository?.getBookByTitle(title);
    // ספר שאינו זמין עכשיו אינו נשמר כספר בלי שמות.
    if (repository == null || book == null) {
      throw StateError('Library book unavailable: $title');
    }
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
