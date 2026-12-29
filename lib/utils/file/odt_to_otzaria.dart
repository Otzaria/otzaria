import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:otzaria/utils/file/document_conversion_exceptions.dart';
import 'package:otzaria/utils/file/document_format.dart';
import 'package:otzaria/utils/file/zip_limits.dart';
import 'package:otzaria/utils/file/odt_package_resources.dart';
import 'package:otzaria/utils/file/odt_style_model.dart';
import 'package:otzaria/utils/text/html_escape.dart';
import 'package:otzaria/utils/text/otzaria_markup.dart';
import 'package:xml/xml.dart' as xml;

/// גרסת ממיר ה-ODT. **חובה להעלות בכל שינוי שמשפיע על הפלט** — הגרסה היא
/// חלק ממפתח-התוקף של המטמון, והעלאתה מפסלת רשומות ישנות וגורמת להמרה מחדש.
/// v2: `fo:color`/`xlink:href` עוברים escape כערכי מאפיין; content.xml פגום
/// זורק חריגה במקום להחזיר כותרת בלבד.
/// v3: טקסט מוסתר (`text:display="none"`) מדולג, וריאנטי קו תחתי וקו חוצה
/// כפול, מרקר (`fo:background-color`), יישור לוגי (`start`/`end`) לפי
/// `style:writing-mode`, ומאפייני טבלה (שורת כותרת, רקע תא, יישור אנכי, RTL).
/// v4: `text:s`/`text:tab` נושאים את עיצוב ה-run (הקו התחתי נקטע בין המילים),
/// spans סמוכים בעלי אותו סגנון ממוזגים, ויישור לוגי בפסקה RTL מדולג.
/// v5: `draw:image` עצמאי נפתר גם כשנתיבו יחסי (`./Pictures/…`), והתצוגה
/// המקדימה של החבילה (`Thumbnails/`) אינה נספרת בתקרת ההטמעה.
/// v6: חבילה בלי `office:text` זורקת חריגה, `draw:frame` ברמת הבלוק אינו
/// נמחק, `text:list-header` אינו ממוספר, צבעים מסוננים וכותרת עוברת trim.
/// v9: נרמול רווחי XML מילוליים במאפיינים, כולל יעדי קישורים.
const int kOdtConverterVersion = 9;

/// רווח קשיח. `text:s` ו-`text:tab` מייצגים רווחים שהמסמך דורש שיישמרו,
/// ורווח רגיל היה נבלע ברינדור ה-HTML.
const String _nbsp = ' ';

