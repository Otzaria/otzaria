part of 'docx_to_otzaria.dart';

/// בונה מפת `numId` → (`ilvl` → [_NumLevel]) מקובץ numbering.xml.
Map<String, Map<int, _NumLevel>> _extractNumbering(Archive archive) {
  ArchiveFile? numFile;
  for (final f in archive) {
    if (f.isFile && f.name == 'word/numbering.xml') {
      numFile = f;
      break;
    }
  }
  if (numFile == null) return const {};

  final xml.XmlDocument doc;
  try {
    doc = xml.XmlDocument.parse(
      _decodeXmlBytes(readArchiveEntry(numFile, format: DocumentFormat.docx)),
    );
  } catch (_) {
    return const {};
  }

  // abstractNumId → (ilvl → level)
  final abstracts = <String, Map<int, _NumLevel>>{};
  for (final an in doc.findAllElements('w:abstractNum')) {
    final aid = an.getAttribute('w:abstractNumId');
    if (aid == null) continue;
    final levels = <int, _NumLevel>{};
    for (final lvl in an.findElements('w:lvl')) {
      final ilvl = int.tryParse(lvl.getAttribute('w:ilvl') ?? '');
      if (ilvl == null) continue;
      final fmt =
          lvl.getElement('w:numFmt')?.getAttribute('w:val') ?? 'decimal';
      final text = lvl.getElement('w:lvlText')?.getAttribute('w:val') ?? '';
      final start =
          int.tryParse(
            lvl.getElement('w:start')?.getAttribute('w:val') ?? '',
          ) ??
          1;
      levels[ilvl] = _NumLevel(fmt, text, start);
    }
    abstracts[aid] = levels;
  }

  // numId → abstractNumId → levels
  final result = <String, Map<int, _NumLevel>>{};
  for (final num in doc.findAllElements('w:num')) {
    final numId = num.getAttribute('w:numId');
    final aid = num.getElement('w:abstractNumId')?.getAttribute('w:val');
    if (numId != null && aid != null && abstracts.containsKey(aid)) {
      result[numId] = abstracts[aid]!;
    }
  }
  return result;
}

/// בונה מפת `styleId` → רמת כותרת 1–6 מקובץ styles.xml.
///
/// Word בעברית (וקבצים שהומרו מ-HTML) שומר styleId מספרי (`"2"`) בעוד שהשם
/// (`heading 2`) וה-`w:outlineLvl` יושבים רק בהגדרת הסגנון — בלי המפה הזו כל
/// הכותרות במסמכים כאלה מפוספסות.
///
/// שרשרת `w:basedOn` נפתרת: סגנון מותאם המבוסס על `Heading1` יורש ממנו את
/// ה-`outlineLvl` ואין לו משלו. `outlineLvl` מפורש *עוצר* את הירושה — גם
/// הערך 9 ("Body Text"), שהוא ביטול מכוון של רמת האב.
Map<String, int> _headingStylesFrom(xml.XmlElement? root) {
  if (root == null) return const {};
  final defs = <String, ({String? name, String? outline, String? basedOn})>{};
  for (final style in root.findAllElements('w:style')) {
    final type = style.getAttribute('w:type');
    if (type != null && type != 'paragraph') continue;
    final id = style.getAttribute('w:styleId');
    if (id == null) continue;
    defs[id] = (
      name: style.getElement('w:name')?.getAttribute('w:val'),
      outline: style
          .getElement('w:pPr')
          ?.getElement('w:outlineLvl')
          ?.getAttribute('w:val'),
      basedOn: style.getElement('w:basedOn')?.getAttribute('w:val'),
    );
  }

  final resolved = <String, int?>{};
  int? levelOf(String id, Set<String> chain) {
    if (resolved.containsKey(id)) return resolved[id];
    if (!chain.add(id)) return null; // basedOn מעגלי בקובץ פגום
    final def = defs[id];
    if (def == null) return null;

    // `outlineLvl` מפורש הוא המידע האמין וגובר על השם: סגנון בשם
    // "Heading 1 Draft" עם `outlineLvl=9` אינו כותרת. השם הוא פרוקסי בלבד,
    // ומשמש רק כשאין `outlineLvl` — ואז גם הירושה מ-basedOn נכנסת לתוקף.
    if (_hasOutlineValue(def.outline)) {
      final byOutline = _headingLevelFromOutline(def.outline);
      resolved[id] = byOutline;
      return byOutline;
    }

    var level = _headingLevelFromStyleName(def.name);
    if (level == null && def.basedOn != null) {
      level = levelOf(def.basedOn!, chain);
    }
    resolved[id] = level;
    return level;
  }

  final result = <String, int>{};
  for (final id in defs.keys) {
    final level = levelOf(id, <String>{});
    if (level != null) result[id] = level;
  }
  return result;
}

