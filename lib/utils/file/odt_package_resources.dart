import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:otzaria/utils/file/document_format.dart';
import 'package:otzaria/utils/file/embedded_media.dart';
import 'package:otzaria/utils/file/odt_style_model.dart';
import 'package:otzaria/utils/file/zip_limits.dart';
import 'package:otzaria/utils/text/inline_style.dart';
import 'package:xml/xml.dart' as xml;

// ── חילוץ ממשאבי החבילה ───────────────────────────────────────────────────

ArchiveFile? odtFileNamed(Archive archive, String name) {
  for (final file in archive) {
    if (file.isFile && file.name == name) return file;
  }
  return null;
}

/// מעביר את `styles.xml` של הארכיון ל-[collect]. קובץ חסר או פגום — וגם
/// כשל באיסוף ממנו — אינו מפיל את הייבוא; הקורא ממשיך בלעדיו.
void _collectGlobalStyles(
  Archive archive,
  void Function(xml.XmlDocument document) collect,
) {
  final globalStyles = odtFileNamed(archive, 'styles.xml');
  if (globalStyles == null) return;
  try {
    collect(
      xml.XmlDocument.parse(
        decodeOdtXml(
          readArchiveEntry(globalStyles, format: DocumentFormat.odt),
        ),
      ),
    );
  } catch (_) {
    // ממשיכים בלי הסגנונות הגלובליים (§45).
  }
}

String decodeOdtXml(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes, allowInvalid: true);
  }
}

/// אוסף את הגדרות הסגנון מ-`content.xml` (automatic-styles) ומ-`styles.xml`
/// (styles + automatic-styles). סגנון מקומי גובר על גלובלי בעל אותו שם.
Map<String, OdtStyle> extractOdtStyles(
  xml.XmlDocument content,
  Archive archive,
) {
  final styles = <String, OdtStyle>{};

  void collect(xml.XmlDocument document) {
    for (final element in document.findAllElements('style:style')) {
      final name = element.getAttribute('style:name');
      if (name == null) continue;
      styles[name] = _parseStyle(element);
    }
  }

  // styles.xml פגום — ממשיכים עם הסגנונות המקומיים בלבד (§45).
  _collectGlobalStyles(archive, collect);
  collect(content);
  return styles;
}

OdtStyle _parseStyle(xml.XmlElement element) {
  final textProperties = element.getElement('style:text-properties');
  final paragraphProperties = element.getElement('style:paragraph-properties');
  final cellProperties = element.getElement('style:table-cell-properties');
  final tableProperties = element.getElement('style:table-properties');
  final graphicProperties = element.getElement('style:graphic-properties');

  final weight = textProperties?.getAttribute('fo:font-weight');
  final style = textProperties?.getAttribute('fo:font-style');
  final underline = textProperties?.getAttribute(
    'style:text-underline-style',
  );
  final underlineType = textProperties?.getAttribute(
    'style:text-underline-type',
  );
  final underlineWidth = textProperties?.getAttribute(
    'style:text-underline-width',
  );
  final underlineColor = textProperties?.getAttribute(
    'style:text-underline-color',
  );
  final strike = textProperties?.getAttribute(
    'style:text-line-through-style',
  );
  final strikeType = textProperties?.getAttribute(
    'style:text-line-through-type',
  );
  final color = textProperties?.getAttribute('fo:color');
  final position = textProperties?.getAttribute('style:text-position');
  final display = textProperties?.getAttribute('text:display');

  // רקע: על טקסט זהו מרקר, ועל תא זהו צבע התא. אותו מאפיין בדיוק, ולכן
  // הוא נקרא משניהם וההקשר בשאילתה הוא שמכריע.
  final background =
      textProperties?.getAttribute('fo:background-color') ??
      cellProperties?.getAttribute('fo:background-color');

  return OdtStyle(
    parent: element.getAttribute('style:parent-style-name'),
    bold: weight == null ? null : (weight == 'bold' || weight == '700'),
    italic: style == null ? null : (style == 'italic' || style == 'oblique'),
    underline: underline == null ? null : underline != 'none',
    underlineKind: underline == null || underline == 'none'
        ? null
        : underlineKindFromName(underline),
    underlineDouble: underlineType == null ? null : underlineType == 'double',
    underlineThick: underlineWidth == null
        ? null
        : (underlineWidth == 'bold' ||
              underlineWidth == 'thick' ||
              underlineWidth.startsWith('bold')),
    underlineColor:
        underlineColor == null || underlineColor.toLowerCase() == 'font-color'
        ? null
        : underlineColor,
    strike: strike == null ? null : strike != 'none',
    strikeDouble: strikeType == null ? null : strikeType == 'double',
    // הצבעים מגיעים מתוך המסמך ונכנסים ל-`style="…"`; סינון כאן חוסם ערך
    // שנועד להיחלץ מהמאפיין ולהזריק תגיות משלו לגוף הספר.
    color: color == null || color.toLowerCase() == '#000000'
        ? null
        : sanitizeCssColor(color),
    background: sanitizeCssColor(background),
    textAlign: paragraphProperties?.getAttribute('fo:text-align'),
    verticalAlign: position == null
        ? null
        : position.startsWith('super')
        ? 'super'
        : position.startsWith('sub')
        ? 'sub'
        : null,
    cellVerticalAlign: cssVerticalAlign(
      cellProperties?.getAttribute('style:vertical-align'),
    ),
    writingMode:
        paragraphProperties?.getAttribute('style:writing-mode') ??
        cellProperties?.getAttribute('style:writing-mode') ??
        tableProperties?.getAttribute('style:writing-mode'),
    outlineLevel: int.tryParse(
      element.getAttribute('style:default-outline-level') ?? '',
    ),
    hidden: display == null ? null : display == 'none',
    stroke: graphicProperties?.getAttribute('draw:stroke'),
    fill: graphicProperties?.getAttribute('draw:fill'),
    fillImageName: graphicProperties?.getAttribute('draw:fill-image-name'),
  );
}