/// ממיר מסמך OpenDocument Text לטקסט של אוצריא.
///
/// הפלט מקיים את אותו חוזה markup של ממיר ה-Word (§24): כותרות `<h1>`–`<h6>`,
/// `<b>`/`<i>`/`<u>`/`<s>`, טבלאות, `<img>` עם data URI, והערות שוליים בתבנית
/// `<sup class="footnote-marker">N</sup><i class="footnote">…</i>`. כך תוכן
/// העניינים, החיפוש והאינדוקס עובדים על ODT בלי שום ידע על הפורמט.
///
/// [embedImages] כבוי משאיר את תגי ה-`<img>` עם `src` ריק — מבנה השורות נשמר
/// (ראו `docx_to_otzaria.dart` להסבר מדוע זה קריטי לאינדקסי ה-TOC).
String odtToText(Uint8List bytes, String title, {bool embedImages = true}) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (e) {
    throw CorruptedDocumentException(format: DocumentFormat.odt, cause: e);
  }
  // מפענח ה-ZIP סובלני ומחזיר ארכיון ריק על קלט שאינו ZIP כלל. בלי הבדיקה
  // הזו קובץ פגום היה נפתח כספר ריק במקום לדווח על שגיאה.
  if (archive.isEmpty) {
    throw CorruptedDocumentException(
      format: DocumentFormat.odt,
      cause: 'החבילה אינה ארכיון ZIP תקין',
    );
  }
  assertSafeArchive(archive, format: DocumentFormat.odt);

  // ODF מוצפן שומר את מבנה ה-ZIP ומצפין את הרשומות; בלי הבדיקה content.xml
  // המוצפן נדחה כ-XML פגום, ודיווח הכשל מטעה.
  // בלי הקידומת: מניפסט עם namespace ברירת-מחדל כותב `<encryption-data/>`.
  final manifest = odtFileNamed(archive, 'META-INF/manifest.xml');
  if (manifest != null &&
      decodeOdtXml(
        readArchiveEntry(manifest, format: DocumentFormat.odt),
      ).contains('encryption-data')) {
    throw EncryptedDocumentException(
      format: DocumentFormat.odt,
      cause: 'החבילה מוגנת בסיסמה',
    );
  }

  final content = odtFileNamed(archive, 'content.xml');
  if (content == null) {
    throw CorruptedDocumentException(
      format: DocumentFormat.odt,
      cause: 'אין content.xml בחבילה',
    );
  }

  // פלט "כותרת בלבד" נראה כמו ספר תקין וריק: הוא נשמר במטמון, מאונדקס,
  // ומסמן כל הערה אישית שמעבר לשורה 1 כחסרה — לצמיתות.
  final xml.XmlDocument document;
  try {
    document = xml.XmlDocument.parse(
      decodeOdtXml(readArchiveEntry(content, format: DocumentFormat.odt)),
    );
  } catch (e) {
    if (e is DocumentConversionException) rethrow;
    throw CorruptedDocumentException(
      format: DocumentFormat.odt,
      cause: 'content.xml אינו XML תקין: $e',
    );
  }

  final output = <String>[
    otzariaInlineText('<h1>${escapeHtmlText(title)}</h1>'),
  ];

  final ctx = OdtContext(
    styles: extractOdtStyles(document, archive),
    lists: extractOdtListStyles(document, archive),
    images: extractOdtImages(archive, embedImages: embedImages),
    fillImages: extractOdtFillImages(document, archive),
    noteFormats: extractOdtNoteFormats(document, archive),
  );

  // חבילה שאין בה `office:text` אינה מסמך טקסט — .ods ששמו שונה, או
  // content.xml קטוע. פלט "כותרת בלבד" היה נראה כספר תקין וריק, נשמר
  // במטמון, מאונדקס, ומסמן כל הערה אישית מעבר לשורה 1 כחסרה. מסמך **ריק
  // אך תקין** ממשיך להחזיר כותרת בלבד — `office:text` קיים ובלי ילדים.
  final text = document.rootElement
      .getElement('office:body')
      ?.getElement('office:text');
  if (text == null) {
    throw CorruptedDocumentException(
      format: DocumentFormat.odt,
      cause: 'אין office:text ב-content.xml',
    );
  }
  _processBlocks(text.childElements, ctx, output);

  return output.join('\n');
}

// ── עיבוד הגוף ────────────────────────────────────────────────────────────

/// תקרת עומק לקינון XML. מסמך אמיתי רחוק מכאן; `content.xml` עם אלפי
/// אלמנטים מקוננים הקריס את המחסנית לפני שהיא נקבעה.
const int _maxNestingDepth = 100;

/// מעל התקרה מפסיקים לרדת אך **שומרים את הטקסט**: `return` שקט היה מייצר
/// פלט "כותרת בלבד" — בדיוק אובדן הנתונים שההגנה נועדה למנוע.
void _emitDeepText(Iterable<xml.XmlElement> children, List<String> output) {
  for (final element in children) {
    final text = escapeHtmlText(element.innerText).trim();
    if (text.isNotEmpty) output.add(text);
  }
}