typedef _Bold = ({bool latin, bool complex});
typedef _StyleBold = ({bool? latin, bool? complex});
const _StyleBold _unspecifiedBold = (latin: null, complex: null);

class _CharacterBoldStyles {
  _CharacterBoldStyles(xml.XmlElement? root) {
    if (root == null) return;
    for (final style in root.findAllElements('w:style')) {
      final id = style.getAttribute('w:styleId');
      if (id != null && style.getAttribute('w:type') == 'character') {
        _definitions[id] = style;
      }
    }
  }

  final _definitions = <String, xml.XmlElement>{};
  final _resolved = <String, _StyleBold>{};

  _StyleBold _resolve(String id) {
    final cached = _resolved[id];
    if (cached != null) return cached;
    final chain = <String>{};
    String? current = id;
    while (current != null &&
        !_resolved.containsKey(current) &&
        _definitions.containsKey(current)) {
      if (!chain.add(current)) {
        for (final member in chain) {
          _resolved[member] = _unspecifiedBold;
        }
        return _unspecifiedBold;
      }
      current = _definitions[current]!
          .getElement('w:basedOn')
          ?.getAttribute('w:val');
    }
    var bold = _resolved[current] ?? _unspecifiedBold;
    for (final member in chain.toList().reversed) {
      final props = _definitions[member]!.getElement('w:rPr');
      final latin = props?.getElement('w:b');
      final complex = props?.getElement('w:bCs');
      // לפי ECMA-376 §17.7.3, בתוך basedOn הערך המפורש הקרוב ביותר גובר.
      bold = (
        latin: latin == null ? bold.latin : _isOnOff(latin),
        complex: complex == null ? bold.complex : _isOnOff(complex),
      );
      _resolved[member] = bold;
    }
    return bold;
  }

  _Bold forRun(xml.XmlElement? props) {
    final style = props?.getElement('w:rStyle')?.getAttribute('w:val');
    final latin = props?.getElement('w:b');
    final complex = props?.getElement('w:bCs');
    final inherited = style == null || !_definitions.containsKey(style)
        ? _unspecifiedBold
        : _resolve(style);
    if (inherited.latin == null && inherited.complex == null) {
      // סגנון ללא הגדרת הדגשה משאיר את פירוש העיצוב הישיר של הממיר.
      final direct = _isOnOff(latin) || _isOnOff(complex);
      return (latin: direct, complex: direct);
    }
    final latinBold = latin == null
        ? inherited.latin ?? false
        : _isOnOff(latin);
    final complexBold = complex == null
        ? inherited.complex ?? false
        : _isOnOff(complex);
    final forceComplex =
        _isOnOff(props?.getElement('w:cs')) ||
        _isOnOff(props?.getElement('w:rtl'));
    return (
      latin: forceComplex ? complexBold : latinBold,
      complex: complexBold,
    );
  }
}

// טווחי הכתב המורכב בגופני Word כוללים עברית, ערבית וכתבים מדרום אסיה.
final _complexText = RegExp(
  r'[\u0590-\u109F\u1780-\u17FF\uFB1D-\uFDFF\uFE70-\uFEFC]+',
);

_Seg _boldSegment(String text, _Bold bold) {
  _Seg segment(String part, bool enabled) =>
      enabled ? _Seg('<b>', '</b>', part) : _Seg('', '', part);
  if (bold.latin == bold.complex) return segment(text, bold.latin);
  final match = _complexText.firstMatch(text);
  if (match == null) return segment(text, bold.latin);
  if (match.start == 0 && match.end == text.length) {
    return segment(text, bold.complex);
  }
  String wrap(String part, bool enabled) =>
      enabled && part.isNotEmpty ? '<b>$part</b>' : part;
  return _Seg(
    '',
    '',
    text.splitMapJoin(
      _complexText,
      onMatch: (match) => wrap(match[0]!, bold.complex),
      onNonMatch: (part) => wrap(part, bold.latin),
    ),
  );
}

