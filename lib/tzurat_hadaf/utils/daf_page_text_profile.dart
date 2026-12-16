import 'package:collection/collection.dart' show mergeSort;
import 'package:otzaria/divine_names/models/divine_name_forms.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/utils/divine_name_markers.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text;
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// מופע שם בשורת מקור: המילה [word] (כמו [DafRunSource.firstWord]), אותיותיה
/// [skeleton], ובתוכה [letters] אותיות מהאות [letter].
typedef DafDivineWord = ({
  int word,
  int letter,
  int letters,
  int kind,
  String skeleton,
});

/// מופעי השמות של עמוד, לפי אינדקס המקור ([DafRunSource.sourceIndex]).
typedef DafPageDivineNames = Map<int, List<DafDivineWord>>;

/// האם [profile] משנה טקסט בעמוד קבוע. ציוני המפרשים חלק מעימוד הדף, ולכן
/// אינם מוסתרים כאן.
bool dafTextProfileChangesText(TextDisplayProfile profile) =>
    profile.removeNikud ||
    profile.removeTeamim ||
    profile.removePunctuation ||
    profile.replaceHolyNames ||
    profile.substituteDivineNames;

/// האם [a] ו-[b] מציגים עמוד קבוע באותו טקסט (שאר השדות אינם נוגעים לו).
bool sameDafText(TextDisplayProfile? a, TextDisplayProfile? b) =>
    _dafTextKey(a) == _dafTextKey(b);

Object? _dafTextKey(TextDisplayProfile? p) =>
    p == null || !dafTextProfileChangesText(p)
    ? null
    : (
        p.removeNikud,
        p.removeTeamim,
        p.removePunctuation,
        p.replaceHolyNames ? p.holyNameStyle : null,
        p.substituteDivineNames,
      );

/// האם בטקסט העמוד (בלי ציוני `mk`) יש ניקוד או טעמים.
bool dafPageHasNikud(DafPage page) => page.elements.any(
  (e) => e.runs.any((r) => !_isMark(r) && text.hasNikud(r.text)),
);

/// [page] לפי [profile], בסדר של הקורא הרגיל: ניקוד וטעמים, פיסוק, ואז השמות.
/// מספר המילים והרווחים בכל ריצה נשמר, כדי ש-[DafRunSource.firstWord] יצביע על אותן
/// מילים, ו-[DafElement.gaps] ו-[DafElement.rows] ימופו לאותם רווחים.
DafPage applyDafTextProfile(
  DafPage page,
  TextDisplayProfile profile, {
  DafPageDivineNames divineNames = const {},
}) {
  if (!dafTextProfileChangesText(profile)) return page;
  var shaped = profile.removeNikud || profile.removeTeamim
      ? _mapRuns(
          page,
          (_, runs) => [
            for (final r in runs)
              _isMark(r) ? r.text : _removeMarks(r.text, profile),
          ],
        )
      : page;
  if (profile.removePunctuation) shaped = _hidePunctuation(shaped);
  final placed = _placeDivineNames(shaped, divineNames, profile);
  if (!profile.replaceHolyNames && placed.isEmpty) return shaped;
  return _mapRuns(
    shaped,
    (e, runs) => _nameTexts(runs, profile, placed[e] ?? const []),
  );
}

DafPage _mapRuns(
  DafPage page,
  List<String> Function(int element, List<DafRun> runs) texts,
) {
  List<DafElement>? elements;
  for (var e = 0; e < page.elements.length; e++) {
    final element = page.elements[e];
    final shown = texts(e, element.runs);
    List<DafRun>? runs;
    for (var r = 0; r < element.runs.length; r++) {
      if (shown[r] == element.runs[r].text) continue;
      (runs ??= List.of(element.runs))[r] = element.runs[r].copyWith(
        text: shown[r],
      );
    }
    if (runs == null) continue;
    (elements ??= List.of(page.elements))[e] = element.copyWith(
      runs: List.unmodifiable(runs),
      gaps: _movedSpaces(element.gaps, element.runs, runs),
      rows: _movedSpaces(element.rows, element.runs, runs),
    );
  }
  return elements == null
      ? page
      : page.copyWith(elements: List.unmodifiable(elements));
}

