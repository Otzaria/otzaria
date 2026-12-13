import 'package:otzaria/divine_names/models/divine_name_forms.dart';
import 'package:otzaria/divine_names/models/divine_name_spans.dart';
import 'package:otzaria/divine_names/utils/divine_name_markers.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/text_display/models/text_display_slot.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text;
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// מופע שם קודש בשורת מקור, לפי מילים: המילה [word] בשורה (כמו
/// [DafRunSource.firstWord]), ובתוכה [letters] אותיות מהאות [letter].
typedef DafDivineWord = ({int word, int letter, int letters, int kind});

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

/// פרופיל ההדפסה של עמוד קבוע: ערוץ הייצוא של הגוף, כמו בהדפסת הספר הרגילה.
TextDisplayProfile fixedPagePrintProfile(TextBookLoaded state) =>
    state.displayProfile(target: TextTarget.body, channel: TextChannel.export);

/// האם בטקסט העמוד (בלי ציוני `mk`) יש ניקוד או טעמים.
bool dafPageHasNikud(DafPage page) => page.elements.any(
  (e) => e.runs.any((r) => !_isMark(r) && text.hasNikud(r.text)),
);

/// [page] עם טקסט הריצות לפי [profile]: ניקוד, טעמים, פיסוק, שם הוי"ה ושאר
/// שמות הקודש ([divineNames]).
///
/// השמות מוחלפים על הרצף המחובר של ריצות סמוכות, ולכן גם שם שנחצה בין שתי
/// ריצות. מספר המילים בכל ריצה והרווחים שבקצותיה נשמרים, כדי ש-
/// [DafRunSource.firstWord] והבחירה יצביעו על אותן מילים. ריצות `mk`, הדגלים
/// והמבנה אינם משתנים. עמוד שאין בו שינוי מוחזר כמות שהוא.
DafPage applyDafTextProfile(
  DafPage page,
  TextDisplayProfile profile, {
  DafPageDivineNames divineNames = const {},
}) {
  if (!dafTextProfileChangesText(profile)) return page;
  final placed = _placeDivineNames(page, divineNames);
  List<DafElement>? elements;
  for (var e = 0; e < page.elements.length; e++) {
    final element = page.elements[e];
    final texts = _elementTexts(element.runs, profile, placed[e] ?? const []);
    List<DafRun>? runs;
    for (var r = 0; r < element.runs.length; r++) {
      final run = element.runs[r];
      if (texts[r] == run.text) continue;
      (runs ??= List.of(element.runs))[r] = DafRun(
        texts[r],
        run.flags,
        run.source,
      );
    }
    if (runs == null) continue;
    (elements ??= List.of(page.elements))[e] = _withRuns(element, runs);
  }
  if (elements == null) return page;
  return DafPage(
    tract: page.tract,
    page: page.page,
    width: page.width,
    height: page.height,
    boldEm: page.boldEm,
    leadEm: page.leadEm,
    elements: List.unmodifiable(elements),
    stretch: page.stretch,
    rashiEm: page.rashiEm,
    track: page.track,
    fonts: page.fonts,
    sources: page.sources,
    sourceDetails: page.sourceDetails,
  );
}

/// טקסט ריצה בודדת לפי [profile], באותו סדר כמו `applyTextDisplayProfile`.
String dafRunDisplayText(String value, TextDisplayProfile profile) =>
    _elementTexts([DafRun(value, const [])], profile, const []).single;

/// מופע שם בטקסט רכיב: טווח המילה שלו, כפי שהחבילה סופרת מ-firstWord.
typedef _PlacedName = ({int start, int end, DafDivineWord name});

Map<int, List<_PlacedName>> _placeDivineNames(
  DafPage page,
  DafPageDivineNames names,
) {
  if (names.isEmpty) return const {};
  final index = DafTextIndex(page);
  final out = <int, List<_PlacedName>>{};
  for (final MapEntry(key: sourceIndex, value: list) in names.entries) {
    for (final name in list) {
      for (final range in index.rangesForSource(
        sourceIndex: sourceIndex,
        wordStart: name.word,
        wordEnd: name.word + 1,
      )) {
        (out[range.element] ??= []).add((
          start: range.start,
          end: range.end,
          name: name,
        ));
      }
    }
  }
  return out;
}

List<String> _elementTexts(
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
    for (var r = i; r < j; r++) {
      texts[r] = _shapeRun(texts[r], profile);
    }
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
  edits.sort((a, b) => a.start.compareTo(b.start));
  final kept = <_Edit>[];
  for (final edit in edits) {
    if (kept.isEmpty || edit.start >= kept.last.end) kept.add(edit);
  }
  return kept;
}