/// בונה מפת `rId` → `data:` URI עבור כל התמונות המוטמעות בקובץ — קריאה
/// אחת של ה-relationships + קבצי ה-media, והמרה ל-base64. הטמעה מלאה
/// (offline) ולא קישור חיצוני. פורמטים שהקורא לא תומך בהם מדולגים בשקט.
///
/// [embedImages] כבוי מחזיר URI ריק במקום ה-base64: תגי ה-`<img>` נשארים
/// במקומם ולכן מבנה השורות זהה — קריטי, כי אינדקסי ה-TOC וה-highlight
/// נבנים מהווריאנט חסר-התמונות ונקראים מול הווריאנט המלא.
Map<String, String> _extractImages(Archive archive, {bool embedImages = true}) {
  // שלב 1: rId → target ("media/imageN.png"), רק יחסים מסוג image.
  final rels = <String, String>{};
  for (final file in archive) {
    if (file.isFile && file.name == 'word/_rels/document.xml.rels') {
      try {
        final doc = xml.XmlDocument.parse(
          _decodeXmlBytes(readArchiveEntry(file, format: DocumentFormat.docx)),
        );
        for (final rel in doc.findAllElements('Relationship')) {
          if ((rel.getAttribute('Type') ?? '').endsWith('/image')) {
            final id = rel.getAttribute('Id');
            final target = rel.getAttribute('Target');
            if (id != null && target != null) rels[id] = target;
          }
        }
      } catch (_) {
        // rels פגום — ממשיכים בלי תמונות.
      }
      break;
    }
  }
  if (rels.isEmpty) return const {};

  // שלב 2: target → bytes → data URI. ממפים נתיב מלא בארכיב לתוכן.
  final mediaByPath = <String, ArchiveFile>{};
  for (final file in archive) {
    if (file.isFile && file.name.startsWith('word/media/')) {
      mediaByPath[file.name] = file;
    }
  }

  final images = <String, String>{};
  var embeddedBytes = 0;
  rels.forEach((id, target) {
    final mime = imageMimeForPath(target);
    if (mime == null) return; // פורמט לא נתמך
    final file = mediaByPath[_mediaPathFor(target)];
    if (file == null) return; // קובץ חסר, או יעד חיצוני אמיתי

    if (!embedImages) {
      images[id] = '';
      return;
    }
    if (file.size > EmbeddedMediaLimits.maxImageBytes ||
        embeddedBytes + file.size > EmbeddedMediaLimits.maxTotalImageBytes) {
      images[id] = '';
      return;
    }
    try {
      final content = readArchiveEntry(file, format: DocumentFormat.docx);
      images[id] = 'data:$mime;base64,${base64Encode(content)}';
      embeddedBytes += content.length;
    } catch (_) {
      images[id] = '';
    }
  });
  return images;
}

/// בונה מפת `rId` → כתובת יעד עבור יחסי `hyperlink` ב-document.xml.rels.
/// יחס חסר או פגום אינו גורם לכשל במסמך; תוכן הקישור נשמר כטקסט רגיל.
Map<String, String> _extractHyperlinkRels(Archive archive) {
  for (final file in archive) {
    if (!file.isFile || file.name != 'word/_rels/document.xml.rels') {
      continue;
    }
    try {
      final doc = xml.XmlDocument.parse(
        _decodeXmlBytes(readArchiveEntry(file, format: DocumentFormat.docx)),
      );
      final rels = <String, String>{};
      for (final rel in doc.findAllElements('Relationship')) {
        if ((rel.getAttribute('Type') ?? '').endsWith('/hyperlink')) {
          final id = rel.getAttribute('Id');
          final target = rel.getAttribute('Target');
          if (id != null && target != null) rels[id] = target;
        }
      }
      return rels;
    } catch (_) {
      return const {};
    }
  }
  return const {};
}

/// שמות כל הסימניות שקישור פנימי מפנה אליהן.
///
/// OOXML משתמש ב-`w:hyperlink w:anchor`, ואילו WordprocessingML 2003 משתמש
/// ב-`w:hlink w:bookmark`. התמיכה בשניהם כאן מונעת היסט על-פי דיאלקט בשלב
/// הרינדור, שבו הפסקאות כבר חולקות מנוע אחד.
Set<String> _collectReferencedAnchors(xml.XmlElement body) {
  final anchors = <String>{};
  for (final link in body.descendantElements) {
    // ב-OOXML r:id גובר על w:anchor, לכן anchor נלווה אינו יעד בפועל ואסור
    // שיגרום לפליטת id מת.
    final name = link.name.qualified == 'w:hyperlink'
        ? (link.getAttribute('r:id') == null
              ? link.getAttribute('w:anchor')
              : null)
        : link.name.qualified == 'w:hlink'
        ? link.getAttribute('w:bookmark')
        : null;
    if (name != null && name.isNotEmpty) anchors.add(name);
  }
  return anchors;
}

/// האם האלמנט הוא תוכן של תיבת-טקסט, בלי תלות בקידומת ה-namespace.
///
/// Word כותב את אותה תיבה פעמיים — DrawingML ו-VML לתאימות — ולעיתים
/// בקידומות שונות (`w:`, `wne:`). השוואה לקידומת אחת בלבד החמיצה את השנייה,
/// ואז תוכן התיבה נפלט גם בתוך המסגרת וגם כטקסט חופשי אחריה.
bool _isTextBoxContent(xml.XmlElement element) =>
    element.name.local == 'txbxContent';