/// [listLevel] הוא `null` מחוץ לרשימה — כך רשימה מקוננת (שיושבת בתוך
/// `text:list-item`) יודעת שעליה להעמיק רמה, ופסקה בתוך פריט מקבלת תווית
/// גם כשלרשימה אין שם סגנון.
void _processBlocks(
  Iterable<xml.XmlElement> children,
  OdtContext ctx,
  List<String> output, {
  int? listLevel,
  String? listStyleName,
  int depth = 0,
}) {
  if (depth > _maxNestingDepth) {
    _emitDeepText(children, output);
    return;
  }
  for (final element in children) {
    switch (element.name.qualified) {
      case 'text:h':
        _processHeading(element, ctx, output, depth: depth);
      case 'text:p':
        _processParagraph(
          element,
          ctx,
          output,
          listLevel: listLevel,
          listStyleName: listStyleName,
          depth: depth,
        );
      case 'text:list':
        _processList(
          element,
          ctx,
          output,
          level: listLevel == null ? 0 : listLevel + 1,
          depth: depth + 1,
        );
      case 'table:table':
        final html = _buildTableHtml(element, ctx, depth: depth + 1);
        if (html != null) output.add(html);
      // מסגרת צפה מותרת גם כילד ישיר של `office:text`, ולא רק בתוך פסקה.
      // בלי הענף הזה תוכן תיבות-הטקסט ברמת הבלוק נמחק בשקט.
      case 'draw:frame':
      case 'draw:image':
        final media = _renderImage(element, ctx, depth: depth + 1);
        if (media.isNotEmpty) output.add(media);
      // מכולות שקופות: מדלגים על העטיפה וממשיכים בילדים כדי לא לאבד תוכן.
      case 'text:section':
      case 'office:text':
      case 'text:index-body':
      case 'text:table-of-content':
        _processBlocks(element.childElements, ctx, output, depth: depth + 1);
    }
  }
}

void _processHeading(
  xml.XmlElement element,
  OdtContext ctx,
  List<String> output, {
  int depth = 0,
}) {
  final text = _renderInline(element, ctx, depth: depth);
  if (text.trim().isEmpty) return;
  final styleName = element.getAttribute('text:style-name');
  final level =
      int.tryParse(element.getAttribute('text:outline-level') ?? '')?.clamp(
        1,
        6,
      ) ??
      ctx.headingLevelFor(styleName) ??
      1;
  output.add('<h$level>${text.trim()}</h$level>');
}

void _processParagraph(
  xml.XmlElement element,
  OdtContext ctx,
  List<String> output, {
  int? listLevel,
  String? listStyleName,
  int depth = 0,
}) {
  var text = _renderInline(element, ctx, depth: depth);
  if (text.trim().isEmpty) return;

  final styleName = element.getAttribute('text:style-name');

  // פסקה שסגנונה כותרת — גם כשהיא `text:p` ולא `text:h` (מסמכים שהומרו).
  final level = ctx.headingLevelFor(styleName);
  if (level != null && listLevel == null) {
    output.add('<h$level>${text.trim()}</h$level>');
    return;
  }

  if (listLevel != null) {
    final label = ctx.listLabel(listStyleName, listLevel);
    final indent = _nbsp * 4 * listLevel;
    text = '$indent$label $text';
  }

  final align = ctx.textAlignFor(styleName);
  if (align != null) {
    text = '<div style="text-align: $align;">$text</div>';
  }

  output.add(text);
}

void _processList(
  xml.XmlElement element,
  OdtContext ctx,
  List<String> output, {
  required int level,
  int depth = 0,
}) {
  if (depth > _maxNestingDepth) {
    _emitDeepText(element.childElements, output);
    return;
  }
  final styleName =
      element.getAttribute('text:style-name') ?? _inheritedListStyle(element);
  if (level == 0) ctx.resetList(styleName);

  for (final item in element.childElements) {
    switch (item.name.qualified) {
      case 'text:list-item':
        _processBlocks(
          item.childElements,
          ctx,
          output,
          listLevel: level,
          listStyleName: styleName,
          depth: depth + 1,
        );
      // כותרת רשימה היא פסקת מבוא ואינה פריט ממוספר; מספורה הסיטה את כל
      // הרשימה שאחריה ב-1.
      case 'text:list-header':
        _processBlocks(item.childElements, ctx, output, depth: depth + 1);
      case 'text:list':
        _processList(item, ctx, output, level: level + 1, depth: depth + 1);
    }
  }
}

