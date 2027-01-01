import 'package:otzaria/book_common/text_anchor/anchor_letters.dart';
import 'package:otzaria/book_common/text_anchor/anchor_matcher.dart';
import 'package:otzaria/book_common/text_anchor/anchor_paragraphs.dart';
import 'package:otzaria/book_common/text_anchor/paragraph_evidence.dart';
import 'package:otzaria/personal_notes/models/personal_note.dart';
import 'package:otzaria/personal_notes/utils/note_anchor_utils.dart';
import 'package:otzaria/personal_notes/utils/note_text_utils.dart';

/// מיקום הערות מול טקסט הספר. חישוב בלבד: העוגן שנשמר אינו משתנה, ורק המיקום
/// נגזר ממנו. מקום שאינו ודאי אינו מיקום, וההערה נשארת ברשימה.
class NoteLocator {
  NoteLocator(this.paragraphs, {required this.bookTitle});

  final AnchorParagraphs paragraphs;

  /// מילות שם הספר אינן נכללות בכותרת של הערת שורה.
  final String bookTitle;

  /// [note] במקומה בספר, או בלי מיקום. ספר בלי טקסט (PDF), הערת ספר ונקודה
  /// ב-PDF אינם תלויים בשורות.
  PersonalNote locate(PersonalNote note) {
    if (paragraphs.length == 0 || note.pdfAnchor != null || note.isBookNote) {
      return note;
    }
    final saved = note.lineNumber ?? note.lastKnownLineNumber;
    if (saved == null) return note;
    final at = saved >= 1 && saved <= paragraphs.length ? saved - 1 : null;
    if (note.evidence case final evidence?) {
      // ראיה של עוגן אחר אינה מעידה על ההערה.
      if (evidence.key != _keyOf(note)) return locate(note.withoutEvidence());
      // סוף של שורות שהראיה אינה מכירה אינו מרחיב את ההערה.
      if (evidence.span != note.lineSpan) {
        return note.lineSpan > 1
            ? _missing(note)
            : locate(note.withoutEvidence());
      }
      final place = paragraphs.placeOf(
        evidence,
        byText: () => _linesByText(note),
      );
      final found = place != null && _isPlaceOf(note, evidence, place)
          ? place
          : null;
      return evidence.estimated
          ? _estimated(note, evidence, found)
          : _to(note, found);
    }
    return note.isWordAnchored ? _words(note, at) : _lines(note, at);
  }

  /// פסקה שחולקה או אוחדה אינה מקומה של הערה על שורות, וגם לא של הערה על
  /// מילים שאינן בחלק הזה: הן אולי בחלק האחר.
  bool _isPlaceOf(PersonalNote note, ParagraphEvidence evidence, int place) =>
      note.isWordAnchored || !paragraphs.isReshaped(evidence, place);

  /// הראיות של [note] נלמדו במקום משוער, והן מצביעות על [found]. הן מכריעות כל
  /// עוד הטקסט אינו כתוב במקום שהגרסה הקודמת שמרה. כשהוא כתוב שם, ורק שם או
  /// שלא היה שם כשנלמדו, זה המקום. באחרת אין לדעת אם זה המקור או עותק (ומטווח
  /// נשמרה רק תחילתו): אין מיקום עד שהמשתמש יבחר או שהספר ישתנה, ושום דבר
  /// אינו נכתב.
  PersonalNote _estimated(
    PersonalNote note,
    ParagraphEvidence evidence,
    int? found,
  ) {
    final origin = evidence.origin!;
    if (found == origin) return _at(note, origin);
    final places = _placesOfText(note);
    if (!places.contains(origin) ||
        origin + note.lineSpan > paragraphs.length) {
      return _to(note, found);
    }
    if (evidence.line == origin) {
      // הראיות הן של הנוסח שבו נפתחה שם, והן נשמרות עד שיחזור.
      return places.length == 1 && note.lineSpan == 1
          ? _at(note, origin)
          : note
                .copyWith(lineNumber: origin + 1)
                .withhold(NoteWithheld.undecided);
    }
    return locate(
      note.withoutEvidence().copyWith(
        status: PersonalNoteStatus.located,
        lineNumber: origin + 1,
        endLineNumber: note.lineSpan > 1 ? origin + note.lineSpan : null,
      ),
    );
  }

  /// השורות שבהן כתוב מה שנשמר ל-[note]: המילים עם כל ההקשר שלהן, או הכותרת
  /// בתחילת השורה.
  List<int> _placesOfText(PersonalNote note) {
    final query = noteWordsQuery(note);
    if (query != null) {
      return [for (final place in paragraphs.placesOf(query)) place.line];
    }
    return note.isWordAnchored
        ? _punctuationPlaces(note, null)
        : _titledLines(note, _linesWithTitle(note));
  }

