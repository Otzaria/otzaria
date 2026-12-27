part of 'docx_to_otzaria.dart';

/// מעבד פסקה בודדת ומוסיף אותה ל-[output] (אם אינה ריקה).
/// מטפל בכותרות (לפי שם הסגנון/outlineLvl) וברשימות (קידומת תבליט).
void _processParagraph(
  xml.XmlElement paragraph,
  _DocxContext ctx,
  List<String> output,
) {
  var text = _renderParagraphInline(paragraph, ctx);
  if (text.trim().isEmpty) return;

  final pPr = paragraph.getElement('w:pPr');

  // כותרת: `outlineLvl` על הפסקה עצמה הוא עיצוב ישיר וגובר על הסגנון (כולל
  // 9 = "Body Text" שמבטל כותרת). בהיעדרו — שם הסגנון, ואז הגדרת הסגנון
  // ב-styles.xml (styleId מספרי / ירושת basedOn).
  final styleVal = pPr?.getElement('w:pStyle')?.getAttribute('w:val');
  final outlineVal = pPr?.getElement('w:outlineLvl')?.getAttribute('w:val');
  final level = _hasOutlineValue(outlineVal)
      ? _headingLevelFromOutline(outlineVal)
      : _headingLevelFromStyleName(styleVal) ??
            (styleVal != null ? ctx.headingStyles[styleVal] : null);
  final bookmarks = _referencedBookmarksIn(paragraph, ctx);

  if (level != null) {
    // trim: תווית תוכן העניינים נגזרת מטקסט הכותרת, ורווח מוביל/עוקב
    // (`xml:space="preserve"`) היה מייצר ערך TOC שונה לאותה כותרת בדיוק.
    final firstBookmark = bookmarks.isEmpty ? null : bookmarks.first;
    final id = firstBookmark == null
        ? ''
        : ' id="${escapeHtmlAttribute(firstBookmark)}"';
    output.add(
      '<h$level$id>${_bookmarkAnchors(bookmarks.skip(1))}${text.trim()}</h$level>',
    );
    return;
  }

  // רשימה: קידומת תבליט עם הזחה לפי רמת הקינון — לא `<ul>` (שנשבר בין שורות).
  // `w:numPr` ב-OOXML; `w:listPr` ב-WordML 2003, שם המזהה הוא `w:ilfo`
  // ו-Word אף כותב שם את התווית המחושבת עצמה ב-`wx:t`.
  final numPr = pPr?.getElement('w:numPr') ?? pPr?.getElement('w:listPr');
  if (numPr != null) {
    final numId =
        numPr.getElement('w:numId')?.getAttribute('w:val') ??
        numPr.getElement('w:ilfo')?.getAttribute('w:val');
    final ilvl =
        int.tryParse(numPr.getElement('w:ilvl')?.getAttribute('w:val') ?? '') ??
        0;
    // תווית שהמסמך עצמו חישב אמינה מכל שחזור שלנו מהגדרת הרשימה.
    final rendered = numPr.getElement('wx:t')?.getAttribute('wx:val')?.trim();
    final label = (rendered != null && rendered.isNotEmpty)
        ? escapeHtmlText(rendered)
        : ctx.listLabel(numId, ilvl);
    final indent = '    ' * ilvl;
    text = '$indent$label $text';
  }

  // יישור מפורש (`w:jc`). `both` נופל לברירת המחדל של אוצריא ואינו נעטף.
  // חל רק על פסקת גוף: כותרות כבר חזרו ב-return למעלה, כדי לא לעטוף `<h>`
  // ב-`<div>` (מה שהיה שובר את זיהוי הכותרות ב-TocParser).
  final align = _alignmentFromJc(
    pPr?.getElement('w:jc')?.getAttribute('w:val'),
    isRtl: _isOnOff(pPr?.getElement('w:bidi')),
  );
  if (align != null) {
    text = '<div style="text-align: $align;">$text</div>';
  }

  if (bookmarks.isNotEmpty) text = '${_bookmarkAnchors(bookmarks)}$text';

  output.add(text);
}