/// היסטי הרווחים [offsets] בטקסט של [from], אחרי שטקסט הריצות הוחלף ב-[to]: אותו
/// רווח, לפי מספרו בריצה. רווח שנעלם (ההחלפות כאן אינן מוחקות רווח) מושמט.
List<int> _movedSpaces(List<int> offsets, List<DafRun> from, List<DafRun> to) {
  if (offsets.isEmpty) return offsets;
  final moved = <int>[];
  var next = 0, oldStart = 0, newStart = 0;
  for (var r = 0; r < from.length; r++) {
    final before = from[r].text, after = to[r].text;
    if (next < offsets.length && offsets[next] < oldStart + before.length) {
      final old = _spaceOffsets(before), now = _spaceOffsets(after);
      assert(old.length == now.length, 'a text profile keeps the spaces');
      while (next < offsets.length &&
          offsets[next] < oldStart + before.length) {
        final k = old.indexOf(offsets[next++] - oldStart);
        if (k >= 0 && k < now.length) moved.add(newStart + now[k]);
      }
    }
    oldStart += before.length;
    newStart += after.length;
  }
  return List.unmodifiable(moved);
}

List<int> _spaceOffsets(String text) => [
  for (var i = 0; i < text.length; i++)
    if (isSpaceUnit(text.codeUnitAt(i))) i,
];

/// מופע שם בטקסט רכיב: טווח המילה שלו, כפי שהחבילה סופרת מ-firstWord.
typedef _PlacedName = ({int start, int end, DafDivineWord name});

Map<int, List<_PlacedName>> _placeDivineNames(
  DafPage page,
  DafPageDivineNames names,
  TextDisplayProfile profile,
) {
  bool enabled(DafDivineWord name) => name.kind == DivineNameKind.hvyh
      ? profile.replaceHolyNames
      : profile.substituteDivineNames;
  if (!names.values.any((list) => list.any(enabled))) return const {};
  final index = DafTextIndex(page);
  final out = <int, List<_PlacedName>>{};
  for (final MapEntry(key: sourceIndex, value: list) in names.entries) {
    for (final name in list.where(enabled)) {
      for (final range in index.rangesForSource(
        sourceIndex: sourceIndex,
        wordStart: name.word,
        wordEnd: name.word + 1,
      )) {
        // ריצה שהדפוס בה שונה מהמקור מוחזרת כולה; השם הוא אחת ממילותיה.
        final text = page.elements[range.element].text.substring(
          range.start,
          range.end,
        );
        for (final (start, end) in wordRanges(text)) {
          (out[range.element] ??= []).add((
            start: range.start + start,
            end: range.start + end,
            name: name,
          ));
        }
      }
    }
  }
  return out;
}

List<String> _nameTexts(
  List<DafRun> runs,
  TextDisplayProfile profile,
  List<_PlacedName> names,
) {
  final texts = [for (final r in runs) r.text];
  var offset = 0;
  for (var i = 0; i < runs.length;) {
    if (_isMark(runs[i])) {
      offset += runs[i].text.length;
      i++;
      continue;
    }
    var j = i;
    while (j < runs.length && !_isMark(runs[j])) {
      j++;
    }
    final edits = _nameEdits(texts, i, j, offset, profile, names);
    for (var r = i; r < j; r++) {
      offset += runs[r].text.length;
    }
    if (edits.isNotEmpty) _distribute(texts, i, j, edits);
    i = j;
  }
  return texts;
}

bool _isMark(DafRun run) => run.flags.contains('mk');

typedef _Edit = ({int start, int end, String text});

List<_Edit> _nameEdits(
  List<String> texts,
  int from,
  int to,
  int offset,
  TextDisplayProfile profile,
  List<_PlacedName> names,
) {
  final joined = texts.sublist(from, to).join();
  final edits = <_Edit>[
    if (names.isNotEmpty) ..._divineEdits(joined, offset, profile, names),
  ];
  if (profile.replaceHolyNames) {
    for (final m in text.findReplaceableHolyNames(joined)) {
      edits.add((
        start: m.start,
        end: m.end,
        text: text.replaceHolyNames(
          joined.substring(m.start, m.end),
          style: profile.holyNameStyle,
        ),
      ));
    }
  }
  if (edits.length < 2) return edits;
  // יציב: במקום זהה מופע מהמסד (שנוסף ראשון) קודם להחלפת השם המפורש.
  mergeSort(edits, compare: (a, b) => a.start.compareTo(b.start));
  final kept = <_Edit>[];
  for (final edit in edits) {
    if (kept.isEmpty || edit.start >= kept.last.end) kept.add(edit);
  }
  return kept;
}