/// רשימה מקוננת אינה חוזרת על שם הסגנון; מטפסים להורה הקרוב שמגדיר אותו.
String? _inheritedListStyle(xml.XmlElement element) {
  xml.XmlNode? node = element.parent;
  while (node is xml.XmlElement) {
    if (node.name.qualified == 'text:list') {
      final name = node.getAttribute('text:style-name');
      if (name != null) return name;
    }
    node = node.parent;
  }
  return null;
}

/// מקטע טקסט מעוצב אחד. [raw] מסמן תוכן מוכן (תמונה, הערה) שאין לעטוף.
class _Segment {
  const _Segment(this.open, this.close, this.text) : raw = false;
  const _Segment.raw(this.text) : open = '', close = '', raw = true;

  final String open;
  final String close;
  final String text;
  final bool raw;
}

/// מרנדר את תוכן הפסקה/הכותרת ל-HTML inline.
String _renderInline(
  xml.XmlElement element,
  OdtContext ctx, {
  OdtFormatting? inherited,
  int depth = 0,
}) {
  final segments = <_Segment>[];
  _collectInline(element, ctx, segments, inherited: inherited, depth: depth);
  return _joinSegments(segments);
}

/// מחבר מקטעים, וממזג רצף בעל אותה עטיפה לתג אחד.
///
/// המיזוג אינו קוסמטי: ODF מפצל משפט לכמה `text:span` בעלי אותו סגנון,
/// ובלעדיו הקו התחתי **נקטע בין המילים** וההדגשה בחיפוש נשברת.
String _joinSegments(List<_Segment> segments) {
  final buffer = StringBuffer();
  var i = 0;
  while (i < segments.length) {
    final segment = segments[i];
    if (segment.raw) {
      buffer.write(segment.text);
      i++;
      continue;
    }
    buffer.write(segment.open);
    buffer.write(segment.text);
    var j = i + 1;
    while (j < segments.length &&
        !segments[j].raw &&
        segments[j].open == segment.open) {
      buffer.write(segments[j].text);
      j++;
    }
    buffer.write(segment.close);
    i = j;
  }
  return buffer.toString();
}