/// ממיר `w:jc` ליישור CSS, או `null` כשאין יישור מפורש.
///
/// `start`/`end` הם יישור *לוגי* התלוי בכיוון הפסקה (`w:bidi`). Word 2013
/// ואילך כותב אותם במקום `left`/`right`, ולכן התעלמות מהם השאירה מסמכים
/// שלמים בלי שום יישור. בפסקה שכיוונה RTL הם **מדולגים**: מפיקי המסמכים
/// חלוקים בפירושם, והכרעה שגויה מיישרת קטע עברי שלם לצד ההפוך.
String? _alignmentFromJc(String? jc, {required bool isRtl}) => switch (jc) {
  'center' => 'center',
  'right' => 'right',
  'left' => 'left',
  'start' => isRtl ? null : 'left',
  'end' => isRtl ? null : 'right',
  _ => null,
};

/// מספר עמודות ה-grid שתא תופס (`w:gridSpan`, ברירת מחדל 1).
int _gridSpanOf(xml.XmlElement cell) {
  final v = cell
      .getElement('w:tcPr')
      ?.getElement('w:gridSpan')
      ?.getAttribute('w:val');
  return (v != null ? int.tryParse(v) : null) ?? 1;
}

/// אלמנט המיזוג האנכי של התא. WordML 2003 כותב `w:vmerge` באות קטנה,
/// ולכן החיפוש הוא לפי שם מקומי ללא תלות ברישיות.
xml.XmlElement? _vMergeOf(xml.XmlElement cell) {
  final tcPr = cell.getElement('w:tcPr');
  if (tcPr == null) return null;
  for (final child in tcPr.childElements) {
    if (child.name.local.toLowerCase() == 'vmerge') return child;
  }
  return null;
}

/// האם התא הוא המשך מיזוג אנכי (`w:vMerge` ללא `restart`) — כלומר ממוזג
/// עם התא שמעליו ואין לפלוט עבורו `<td>`.
bool _isVMergeContinue(xml.XmlElement cell) {
  final vm = _vMergeOf(cell);
  return vm != null && vm.getAttribute('w:val') != 'restart';
}

/// האם באותה עמדת grid יש מעל [row] תא שפותח את המיזוג ויבלע את ההמשך.
///
/// מטפסים מעל שרשרת תאי-ההמשך; התא הראשון שאינו המשך חייב להצהיר
/// `w:vMerge w:val="restart"`. תא רגיל אינו בולע דבר (ה-rowspan נספר רק
/// מ-`restart`), ולכן דילוג על ההמשך היה מוחק את תוכנו.
bool _hasVMergeStartAbove(List<xml.XmlElement> rows, int row, int gridPos) {
  for (var above = row - 1; above >= 0; above--) {
    final cell = _cellAtGridPos(rows[above], gridPos);
    if (cell == null) return false;
    if (_isVMergeContinue(cell)) continue;
    return _vMergeOf(cell)?.getAttribute('w:val') == 'restart';
  }
  return false;
}

/// אוסף ילדים ישירים מהסוגים שב-[tags], תוך פתיחה *שקופה* של בקרות-תוכן
/// (`w:sdt`) רקורסיבית. ב-Word שורות/תאים/בלוקים עלולים להיות עטופים ב-sdt,
/// ו-`findElements` ישיר היה מחמיץ אותם ומאבד תוכן.
List<xml.XmlElement> _collectChildren(xml.XmlElement parent, Set<String> tags) {
  final result = <xml.XmlElement>[];
  for (final child in parent.childElements) {
    final name = child.name.qualified;
    if (tags.contains(name)) {
      result.add(child);
    } else if (name == 'w:sdt') {
      final content = child.getElement('w:sdtContent');
      if (content != null) result.addAll(_collectChildren(content, tags));
    } else if (name == 'w:customXml') {
      result.addAll(_collectChildren(child, tags));
    }
  }
  return result;
}

/// מחזיר את התא שמתחיל בעמדת ה-grid [targetPos] בשורה [row], או `null`.
xml.XmlElement? _cellAtGridPos(xml.XmlElement row, int targetPos) {
  var pos = 0;
  for (final cell in _collectChildren(row, const {'w:tc'})) {
    if (pos == targetPos) return cell;
    pos += _gridSpanOf(cell);
    if (pos > targetPos) break;
  }
  return null;
}

/// מעבד טבלה ל-`<table>` אמיתי (שורה אחת ב-output, כי שורה=widget בקורא).
/// תומך ב: מיזוג אופקי (`gridSpan`→colspan) ואנכי (`vMerge`→rowspan), רקע
/// תאים (`w:shd`), יישור אנכי (`w:vAlign`), שורת כותרת (`w:tblHeader`→`<th>`),
/// וכיוון RTL (`w:bidiVisual`). מסגרות נוצרות ב-CSS (border-collapse).
void _processTable(
  xml.XmlElement table,
  _DocxContext ctx,
  List<String> output,
) {
  final html = _buildTableHtml(table, ctx);
  if (html != null) output.add(html);
}

