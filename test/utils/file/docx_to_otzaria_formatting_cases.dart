part of 'docx_to_otzaria_test.dart';

void _formattingTests() {
  group('docxToText - הדגשה עברית (complex-script)', () {
    String runWithProps(String props, String text) =>
        '''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document $_xmlNs>
  <w:body>
    <w:p><w:r><w:rPr>$props</w:rPr><w:t>$text</w:t></w:r></w:p>
  </w:body>
</w:document>''';

    test('הדגשה מסגנון תו עוברת בירושה ומכבדת ביטול במקטע', () {
      const styles =
          '<w:styles $_xmlNs>'
          '<w:style w:type="character" w:styleId="Strong">'
          '<w:rPr><w:b/><w:bCs/></w:rPr></w:style>'
          '<w:style w:type="character" w:styleId="Child">'
          '<w:basedOn w:val="Strong"/>'
          '</w:style>'
          '<w:style w:type="character" w:styleId="On">'
          '<w:basedOn w:val="Child"/><w:rPr><w:bCs/></w:rPr></w:style>'
          '<w:style w:type="character" w:styleId="Off">'
          '<w:basedOn w:val="Child"/><w:rPr><w:bCs w:val="0"/></w:rPr>'
          '</w:style>'
          '<w:style w:type="character" w:styleId="LatinOff">'
          '<w:basedOn w:val="Child"/><w:rPr><w:b w:val="0"/></w:rPr>'
          '</w:style>'
          '</w:styles>';
      String run(String style, String text, [String direct = '']) =>
          '<w:r><w:rPr><w:rStyle w:val="$style"/>$direct</w:rPr>'
          '<w:t>$text</w:t></w:r>';
      final document =
          '<w:document $_xmlNs><w:body>'
          '<w:p>${run("Child", "ירושה")}</w:p>'
          '<w:p>${run("On", "הדגשה")}</w:p>'
          '<w:p>${run("Off", "ABCביטול")}</w:p>'
          '<w:p>${run("LatinOff", "ABCביטול")}</w:p>'
          '<w:p>${run("Child", "ישיר", '<w:bCs w:val="0"/>')}</w:p>'
          '<w:p>${run("Off", "ישירה", "<w:bCs/>")}</w:p>'
          '<w:p>${run("Missing", "ללא סגנון", "<w:bCs/>")}</w:p>'
          '</w:body></w:document>';
      final result = docxToText(
        _buildDocx(_utf8Xml(document), stylesXmlBytes: _utf8Xml(styles)),
        'בדיקה',
      );
      expect(result.split('\n'), [
        '<h1>בדיקה</h1>',
        '<b>ירושה</b>',
        '<b>הדגשה</b>',
        '<b>ABC</b>ביטול',
        'ABC<b>ביטול</b>',
        'ישיר',
        '<b>ישירה</b>',
        '<b>ללא סגנון</b>',
      ]);
    });

    test('כתב עברי ולועזי שומרים את ההדגשה המוגדרת לכל כתב', () {
      const styles =
          '<w:styles $_xmlNs>'
          '<w:style w:type="character" w:styleId="Latin">'
          '<w:rPr><w:b/></w:rPr></w:style>'
          '<w:style w:type="character" w:styleId="Both">'
          '<w:rPr><w:b/><w:bCs/></w:rPr></w:style></w:styles>';
      String convert(String properties, String text) => docxToText(
        _buildDocx(
          _utf8Xml(runWithProps(properties, text)),
          stylesXmlBytes: _utf8Xml(styles),
        ),
        'בדיקה',
      ).split('\n').last;
      const latin = '<w:rStyle w:val="Latin"/>';
      expect(convert(latin, 'עברית'), 'עברית');
      expect(convert(latin, 'ABC'), '<b>ABC</b>');
      expect(convert(latin, 'ABCעברית'), '<b>ABC</b>עברית');
      expect(convert('$latin<w:rtl/>', 'ABC'), 'ABC');
      expect(
        convert('<w:rStyle w:val="Both"/><w:bCs w:val="0"/>', 'עברית'),
        'עברית',
      );
    });

    test('סגנון תו ללא הגדרת הדגשה משמר הדגשה ישירה', () {
      const styles =
          '<w:styles $_xmlNs>'
          '<w:style w:type="character" w:styleId="ColorOnly">'
          '<w:rPr><w:color w:val="FF0000"/></w:rPr></w:style>'
          '<w:style w:type="character" w:styleId="Child">'
          '<w:basedOn w:val="ColorOnly"/></w:style>'
          '<w:style w:type="character" w:styleId="ExplicitOff">'
          '<w:basedOn w:val="ColorOnly"/>'
          '<w:rPr><w:bCs w:val="0"/></w:rPr></w:style>'
          '</w:styles>';
      String convert(String style, String direct, String text) => docxToText(
        _buildDocx(
          _utf8Xml(runWithProps('<w:rStyle w:val="$style"/>$direct', text)),
          stylesXmlBytes: _utf8Xml(styles),
        ),
        'בדיקה',
      ).split('\n').last;

      expect(convert('ColorOnly', '<w:b/>', 'עברית'), '<b>עברית</b>');
      expect(convert('Child', '<w:bCs/>', 'ABC'), '<b>ABC</b>');
      expect(convert('ExplicitOff', '<w:b/>', 'עברית'), 'עברית');
    });

    test('w:bCs בלבד (בלי w:b) מומר ל-<b>', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(runWithProps('<w:bCs/>', 'מודגש'))),
        'ב',
      );
      expect(result, contains('<b>מודגש</b>'));
    });

    test('w:iCs בלבד (בלי w:i) מומר ל-<i>', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(runWithProps('<w:iCs/>', 'נטוי'))),
        'ב',
      );
      expect(result, contains('<i>נטוי</i>'));
    });

    test('w:strike מומר ל-<s>', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(runWithProps('<w:strike/>', 'חוצה'))),
        'ב',
      );
      expect(result, contains('<s>חוצה</s>'));
    });
  });

  group('docxToText - ניקוי תגים לא נתמכים', () {
    String runWithProps(String props, String text) =>
        '''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document $_xmlNs>
  <w:body>
    <w:p><w:r><w:rPr>$props</w:rPr><w:t>$text</w:t></w:r></w:p>
  </w:body>
</w:document>''';

    test('צבע שחור (000000) לא נפלט כ-span', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(runWithProps('<w:color w:val="000000"/>', 'טקסט'))),
        'ב',
      );
      expect(result, contains('טקסט'));
      expect(result, isNot(contains('color')));
    });

    test('גופן (rFonts) לא נפלט כ-font-family', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(
            runWithProps('<w:rFonts w:ascii="David" w:cs="David"/>', 'טקסט'),
          ),
        ),
        'ב',
      );
      expect(result, contains('טקסט'));
      expect(result, isNot(contains('font-family')));
    });

    test('צבע אמיתי (לא שחור) כן נשמר', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(runWithProps('<w:color w:val="FF0000"/>', 'אדום'))),
        'ב',
      );
      expect(result, contains('color:#FF0000'));
    });
  });

  group('docxToText - מעברי שורה ורשימות', () {
    test('w:br בתוך פסקה מומר ל-<br>', () {
      final xml =
          '''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document $_xmlNs>
  <w:body>
    <w:p><w:r><w:t>שורה א</w:t><w:br/><w:t>שורה ב</w:t></w:r></w:p>
  </w:body>
</w:document>''';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('שורה א<br>שורה ב'));
    });

    test('פריט רשימה מקבל קידומת תבליט בלי <ul>', () {
      final xml =
          '''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document $_xmlNs>
  <w:body>
    <w:p>
      <w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr>
      <w:r><w:t>פריט</w:t></w:r>
    </w:p>
  </w:body>
</w:document>''';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('• פריט'));
      expect(result, isNot(contains('<ul>')));
      expect(result, isNot(contains('<li>')));
    });
  });

  group('docxToText - טבלאות ועמידות', () {
    test('תוכן טבלה אינו זולג ומתערבב עם הזרם הרגיל', () {
      final xml =
          '''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document $_xmlNs>
  <w:body>
    <w:p><w:r><w:t>פסקת גוף</w:t></w:r></w:p>
    <w:tbl>
      <w:tr>
        <w:tc><w:p><w:r><w:t>תא1</w:t></w:r></w:p></w:tc>
        <w:tc><w:p><w:r><w:t>תא2</w:t></w:r></w:p></w:tc>
      </w:tr>
    </w:tbl>
  </w:body>
</w:document>''';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      // הטבלה נפלטת כ-<table> אחד (שורה אחת), עם תאים, ולא זולגת לזרם.
      expect(result, contains('<table'));
      expect(result, contains('<td'));
      expect(result, contains('תא1'));
      expect(result, contains('תא2'));
      expect(result, contains('פסקת גוף'));
      // כל הטבלה בשורה לוגית אחת (כי שורה = widget בקורא).
      final tableLine = result
          .split('\n')
          .firstWhere((l) => l.contains('<table'));
      expect(tableLine, contains('</table>'));
    });

    test('XML פגום זורק חריגה מוקלדת ואינו מחזיר כותרת בלבד', () {
      // פלט "כותרת בלבד" נראה כמו ספר תקין וריק: הוא נשמר במטמון ל-90 יום,
      // מאונדקס, ומסמן כל הערה אישית שמעבר לשורה 1 כחסרה — לצמיתות.
      final docx = _buildDocx(_utf8Xml('<w:document not-closed'));

      expect(
        () => docxToText(docx, 'כותרת'),
        throwsA(isA<CorruptedDocumentException>()),
      );
    });
  });

  group('docxToText - טבלאות עשירות', () {
    String cell(String text, {String tcPr = ''}) =>
        '<w:tc><w:tcPr>$tcPr</w:tcPr><w:p><w:r><w:t>$text</w:t></w:r></w:p></w:tc>';
    String table(String inner, {String tblPr = ''}) =>
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:document $_xmlNs><w:body><w:tbl><w:tblPr>$tblPr</w:tblPr>'
        '$inner</w:tbl></w:body></w:document>';

    test('מיזוג אופקי (gridSpan) → colspan', () {
      final xml = table(
        '<w:tr>'
        '${cell("ממוזג", tcPr: "<w:gridSpan w:val=\"2\"/>")}'
        '</w:tr>',
      );
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('colspan="2"'));
      expect(result, contains('ממוזג'));
    });

    test('מיזוג אנכי (vMerge) → rowspan', () {
      final xml = table(
        '<w:tr>'
        '${cell("גובה", tcPr: "<w:vMerge w:val=\"restart\"/>")}'
        '${cell("ימין1")}</w:tr>'
        '<w:tr>'
        '${cell("", tcPr: "<w:vMerge/>")}'
        '${cell("ימין2")}</w:tr>',
      );
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('rowspan="2"'));
      // תא ההמשך אינו נפלט בנפרד (אין td ריק שני)
      expect('גובה'.allMatches(result), hasLength(1));
    });

    test('רקע תא (w:shd) → background-color', () {
      final xml = table(
        '<w:tr>'
        '${cell("צבעוני", tcPr: "<w:shd w:fill=\"FFFF00\"/>")}'
        '</w:tr>',
      );
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('background-color: #FFFF00'));
    });

    test('שורת כותרת (tblHeader) → <th>', () {
      final xml = table(
        '<w:tr><w:trPr><w:tblHeader/></w:trPr>'
        '${cell("כותרת")}</w:tr>',
      );
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('<th'));
      expect(result, contains('כותרת'));
    });

    test('טבלה RTL (bidiVisual) → dir="rtl"', () {
      final xml = table(
        '<w:tr>${cell("ימני")}</w:tr>',
        tblPr: '<w:bidiVisual/>',
      );
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('<table dir="rtl"'));
    });
  });

  group('docxToText - תמונות מוטמעות (offline)', () {
    // ה-namespaces הדרושים לזיהוי a:blip ו-r:embed.
    const imgNs =
        '$_xmlNs '
        'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';

    Uint8List buildWithImage(String target, List<int> imageBytes) {
      final docXml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $imgNs><w:body><w:p><w:r><w:drawing>'
          '<a:blip r:embed="rId1"/></w:drawing></w:r></w:p></w:body>'
          '</w:document>';
      final relsXml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" '
          'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" '
          'Target="$target"/></Relationships>';
      final encoder = ZipEncoder();
      final archive = Archive();
      final doc = utf8.encode(docXml);
      final rels = utf8.encode(relsXml);
      archive.addFile(ArchiveFile('word/document.xml', doc.length, doc));
      archive.addFile(
        ArchiveFile('word/_rels/document.xml.rels', rels.length, rels),
      );
      archive.addFile(
        ArchiveFile(
          'word/${target.startsWith('/') ? target.substring(1) : target}',
          imageBytes.length,
          imageBytes,
        ),
      );
      return Uint8List.fromList(encoder.encode(archive));
    }

    test('תמונת PNG מוטמעת → <img> עם data URI (base64, ללא אינטרנט)', () {
      final png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]; // חתימת PNG
      final result = docxToText(buildWithImage('media/image1.png', png), 'ב');
      expect(result, contains('<img src="data:image/png;base64,'));
      // לא קישור חיצוני — הכל מוטמע
      expect(result, isNot(contains('http')));
    });

    test('תמונת JPEG → data:image/jpeg', () {
      final jpg = [0xFF, 0xD8, 0xFF];
      final result = docxToText(buildWithImage('media/pic.jpeg', jpg), 'ב');
      expect(result, contains('data:image/jpeg;base64,'));
    });

    test('פורמט לא נתמך (EMF) אינו נפלט כתמונה', () {
      final emf = [0x01, 0x00, 0x00, 0x00];
      final result = docxToText(buildWithImage('media/image1.emf', emf), 'ב');
      expect(result, isNot(contains('<img')));
    });
  });

  group('docxToText - רשימות ממוספרות מקוננות', () {
    // בונה numbering.xml עם רמות נתונות (כולן numId=1 → abstractNumId=0).
    String numberingXml(List<List<String>> levels, {String start = '1'}) {
      final lvls = <String>[];
      for (var i = 0; i < levels.length; i++) {
        lvls.add(
          '<w:lvl w:ilvl="$i"><w:start w:val="$start"/>'
          '<w:numFmt w:val="${levels[i][0]}"/>'
          '<w:lvlText w:val="${levels[i][1]}"/></w:lvl>',
        );
      }
      return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:numbering $_xmlNs><w:abstractNum w:abstractNumId="0">'
          '${lvls.join()}</w:abstractNum>'
          '<w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>'
          '</w:numbering>';
    }

    String item(int ilvl, String text) =>
        '<w:p><w:pPr><w:numPr><w:ilvl w:val="$ilvl"/>'
        '<w:numId w:val="1"/></w:numPr></w:pPr>'
        '<w:r><w:t>$text</w:t></w:r></w:p>';

    Uint8List build(String body, String numbering) {
      final docXml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body>$body</w:body></w:document>';
      final encoder = ZipEncoder();
      final archive = Archive();
      final d = utf8.encode(docXml);
      final n = utf8.encode(numbering);
      archive.addFile(ArchiveFile('word/document.xml', d.length, d));
      archive.addFile(ArchiveFile('word/numbering.xml', n.length, n));
      return Uint8List.fromList(encoder.encode(archive));
    }

    test('מספור decimal רץ: 1. 2. 3.', () {
      final num = numberingXml([
        ['decimal', '%1.'],
      ]);
      final result = docxToText(
        build('${item(0, "ראשון")}${item(0, "שני")}${item(0, "שלישי")}', num),
        'ב',
      );
      expect(result, contains('1. ראשון'));
      expect(result, contains('2. שני'));
      expect(result, contains('3. שלישי'));
    });

    test('multilevel מקונן: 1. ואז 1.1. ואז 1.1.1.', () {
      final num = numberingXml([
        ['decimal', '%1.'],
        ['decimal', '%1.%2.'],
        ['decimal', '%1.%2.%3.'],
      ]);
      final result = docxToText(
        build(
          '${item(0, "א")}${item(1, "ב")}${item(2, "ג")}${item(1, "ד")}',
          num,
        ),
        'ב',
      );
      expect(result, contains('1. א'));
      expect(result, contains('1.1. ב'));
      expect(result, contains('1.1.1. ג'));
      expect(result, contains('1.2. ד'), reason: 'חזרה לרמה 1 ממשיכה ל-1.2');
    });

    test('אותיות לטיניות (lowerLetter): a. b.', () {
      final num = numberingXml([
        ['lowerLetter', '%1.'],
      ]);
      final result = docxToText(
        build('${item(0, "x")}${item(0, "y")}', num),
        'ב',
      );
      expect(result, contains('a. x'));
      expect(result, contains('b. y'));
    });

    test('אותיות רומיות (upperRoman): I. II. III.', () {
      final num = numberingXml([
        ['upperRoman', '%1.'],
      ]);
      final result = docxToText(
        build('${item(0, "a")}${item(0, "b")}${item(0, "c")}', num),
        'ב',
      );
      expect(result, contains('I. a'));
      expect(result, contains('II. b'));
      expect(result, contains('III. c'));
    });

    test('אותיות עבריות (hebrew1): א. ב. ג.', () {
      final num = numberingXml([
        ['hebrew1', '%1.'],
      ]);
      final result = docxToText(
        build('${item(0, "x")}${item(0, "y")}${item(0, "z")}', num),
        'ב',
      );
      expect(result, contains('א. x'));
      expect(result, contains('ב. y'));
      expect(result, contains('ג. z'));
    });

    test('רשימה שמתחילה ממספר נתון (start=5): 5. 6.', () {
      final num = numberingXml([
        ['decimal', '%1.'],
      ], start: '5');
      final result = docxToText(
        build('${item(0, "x")}${item(0, "y")}', num),
        'ב',
      );
      expect(result, contains('5. x'));
      expect(result, contains('6. y'));
    });

    test('תבליט (bullet) נשאר •', () {
      final num = numberingXml([
        ['bullet', ''],
      ]);
      final result = docxToText(build(item(0, "פריט"), num), 'ב');
      expect(result, contains('• פריט'));
    });
  });

  group('docxToText - escaping של תוכן', () {
    test('שם ספר עם < / & מקבל escape בכותרת (לא שובר HTML)', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(_simpleDocXml('תוכן'))),
        'א < ב & ג',
      );
      expect(result, contains('<h1>א &lt; ב &amp; ג</h1>'));
      expect(result, isNot(contains('<h1>א < ב')));
    });

    test('תווי < ו-> בתוכן הופכים ל-entity ולא שוברים את ה-HTML', () {
      // ב-Word התו "<" מקודד כ-&lt; ב-XML; innerText מחזיר "<" גולמי.
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body><w:p><w:r><w:t>a &lt; b &gt; c</w:t>'
          '</w:r></w:p></w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('a &lt; b &gt; c'));
      // אין "<" גולמי שיתפרש כתגית פתיחה שבורה
      expect(result, isNot(contains('a < b')));
    });

    test('תו & בתוכן הופך ל-&amp;', () {
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body><w:p><w:r><w:t>ר&apos; &amp; כו&apos;</w:t>'
          '</w:r></w:p></w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('&amp;'));
    });
  });
}
