part of 'docx_to_otzaria_test.dart';

void _structureTests() {
  group('docxToText - מיזוג runs מפוצלים', () {
    test('שני runs מודגשים סמוכים ממוזגים ל-<b> אחד', () {
      // Word מפצל "שלום" לשני runs מודגשים — הפלט צריך להיות <b>שלום</b> אחד.
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body><w:p>'
          '<w:r><w:rPr><w:b/></w:rPr><w:t>של</w:t></w:r>'
          '<w:r><w:rPr><w:b/></w:rPr><w:t>ום</w:t></w:r>'
          '</w:p></w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('<b>שלום</b>'));
      expect(result, isNot(contains('</b><b>')));
    });

    test('runs בעיצוב שונה אינם ממוזגים', () {
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body><w:p>'
          '<w:r><w:rPr><w:b/></w:rPr><w:t>מודגש</w:t></w:r>'
          '<w:r><w:rPr><w:i/></w:rPr><w:t>נטוי</w:t></w:r>'
          '</w:p></w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('<b>מודגש</b>'));
      expect(result, contains('<i>נטוי</i>'));
    });

    test('runs סמוכים עם עיצוב זהה (צבע) ממוזגים ל-span אחד', () {
      // מבחן ביצועים: ניפוח HTML מ-runs מפוצלים של Word עם אותו עיצוב.
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body><w:p>'
          '<w:r><w:rPr><w:color w:val="FF0000"/></w:rPr><w:t>אב</w:t></w:r>'
          '<w:r><w:rPr><w:color w:val="FF0000"/></w:rPr><w:t>גד</w:t></w:r>'
          '</w:p></w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('<span style="color:#FF0000">אבגד</span>'));
      // span יחיד — לא עותק לכל run
      expect('color:#FF0000'.allMatches(result), hasLength(1));
    });

    test('עטיפה מורכבת זהה (מודגש+צבע+מרקר) ממוזגת פעם אחת', () {
      final props =
          '<w:rPr><w:bCs/><w:color w:val="1F3B6D"/>'
          '<w:highlight w:val="yellow"/></w:rPr>';
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body><w:p>'
          '<w:r>$props<w:t>חלק </w:t></w:r>'
          '<w:r>$props<w:t>שני </w:t></w:r>'
          '<w:r>$props<w:t>שלישי</w:t></w:r>'
          '</w:p></w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      // <b> אחד, span-צבע אחד, span-מרקר אחד — לא שלושה עותקים
      expect('<b>'.allMatches(result), hasLength(1));
      expect('background-color:yellow'.allMatches(result), hasLength(1));
      expect(result, contains('חלק שני שלישי'));
    });
  });

  group('docxToText - מאפייני on/off ומעלית/מורד', () {
    String runWithProps(String props, String text) =>
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:document $_xmlNs><w:body><w:p><w:r><w:rPr>$props</w:rPr>'
        '<w:t>$text</w:t></w:r></w:p></w:body></w:document>';

    test('w:b w:val="0" (ביטול ירושה) אינו מודגש', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(runWithProps('<w:b w:val="0"/>', 'רגיל'))),
        'ב',
      );
      expect(result, contains('רגיל'));
      expect(result, isNot(contains('<b>')));
    });

    test('w:b w:val="false" אינו מודגש', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(runWithProps('<w:b w:val="false"/>', 'רגיל'))),
        'ב',
      );
      expect(result, isNot(contains('<b>')));
    });

    test('w:u w:val="none" (ביטול קו תחתי) אינו עוטף ב-<u>', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(runWithProps('<w:u w:val="none"/>', 'טקסט'))),
        'ב',
      );
      expect(result, isNot(contains('<u>')));
    });

    test('w:vertAlign superscript מומר ל-<sup>', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(runWithProps('<w:vertAlign w:val="superscript"/>', 'מעלית')),
        ),
        'ב',
      );
      expect(result, contains('<sup>מעלית</sup>'));
    });

    test('w:vertAlign subscript מומר ל-<sub>', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(runWithProps('<w:vertAlign w:val="subscript"/>', 'מורד')),
        ),
        'ב',
      );
      expect(result, contains('<sub>מורד</sub>'));
    });

    test('טקסט מוסתר (w:vanish) אינו מוצג', () {
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body><w:p>'
          '<w:r><w:t>גלוי</w:t></w:r>'
          '<w:r><w:rPr><w:vanish/></w:rPr><w:t>מוסתר</w:t></w:r>'
          '</w:p></w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('גלוי'));
      expect(result, isNot(contains('מוסתר')));
    });
  });

  group('docxToText - מרקר ויישור', () {
    String runWithProps(String props, String text) =>
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:document $_xmlNs><w:body><w:p><w:r><w:rPr>$props</w:rPr>'
        '<w:t>$text</w:t></w:r></w:p></w:body></w:document>';

    test('w:highlight=yellow מומר לרקע צבעוני', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(runWithProps('<w:highlight w:val="yellow"/>', 'מסומן')),
        ),
        'ב',
      );
      expect(result, contains('background-color:yellow'));
      expect(result, contains('מסומן'));
    });

    test('w:highlight=darkYellow ממופה ל-HEX (אין שם CSS)', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(runWithProps('<w:highlight w:val="darkYellow"/>', 'כהה')),
        ),
        'ב',
      );
      expect(result, contains('background-color:#808000'));
    });

    test('w:highlight=none אינו יוצר רקע', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(runWithProps('<w:highlight w:val="none"/>', 'רגיל')),
        ),
        'ב',
      );
      expect(result, isNot(contains('background-color')));
    });

    test('פסקת גוף עם jc=center מתקבלת מיושרת למרכז', () {
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body><w:p>'
          '<w:pPr><w:jc w:val="center"/></w:pPr>'
          '<w:r><w:t>שירת הים</w:t></w:r></w:p></w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('text-align: center'));
      expect(result, contains('שירת הים'));
    });

    test('כותרת ממורכזת לא נעטפת ב-div (נשמר זיהוי <h>)', () {
      // כותרת עם jc=center חייבת להישאר <h..> בתחילת השורה כדי ש-TocParser יזהה.
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body><w:p>'
          '<w:pPr><w:pStyle w:val="Heading1"/><w:jc w:val="center"/></w:pPr>'
          '<w:r><w:t>פרק</w:t></w:r></w:p></w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('<h1>פרק</h1>'));
      expect(result, isNot(contains('text-align')));
    });

    test('jc=right מתקבל מיושר לימין', () {
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body><w:p>'
          '<w:pPr><w:jc w:val="right"/></w:pPr>'
          '<w:r><w:t>ימין</w:t></w:r></w:p></w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('text-align: right'));
    });

    test('jc=left מתקבל מיושר לשמאל', () {
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body><w:p>'
          '<w:pPr><w:jc w:val="left"/></w:pPr>'
          '<w:r><w:t>שמאל</w:t></w:r></w:p></w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('text-align: left'));
    });
  });

  group('docxToText - סוגי קווים תחתונים וקו חוצה', () {
    String runWithProps(String props, String text) =>
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:document $_xmlNs><w:body><w:p><w:r><w:rPr>$props</w:rPr>'
        '<w:t>$text</w:t></w:r></w:p></w:body></w:document>';

    test('קו תחתי כפול → text-decoration underline double', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(runWithProps('<w:u w:val="double"/>', 'כפול'))),
        'ב',
      );
      expect(result, contains('text-decoration: underline double'));
    });

    test('קו תחתי מנוקד (dotted) → dotted', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(runWithProps('<w:u w:val="dotted"/>', 'מנוקד'))),
        'ב',
      );
      expect(result, contains('underline dotted'));
    });

    test('קו תחתי מקווקו (dash) → dashed', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(runWithProps('<w:u w:val="dash"/>', 'מקווקו'))),
        'ב',
      );
      expect(result, contains('underline dashed'));
    });

    test('קו תחתי גלי (wave) → wavy', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(runWithProps('<w:u w:val="wave"/>', 'גלי'))),
        'ב',
      );
      expect(result, contains('underline wavy'));
    });

    test('קו תחתי עבה (thick) → thickness', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(runWithProps('<w:u w:val="thick"/>', 'עבה'))),
        'ב',
      );
      expect(result, contains('text-decoration-thickness'));
    });

    test('קו תחתי צבעוני → text-decoration-color', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(
            runWithProps('<w:u w:val="single" w:color="FF0000"/>', 'צבעוני'),
          ),
        ),
        'ב',
      );
      expect(result, contains('text-decoration-color: #FF0000'));
    });

    test('קו תחתי single רגיל נשאר <u> (ניתן למיזוג)', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(runWithProps('<w:u w:val="single"/>', 'רגיל'))),
        'ב',
      );
      expect(result, contains('<u>רגיל</u>'));
    });

    test('קו חוצה כפול (dstrike) → line-through double', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(runWithProps('<w:dstrike/>', 'חוצה כפול'))),
        'ב',
      );
      expect(result, contains('text-decoration: line-through double'));
    });
  });

  group('docxToText - מבנים מקוננים (sdt וטבלאות מקוננות)', () {
    test('פסקה בתוך w:sdt (בקרת תוכן) אינה נשמטת', () {
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body>'
          '<w:p><w:r><w:t>לפני</w:t></w:r></w:p>'
          '<w:sdt><w:sdtContent>'
          '<w:p><w:r><w:t>בתוך בקרת תוכן</w:t></w:r></w:p>'
          '</w:sdtContent></w:sdt>'
          '<w:p><w:r><w:t>אחרי</w:t></w:r></w:p>'
          '</w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('לפני'));
      expect(
        result,
        contains('בתוך בקרת תוכן'),
        reason: 'תוכן עטוף ב-sdt לא נאבד',
      );
      expect(result, contains('אחרי'));
    });

    test('טבלה בתוך w:sdt אינה נשמטת', () {
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body><w:sdt><w:sdtContent>'
          '<w:tbl><w:tr><w:tc><w:p><w:r><w:t>תא-בסדט</w:t></w:r></w:p></w:tc>'
          '</w:tr></w:tbl>'
          '</w:sdtContent></w:sdt></w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('<table'));
      expect(result, contains('תא-בסדט'));
    });

    test('טבלה מקוננת בתוך תא — תוכנה הפנימי נשמר', () {
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body><w:tbl><w:tr><w:tc>'
          '<w:p><w:r><w:t>חיצוני</w:t></w:r></w:p>'
          '<w:tbl><w:tr><w:tc><w:p><w:r><w:t>פנימי</w:t></w:r></w:p></w:tc>'
          '</w:tr></w:tbl>'
          '</w:tc></w:tr></w:tbl></w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('חיצוני'));
      expect(result, contains('פנימי'), reason: 'תוכן טבלה מקוננת לא נאבד');
      // שתי טבלאות (חיצונית + מקוננת)
      expect('<table'.allMatches(result).length, greaterThanOrEqualTo(2));
    });

    test('שורת טבלה עטופה ב-w:sdt אינה נשמטת', () {
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body><w:tbl>'
          '<w:tr><w:tc><w:p><w:r><w:t>רגילה</w:t></w:r></w:p></w:tc></w:tr>'
          '<w:sdt><w:sdtContent>'
          '<w:tr><w:tc><w:p><w:r><w:t>בתוך-סדט</w:t></w:r></w:p></w:tc></w:tr>'
          '</w:sdtContent></w:sdt>'
          '</w:tbl></w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('רגילה'));
      expect(
        result,
        contains('בתוך-סדט'),
        reason: 'שורת טבלה עטופה ב-sdt לא נאבדת',
      );
    });

    test('תא טבלה עטוף ב-w:sdt אינו נשמט', () {
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body><w:tbl><w:tr>'
          '<w:tc><w:p><w:r><w:t>תא-א</w:t></w:r></w:p></w:tc>'
          '<w:sdt><w:sdtContent>'
          '<w:tc><w:p><w:r><w:t>תא-סדט</w:t></w:r></w:p></w:tc>'
          '</w:sdtContent></w:sdt>'
          '</w:tr></w:tbl></w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('תא-א'));
      expect(result, contains('תא-סדט'), reason: 'תא עטוף ב-sdt לא נאבד');
    });
  });

  group('docxToText - תגיות אוצריא מילוליות', () {
    test('תגיות אוצריא שהוקלדו כטקסט מופעלות כעיצוב אמיתי', () {
      // ב-XML של המסמך התגית מופיעה כ-entities — כלומר טקסט גלוי במסמך Word.
      final docx = _buildDocx(
        _utf8Xml(
          _simpleDocXml(
            '&lt;big&gt;&lt;b&gt;יתגבר כארי&lt;/b&gt;&lt;/big&gt; לעמוד בבקר',
          ),
        ),
      );
      final result = docxToText(docx, 'ב');

      expect(result, contains('<big><b>יתגבר כארי</b></big>'));
      expect(result, isNot(contains('&lt;big&gt;')));
    });

    test('תגית כותרת מילולית הופכת לכותרת אמיתית (וזמינה ל-TocParser)', () {
      final docx = _buildDocx(
        _utf8Xml(_simpleDocXml('&lt;h4&gt;סעיף א&lt;/h4&gt;')),
      );
      final result = docxToText(docx, 'ב');

      expect(result, contains('<h4>סעיף א</h4>'));
      expect(result, isNot(contains('&lt;h4&gt;')));
    });

    test('תגית שפוצלה בין כמה runs מזוהה לאחר האיחוד', () {
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body><w:p>'
          '<w:r><w:t xml:space="preserve">&lt;bi</w:t></w:r>'
          '<w:r><w:t xml:space="preserve">g&gt;מילה&lt;/big&gt;</w:t></w:r>'
          '</w:p></w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');

      expect(result, contains('<big>מילה</big>'));
    });

    test('סוגריים מחודדים שאינם תגית אוצריא נשארים escaped', () {
      final docx = _buildDocx(
        _utf8Xml(_simpleDocXml('נוסחה: a&lt;x&gt; וגם &lt;תנאי&gt; וטקסט')),
      );
      final result = docxToText(docx, 'ב');

      expect(result, contains('a&lt;x&gt;'));
      expect(result, contains('&lt;תנאי&gt;'));
      expect(result, isNot(contains('<x>')));
    });
  });

  group('docxToText - תיבות-טקסט (textbox / shape)', () {
    const drawNs =
        '$_xmlNs '
        'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';

    test('טקסט בתוך תיבת-טקסט מוצג במסגרת (div) ולא נכפל', () {
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $drawNs><w:body><w:p><w:r><w:drawing>'
          '<w:txbxContent>'
          '<w:p><w:r><w:t>טקסט בתוך מסגרת</w:t></w:r></w:p>'
          '</w:txbxContent></w:drawing></w:r></w:p></w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('טקסט בתוך מסגרת'));
      expect(result, contains('border:'), reason: 'נעטף במסגרת');
      // לא מופיע פעמיים (פעם inline ופעם בתיבה)
      expect('טקסט בתוך מסגרת'.allMatches(result), hasLength(1));
    });

    test('מסגרת-רקע דקורטיבית (behindDoc) מדולגת — לא בלוק ריק', () {
      final docXml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $drawNs '
          'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing">'
          '<w:body>'
          '<w:p><w:r><w:drawing>'
          '<wp:anchor behindDoc="1"><a:blip r:embed="rId1"/></wp:anchor>'
          '</w:drawing></w:r></w:p>'
          '<w:p><w:r><w:t>כותרת הספר</w:t></w:r></w:p>'
          '</w:body></w:document>';
      final relsXml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" '
          'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" '
          'Target="media/i.png"/></Relationships>';
      final encoder = ZipEncoder();
      final archive = Archive();
      final d = utf8.encode(docXml);
      final rels = utf8.encode(relsXml);
      final png = [0x89, 0x50, 0x4E, 0x47];
      archive.addFile(ArchiveFile('word/document.xml', d.length, d));
      archive.addFile(
        ArchiveFile('word/_rels/document.xml.rels', rels.length, rels),
      );
      archive.addFile(ArchiveFile('word/media/i.png', png.length, png));
      final result = docxToText(
        Uint8List.fromList(encoder.encode(archive)),
        'ב',
      );
      expect(result, contains('כותרת הספר'), reason: 'הטקסט נשמר');
      expect(
        result,
        isNot(contains('<img')),
        reason: 'מסגרת-הרקע מדולגת — לא מוצגת כבלוק ריק',
      );
    });

    test('תיבת-טקסט עם תמונת-רקע → טקסט על background-image', () {
      final docXml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $drawNs><w:body><w:p><w:r><w:drawing>'
          '<a:blip r:embed="rId1"/>'
          '<w:txbxContent>'
          '<w:p><w:r><w:t>על התמונה</w:t></w:r></w:p>'
          '</w:txbxContent></w:drawing></w:r></w:p></w:body></w:document>';
      final relsXml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" '
          'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" '
          'Target="media/i.png"/></Relationships>';
      final encoder = ZipEncoder();
      final archive = Archive();
      final d = utf8.encode(docXml);
      final rels = utf8.encode(relsXml);
      final png = [0x89, 0x50, 0x4E, 0x47];
      archive.addFile(ArchiveFile('word/document.xml', d.length, d));
      archive.addFile(
        ArchiveFile('word/_rels/document.xml.rels', rels.length, rels),
      );
      archive.addFile(ArchiveFile('word/media/i.png', png.length, png));
      final result = docxToText(
        Uint8List.fromList(encoder.encode(archive)),
        'ב',
      );
      expect(result, contains('על התמונה'));
      expect(
        result,
        contains('background-image: url(data:image/png;base64,'),
        reason: 'הטקסט על תמונת-רקע מוטמעת',
      );
    });

    test('תמונה inline בתוך תיבת-טקסט אינה מזוהה כתמונת-רקע', () {
      final docXml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $drawNs><w:body><w:p><w:r><w:drawing>'
          '<w:txbxContent>'
          '<w:p><w:r><w:t>לפני תמונה</w:t></w:r>'
          '<w:r><w:drawing><a:blip r:embed="rId1"/></w:drawing></w:r>'
          '</w:p>'
          '</w:txbxContent></w:drawing></w:r></w:p></w:body></w:document>';
      final relsXml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" '
          'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" '
          'Target="media/i.png"/></Relationships>';
      final encoder = ZipEncoder();
      final archive = Archive();
      final d = utf8.encode(docXml);
      final rels = utf8.encode(relsXml);
      final png = [0x89, 0x50, 0x4E, 0x47];
      archive.addFile(ArchiveFile('word/document.xml', d.length, d));
      archive.addFile(
        ArchiveFile('word/_rels/document.xml.rels', rels.length, rels),
      );
      archive.addFile(ArchiveFile('word/media/i.png', png.length, png));
      final result = docxToText(
        Uint8List.fromList(encoder.encode(archive)),
        'ב',
      );
      expect(result, contains('לפני תמונה'));
      expect(
        result,
        contains('<img src="data:image/png;base64,'),
        reason: 'תמונה בתוך תוכן התיבה נשארת inline',
      );
      expect(
        result,
        isNot(contains('background-image')),
        reason: 'רק תמונה מחוץ ל-txbxContent משמשת כרקע לתיבה',
      );
    });

    test('תיבת-טקסט ריקה עם תמונה → <img> רגיל ולא div ריק', () {
      final docXml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $drawNs><w:body><w:p><w:r><w:drawing>'
          '<a:blip r:embed="rId1"/>'
          '<w:txbxContent><w:p></w:p></w:txbxContent>'
          '</w:drawing></w:r></w:p></w:body></w:document>';
      final relsXml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" '
          'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" '
          'Target="media/i.png"/></Relationships>';
      final encoder = ZipEncoder();
      final archive = Archive();
      final d = utf8.encode(docXml);
      final rels = utf8.encode(relsXml);
      final png = [0x89, 0x50, 0x4E, 0x47];
      archive.addFile(ArchiveFile('word/document.xml', d.length, d));
      archive.addFile(
        ArchiveFile('word/_rels/document.xml.rels', rels.length, rels),
      );
      archive.addFile(ArchiveFile('word/media/i.png', png.length, png));
      final result = docxToText(
        Uint8List.fromList(encoder.encode(archive)),
        'ב',
      );
      expect(
        result,
        contains('<img src="data:image/png;base64,'),
        reason: 'תיבה ריקה מטקסט → התמונה כ-<img> רגיל',
      );
      expect(
        result,
        isNot(contains('background-image')),
        reason: 'לא div ריק עם background-image (חסר גובה, לא מציג)',
      );
    });

    test('תיבת-טקסט בקידומת namespace אחרת אינה מוכפלת', () {
      // Word כותב את אותה תיבה פעמיים לתאימות, לעיתים בקידומות שונות
      // (`w:txbxContent` ו-`wne:txbxContent`). זיהוי לפי קידומת אחת בלבד
      // השאיר את השנייה כטקסט חופשי — כלומר כפילות של כל תוכן התיבות.
      final xml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $drawNs '
          'xmlns:wne="http://schemas.microsoft.com/office/word/2006/wordml">'
          '<w:body><w:p><w:r>'
          '<w:pict><v:shape><v:textbox><w:txbxContent>'
          '<w:p><w:r><w:t>בתיבה</w:t></w:r></w:p>'
          '</w:txbxContent></v:textbox></v:shape></w:pict>'
          '<w:drawing><wp:txbx><wne:txbxContent>'
          '<w:p><w:r><w:t>בתיבה</w:t></w:r></w:p>'
          '</wne:txbxContent></wp:txbx></w:drawing>'
          '</w:r></w:p></w:body></w:document>';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect('בתיבה'.allMatches(result).length, 1);
      expect(result, contains('border: 1px solid #999; padding: 8px'));
    });

    test('מילוי-תמונה של VML הוא רקע התיבה, גם ביעד "חיצוני"', () {
      // Word כותב למילוי-תמונה יחס עם TargetMode="External" שנתיבו מפנה
      // לחבילה עצמה (`ooxWord://…`). בלי נרמול הנתיב תמונת הרקע אובדת.
      final docXml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $drawNs><w:body><w:p><w:r><w:pict>'
          '<v:shape><v:fill r:id="rId1" type="frame"/>'
          '<v:textbox><w:txbxContent>'
          '<w:p><w:r><w:t>על הרקע</w:t></w:r></w:p>'
          '</w:txbxContent></v:textbox></v:shape>'
          '</w:pict></w:r></w:p></w:body></w:document>';
      final relsXml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" '
          'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" '
          'Target="ooxWord://word/media/i.png" TargetMode="External"/>'
          '</Relationships>';
      final archive = Archive();
      final d = utf8.encode(docXml);
      final rels = utf8.encode(relsXml);
      final png = [0x89, 0x50, 0x4E, 0x47];
      archive.addFile(ArchiveFile('word/document.xml', d.length, d));
      archive.addFile(
        ArchiveFile('word/_rels/document.xml.rels', rels.length, rels),
      );
      archive.addFile(ArchiveFile('word/media/i.png', png.length, png));
      final result = docxToText(
        Uint8List.fromList(ZipEncoder().encode(archive)),
        'ב',
      );
      expect(result, contains('background-image: url(data:image/png;base64,'));
      expect(result, contains('על הרקע'));
    });

    test('יעד חיצוני אמיתי אינו מוטמע ואינו נקרא מהרשת', () {
      final docXml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $drawNs><w:body><w:p><w:r><w:drawing>'
          '<a:blip r:embed="rId1"/></w:drawing></w:r></w:p>'
          '</w:body></w:document>';
      final relsXml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" '
          'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" '
          'Target="https://example.com/i.png" TargetMode="External"/>'
          '</Relationships>';
      final archive = Archive();
      final d = utf8.encode(docXml);
      final rels = utf8.encode(relsXml);
      archive.addFile(ArchiveFile('word/document.xml', d.length, d));
      archive.addFile(
        ArchiveFile('word/_rels/document.xml.rels', rels.length, rels),
      );
      final result = docxToText(
        Uint8List.fromList(ZipEncoder().encode(archive)),
        'ב',
      );
      expect(result, isNot(contains('<img')));
      expect(result, isNot(contains('example.com')));
    });
  });

  group('יישור לוגי (w:jc start/end)', () {
    String convert(String pPr) => docxToText(
      _buildDocx(
        _utf8Xml(
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body><w:p><w:pPr>$pPr</w:pPr>'
          '<w:r><w:t>טקסט</w:t></w:r></w:p></w:body></w:document>',
        ),
      ),
      'ב',
    );

    test('בפסקה LTR (ברירת המחדל): end→ימין, start→שמאל', () {
      expect(
        convert('<w:jc w:val="end"/>'),
        contains('<div style="text-align: right;">'),
      );
      expect(
        convert('<w:jc w:val="start"/>'),
        contains('<div style="text-align: left;">'),
      );
    });

    test('בפסקה RTL יישור לוגי מדולג — מפיקי המסמכים חלוקים בפירושו', () {
      expect(convert('<w:bidi/><w:jc w:val="end"/>'), isNot(contains('<div')));
      expect(
        convert('<w:bidi/><w:jc w:val="start"/>'),
        isNot(contains('<div')),
      );
    });

    test('w:bidi מבוטל (val=0) חוזר לכיוון LTR', () {
      expect(
        convert('<w:bidi w:val="0"/><w:jc w:val="end"/>'),
        contains('<div style="text-align: right;">'),
      );
    });

    test('ערכים פיזיים ו-both אינם מושפעים מהכיוון', () {
      expect(
        convert('<w:bidi/><w:jc w:val="right"/>'),
        contains('<div style="text-align: right;">'),
      );
      expect(convert('<w:jc w:val="both"/>'), isNot(contains('<div')));
    });
  });
  // issue #1239: פורמט מספור ההערות של המסמך — ברירת המחדל ב-settings.xml,
  // ועקיפה אפשרית ב-w:sectPr.
  group('פורמט מספור הערות השוליים', () {
    List<int> footnotesXml(int count) {
      final notes = <String>[];
      for (var i = 1; i <= count; i++) {
        notes.add(
          '<w:footnote w:id="$i"><w:p><w:r><w:t>גוף $i</w:t></w:r></w:p>'
          '</w:footnote>',
        );
      }
      return _utf8Xml(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:footnotes $_xmlNs>${notes.join()}</w:footnotes>',
      );
    }

    String documentXml({String sectPr = '', int count = 1}) {
      final refs = <String>[];
      for (var i = 1; i <= count; i++) {
        refs.add('<w:r><w:footnoteReference w:id="$i"/></w:r>');
      }
      return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body>'
          '<w:p><w:r><w:t>פסקה</w:t></w:r>${refs.join()}</w:p>'
          '$sectPr'
          '</w:body></w:document>';
    }

    List<int> settingsXml(String numFmt) => _utf8Xml(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:settings $_xmlNs><w:footnotePr>'
      '<w:numFmt w:val="$numFmt"/>'
      '</w:footnotePr></w:settings>',
    );

    test('בלי settings.xml — מספור בספרות', () {
      final out = docxToText(
        _buildDocx(_utf8Xml(documentXml()), footnotesXmlBytes: footnotesXml(1)),
        'ספר',
      );

      expect(out, contains('<sup class="footnote-marker">1</sup>'));
    });

    test('hebrew1 ב-settings.xml — מספור באותיות עבריות', () {
      final out = docxToText(
        _buildDocx(
          _utf8Xml(documentXml(count: 2)),
          footnotesXmlBytes: footnotesXml(2),
          settingsXmlBytes: settingsXml('hebrew1'),
        ),
        'ספר',
      );

      expect(out, contains('<sup class="footnote-marker">א</sup>'));
      expect(out, contains('<sup class="footnote-marker">ב</sup>'));
      expect(out, isNot(contains('>1</sup>')));
    });

    test('w:sectPr עוקף את settings.xml', () {
      final out = docxToText(
        _buildDocx(
          _utf8Xml(
            documentXml(
              sectPr:
                  '<w:sectPr><w:footnotePr>'
                  '<w:numFmt w:val="upperLetter"/>'
                  '</w:footnotePr></w:sectPr>',
            ),
          ),
          footnotesXmlBytes: footnotesXml(1),
          settingsXmlBytes: settingsXml('hebrew1'),
        ),
        'ספר',
      );

      expect(out, contains('<sup class="footnote-marker">A</sup>'));
    });

    test('w:sectPr בלי numFmt אינו מבטל את settings.xml', () {
      final out = docxToText(
        _buildDocx(
          _utf8Xml(
            documentXml(
              sectPr:
                  '<w:sectPr><w:footnotePr>'
                  '<w:numRestart w:val="eachPage"/>'
                  '</w:footnotePr></w:sectPr>',
            ),
          ),
          footnotesXmlBytes: footnotesXml(1),
          settingsXmlBytes: settingsXml('hebrew1'),
        ),
        'ספר',
      );

      expect(out, contains('<sup class="footnote-marker">א</sup>'));
    });

    // numFmt=none היה מייצר סימון ריק, ושכבת התצוגה מזהה הערה לפי הצמידות
    // בין הסימון לגוף — ולכן ההערה כולה הייתה נעלמת.
    test('numFmt=none חוזר לספרות ולא לסימון ריק', () {
      final out = docxToText(
        _buildDocx(
          _utf8Xml(documentXml()),
          footnotesXmlBytes: footnotesXml(1),
          settingsXmlBytes: settingsXml('none'),
        ),
        'ספר',
      );

      expect(out, contains('<sup class="footnote-marker">1</sup>'));
    });

    test('settings.xml פגום אינו מפיל את ההמרה', () {
      final out = docxToText(
        _buildDocx(
          _utf8Xml(documentXml()),
          footnotesXmlBytes: footnotesXml(1),
          settingsXmlBytes: _utf8Xml('<w:settings'),
        ),
        'ספר',
      );

      expect(out, contains('<sup class="footnote-marker">1</sup>'));
    });
  });
}