/// מופעי המסד ממוקמים לפי מילה ואות, ונבדקים מול השלד ומול גבולות המילה.
/// [offset] — מקום הרצף [joined] בטקסט הרכיב.
Iterable<_Edit> _divineEdits(
  String joined,
  int offset,
  TextDisplayProfile profile,
  List<_PlacedName> names,
) sync* {
  for (final (:start, :end, :name) in names) {
    final enabled = name.kind == DivineNameKind.hvyh
        ? profile.replaceHolyNames
        : profile.substituteDivineNames;
    final from = start - offset, to = end - offset;
    if (!enabled || from < 0 || to > joined.length) continue;
    final letters = <int>[
      for (var i = from; i < to; i++)
        if (isHebrewLetter(joined.codeUnitAt(i))) i,
    ];
    final last = name.letter + name.letters;
    if (name.letters < 1 ||
        name.letter > 3 ||
        letters.length != last ||
        letters
            .take(name.letter)
            .any((i) => !_prefixLetters.contains(joined[i]))) {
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

const String _prefixLetters = 'והבכלמש';

/// מחזיר כל עריכה לריצות שמהן נלקחו תוויה. עריכה באורך שונה שנחצית בין ריצות
/// נותנת לכל ריצה לפחות אשכול אחד, כדי שהמילה הראשונה של ריצה לא תיעלם.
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
    final length = edit.end - edit.start;
    if (length == 0) {
      out[owner[edit.start > 0 ? edit.start - 1 : 0]]!.write(edit.text);
    } else if (edit.text.length == length) {
      for (var k = 0; k < length; k++) {
        out[owner[edit.start + k]]!.writeCharCode(edit.text.codeUnitAt(k));
      }
    } else {
      final spanned = <int>[];
      for (var i = edit.start; i < edit.end; i++) {
        if (spanned.isEmpty || spanned.last != owner[i]) spanned.add(owner[i]);
      }
      final clusters = _clusters(edit.text);
      final firstCount = (clusters.length - spanned.length + 1).clamp(
        0,
        clusters.length,
      );
      out[spanned.first]!.writeAll(clusters.take(firstCount));
      for (var s = 1; s < spanned.length; s++) {
        final c = firstCount + s - 1;
        if (c < clusters.length) out[spanned[s]]!.write(clusters[c]);
      }
    }
    pos = edit.end;
  }
  copy(joined.length);
  for (var r = from; r < to; r++) {
    texts[r] = out[r].toString();
  }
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

String _shapeRun(String value, TextDisplayProfile profile) {
  if (value.isEmpty) return value;
  var result = value;
  if (profile.removeNikud || profile.removeTeamim) {
    result = _mapWords(result, (word) => _removeMarks(word, profile));
  }
  if (profile.removePunctuation) result = _removePunctuation(result);
  return result;
}

DafElement _withRuns(DafElement e, List<DafRun> runs) => DafElement(
  classes: e.classes,
  right: e.right,
  left: e.left,
  top: e.top,
  width: e.width,
  height: e.height,
  fontSize: e.fontSize,
  borderWidth: e.borderWidth,
  textAlign: e.textAlign,
  justifyContent: e.justifyContent,
  dataW: e.dataW,
  dataF: e.dataF,
  track: e.track,
  ink: e.ink,
  short: e.short,
  commentaryKind: e.commentaryKind,
  marginBlock: e.marginBlock,
  streamId: e.streamId,
  streamOrder: e.streamOrder,
  fonts: e.fonts,
  diagram: e.diagram,
  runs: List.unmodifiable(runs),
);

final RegExp _space = RegExp(r'\s');
final RegExp _teamimOnly = RegExp(r'[֑-ֽ֯]');

bool _keepsWord(String word) => word.isNotEmpty && !_space.hasMatch(word);

// מקף שהופך לרווח או פסק שנמחק היו משנים את מספר המילים; אז מוסרים רק סימנים צמודים.
String _removeMarks(String word, TextDisplayProfile profile) {
  final nikud = profile.removeNikud, teamim = profile.removeTeamim;
  final full = text.removeMarks(word, nikud: nikud, teamim: teamim);
  if (_keepsWord(full)) return full;
  final attached = nikud && teamim
      ? text.removeAttachedMarks(word)
      : nikud
      ? text.removeNikudOnly(word)
      : word.replaceAll(_teamimOnly, '');
  return attached.isEmpty ? word : attached;
}

String _removePunctuation(String value) {
  final whole = text.removePunctuation(value);
  if (_sameShape(value, whole)) return whole;
  return _mapWords(value, (word) {
    final stripped = text.removePunctuation(word);
    return _keepsWord(stripped) ? stripped : word;
  });
}

bool _sameShape(String a, String b) =>
    _wordCount(a) == _wordCount(b) &&
    a.startsWith(_space) == b.startsWith(_space) &&
    _endsWithSpace(a) == _endsWithSpace(b);

bool _endsWithSpace(String s) =>
    s.isNotEmpty && _space.hasMatch(s[s.length - 1]);

final RegExp _word = RegExp(r'\S+');

int _wordCount(String s) => _word.allMatches(s).length;

String _mapWords(String s, String Function(String word) map) =>
    s.replaceAllMapped(_word, (m) => map(m[0]!));
