import 'dart:typed_data';

import 'package:otzaria/utils/file/legacy_word_pictures.dart';
import 'package:otzaria/utils/file/legacy_word_properties.dart';
import 'package:otzaria/utils/file/word_number_format.dart';
import 'package:otzaria/utils/text/html_escape.dart';
import 'package:otzaria/utils/text/otzaria_markup.dart';

/// טקסט נקי מרצף תווים: תווי בקרה מושמטים, גבולות פסקה הופכים לרווח,
/// והוראות שדה מושמטות כמו בגוף המסמך.
String legacyWordPlainText(List<int> characters) {
  final buffer = StringBuffer();
  final fields = _FieldState();
  for (final character in characters) {
    if (fields.consume(character)) continue;
    if (_paragraphBoundaries.contains(character) ||
        character == _charLineBreak) {
      fields.reset();
      buffer.write(' ');
    } else if (!fields.inInstruction &&
        (character >= 0x20 || character == 0x09)) {
      buffer.writeCharCode(character);
    }
  }
  return buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// מחסנית השדות הפתוחים (`\13 הוראה \14 תוצאה \15`) — מקור יחיד לגוף
/// המסמך ולטקסט ההערות; בלעדיו `NOTEREF _Ref403498473` זולג לגוף ההערה.
class _FieldState {
  /// `true` = השדה נמצא בחלק ההוראה שלו. שדות מקוננים (`IF { PAGE } = …`)
  /// נפוצים, ודגל בוליאני יחיד נסגר על ה-`\14` הפנימי ומדליף את ההמשך.
  final List<bool> _open = <bool>[];
  int _instructions = 0;

  /// האם הקריאה נמצאת בתוך הוראת שדה — טקסט שאינו חלק מהמסמך הנקרא.
  bool get inInstruction => _instructions > 0;

  /// מעדכן את המחסנית. מחזיר true כש-[character] הוא תו בקרה של שדה.
  bool consume(int character) {
    switch (character) {
      case _charFieldBegin:
        _open.add(true);
        _instructions++;
        return true;
      case _charFieldSeparator:
        if (_open.isNotEmpty && _open.last) {
          _open[_open.length - 1] = false;
          _instructions--;
        }
        return true;
      case _charFieldEnd:
        if (_open.isNotEmpty && _open.removeLast()) _instructions--;
        return true;
    }
    return false;
  }

  /// שדה אינו חוצה גבול פסקה: בלי האיפוס הזה שדה שנפתח ולא נסגר
  /// (קובץ קטוע) בולע את כל שאר המסמך.
  void reset() {
    _open.clear();
    _instructions = 0;
  }
}

/// תווי המסמך וההיסט הפיזי של כל אחד מהם.
class LegacyWordText {
  final List<int> characters;
  final List<int> offsets;
  const LegacyWordText(this.characters, this.offsets);
}

// ── תווי בקרה של Word ─────────────────────────────────────────────────────

/// placeholder של תמונה מוטמעת. התו עצמו אינו טקסט.
const int _charPicture = 0x01;

const int _charParagraphEnd = 0x0D;
const int _charCellEnd = 0x07;
const int _charLineBreak = 0x0B;
const int _charPageBreak = 0x0C;
const int _charFieldBegin = 0x13;
const int _charFieldSeparator = 0x14;
const int _charFieldEnd = 0x15;
const int _charNonBreakingHyphen = 0x1E;
const int _charOptionalHyphen = 0x1F;
const int _charNonBreakingSpace = 0xA0;

const Set<int> _paragraphBoundaries = {
  _charParagraphEnd,
  _charCellEnd,
  _charPageBreak,
};

/// מרכיב פסקאות מזרם התווים, ומחיל עליהן את שכבת המאפיינים.
///
/// שדות (`\13 הוראה \14 תוצאה \15`) מטופלים כמו ב-Word: ההוראה מושמטת
/// והתוצאה נשמרת — אחרת מחרוזות כמו `HYPERLINK "http://…"` היו מופיעות
/// בגוף הספר.
List<String> buildLegacyWordParagraphs(
  LegacyWordText text,
  LegacyWordProperties properties,
  Map<int, String> footnotes,
  Uint8List? dataStream, {
  required bool embedImages,
  required String footnoteNumFmt,
}) {
  final characters = text.characters;
  final offsets = text.offsets;
  final paragraphs = <String>[];
  var footnoteNumber = 1;

  // ה-HTML של הפסקה הנוכחית, ולצדו טקסט גולמי שטרם עבר escape. ההפרדה
  // מאפשרת לכתוב תגיות (`<br>`) בלי שה-escape יהפוך אותן ל-entity, ובלי
  // placeholder טקסטואלי שתוכן המסמך היה יכול להתנגש בו.
  final html = StringBuffer();
  final raw = StringBuffer();

  // ה-run הנצבר: העיצוב שתחתיו נכתב הטקסט. בלי הצבירה כל תו היה מקבל עותק
  // מלא של התגיות, וההדגשה בחיפוש — שמחפשת רצף — הייתה נשברת.
  var runProperties = LegacyCharacterProperties.plain;

  // תאי השורה הנוכחית ושורות הטבלה שטרם נסגרה.
  final rowCells = <String>[];
  final tableRows = <String>[];

  final fields = _FieldState();

  void flushText() {
    if (raw.isEmpty) return;
    final escaped = escapeHtmlText(raw.toString());
    raw.clear();
    // טקסט מוסתר (`sprmCFVanish`) קיים במסמך ואינו אמור להיראות — הצגתו
    // מזהמת את גוף הספר בהערות עבודה ובאינדקסים פנימיים.
    if (runProperties.hidden) return;
    html.write(
      runProperties.isPlain
          ? escaped
          : '${runProperties.openTags}$escaped${runProperties.closeTags}',
    );
  }

  /// מחליף את עיצוב ה-run הנוכחי, אחרי פריקת מה שנצבר תחת הקודם.
  void useProperties(LegacyCharacterProperties next) {
    if (next == runProperties) return;
    flushText();
    runProperties = next;
  }

  void flushTable() {
    if (tableRows.isEmpty) return;
    paragraphs.add('${otzariaTableOpen()}${tableRows.join()}</table>');
    tableRows.clear();
  }

  /// סוגר את הפסקה הנוכחית. [properties] קובעות אם היא כותרת, תא בטבלה או
  /// פסקה ממורכזת.
  void endParagraph(LegacyParagraphProperties paragraph) {
    flushText();
    final body = html.toString().trim();
    html.clear();

    if (paragraph.inTable) {
      rowCells.add(body);
      return;
    }
    flushTable();
    if (body.replaceAll('<br>', '').trim().isEmpty) return;

    final level = paragraph.headingLevel;
    if (level != null) {
      paragraphs.add('<h$level>$body</h$level>');
      return;
    }
    paragraphs.add(
      paragraph.textAlign == null
          ? body
          : '<div style="text-align: ${paragraph.textAlign};">$body</div>',
    );
  }

  void endRow() {
    if (rowCells.isEmpty) return;
    final cells = rowCells
        .map((cell) => '<td style="$otzariaTableCellStyle">$cell</td>')
        .join();
    tableRows.add('<tr>$cells</tr>');
    rowCells.clear();
  }

  for (var index = 0; index < characters.length; index++) {
    final character = characters[index];
    final fc = index < offsets.length ? offsets[index] : -1;

    // האינדקס הוא ה-CP עצמו — הקריאה מתחילה ב-CP 0 ורצה לפי הסדר הלוגי.
    // הסימן עצמו הוא תו בקרה (0x02) ולכן לא היה מגיע לפלט בלעדי המפה.
    final footnote = footnotes[index];
    if (footnote != null) {
      flushText();
      // סימון ריק (`numFmt` שמבטל מספור) היה מנתק את גוף ההערה
      // מהעוגן שלו בשכבת התצוגה, ולכן חוזר לספרות.
      final number = footnoteNumber++;
      final label = formatWordNumber(number, footnoteNumFmt);
      html.write(
        otzariaFootnote(
          label.isEmpty ? '$number' : label,
          escapeHtmlText(footnote),
        ),
      );
    }

    if (fields.consume(character)) continue;
    if (_paragraphBoundaries.contains(character)) {
      fields.reset();
    } else if (fields.inInstruction) {
      continue;
    }

    switch (character) {
      case _charParagraphEnd:
      case _charPageBreak:
        endParagraph(properties.paragraphAt(fc));
      case _charCellEnd:
        // אותו תו מסיים תא ומסיים שורה; ה-PAPX הוא שמבדיל (`sprmPFTtp`).
        final paragraph = properties.paragraphAt(fc);
        endParagraph(paragraph);
        if (paragraph.isRowEnd || !paragraph.inTable) endRow();
      case _charLineBreak:
        flushText();
        html.write('<br>');
      case _charNonBreakingHyphen:
        raw.write('-');
      case _charOptionalHyphen:
        break; // מקף אופציונלי — ללא ייצוג
      case _charPicture:
        // התמונה עצמה יושבת בזרם `Data`; ה-CHPX של התו הזה מצביע אליה.
        final offset = properties.characterAt(fc).pictureOffset;
        final tag = offset == null || dataStream == null
            ? null
            : legacyWordPictureTag(
                dataStream,
                offset,
                embedImages: embedImages,
              );
        if (tag != null) {
          flushText();
          html.write(tag);
        }
      case _charNonBreakingSpace:
        raw.write(' ');
      default:
        // תווי בקרה נותרים (תמונות, אובייקטים, סימוני הערה) אינם טקסט.
        if (character >= 0x20 || character == 0x09) {
          useProperties(properties.characterAt(fc));
          raw.writeCharCode(character);
        }
    }
  }
  endParagraph(LegacyParagraphProperties.none);
  endRow();
  flushTable();

  return paragraphs;
}
