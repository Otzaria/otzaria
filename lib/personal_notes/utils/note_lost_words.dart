import 'package:otzaria/book_common/selection/selected_text_restore.dart';
import 'package:otzaria/book_common/text_anchor/anchor_letters.dart';
import 'package:otzaria/book_common/text_anchor/anchor_matcher.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/utils/note_locator.dart';
import 'package:otzaria/personal_notes/utils/personal_note_source_selection.dart';
import 'package:otzaria/personal_notes/utils/personal_notes_book_key.dart';
import 'package:otzaria/utils/text/text_manipulation.dart'
    show HolyNameStyle, stripHtmlIfNeeded;
import 'package:otzaria/widgets/smart_text/render_settings.dart';

/// הערת שורה ישנה שהכותרת שלה, שהיא תחילת השורה, כתובה באמצע [rawLine]: או
/// שנכתבה על המילים האלה והן לא אותרו כשנשמרה, או שלשורה נוספה פתיחה. הכותרת
/// אינה מכריעה, ולכן ההערה אינה מסומנת על כל השורה ואינה משתנה מעצמה.
bool isNoteOnWordsWithin(PersonalNote note, String rawLine) {
  if (!_isUndecided(note, rawLine)) return false;
  final found = anchorCandidates(
    AnchorLetters.ofHtml(rawLine),
    _titleQuery(note),
  );
  // בתחילת השורה זו הכותרת שלה, גם אם נוסף לשורה המשך.
  return found.isNotEmpty && found.every((c) => c.first > 0);
}

/// המילים שהערה כזו כנראה נכתבה עליהן, להצעה בעריכת המיקום: [text] ב-[offset]
/// של [rawLine] בלי HTML. null כשאינן שם פעם אחת.
({String text, int offset})? wordsOfNoteWithin(
  PersonalNote note,
  String rawLine,
) {
  if (!_isUndecided(note, rawLine)) return null;
  final query = _titleQuery(note);
  final source = stripHtmlIfNeeded(rawLine);
  final letters = AnchorLetters.ofHtml(source, plainText: true);
  final found = anchorCandidates(letters, query);
  if (found.length > 1) return null;
  if (found.isEmpty) return _withHolyNames(rawLine, query);
  final start = letters.starts[found.single.first];
  return (
    text: source.substring(start, letters.ends[found.single.last - 1]),
    offset: start,
  );
}

bool _isUndecided(PersonalNote note, String rawLine) {
  final title = note.displayTitle?.trim() ?? '';
  return title.isNotEmpty &&
      note.scope == PersonalNoteScope.lines &&
      (note.evidence?.estimated ?? true) &&
      note.endLineNumber == null &&
      note.pdfAnchor == null &&
      !isLineTitle(
        title,
        rawLine,
        parsePersonalNotesBookKey(note.bookId).title,
      );
}

AnchorQuery _titleQuery(PersonalNote note) => AnchorQuery(
  before: '',
  text: note.displayTitle!.trim(),
  after: '',
  atStart: true,
  atEnd: true,
);

/// המילים כפי שהוצגו עם שם קודש מוחלף, כשהן מוצגות פעם אחת.
({String text, int offset})? _withHolyNames(String rawLine, AnchorQuery query) {
  for (final style in HolyNameStyle.values) {
    final settings = RenderSettings(
      removeNikud: true,
      removeTeamim: true,
      replaceHolyNames: true,
      holyNameStyle: style,
    );
    final display = renderSelectionLine(rawText: rawLine, settings: settings);
    final letters = AnchorLetters.ofHtml(display, plainText: true);
    final found = anchorCandidates(letters, query);
    if (found.isEmpty) continue;
    if (found.length > 1) return null;
    final start = letters.starts[found.single.first];
    return mapPersonalNoteSourceSelection(
      bookId: '',
      lineIndex: 0,
      rawLine: rawLine,
      settings: settings,
      selectedText: display.substring(
        start,
        letters.ends[found.single.last - 1],
      ),
      startHint: start,
    );
  }
  return null;
}
