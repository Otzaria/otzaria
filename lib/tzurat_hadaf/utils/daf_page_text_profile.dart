import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/text_display/models/text_display_slot.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as text;
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// האם [profile] משנה טקסט בעמוד קבוע. ציוני המפרשים ושאר שמות הקודש אינם
/// חלים כאן: הציונים הם חלק מעימוד הדף, ולשמות אין מיפוי לריצות.
bool dafTextProfileChangesText(TextDisplayProfile profile) =>
    profile.removeNikud ||
    profile.removeTeamim ||
    profile.removePunctuation ||
    profile.replaceHolyNames;

/// פרופיל ההדפסה של עמוד קבוע: ערוץ הייצוא של הגוף, כמו בהדפסת הספר הרגילה.
TextDisplayProfile fixedPagePrintProfile(TextBookLoaded state) =>
    state.displayProfile(target: TextTarget.body, channel: TextChannel.export);

/// [page] עם טקסט הריצות לפי [profile]: ניקוד, טעמים, פיסוק ושם הוי"ה.
///
/// מספר המילים בכל ריצה והרווחים שבקצותיה נשמרים, כדי ש-[DafRunSource.firstWord]
/// והבחירה ימשיכו להצביע על אותן מילים. ריצות `mk`, הדגלים והמבנה אינם משתנים.
/// עמוד שאין בו שינוי מוחזר כמות שהוא.
DafPage applyDafTextProfile(DafPage page, TextDisplayProfile profile) {
  if (!dafTextProfileChangesText(profile)) return page;
  List<DafElement>? elements;
  for (var e = 0; e < page.elements.length; e++) {
    final element = page.elements[e];
    List<DafRun>? runs;
    for (var r = 0; r < element.runs.length; r++) {
      final run = element.runs[r];
      if (run.flags.contains('mk')) continue;
      final shown = dafRunDisplayText(run.text, profile);
      if (shown == run.text) continue;
      (runs ??= List.of(element.runs))[r] = DafRun(
        shown,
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

/// טקסט ריצה אחת לפי [profile], באותו סדר כמו `applyTextDisplayProfile`.
String dafRunDisplayText(String value, TextDisplayProfile profile) {
  if (value.isEmpty) return value;
  var result = value;
  if (profile.removeNikud || profile.removeTeamim) {
    result = _mapWords(result, (word) => _removeMarks(word, profile));
  }
  if (profile.removePunctuation) result = _removePunctuation(result);
  if (profile.replaceHolyNames) {
    result = text.replaceHolyNames(result, style: profile.holyNameStyle);
  }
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
