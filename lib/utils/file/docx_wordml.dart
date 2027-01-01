part of 'docx_to_otzaria.dart';

/// ממיר מסמך **WordprocessingML 2003** (.xml עם שורש `w:wordDocument`).
///
/// הדיאלקט חולק עם OOXML את כל אוצר-המילים של הגוף (`w:p`, `w:r`, `w:rPr`,
/// `w:tbl`) ולכן את אותו מנוע רינדור. שונים רק מקורות המשאבים: הסגנונות,
/// הרשימות, התמונות וההערות יושבים כולם **בתוך אותו מסמך** ולא בקבצים
/// נפרדים בחבילה.
String wordMl2003ToText(
  xml.XmlDocument document,
  String title, {
  required DocumentFormat format,
  bool embedImages = true,
}) {
  final root = document.rootElement;
  final body = root.getElement('w:body');
  if (body == null) {
    throw CorruptedDocumentException(
      format: format,
      cause: 'אין w:body במסמך WordML',
    );
  }

  final ctx = _DocxContext(
    // ההערות אינן חלק נפרד — הן inline, ומטופלות ב-_renderParagraphInline.
    const {},
    _extractWordMlImages(root, embedImages: embedImages),
    _extractWordMlNumbering(root),
    _headingStylesFrom(root),
    _CharacterBoldStyles(root),
    // ב-WordML 2003 הגדרות המסמך יושבות ב-`w:docPr`, ולא בקובץ נפרד.
    footnoteNumFmt: _footnoteNumFmtIn(root.getElement('w:docPr')) ?? 'decimal',
    referencedAnchors: _collectReferencedAnchors(body),
  );

  final list = <String>[otzariaInlineText('<h1>${escapeHtmlText(title)}</h1>')];
  _processBlockChildren(body.childElements, ctx, list);
  return list.join('\n');
}

/// אוסף את התמונות המוטמעות של WordML 2003 (`w:binData`) כ-data URI.
/// המפתח הוא השם שמופיע ב-`v:imagedata src` (`wordml://…`).
Map<String, String> _extractWordMlImages(
  xml.XmlElement root, {
  required bool embedImages,
}) {
  final images = <String, String>{};
  var embeddedBytes = 0;
  for (final data in root.descendantElements) {
    if (data.name.local != 'binData') continue;
    final name = data.getAttribute('w:name');
    if (name == null) continue;
    final mime = imageMimeForPath(name);
    if (mime == null) continue;
    if (!embedImages) {
      images[name] = '';
      continue;
    }
    // ה-base64 שבמסמך גדול פי ~4/3 מהתמונה; התקרה נבדקת על הגודל המפוענח.
    final encoded = data.innerText.replaceAll(RegExp(r'\s'), '');
    if (encoded.length ~/ 4 * 3 > EmbeddedMediaLimits.maxImageBytes ||
        embeddedBytes + encoded.length ~/ 4 * 3 >
            EmbeddedMediaLimits.maxTotalImageBytes) {
      images[name] = '';
      continue;
    }
    // base64 פגום זורק — תמונה אחת אינה שווה כשל של המסמך כולו.
    try {
      embeddedBytes += base64Decode(encoded).length;
      images[name] = 'data:$mime;base64,$encoded';
    } catch (_) {
      images[name] = '';
    }
  }
  return images;
}

/// בונה את מפת הרשימות של WordML 2003: `ilfo` → (`ilvl` → הגדרה).
///
/// המבנה מקביל ל-numbering.xml אך בשמות אחרים: `w:listDef` במקום
/// `w:abstractNum`, ו-`w:nfc` (קוד מספרי) במקום `w:numFmt` (שם).
Map<String, Map<int, _NumLevel>> _extractWordMlNumbering(xml.XmlElement root) {
  final lists = root.getElement('w:lists');
  if (lists == null) return const {};

  final defs = <String, Map<int, _NumLevel>>{};
  for (final def in lists.findElements('w:listDef')) {
    final id = def.getAttribute('w:listDefId');
    if (id == null) continue;
    final levels = <int, _NumLevel>{};
    for (final lvl in def.findElements('w:lvl')) {
      final ilvl = int.tryParse(lvl.getAttribute('w:ilvl') ?? '');
      if (ilvl == null) continue;
      levels[ilvl] = _NumLevel(
        wordNumFmtForMsonfc(
          int.tryParse(lvl.getElement('w:nfc')?.getAttribute('w:val') ?? ''),
        ),
        lvl.getElement('w:lvlText')?.getAttribute('w:val') ?? '',
        int.tryParse(lvl.getElement('w:start')?.getAttribute('w:val') ?? '') ??
            1,
      );
    }
    defs[id] = levels;
  }

  final result = <String, Map<int, _NumLevel>>{};
  for (final list in lists.findElements('w:list')) {
    final ilfo = list.getAttribute('w:ilfo');
    final defId = list.getElement('w:ilst')?.getAttribute('w:val');
    if (ilfo != null && defId != null && defs.containsKey(defId)) {
      result[ilfo] = defs[defId]!;
    }
  }
  return result;
}