Iterable<xml.XmlElement> _textBoxContents(xml.XmlElement root) =>
    root.descendantElements.where(_isTextBoxContent);

/// ממיר יעד של relationship לנתיב בתוך החבילה.
///
/// Word כותב למילוי-תמונה של שייפ יחס **חיצוני** שנתיבו הוא בעצם הפניה
/// לחבילה עצמה (`ooxWord://word/media/image12.png`). בלי הנרמול תמונת הרקע
/// של תיבת-טקסט אינה נמצאת. יעד חיצוני אמיתי (`http://…`) פשוט לא יתאים
/// לשום רשומה בארכיב — ואין כאן שום גישת רשת (§74).
String _mediaPathFor(String target) {
  final scheme = target.indexOf('://');
  final path = scheme < 0 ? target : target.substring(scheme + 3);
  if (path.startsWith('/')) return path.substring(1);
  return path.startsWith('word/') ? path : 'word/$path';
}

/// מחזיר את ה-data URI של תמונה מוטמעת ב-run (DrawingML `a:blip`, VML
/// `v:imagedata`, או מילוי-תמונה `v:fill type="frame"` — תמונת הרקע של
/// תיבת-טקסט), או `null`. תוכן תיבת-הטקסט עצמה מדולג.
String? _imageUriFromRun(xml.XmlElement run, Map<String, String> images) {
  if (images.isEmpty) return null;
  String? visit(xml.XmlElement element) {
    if (_isTextBoxContent(element)) return null;
    if (element.name.qualified == 'a:blip') {
      final id =
          element.getAttribute('r:embed') ?? element.getAttribute('r:link');
      final uri = id == null ? null : images[id];
      if (uri != null) return uri;
    }
    if (element.name.qualified == 'v:imagedata') {
      // `r:id` בחבילת OOXML; `src="wordml://…"` ב-WordML 2003, שבו התמונה
      // יושבת בתוך המסמך עצמו ואין לה relationship.
      final id = element.getAttribute('r:id') ?? element.getAttribute('src');
      final uri = id == null ? null : images[id];
      if (uri != null) return uri;
    }
    // `type="frame"` הוא מילוי-תמונה מתוח; מילוי דוגמה (`tile`/`pattern`) הוא
    // טקסטורה דקורטיבית שאין טעם להציג כתמונה.
    if (element.name.qualified == 'v:fill' &&
        element.getAttribute('type') == 'frame') {
      final id = element.getAttribute('r:id') ?? element.getAttribute('src');
      final uri = id == null ? null : images[id];
      if (uri != null) return uri;
    }
    for (final child in element.childElements) {
      final uri = visit(child);
      if (uri != null) return uri;
    }
    return null;
  }

  return visit(run);
}

/// האם הגרפיקה היא תמונה צפה *מאחורי* הטקסט (`wp:anchor behindDoc="1"`) —
/// מסגרת/סימן-מים דקורטיבי שנועד לרקע-עמוד. במודל שורה-אחר-שורה של הקורא
/// אי אפשר לרנדר רקע-עמוד, וזה מופיע כבלוק ריק מבלבל — ולכן מדולג.
bool _isBehindDocDrawing(xml.XmlElement run) {
  for (final anchor in run.findAllElements('wp:anchor')) {
    final bd = anchor.getAttribute('behindDoc');
    if (bd == '1' || bd == 'true') return true;
  }
  return false;
}