/// מופע מהמסד מוחלף רק כשאותיות המילה בעמוד זהות לאותיות המילה השמורה.
Iterable<_Edit> _divineEdits(
  String joined,
  int offset,
  TextDisplayProfile profile,
  List<_PlacedName> names,
) sync* {
  for (final (:start, :end, :name) in names) {
    final from = start - offset, to = end - offset;
    if (from < 0 || to > joined.length) continue;
    final letters = <int>[
      for (var i = from; i < to; i++)
        if (isHebrewLetter(joined.codeUnitAt(i))) i,
    ];
    final last = name.letter + name.letters;
    if (name.letters < 1 ||
        last > letters.length ||
        String.fromCharCodes(letters.map(joined.codeUnitAt)) != name.skeleton) {
      continue;
    }
    final nameStart = letters[name.letter];
    var nameEnd = letters[last - 1] + 1;
    while (nameEnd < to && isDivineNameMark(joined.codeUnitAt(nameEnd))) {
      nameEnd++;
    }
    final inner = joined.substring(nameStart, nameEnd);
    final skeleton = divineNameSkeleton(inner);
    if (skeleton == null || !divineNameSkeletonMatches(name.kind, skeleton)) {
      continue;
    }
    final replaced = name.kind == DivineNameKind.hvyh
        ? text.replaceHolyNames(inner, style: profile.holyNameStyle)
        : resolveDivineNameMarkers(
            '${divineNameMarkerOpen(name.kind)}$inner</span>',
            substituteOtherNames: true,
          );
    if (replaced != inner) {
      yield (start: nameStart, end: nameEnd, text: replaced);
    }
  }
}

/// מחזיר כל עריכה לריצות שמהן נלקחו תוויה; עריכה שאין לה חלוקה טובה נשארת ככתבה.
void _distribute(List<String> texts, int from, int to, List<_Edit> edits) {
  final owner = <int>[
    for (var r = from; r < to; r++) ...List.filled(texts[r].length, r),
  ];
  final joined = texts.sublist(from, to).join();
  final out = {for (var r = from; r < to; r++) r: StringBuffer()};
  var pos = 0;
  void copy(int until) {
    for (; pos < until; pos++) {
      out[owner[pos]]!.writeCharCode(joined.codeUnitAt(pos));
    }
  }

  for (final edit in edits) {
    copy(edit.start);
    final parts = _editParts(edit, joined, owner);
    if (parts == null) {
      copy(edit.end);
      continue;
    }
    for (final (value, run) in parts) {
      out[run]!.write(value);
    }
    pos = edit.end;
  }
  copy(joined.length);
  for (var r = from; r < to; r++) {
    texts[r] = out[r].toString();
  }
}

/// חלקי [edit] והריצה של כל חלק: כל אות בריצה של האות שהחליפה, ותו שנוסף
/// נצמד לאות שלפניו. null — כשאין לכל ריצה לפחות חלק אחד.
List<(String, int)>? _editParts(_Edit edit, String joined, List<int> owner) {
  final length = edit.end - edit.start;
  if (edit.text.length == length) {
    return [
      for (var k = 0; k < length; k++) (edit.text[k], owner[edit.start + k]),
    ];
  }
  final spanned = <int>[];
  for (var i = edit.start; i < edit.end; i++) {
    if (spanned.isEmpty || spanned.last != owner[i]) spanned.add(owner[i]);
  }
  final clusters = _clusters(edit.text);
  if (spanned.length == 1) return [for (final c in clusters) (c, spanned[0])];
  final letters = <(int, int)>[
    for (var i = edit.start; i < edit.end; i++)
      if (isHebrewLetter(joined.codeUnitAt(i)))
        (joined.codeUnitAt(i), owner[i]),
  ];
  final aligned = <(String, int)>[];
  var next = 0;
  int? previous;
  for (final c in clusters) {
    final base = c.codeUnitAt(0);
    var run = previous;
    if (isHebrewLetter(base)) {
      final k = letters.indexWhere((l) => l.$1 == base, next);
      if (k >= 0) {
        run = letters[k].$2;
        next = k + 1;
      }
    }
    run ??= spanned.first;
    aligned.add((c, run));
    previous = run;
  }
  if (spanned.every((r) => aligned.any((a) => a.$2 == r))) return aligned;
  if (clusters.length < spanned.length) return null;
  final first = clusters.length - spanned.length + 1;
  return [
    for (var k = 0; k < clusters.length; k++)
      (clusters[k], spanned[k < first ? 0 : k - first + 1]),
  ];
}