void _collectInline(
  xml.XmlElement element,
  OdtContext ctx,
  List<_Segment> segments, {
  OdtFormatting? inherited,
  int depth = 0,
}) {
  final formatting =
      inherited ?? ctx.formattingFor(element.getAttribute('text:style-name'));

  void addText(String text) {
    if (text.isEmpty || formatting.hidden) return;
    if (formatting.isPlain) {
      segments.add(_Segment('', '', text));
      return;
    }
    final tags = formatting.tags;
    segments.add(_Segment(tags.open, tags.close, text));
  }

  // מעל התקרה מפסיקים לרדת אך שומרים את הטקסט — עומק אינו סיבה לאבד תוכן.
  if (depth > _maxNestingDepth) {
    addText(escapeHtmlText(element.innerText));
    return;
  }

  for (final node in element.children) {
    if (node is xml.XmlText || node is xml.XmlCDATA) {
      addText(escapeHtmlText(otzariaInlineText(node.value ?? '')));
      continue;
    }
    if (node is! xml.XmlElement) continue;

    switch (node.name.qualified) {
      case 'text:span':
        _collectInline(
          node,
          ctx,
          segments,
          inherited: _merge(
            formatting,
            ctx.formattingFor(node.getAttribute('text:style-name')),
          ),
          depth: depth + 1,
        );
      case 'text:a':
        final href = node.getAttribute('xlink:href');
        final inner = _renderInline(
          node,
          ctx,
          inherited: formatting,
          depth: depth + 1,
        );
        final safeHref = href == null
            ? null
            : safeLinkTarget(href, allowBookLinks: true);
        segments.add(
          _Segment.raw(
            safeHref == null
                ? inner
                : '<a href="${escapeHtmlAttribute(safeHref)}">$inner</a>',
          ),
        );
      // רווח וטאב נושאים את עיצוב ה-run שהם יושבים בו; פליטתם חשופה קטעה
      // את הקו התחתי בדיוק בין המילים.
      case 'text:s':
        final count = int.tryParse(node.getAttribute('text:c') ?? '') ?? 1;
        addText(_nbsp * count);
      case 'text:tab':
        addText(_nbsp * 4);
      case 'text:line-break':
        segments.add(const _Segment.raw('<br>'));
      case 'text:note':
        segments.add(_Segment.raw(_renderNote(node, ctx, depth: depth + 1)));
      case 'draw:frame':
      case 'draw:image':
        segments.add(_Segment.raw(_renderImage(node, ctx, depth: depth + 1)));
      case 'text:bookmark':
      case 'text:bookmark-start':
      case 'text:bookmark-end':
      case 'text:soft-page-break':
      case 'text:sequence-decl':
      case 'office:annotation':
        break; // ללא ייצוג חזותי
      default:
        // אלמנט לא מוכר (שדות, סימוני שינוי): שומרים את הטקסט שבתוכו.
        _collectInline(
          node,
          ctx,
          segments,
          inherited: formatting,
          depth: depth + 1,
        );
    }
  }
}

/// הערת שוליים/סיום — אותה תבנית כמו בממיר Word, כדי ששכבת התצוגה תזהה
/// אותה בלי לדעת מאיזה פורמט הגיעה.
String _renderNote(xml.XmlElement note, OdtContext ctx, {int depth = 0}) {
  final body = note.getElement('text:note-body');
  if (body == null) return '';
  final parts = <String>[];
  for (final child in body.childElements) {
    final rendered = _renderInline(child, ctx, depth: depth + 1);
    if (rendered.trim().isNotEmpty) parts.add(rendered.trim());
  }
  if (parts.isEmpty) return '';
  return otzariaFootnote(
    ctx.nextNoteMarker(note.getAttribute('text:note-class')),
    parts.join(' '),
  );
}

/// מרנדר `draw:frame`. מסגרת היא מכולה כללית: היא עוטפת תמונה, אך גם
/// **תיבת-טקסט** — ומסמכים שהומרו מ-Word בנויים כמעט כולם מתיבות כאלה.
/// החזרת מחרוזת ריקה עליהן מחקה את רוב תוכן המסמך.
String _renderImage(xml.XmlElement element, OdtContext ctx, {int depth = 0}) {
  final images = [
    if (element.name.qualified == 'draw:image') element,
    ...element.descendantElements.where(
      (e) => e.name.qualified == 'draw:image',
    ),
  ];
  for (final image in images) {
    final uri = ctx.imageFor(image.getAttribute('xlink:href'));
    if (uri != null) return otzariaImage(uri);
  }

  final textBox = element.getElement('draw:text-box');
  if (textBox == null) return '';
  final lines = <String>[];
  _processBlocks(textBox.childElements, ctx, lines, depth: depth + 1);
  if (lines.isEmpty) return '';
  final body = lines.join('<br>');

  // רק מסגרת שמציירת גבול נעטפת: מסמך שהומר מ-Word בנוי כמעט כולו ממסגרות
  // פריסה בלתי-נראות, ועטיפתן הייתה מציירת מאות תיבות מדומות.
  final frameStyle = ctx.frameStyleFor(element.getAttribute('draw:style-name'));
  if (!frameStyle.hasBorder && frameStyle.backgroundImage == null) return body;

  final background = frameStyle.backgroundImage;
  final backgroundCss = background == null
      ? ''
      : 'background-image: url($background); background-size: contain; '
            'background-repeat: no-repeat; background-position: center; ';
  return '<div style="${backgroundCss}border: 1px solid #999; '
      'padding: 8px; margin: 4px 0;">$body</div>';
}