/// מעבד גרפיקה ב-run ומחזיר HTML, או `null` אם אין.
///
/// - **תיבת-טקסט / שייפ עם טקסט** (`w:txbxContent`): הטקסט נעטף במסגרת
///   (`<div>` עם border). אם לשייפ יש גם תמונת-רקע — היא מוטמעת כ-
///   `background-image` (טקסט *על* התמונה). כך טקסט בתוך מסגרת לא נאבד.
/// - **תמונה בלבד**: `<img>` (data URI, offline).
/// - **מסגרת-רקע דקורטיבית** (`behindDoc`): מדולגת (ראו [_isBehindDocDrawing]).
String? _drawingHtmlFromRun(xml.XmlElement run, _DocxContext ctx) {
  // תמונת-רקע מאחורי הטקסט — לא ניתנת לרינדור כרקע-עמוד; מדלגים על התמונה
  // (אך עדיין מעבדים טקסט-בתיבה אם קיים, כדי לא לאבד תוכן).
  final imgUri = _isBehindDocDrawing(run)
      ? null
      : _imageUriFromRun(run, ctx.images);

  // Word כותב את אותה תיבה פעמיים לתאימות (`mc:Choice` + `mc:Fallback`),
  // אך **שייף מקובץ** מכיל תיבות שונות באותו run. ההבחנה היא לפי התוכן:
  // לקיחת הראשונה בלבד מחקה את תיבות 2..N, ורינדור כולן שכפל את התאימות.
  final boxes = <xml.XmlElement>[];
  final seen = <String>{};
  for (final content in _textBoxContents(run)) {
    if (seen.add(content.innerText)) boxes.add(content);
  }

  // תיבה עם טקסט: עוטפים במסגרת (`<div>`), עם תמונת-הרקע אם קיימת. תיבה
  // ריקה מטקסט: נופלים לרינדור `<img>` הרגיל בהמשך — `<div>` ריק חסר גובה
  // ולא היה מציג את תמונת-הרקע ממילא.
  final rendered = <String>[];
  for (final txbx in boxes) {
    final parts = <String>[];
    for (final child in _collectChildren(txbx, const {'w:p', 'w:tbl'})) {
      if (child.name.qualified == 'w:p') {
        final inline = _renderParagraphInline(child, ctx);
        if (inline.trim().isNotEmpty) parts.add(inline.trim());
      } else {
        final nested = _buildTableHtml(child, ctx);
        if (nested != null) parts.add(nested);
      }
    }
    if (parts.isEmpty) continue;
    // תמונת-הרקע היא של השייף כולו, ולכן היא נמתחת על התיבה הראשונה בלבד.
    final bg = imgUri != null && rendered.isEmpty
        ? 'background-image: url($imgUri); background-size: contain; '
              'background-repeat: no-repeat; background-position: center; '
        : '';
    rendered.add(
      '<div style="${bg}border: 1px solid #999; '
      'padding: 8px; margin: 4px 0;">${parts.join('<br>')}</div>',
    );
  }
  if (rendered.isNotEmpty) return rendered.join();

  if (imgUri != null) return otzariaImage(imgUri);
  return null;
}

/// תגיות העיצוב של פורמט הטקסט של אוצריא, ללא מאפיינים (attributes).
/// מסמכי Word שנוצרו מהדבקת טקסט בפורמט אוצריא מכילים אותן כטקסט גלוי —
/// [escapeHtmlText] הופך אותן ל-`&lt;b&gt;` והקורא מציג אותן כטקסט משובש
/// (וב-RTL אף מבולגן ויזואלית). כאן הן מזוהות *אחרי* ההרכבה ומוחזרות
/// לתגיות אמיתיות.
final RegExp _otzariaTagEntityRegExp = RegExp(
  r'&lt;(/?)(b|i|u|big|small|sup|sub|br|h[1-6])&gt;',
  caseSensitive: false,
);

/// מחזיר תגיות אוצריא מילוליות (שעברו escape) לתגיות פעילות.
///
/// הזיהוי נעשה על טקסט הפסקה המורכב (ולא על כל run בנפרד) כדי לתפוס גם
/// תגית שפוצלה בין כמה runs ע"י Word — כל תו עבר escape בנפרד אך רצף
/// הישויות `&lt;h4&gt;` נשאר שלם לאחר האיחוד.
String _unescapeOtzariaTags(String text) {
  if (!text.contains('&lt;')) return text;
  return text.replaceAllMapped(
    _otzariaTagEntityRegExp,
    (m) => '<${m[1]}${m[2]}>',
  );
}

/// בודק מאפיין on/off של Word (`CT_OnOff`, וכן `w:u`): קיים *ומופעל*.
///
/// `w:val="false"/"0"/"off"/"none"` = כבוי — Word משתמש בזה כדי לבטל עיצוב
/// שעבר בירושה מהסגנון (למשל פסקה שמבטלת הדגשה של Heading). בלי הבדיקה הזו
/// `<w:b w:val="0"/>` היה נחשב מודגש בטעות, ו-`<w:u w:val="none"/>` קו תחתי.
bool _isOnOff(xml.XmlElement? el) {
  if (el == null) return false;
  final val = el.getAttribute('w:val');
  if (val == null) return true; // קיום בלי val = מופעל
  final v = val.toLowerCase();
  return v != 'false' && v != '0' && v != 'off' && v != 'none';
}

/// תגי הקו התחתי של run, לפי `w:u` (סוג/צבע/עובי).
({String open, String close}) _underlineTagsFor(xml.XmlElement u) {
  final val = (u.getAttribute('w:val') ?? 'single').toLowerCase();
  return underlineTags(
    kind: underlineKindFromName(val),
    color: cssColorForWordHex(u.getAttribute('w:color')),
    thick: val.contains('thick') || val.endsWith('heavy'),
  );
}