// מילה שכולה מצמד (פיסוק שהוסתר במקומו) יוצאת בלי הרווח הנוסף שלפניה.
final _hiddenWord = RegExp(' $kDivineNameWordJoiner+(?= )');

/// טקסט שהועתק מעמוד מוצג, בלי הצמדים שהפרופיל הוסיף.
String dafCopiedText(String text) =>
    withoutDivineNameJoiners(text.replaceAll(_hiddenWord, ''));

/// תו שאינו תו (noncharacter), ולכן אינו מופיע בטקסט של עמוד.
const _maskedMark = '\uFDD0';

/// העמוד כשבמקום כל אות ציון (`mk`) עומד תו סימון באותו אורך: היסטי הבחירה אינם
/// זזים, ו-[withoutMaskedMarks] מסיר את הסימון מהטקסט שנבחר.
DafPage maskDafMarks(DafPage page) {
  if (!page.elements.any((element) => element.runs.any(_isMark))) return page;
  return page.copyWith(
    elements: [
      for (final element in page.elements)
        if (element.runs.any(_isMark))
          element.copyWith(
            runs: [
              for (final run in element.runs)
                if (_isMark(run))
                  run.copyWith(text: _maskedMark * run.text.length)
                else
                  run,
            ],
          )
        else
          element,
    ],
  );
}

/// [text] שנבחר בעמודים של [maskDafMarks], בלי אותיות הציון.
String withoutMaskedMarks(String text) => text
    .replaceAll(_maskedMark, '')
    .split('\n')
    .map((line) => line.replaceAll(RegExp(r'\s+'), ' ').trim())
    .where((line) => line.isNotEmpty)
    .join('\n');

/// הטקסט של [element] מ-[start] עד [end] בלי אותיות הציון שבו; טווח שכולו אותיות
/// ציון נשאר כמו שהוא.
String dafTextWithoutMarks(DafElement element, int start, int end) {
  final out = StringBuffer();
  var offset = 0;
  for (final run in element.runs) {
    final length = run.text.length;
    if (!_isMark(run)) {
      out.write(
        run.text.substring(
          (start - offset).clamp(0, length),
          (end - offset).clamp(0, length),
        ),
      );
    }
    offset += length;
  }
  return out.isEmpty ? element.text.substring(start, end) : '$out';
}

final int _wordJoiner = kDivineNameWordJoiner.codeUnitAt(0);

List<String> _clusters(String value) {
  final out = <String>[];
  for (var i = 0; i < value.length; i++) {
    final c = value.codeUnitAt(i);
    if (out.isNotEmpty && (isDivineNameMark(c) || c == _wordJoiner)) {
      out.last += value[i];
    } else {
      out.add(value[i]);
    }
  }
  return out;
}

// מקף, | ופסק נשארים (בקורא הרגיל הם נעשים רווח), כדי לשמור על מספר המילים.
final RegExp _markPart = RegExp('[^־|׀]+');

String _removeMarks(String value, TextDisplayProfile profile) {
  String part(String p) {
    final r = text.removeMarks(
      p,
      nikud: profile.removeNikud,
      teamim: profile.removeTeamim,
    );
    return r.isEmpty || r.codeUnits.any(isSpaceUnit) ? p : r;
  }

  final out = StringBuffer();
  var at = 0;
  for (final (start, end) in wordRanges(value)) {
    out
      ..write(value.substring(at, start))
      ..write(
        value
            .substring(start, end)
            .replaceAllMapped(_markPart, (m) => part(m[0]!)),
      );
    at = end;
  }
  return (out..write(value.substring(at))).toString();
}