  /// הפסקאות שהטקסט של [note] כתוב בהן עם ההקשר שלו: גם פסקה שנערכה במקום אחר.
  Iterable<int> _linesByText(PersonalNote note) {
    final query = noteWordsQuery(note);
    if (query != null) {
      return {
        for (final place in paragraphs.placesOf(query)) place.line,
        ...paragraphs.linesAround(query),
      };
    }
    if (note.isWordAnchored) return _punctuationPlaces(note, null);
    final title = AnchorLetters.ofText(note.displayTitle ?? '');
    return note.lineSpan > 1 || title.length < anchorContextNeeded
        ? const []
        : paragraphs.linesContaining(title.joined);
  }

  // --- הערה על מילים, שנשמרה בלי ראיות ---

  PersonalNote _words(PersonalNote note, int? at) {
    final query = noteWordsQuery(note);
    if (query == null) return _punctuation(note, at);
    final found = paragraphs.placesOf(query).toList();
    final places = [for (final place in found) place.line];
    PersonalNote to(int? line) =>
        line == null ? _missing(note) : _learned(note, line, places);
    // מקום יחיד, ומופע יחיד בו.
    final PersonalNote moved = to(
      found.length == 1 && found.single.single ? found.single.line : null,
    );

    if (at != null && locateNoteWords(note, paragraphs.lines[at]) != null) {
      if (places.contains(at)) return to(at);
      if (places.isNotEmpty) return moved;
      // רק חלק מההקשר כאן, ושורה אחרת מתאימה כמעט כמוה: אולי הפסקה עצמה זזה.
      // מעט אותיות שנשארו בפסקה שנערכה אינן ראיה שזו הפסקה.
      final short =
          query.needle.length + query.contextLength < anchorContextNeeded;
      return short || _fitsElsewhere(query, at)
          ? _missing(note)
          : _at(note, at);
    }

    // המילים אינן בשורה. טקסט שההקשר שלו שלם והמילים נמחקו ממנו הוא המקור,
    // ולא ציטוט שלו במקום אחר.
    final around = paragraphs.linesAround(query).toList();
    if (at != null && around.contains(at)) return _at(note, at);
    if (places.isNotEmpty) return around.isEmpty ? moved : _missing(note);
    if (around.length == 1) return to(around.single);
    if (at != null && anchorSurroundingsIn(paragraphs.letters(at), query)) {
      return _at(note, at);
    }
    return to(_titledPlace(note, query));
  }

  /// בהערה שנשמרה בלי ראיות ועם הקשר קצר: השורה היחידה שפותחת בכותרת שנשמרה,
  /// וכל ההקשר כתוב בה סביב המילים.
  int? _titledPlace(PersonalNote note, AnchorQuery query) {
    final title = AnchorLetters.ofText(note.displayTitle ?? '').joined;
    if (query.before.isEmpty ||
        query.after.isEmpty ||
        title.isEmpty ||
        title == String.fromCharCodes(query.needle)) {
      return null;
    }
    final places = paragraphs
        .linesFitting(query, context: query.contextLength)
        .where((line) => paragraphs.joined(line).startsWith(title))
        .take(2)
        .toList();
    return places.length == 1 ? places.single : null;
  }

  bool _fitsElsewhere(AnchorQuery query, int at) {
    if (query.contextLength < anchorContextNeeded) return false;
    final here = paragraphs.contextIn(at, query) - anchorContextMargin;
    return paragraphs
        .linesFitting(
          query,
          context: here < anchorContextNeeded ? anchorContextNeeded : here,
          except: at,
        )
        .isNotEmpty;
  }

  /// סימן פיסוק מאותר לפי הסימן עצמו וההקשר המלא שלו.
  PersonalNote _punctuation(PersonalNote note, int? at) {
    final places = _punctuationPlaces(note, at);
    final line = at != null && places.contains(at) ? at : places.singleOrNull;
    return line == null ? _missing(note) : _learned(note, line, places);
  }

  List<int> _punctuationPlaces(PersonalNote note, int? at) {
    bool holds(int line) =>
        locateNoteWords(note, paragraphs.lines[line]) != null;
    final around = AnchorQuery(
      before: '',
      text: '${note.anchorPrefix ?? ''} ${note.anchorSuffix ?? ''}',
      after: '',
      atStart: false,
      atEnd: false,
    );
    return around.needle.length < anchorContextNeeded
        ? [if (at != null && holds(at)) at]
        : paragraphs
              .linesContaining(String.fromCharCodes(around.needle))
              .where(holds)
              .toList();
  }

  // --- הערה על שורות, שנשמרה בלי ראיות ---