/// מקטע טקסט מעוצב בודד (run לאחר עיבוד). [open]/[close] הן תגיות העטיפה
/// (למשל `<b><span style="color:#X">` ו-`</span></b>`), ו-[text] הטקסט הפנימי.
///
/// המבנה הזה מאפשר *מיזוג* מקטעים סמוכים בעלי עטיפה זהה לפני בניית ה-HTML —
/// קריטי לביצועים: Word מפצל פסקה מעוצבת לעשרות runs זהים, ובלי מיזוג כל
/// אחד היה מקבל עותק מלא של תגיות העיצוב (ניפוח HTML/זיכרון של פי עשרות).
/// [raw] מסמן תוכן מוכן (סימון הערת שוליים) שאין לעטוף ואין למזג.
class _Seg {
  final String open;
  final String close;
  final String text;
  final bool raw;
  const _Seg(this.open, this.close, this.text) : raw = false;
  const _Seg.raw(this.text) : open = '', close = '', raw = true;
}

/// ממפה את *שם* סגנון הפסקה לרמת כותרת 1–6, או `null` אם אינו כותרת.
///
/// Word — וגם הייצוא של אוצריא עצמה — כותבים את הסגנון בשם (`Heading1`,
/// `Heading 2`, `Title`, `כותרת 1`) ולא במספר. הזיהוי הקודם השתמש ב-
/// `double.tryParse` ולכן פספס את *כל* הכותרות.
int? _headingLevelFromStyleName(String? styleVal) {
  if (styleVal == null) return null;
  final lower = styleVal.toLowerCase();
  if (lower == 'title') return 1;

  final en = RegExp(r'heading\s*([1-6])').firstMatch(lower);
  if (en != null) return int.parse(en.group(1)!);

  final he = RegExp(r'כותרת\s*([1-6])').firstMatch(styleVal);
  if (he != null) return int.parse(he.group(1)!);

  return null;
}

/// האם `w:outlineLvl` קיים עם ערך חוקי (0–9), כולל 9 שמבטל רמת מתאר.
bool _hasOutlineValue(String? val) {
  final level = val != null ? int.tryParse(val) : null;
  return level != null && level >= 0 && level <= 9;
}

/// ממיר `w:outlineLvl` לרמת כותרת 1–6, או `null` אם אינו כותרת.
///
/// ב-OOXML הערך 9 פירושו "Body Text" — ביטול *מפורש* של רמת מתאר, ולא כותרת
/// עמוקה. בלי הבדיקה כל פסקה כזו הייתה הופכת ל-`<h6>` ומזהמת את תוכן העניינים.
int? _headingLevelFromOutline(String? val) {
  final o = val != null ? int.tryParse(val) : null;
  if (o == null || o < 0 || o >= 9) return null;
  return (o + 1).clamp(1, 6);
}

/// מעבד run בודד ל-[_Seg] (עטיפה + טקסט), או `null` אם הוא ריק/מוסתר.
///
/// תומך ב-`w:br`/`w:tab` בתוך ה-run, ומזהה הדגשה/נטייה גם בווריאנט
/// complex-script (`w:bCs`/`w:iCs`) — קריטי לעברית. גופן (`w:rFonts`)
/// וצבע שחור/ברירת-מחדל מנוקים כדי לא לשבור את גופן הקריאה ואת מצב כהה.
///
/// תגיות העטיפה נבנות מבפנים החוצה (עילי/תחתי הכי פנימי, מודגש הכי חיצוני),
/// כך שכל run בעל אותו עיצוב מקבל [open] זהה וניתן למיזוג.
_Seg? _processRunSeg(xml.XmlElement node, _CharacterBoldStyles boldStyles) {
  final rPr = node.getElement('w:rPr');

  // טקסט מוסתר (`w:vanish`) — לא מוצג (משמש לאינדקסים/הערות נסתרות).
  if (rPr != null && _isOnOff(rPr.getElement('w:vanish'))) {
    return null;
  }

  final buf = StringBuffer();
  for (final child in node.childElements) {
    switch (child.name.qualified) {
      case 'w:t':
        buf.write(escapeHtmlText(otzariaInlineText(child.innerText)));
      case 'w:br':
        buf.write('<br>');
      case 'w:tab':
        buf.write(' ');
    }
  }
  final text = buf.toString();
  if (text.isEmpty) return null;
  if (rPr == null) return _Seg('', '', text);

  // נצבר מבפנים החוצה; ה-open נבנה הפוך (חיצוני קודם), ה-close כסדר הצבירה.
  final opens = <String>[];
  final closes = <String>[];
  void wrap(String openTag, String closeTag) {
    opens.add(openTag);
    closes.add(closeTag);
  }

  // עילי/תחתי (`w:vertAlign`) — הכי פנימי, צמוד לטקסט.
  final vertAlign = rPr.getElement('w:vertAlign')?.getAttribute('w:val');
  if (vertAlign == 'superscript') {
    wrap('<sup>', '</sup>');
  } else if (vertAlign == 'subscript') {
    wrap('<sub>', '</sub>');
  }

  // צבע: רק צבע אמיתי (לא שחור/auto) — שחור שובר מצב כהה.
  final color = cssColorForWordHex(
    rPr.getElement('w:color')?.getAttribute('w:val'),
  );
  if (color != null) {
    final tags = colorTags(color);
    wrap(tags.open, tags.close);
  }

  // סימון/מרקר צבעוני (`w:highlight`) → רקע צבעוני. שחור מותר כאן: מרקר
  // שחור הוא בחירה מכוונת של המחבר, בשונה מצבע טקסט שחור שהוא ברירת מחדל.
  final bg = cssColorForWordName(
    rPr.getElement('w:highlight')?.getAttribute('w:val'),
    allowBlack: true,
  );
  if (bg != null) {
    final tags = highlightTags(bg);
    wrap(tags.open, tags.close);
  }

  // קו חוצה: כפול (`w:dstrike`) → line-through double; יחיד → `<s>`.
  final isDoubleStrike = _isOnOff(rPr.getElement('w:dstrike'));
  if (isDoubleStrike || _isOnOff(rPr.getElement('w:strike'))) {
    final tags = strikeTags(doubleLine: isDoubleStrike);
    wrap(tags.open, tags.close);
  }

  // קו תחתי — `w:u w:val="none"` מבטל. קו פשוט → `<u>`; סוג מותאם
  // (כפול/מנוקד/מקווקו/גלי/עבה/צבעוני) → `<span>` עם text-decoration.
  final u = rPr.getElement('w:u');
  if (_isOnOff(u)) {
    final tags = _underlineTagsFor(u!);
    wrap(tags.open, tags.close);
  }

  // נטוי — כולל וריאנט complex-script של עברית
  if (_isOnOff(rPr.getElement('w:i')) || _isOnOff(rPr.getElement('w:iCs'))) {
    wrap('<i>', '</i>');
  }

  // מודגש — כולל וריאנט complex-script של עברית (הכי חיצוני)
  final segment = _boldSegment(text, boldStyles.forRun(rPr));
  if (segment.open.isNotEmpty) wrap(segment.open, segment.close);
  return _Seg(opens.reversed.join(), closes.join(), segment.text);
}