/// בונה מפת שם `draw:fill-image` → נתיב המדיה שלו. זהו הקישור בין מסגרת
/// שממולאת בתמונה לבין הקובץ עצמו — תמונת הרקע של תיבת-טקסט.
Map<String, String> extractOdtFillImages(
  xml.XmlDocument content,
  Archive archive,
) {
  final fills = <String, String>{};

  void collect(xml.XmlDocument document) {
    for (final element in document.findAllElements('draw:fill-image')) {
      final name = element.getAttribute('draw:name');
      final href = element.getAttribute('xlink:href');
      if (name != null && href != null) fills[name] = href;
    }
  }

  // styles.xml פגום — ממשיכים בלי תמונות מילוי.
  _collectGlobalStyles(archive, collect);
  collect(content);
  return fills;
}

/// בונה מפת שם-סגנון-רשימה → (רמה → הגדרה).
Map<String, Map<int, OdtListLevel>> extractOdtListStyles(
  xml.XmlDocument content,
  Archive archive,
) {
  final lists = <String, Map<int, OdtListLevel>>{};

  void collect(xml.XmlDocument document) {
    for (final listStyle in document.findAllElements('text:list-style')) {
      final name = listStyle.getAttribute('style:name');
      if (name == null) continue;
      final levels = <int, OdtListLevel>{};
      for (final level in listStyle.childElements) {
        final rawLevel = level.getAttribute('text:level');
        final index = (int.tryParse(rawLevel ?? '') ?? 1) - 1;
        if (index < 0) continue;
        final isBullet = level.name.qualified == 'text:list-level-style-bullet';
        levels[index] = OdtListLevel(
          numFormat: level.getAttribute('style:num-format') ?? '1',
          prefix: level.getAttribute('style:num-prefix') ?? '',
          suffix: level.getAttribute('style:num-suffix') ?? '',
          startValue:
              int.tryParse(level.getAttribute('text:start-value') ?? '') ?? 1,
          displayLevels:
              int.tryParse(level.getAttribute('text:display-levels') ?? '') ??
              1,
          bulletChar: level.getAttribute('text:bullet-char') ?? '•',
          isBullet:
              isBullet || level.name.qualified == 'text:list-level-style-image',
        );
      }
      lists[name] = levels;
    }
  }

  // סגנונות רשימה גלובליים פגומים — נופלים לתבליט ברירת מחדל.
  _collectGlobalStyles(archive, collect);
  collect(content);
  return lists;
}

/// בונה מפת `text:note-class` → `style:num-format` מתוך
/// `text:notes-configuration` (issue #1239).
///
/// ההגדרה יושבת ב-styles.xml, אך content.xml יכול לדרוס אותה — ולכן
/// הסריקה בשני הקבצים, בסדר הזה.
Map<String, String> extractOdtNoteFormats(
  xml.XmlDocument content,
  Archive archive,
) {
  final formats = <String, String>{};

  void collect(xml.XmlDocument document) {
    for (final config in document.findAllElements(
      'text:notes-configuration',
    )) {
      final noteClass = config.getAttribute('text:note-class');
      final format = config.getAttribute('style:num-format');
      if (noteClass != null && format != null) {
        formats[noteClass] = format;
      }
    }
  }

  // הגדרת הערות גלובלית פגומה — המספור נשאר בספרות.
  _collectGlobalStyles(archive, collect);
  collect(content);
  return formats;
}

/// בונה מפת נתיב-תמונה → data URI. ODF מאחסן את המדיה תחת `Pictures/`.
///
/// תמונה שחורגת מ-[EmbeddedMediaLimits] או שרשומתה פגומה נשארת כתג ריק —
/// תמונה אחת אינה שווה כשל של המסמך כולו.
Map<String, String> extractOdtImages(
  Archive archive, {
  required bool embedImages,
}) {
  final images = <String, String>{};
  var embeddedBytes = 0;
  for (final file in archive) {
    if (!file.isFile) continue;
    // התצוגה המקדימה של החבילה אינה תוכן המסמך, ולכן אין להטמיע אותה —
    // ובעיקר אין לתת לה לאכול מתקרת ההטמעה הכוללת.
    if (file.name.startsWith('Thumbnails/')) continue;
    final mime = imageMimeForPath(file.name);
    if (mime == null) continue;
    if (!embedImages ||
        file.size > EmbeddedMediaLimits.maxImageBytes ||
        embeddedBytes + file.size > EmbeddedMediaLimits.maxTotalImageBytes) {
      images[file.name] = '';
      continue;
    }
    try {
      final content = readArchiveEntry(file, format: DocumentFormat.odt);
      images[file.name] = 'data:$mime;base64,${base64Encode(content)}';
      embeddedBytes += content.length;
    } catch (_) {
      images[file.name] = '';
    }
  }
  return images;
}