  /// רק הכותרת, תחילת השורה הראשונה, מזהה את המקום, ומספר השורות הוא מה
  /// שהמשתמש שמר. כשהיא כתובה במקום שנשמר ההערה נשארת בו כולה, כמו בגרסה
  /// ששמרה אותה, גם כשהיא חוזרת בספר: אין סימן שהספר השתנה לפני כן, והסתרה
  /// הייתה מאבדת הערות תקינות. הראיות שנלמדות שם עוקבות אחריה מכאן והלאה.
  PersonalNote _lines(PersonalNote note, int? at) {
    final title = note.displayTitle?.trim() ?? '';
    if (title.isEmpty) return at == null ? _missing(note) : _at(note, at);
    final needle = _titleQuery(title);
    final lines = _linesWithTitle(note);
    final places = _titledLines(note, lines);
    if (at != null) {
      if (isLineTitle(title, paragraphs.lines[at], bookTitle)) {
        return _learned(note, at, places);
      }
      final kept = anchorCandidates(paragraphs.letters(at), needle).isNotEmpty;
      if (kept || _keepsTitle(title, _lineTitle(at))) return _at(note, at);
    }
    if (places.length == 1) return _learned(note, places.single, places);
    // הערה שמילותיה לא אותרו כשנשמרה: הן בתוך השורה, ולא בתחילתה.
    return places.isEmpty &&
            note.lineSpan == 1 &&
            lines.length == 1 &&
            needle.needle.length >= anchorContextNeeded
        ? _learned(note, lines.single, lines)
        : _missing(note);
  }

  static AnchorQuery _titleQuery(String title) => AnchorQuery(
    before: '',
    text: title,
    after: '',
    atStart: true,
    atEnd: true,
  );

  /// השורות שאותיות הכותרת של [note] כתובות בהן, בכל מקום בשורה.
  List<int> _linesWithTitle(PersonalNote note) {
    final needle = _titleQuery(note.displayTitle?.trim() ?? '').needle;
    return needle.isEmpty
        ? const []
        : paragraphs.linesContaining(String.fromCharCodes(needle)).toList();
  }

  /// מתוך [lines], השורות שהכותרת של [note] היא שלהן.
  List<int> _titledLines(PersonalNote note, List<int> lines) => [
    for (final line in lines)
      if (isLineTitle(
        note.displayTitle!.trim(),
        paragraphs.lines[line],
        bookTitle,
      ))
        line,
  ];

  String _lineTitle(int line) => extractDisplayTextFromLine(
    paragraphs.lines[line],
    excludeBookTitle: bookTitle,
  );

  // --- התוצאה ---

  PersonalNote _to(PersonalNote note, int? line) =>
      line == null ? _missing(note) : _at(note, line);

  PersonalNote _at(PersonalNote note, int line) {
    final span = note.lineSpan;
    // טווח שסופו אינו בספר אינו כאן כולו.
    if (line + span > paragraphs.length) return _missing(note);
    final located = note.status == PersonalNoteStatus.located;
    if (located && note.lineNumber == line + 1) return note;
    return note.copyWith(
      status: PersonalNoteStatus.located,
      lineNumber: line + 1,
      endLineNumber: span > 1 ? line + span : null,
      clearEndLineNumber: span == 1,
      lastKnownLineNumber: located ? note.lineNumber : null,
    );
  }

  PersonalNote _missing(PersonalNote note) =>
      note.status == PersonalNoteStatus.missing
      ? note
      : note.copyWith(
          status: PersonalNoteStatus.missing,
          lastKnownLineNumber: note.lineNumber,
          clearLineNumber: true,
        );

  /// [note], שנשמרה בלי ראיות, במקומה ב-[line] עם הראיות שבו. [places] —
  /// השורות שבהן הטקסט שלה. השורה ששמרה הגרסה הקודמת נשארת בראיות.
  PersonalNote _learned(PersonalNote note, int line, List<int> places) {
    final located = _at(note, line);
    if (!located.hasLocation) return located;
    final origin = (note.lineNumber ?? note.lastKnownLineNumber)! - 1;
    return located.copyWith(
      evidence: evidenceFor(located, places: places).learned(
        origin: origin,
        // מטווח נשמרה רק תחילת השורה הראשונה, והאחרות לא נבדקו.
        estimated:
            line != origin ||
            located.lineSpan > 1 ||
            places.any((place) => place != line),
      ),
    );
  }

  /// הראיות להערה הממוקמת [note]. [places] — השורות שבהן אותו טקסט.
  ParagraphEvidence evidenceFor(PersonalNote note, {List<int>? places}) {
    final first = note.lineNumber! - 1;
    final last = note.lastLineNumber! - 1;
    if (note.isWordAnchored) {
      final query = noteWordsQuery(note);
      final others =
          places ??
          (query == null
              ? const <int>[]
              : [for (final place in paragraphs.placesOf(query)) place.line]);
      return paragraphs.evidence(
        first,
        last,
        repeated: others.any((line) => line != first),
        key: _keyOf(note),
      );
    }
    return paragraphs.evidence(first, last, key: _keyOf(note));
  }

  static String _keyOf(PersonalNote note) => paragraphPrint(
    [note.displayTitle, note.anchorText, note.anchorStart].join('|'),
  );
}

/// [title] היא הכותרת שהערה על כל השורה [line] מקבלת.
bool isLineTitle(String title, String line, String bookTitle) =>
    title == extractDisplayTextFromLine(line) ||
    title == extractDisplayTextFromLine(line, excludeBookTitle: bookTitle);

/// רוב מילות הכותרת [title] פותחות עדיין את השורה, לפי הסדר.
bool _keepsTitle(String title, String now) {
  List<String> words(String text) => AnchorLetters.ofText(text).words();
  return ParagraphWords(words(title)).comparedWith(words(now)).kept >= 0.8;
}