/// מחזיר את תג הקישור העוטף [run], אם יש כזה בפסקה הנוכחית.
///
/// OOXML משתמש ב-`w:hyperlink`; WordML 2003 משתמש ב-`w:hlink`. אין לחפש
/// צאצאים כאן: קישור יכול להכיל כמה runs, ואנו חייבים לאחד אותם לעוגן אחד.
xml.XmlElement? _linkAncestor(xml.XmlElement run, xml.XmlElement paragraph) {
  xml.XmlNode? node = run.parent;
  while (node != null && node != paragraph) {
    if (node is xml.XmlElement &&
        (node.name.qualified == 'w:hyperlink' ||
            node.name.qualified == 'w:hlink')) {
      return node;
    }
    node = node.parent;
  }
  return null;
}

/// יעד קישור בטוח, לפי הדיאלקט של Word.
///
/// ב-OOXML מזהה הקשר (`r:id`) מצביע על יעד חיצוני ו*גובר* על `w:anchor`.
/// ב-WordML 2003 היעד החיצוני הוא `w:dest`, והפנימי הוא `w:bookmark`.
String? _hrefForLink(xml.XmlElement link, _DocxContext ctx) {
  if (link.name.qualified == 'w:hyperlink') {
    final relationId = link.getAttribute('r:id');
    if (relationId != null) {
      final target = ctx.hyperlinkRels[relationId];
      return target == null
          ? null
          : safeLinkTarget(target, allowBookLinks: true);
    }
    final anchor = link.getAttribute('w:anchor');
    return anchor == null || anchor.isEmpty ? null : safeLinkTarget('#$anchor');
  }

  final destination = link.getAttribute('w:dest');
  if (destination != null && destination.isNotEmpty) {
    return safeLinkTarget(destination, allowBookLinks: true);
  }
  final bookmark = link.getAttribute('w:bookmark');
  return bookmark == null || bookmark.isEmpty
      ? null
      : safeLinkTarget('#$bookmark');
}

/// בונה HTML ממקטעי run ומאחד רצפים בעלי אותו עיצוב.
String _renderSegs(List<_Seg> segs) {
  final buf = StringBuffer();
  var i = 0;
  while (i < segs.length) {
    final s = segs[i];
    if (s.raw) {
      buf.write(s.text);
      i++;
      continue;
    }
    buf.write(s.open);
    buf.write(s.text);
    var j = i + 1;
    while (j < segs.length && !segs[j].raw && segs[j].open == s.open) {
      buf.write(segs[j].text);
      j++;
    }
    buf.write(s.close);
    i = j;
  }
  return buf.toString();
}