OdtFormatting _merge(OdtFormatting parent, OdtFormatting child) {
  final merged = parent.clone();
  if (child.bold) merged.bold = true;
  if (child.italic) merged.italic = true;
  if (child.underline) {
    merged.underline = true;
    merged.underlineKind = child.underlineKind;
    merged.underlineDouble = child.underlineDouble;
    merged.underlineThick = child.underlineThick;
    if (child.underlineColor != null) {
      merged.underlineColor = child.underlineColor;
    }
  }
  if (child.strike) {
    merged.strike = true;
    merged.strikeDouble = child.strikeDouble;
  }
  if (child.hidden) merged.hidden = true;
  if (child.color != null) merged.color = child.color;
  if (child.background != null) merged.background = child.background;
  if (child.verticalAlign != null) merged.verticalAlign = child.verticalAlign;
  return merged;
}

// ── טבלאות ────────────────────────────────────────────────────────────────

String? _buildTableHtml(
  xml.XmlElement table,
  OdtContext ctx, {
  int depth = 0,
}) {
  // מעל התקרה הטבלה מוצגת כטקסט רץ — עדיף על אובדן התוכן שבתאים.
  if (depth > _maxNestingDepth) {
    final text = escapeHtmlText(table.innerText).trim();
    return text.isEmpty ? null : text;
  }
  final rows = <String>[];
  for (final (row, isHeader) in _tableRows(table)) {
    final tag = isHeader ? 'th' : 'td';
    final cells = <String>[];
    for (final cell in row.childElements) {
      if (cell.name.qualified == 'table:covered-table-cell') continue;
      if (cell.name.qualified != 'table:table-cell') continue;

      final inner = <String>[];
      _processBlocks(cell.childElements, ctx, inner, depth: depth + 1);
      final span =
          int.tryParse(
            cell.getAttribute('table:number-columns-spanned') ?? '',
          ) ??
          1;
      final rowSpan =
          int.tryParse(cell.getAttribute('table:number-rows-spanned') ?? '') ??
          1;

      final cellStyle = cell.getAttribute('table:style-name');
      final styles = <String>[otzariaTableCellStyle];
      final background = ctx.cellBackgroundFor(cellStyle);
      if (background != null) {
        styles.add('background-color: $background');
      }
      final vAlign = ctx.cellVerticalAlignFor(cellStyle);
      if (vAlign != null) styles.add('vertical-align: $vAlign');

      final attributes = StringBuffer('<$tag style="${styles.join('; ')}"');
      if (span > 1) attributes.write(' colspan="$span"');
      if (rowSpan > 1) attributes.write(' rowspan="$rowSpan"');
      attributes.write('>');
      cells.add('$attributes${inner.join('<br>')}</$tag>');
    }
    if (cells.isNotEmpty) rows.add('<tr>${cells.join()}</tr>');
  }
  if (rows.isEmpty) return null;
  final isRtl = ctx.isRtlFor(table.getAttribute('table:style-name'));
  return '${otzariaTableOpen(attributes: isRtl ? ' dir="rtl"' : '')}'
      '${rows.join()}</table>';
}

/// שורות הטבלה, עם סימון האם השורה יושבת ב-`table:table-header-rows`.
Iterable<(xml.XmlElement, bool)> _tableRows(
  xml.XmlElement table, {
  bool inHeader = false,
}) sync* {
  for (final child in table.childElements) {
    switch (child.name.qualified) {
      case 'table:table-row':
        yield (child, inHeader);
      case 'table:table-header-rows':
        yield* _tableRows(child, inHeader: true);
      case 'table:table-row-group':
        yield* _tableRows(child, inHeader: inHeader);
    }
  }
}