/// האם [b] ממשיכה את [a] באותו אלמנט, ורק ציוני `mk` ביניהן.
bool _adjacentRuns(DafPage page, (int, int)? a, (int, int) b) {
  if (a == null || a.$1 != b.$1) return false;
  final runs = page.elements[b.$1].runs;
  for (var r = a.$2 + 1; r < b.$2; r++) {
    if (runs[r].text.isNotEmpty && !_isMark(runs[r])) return false;
  }
  return true;
}

/// הפיסוק מוסר פעם אחת לכל מקור, על ריצותיו ברצף; `.`/`:` נשמרים בסוף המקור שבעמוד.
/// פיסוק שהקורא הופך לרווח נשאר, וחלק ריצה שנמחק כולו נעשה מצמד, כדי לשמור על מספר המילים.
DafPage _hidePunctuation(DafPage page) {
  final groups = <Object, List<(int, int)>>{};
  for (var e = 0; e < page.elements.length; e++) {
    final runs = page.elements[e].runs;
    for (var r = 0; r < runs.length; r++) {
      if (_isMark(runs[r])) continue;
      (groups[runs[r].source?.sourceIndex ?? (e, r)] ??= []).add((e, r));
    }
  }
  final shown = <(int, int), String>{};
  for (final group in groups.values) {
    var joined = '';
    final starts = <int>[];
    var lastWord = -1;
    (int, int)? previous;
    for (final (e, r) in group) {
      final run = page.elements[e].runs[r];
      final source = run.source;
      final first = source?.firstWord ?? lastWord + 1;
      // ריצה שפותחת מילה חדשה בשורה אחרת לא תידבק למילה שלפניה. כשהדפוס שונה
      // מהמקור אין מספור מילים בריצה, ולכן הצמידות בעמוד קובעת.
      final differs =
          (source?.differs ?? false) ||
          (previous != null &&
              (page.elements[previous.$1].runs[previous.$2].source?.differs ??
                  false));
      final newWord = differs
          ? !_adjacentRuns(page, previous, (e, r))
          : first > lastWord;
      previous = (e, r);
      if (newWord &&
          joined.isNotEmpty &&
          run.text.isNotEmpty &&
          !isSpaceUnit(joined.codeUnitAt(joined.length - 1)) &&
          !isSpaceUnit(run.text.codeUnitAt(0))) {
        joined += ' ';
      }
      starts.add(joined.length);
      joined += run.text;
      final words = wordRanges(run.text).length;
      if (words > 0) lastWord = first + words - 1;
    }
    final offsets = List<int>.generate(joined.length, (i) => i);
    final out = text.removePunctuation(joined, sourceOffsets: offsets);
    final kept = List<String>.filled(joined.length, '');
    for (var j = 0; j < out.length; j++) {
      if (offsets[j] >= 0) kept[offsets[j]] += out[j];
    }
    var next = 0;
    for (final (a, b) in wordRanges(joined)) {
      for (; next < a; next++) {
        kept[next] = joined[next];
      }
      final cuts = [
        a,
        for (final s in starts)
          if (s > a && s < b) s,
        b,
      ];
      for (var i = a; i < b; i++) {
        if (kept[i].codeUnits.any(isSpaceUnit)) kept[i] = joined[i];
      }
      for (var c = 1; c < cuts.length; c++) {
        if (kept.sublist(cuts[c - 1], cuts[c]).join().isEmpty) {
          kept[cuts[c - 1]] = kDivineNameWordJoiner;
        }
      }
      next = b;
    }
    for (; next < joined.length; next++) {
      kept[next] = joined[next];
    }
    for (var k = 0; k < group.length; k++) {
      final (e, r) = group[k];
      final length = page.elements[e].runs[r].text.length;
      shown[(e, r)] = kept.sublist(starts[k], starts[k] + length).join();
    }
  }
  return _mapRuns(
    page,
    (e, runs) => [
      for (var r = 0; r < runs.length; r++) shown[(e, r)] ?? runs[r].text,
    ],
  );
}