/// בונה את ה-HTML של טבלה (`<table>…</table>`), או `null` אם ריקה. מופרד
/// מ-[_processTable] כדי לאפשר הטמעת טבלה מקוננת בתוך תא (recursion).
String? _buildTableHtml(xml.XmlElement table, _DocxContext ctx) {
  final rowEls = _collectChildren(table, const {'w:tr'});
  if (rowEls.isEmpty) return null;

  final isRtl = table.getElement('w:tblPr')?.getElement('w:bidiVisual') != null;

  final rows = StringBuffer();
  for (var r = 0; r < rowEls.length; r++) {
    final row = rowEls[r];
    final isHeader =
        row.getElement('w:trPr')?.getElement('w:tblHeader') != null;
    final tag = isHeader ? 'th' : 'td';

    final cellsBuf = StringBuffer();
    var colPos = 0;
    for (final cell in _collectChildren(row, const {'w:tc'})) {
      final span = _gridSpanOf(cell);

      // תא המשך-מיזוג-אנכי: מדולג (כלול ב-rowspan של התא העליון). בלי תא
      // פותח מעליו — טבלה שפוצלה בין מקטעים, או `w:vMerge` בשורה הראשונה —
      // אין מי שיבלע אותו, ודילוג היה מוחק את תוכנו.
      if (_isVMergeContinue(cell) && _hasVMergeStartAbove(rowEls, r, colPos)) {
        colPos += span;
        continue;
      }

      final tcPr = cell.getElement('w:tcPr');
      final vMergeVal = _vMergeOf(cell)?.getAttribute('w:val');

      // rowspan: אם זה restart, סופרים תאי-המשך בשורות הבאות באותה עמדה.
      var rowspan = 1;
      if (vMergeVal == 'restart') {
        for (var rr = r + 1; rr < rowEls.length; rr++) {
          final below = _cellAtGridPos(rowEls[rr], colPos);
          if (below != null && _isVMergeContinue(below)) {
            rowspan++;
          } else {
            break;
          }
        }
      }

      final shd = tcPr?.getElement('w:shd')?.getAttribute('w:fill');
      // הערכים מגיעים מתוך המסמך ונכנסים ל-`style="…"`; בלי סינון, ערך
      // שמכיל גרש נחלץ מהמאפיין ומזריק תגיות משלו לגוף הספר — ומשם הן
      // מגיעות גם לתוכן העניינים ולאינדקס.
      final vAlign = cssVerticalAlign(
        tcPr?.getElement('w:vAlign')?.getAttribute('w:val'),
      );

      final attrs = StringBuffer();
      if (span > 1) attrs.write(' colspan="$span"');
      if (rowspan > 1) attrs.write(' rowspan="$rowspan"');
      final styles = <String>['border: 1px solid #999', 'padding: 4px 8px'];
      if (shd != null) {
        final f = shd.toLowerCase();
        final fill = f == 'auto' || f == 'ffffff'
            ? null
            : sanitizeCssColor('#$shd');
        if (fill != null) styles.add('background-color: $fill');
      }
      if (vAlign != null) styles.add('vertical-align: $vAlign');
      attrs.write(' style="${styles.join('; ')}"');

      // תוכן התא: פסקאות וטבלאות מקוננות לפי הסדר (גם אם עטופות ב-sdt),
      // כדי לא לאבד תוכן מקונן.
      final parts = <String>[];
      for (final child in _collectChildren(cell, const {'w:p', 'w:tbl'})) {
        if (child.name.qualified == 'w:p') {
          final inline = _renderParagraphInline(child, ctx);
          if (inline.trim().isNotEmpty) parts.add(inline.trim());
        } else {
          final nested = _buildTableHtml(child, ctx);
          if (nested != null) parts.add(nested);
        }
      }

      cellsBuf.write('<$tag$attrs>${parts.join('<br>')}</$tag>');
      colPos += span;
    }

    if (cellsBuf.isNotEmpty) rows.write('<tr>$cellsBuf</tr>');
  }

  if (rows.isEmpty) return null;
  final dir = isRtl ? ' dir="rtl"' : '';
  return '${otzariaTableOpen(attributes: dir)}$rows</table>';
}