/// מרנדר את תוכן הפסקה (כל ה-runs לפי הסדר) כולל הערות שוליים inline
/// בפורמט שהקורא של אוצריא מציג כמפרש בצד:
///   `<sup class="footnote-marker">N</sup><i class="footnote">גוף</i>`
String _renderParagraphInline(xml.XmlElement paragraph, _DocxContext ctx) {
  // runs של תיבת-טקסט ושל הערה inline מעובדים בתוך היחידה שלהם; בלי דילוג
  // כאן `findAllElements` תופס אותם שוב והתוכן נפלט פעמיים.
  final nestedRuns = <xml.XmlElement>{};
  for (final tb in _textBoxContents(paragraph)) {
    nestedRuns.addAll(tb.findAllElements('w:r'));
  }
  for (final note in paragraph.findAllElements('w:footnote')) {
    nestedRuns.addAll(note.findAllElements('w:r'));
  }

  // שלב 1: איסוף מקטעים (segments) מכל ה-runs לפי הסדר.
  final segs = <_Seg>[];
  final linkSegs = <_Seg>[];
  xml.XmlElement? currentLink;

  void flushLink() {
    if (currentLink == null || linkSegs.isEmpty) return;
    final content = _renderSegs(linkSegs);
    final href = _hrefForLink(currentLink, ctx);
    segs.add(
      href == null
          ? _Seg.raw(content)
          : _Seg.raw('<a href="${escapeHtmlAttribute(href)}">$content</a>'),
    );
    linkSegs.clear();
  }

  for (final run in paragraph.findAllElements('w:r')) {
    if (nestedRuns.contains(run)) continue; // מעובד בתיבת-הטקסט / בהערה

    final link = _linkAncestor(run, paragraph);
    if (link != currentLink) {
      flushLink();
      currentLink = link;
    }
    final target = currentLink == null ? segs : linkSegs;

    final footnoteRef = run.getElement('w:footnoteReference');
    if (footnoteRef != null) {
      final id = footnoteRef.getAttribute('w:id');
      if (id != null && ctx.footnotes.containsKey(id)) {
        target.add(
          _Seg.raw(
            otzariaFootnote(ctx.footnoteCounter.next(), ctx.footnotes[id]!),
          ),
        );
      }
      continue;
    }

    // WordML 2003 אינו מפריד את ההערות לחלק משלהן — גוף ההערה יושב בתוך
    // ה-run עצמו. בלי הטיפול כאן הוא היה זולג לגוף הפסקה כטקסט רגיל.
    final inlineFootnote = run.getElement('w:footnote');
    if (inlineFootnote != null) {
      final body = _footnoteHtml(inlineFootnote, ctx.boldStyles);
      if (body.isNotEmpty) {
        target.add(_Seg.raw(otzariaFootnote(ctx.footnoteCounter.next(), body)));
      }
      continue;
    }

    // גרפיקה: תיבת-טקסט (במסגרת, אולי על תמונת-רקע) או תמונה — מקטע raw.
    final drawingHtml = _drawingHtmlFromRun(run, ctx);
    if (drawingHtml != null) {
      target.add(_Seg.raw(drawingHtml));
      continue;
    }

    final seg = _processRunSeg(run, ctx.boldStyles);
    if (seg != null) target.add(seg);
  }
  flushLink();
  // תגיות אוצריא שהוקלדו כטקסט במסמך (הדבקה מפורמט אוצריא) מופעלות כעיצוב.
  return _unescapeOtzariaTags(_renderSegs(segs));
}

/// עוגני Word שאליהם מפנה קישור במסמך זה.
///
/// המרה של כל סימנייה הייתה מנפחת את הפלט במיליוני מזהים במסמכים גדולים;
/// לכן נפלטים רק יעדים ממשיים. WordML 2003 מסמן סימנייה עם `aml:annotation`.
List<String> _referencedBookmarksIn(
  xml.XmlElement paragraph,
  _DocxContext ctx,
) {
  if (ctx.referencedAnchors.isEmpty) return const [];
  final anchors = <String>[];
  for (final element in paragraph.descendantElements) {
    final isOoxml = element.name.qualified == 'w:bookmarkStart';
    final isWordMl =
        element.name.qualified == 'aml:annotation' &&
        element.getAttribute('w:type') == 'Word.Bookmark.Start';
    if (!isOoxml && !isWordMl) continue;
    final name = element.getAttribute('w:name');
    if (name != null &&
        ctx.referencedAnchors.contains(name) &&
        ctx.emittedAnchors.add(name)) {
      anchors.add(name);
    }
  }
  return anchors;
}

String _bookmarkAnchors(Iterable<String> bookmarks) => bookmarks
    .map((bookmark) => '<a id="${escapeHtmlAttribute(bookmark)}"></a>')
    .join();
