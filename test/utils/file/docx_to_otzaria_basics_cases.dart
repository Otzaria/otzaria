part of 'docx_to_otzaria_test.dart';

void _basicTests() {
  group('docxToText - קידוד', () {
    test('ממיר DOCX עם עברית UTF-8 תקינה', () {
      final docx = _buildDocx(_utf8Xml(_simpleDocXml('בדיקה')));
      final result = docxToText(docx, 'ספר');

      expect(result, contains('<h1>ספר</h1>'));
      expect(result.split('\n'), contains('בדיקה'));
    });

    test(
      'ממיר DOCX עם עברית Windows-1255 (fallback) ומחזיר טקסט עברי תקין',
      () {
        // XML header declares UTF-8 but text bytes are Windows-1255 — the exact
        // bug seen in the real בדיקה.docx file.
        final xmlBytes = _cp1255Xml(
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
              '<w:document $_xmlNs><w:body><w:p><w:r><w:t>',
          _cp1255Bedika,
          '</w:t></w:r></w:p></w:body></w:document>',
        );
        final docx = _buildDocx(xmlBytes);
        final result = docxToText(docx, 'ספר');

        expect(result, contains('<h1>ספר</h1>'));
        expect(result.split('\n'), contains('בדיקה'));
      },
    );

    test('כותרת הספר מופיעה כ-h1 בתחילת הפלט', () {
      final docx = _buildDocx(_utf8Xml(_simpleDocXml('שלום')));
      final result = docxToText(docx, 'כותרת בדיקה');

      expect(result.trimLeft(), startsWith('<h1>כותרת בדיקה</h1>'));
    });

    test('פסקה ריקה לא נוספת לפלט', () {
      final xml =
          '''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document $_xmlNs>
  <w:body>
    <w:p><w:r><w:t>שורה ראשונה</w:t></w:r></w:p>
    <w:p></w:p>
    <w:p><w:r><w:t>שורה שנייה</w:t></w:r></w:p>
  </w:body>
</w:document>''';
      final docx = _buildDocx(_utf8Xml(xml));
      final lines = docxToText(docx, 'בדיקה').split('\n');
      final nonEmpty = lines.where((l) => l.trim().isNotEmpty).toList();

      // h1 title + 2 content lines — the blank paragraph is skipped
      expect(nonEmpty, hasLength(3));
    });
  });

  group('docxToText - הערות שוליים', () {
    test('הערת שוליים ב-Windows-1255 מפוענחת נכון', () {
      // footnotes.xml declares UTF-8 but text is Windows-1255
      // ה=0xE4, ע=0xF2, ר=0xF8, ה=0xE4
      final cp1255FootnoteText = [0xE4, 0xF2, 0xF8, 0xE4]; // "הערה"
      final footnotesBytes = _cp1255Xml(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            '<w:footnotes $_xmlNs>'
            '<w:footnote w:id="1"><w:p><w:r><w:t>',
        cp1255FootnoteText,
        '</w:t></w:r></w:p></w:footnote>'
            '</w:footnotes>',
      );
      final documentXml =
          '''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document $_xmlNs>
  <w:body>
    <w:p>
      <w:r><w:t>פסקה</w:t></w:r>
      <w:r><w:footnoteReference w:id="1"/></w:r>
    </w:p>
  </w:body>
</w:document>''';

      final docx = _buildDocx(
        _utf8Xml(documentXml),
        footnotesXmlBytes: footnotesBytes,
      );
      final result = docxToText(docx, 'בדיקה');

      expect(result, contains('הערה'));
    });

    test('הערת שוליים מופיעה אחרי הפסקה שמכילה אותה', () {
      final documentXml =
          '''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document $_xmlNs>
  <w:body>
    <w:p>
      <w:r><w:t>טקסט</w:t></w:r>
      <w:r>
        <w:footnoteReference w:id="1"/>
      </w:r>
    </w:p>
  </w:body>
</w:document>''';

      final footnotesXml =
          '''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:footnotes $_xmlNs>
  <w:footnote w:id="1">
    <w:p><w:r><w:t>הערת שוליים</w:t></w:r></w:p>
  </w:footnote>
</w:footnotes>''';

      final docx = _buildDocx(
        _utf8Xml(documentXml),
        footnotesXmlBytes: _utf8Xml(footnotesXml),
      );
      final result = docxToText(docx, 'בדיקה');

      // פורמט הערות אוצריא: <sup class="footnote-marker"> + <i class="footnote">
      expect(result, contains('<sup class="footnote-marker">1</sup>'));
      expect(result, contains('<i class="footnote">הערת שוליים</i>'));
      // ה-<sup> וגוף ההערה צמודים, באותה שורה, אחרי הטקסט המפנה
      final paraIdx = result.indexOf('טקסט');
      final noteIdx = result.indexOf('הערת שוליים');
      expect(noteIdx, greaterThan(paraIdx));
    });

    // issue #2682: הדגשה בתוך הערה נמחקה, ומעבר פסקה בהערה הוצג כרווח.
    test('הערת שוליים שומרת הדגשה ומעברי פסקה ושורה', () {
      final documentXml =
          '<?xml version="1.0" encoding="UTF-8"?>'
          '<w:document $_xmlNs><w:body><w:p><w:r><w:t>טקסט</w:t></w:r>'
          '<w:r><w:footnoteReference w:id="1"/></w:r></w:p></w:body>'
          '</w:document>';
      final footnotesXml =
          '<?xml version="1.0" encoding="UTF-8"?>'
          '<w:footnotes $_xmlNs><w:footnote w:id="1">'
          '<w:p><w:r><w:footnoteRef/></w:r>'
          '<w:r><w:t xml:space="preserve"> פסקה </w:t></w:r>'
          '<w:r><w:rPr><w:bCs/></w:rPr><w:t>מודגשת</w:t></w:r>'
          '<w:r><w:rPr><w:b w:val="0"/></w:rPr><w:t xml:space="preserve"> '
          'וסוף &amp; &lt;x&gt;</w:t><w:br/><w:t>שורה</w:t></w:r></w:p>'
          '<w:p><w:r><w:t>פסקה שנייה</w:t><w:br/></w:r></w:p>'
          '</w:footnote></w:footnotes>';

      final result = docxToText(
        _buildDocx(
          _utf8Xml(documentXml),
          footnotesXmlBytes: _utf8Xml(footnotesXml),
        ),
        'בדיקה',
      );

      expect(
        result,
        contains(
          '<i class="footnote">פסקה <b>מודגשת</b> וסוף &amp; &lt;x&gt;'
          '<br>שורה<br>פסקה שנייה</i>',
        ),
      );
    });

    test('מעברי שורה מודגשים בקצות הערה אינם יוצרים שורות ריקות', () {
      final documentXml =
          '<w:document $_xmlNs><w:body><w:p><w:r><w:t>טקסט</w:t></w:r>'
          '<w:r><w:footnoteReference w:id="1"/></w:r></w:p></w:body>'
          '</w:document>';
      final footnotesXml =
          '<w:footnotes $_xmlNs><w:footnote w:id="1">'
          '<w:p><w:r><w:rPr><w:b/></w:rPr><w:br/>'
          '<w:t xml:space="preserve"> ראשונה </w:t><w:br/>'
          '<w:t>שנייה</w:t><w:br/></w:r></w:p>'
          '</w:footnote></w:footnotes>';
      final result = docxToText(
        _buildDocx(
          _utf8Xml(documentXml),
          footnotesXmlBytes: _utf8Xml(footnotesXml),
        ),
        'בדיקה',
      );
      expect(
        result,
        contains('<i class="footnote"><b>ראשונה</b><br><b>שנייה</b></i>'),
      );
      final line = result
          .split('\n')
          .singleWhere((line) => line.contains('class="footnote"'));
      expect(queryMatchesInlineNoteOnly(line, 'ראשונה שנייה'), isTrue);
      expect(queryMatchesInlineNoteOnly(line, 'ראשונהשנייה'), isFalse);
    });
  });

  group('docxToText - כותרות לפי שם הסגנון', () {
    String docWithStyle(String styleVal, String text) =>
        '''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document $_xmlNs>
  <w:body>
    <w:p>
      <w:pPr><w:pStyle w:val="$styleVal"/></w:pPr>
      <w:r><w:t>$text</w:t></w:r>
    </w:p>
  </w:body>
</w:document>''';

    test('Heading1 (שם) מומר ל-<h1>', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(docWithStyle('Heading1', 'פרק'))),
        'ב',
      );
      expect(result, contains('<h1>פרק</h1>'));
    });

    test('"Heading 3" עם רווח מומר ל-<h3>', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(docWithStyle('Heading 3', 'סעיף'))),
        'ב',
      );
      expect(result, contains('<h3>סעיף</h3>'));
    });

    test('Title מומר ל-<h1>', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(docWithStyle('Title', 'שער'))),
        'ב',
      );
      expect(result, contains('<h1>שער</h1>'));
    });

    test('סגנון לא-כותרת נשאר פסקה רגילה (בלי <h>)', () {
      final result = docxToText(
        _buildDocx(_utf8Xml(docWithStyle('Normal', 'רגיל'))),
        'ב',
      );
      expect(result, contains('רגיל'));
      expect(result, isNot(contains('<h2>רגיל')));
    });

    test('כותרת מזוהה דרך outlineLvl כשאין שם סגנון תואם', () {
      final xml =
          '''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document $_xmlNs>
  <w:body>
    <w:p>
      <w:pPr><w:outlineLvl w:val="0"/></w:pPr>
      <w:r><w:t>כותרת מתאר</w:t></w:r>
    </w:p>
  </w:body>
</w:document>''';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('<h1>כותרת מתאר</h1>'));
    });

    test('outlineLvl=9 ("Body Text") אינו כותרת', () {
      final xml =
          '''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document $_xmlNs>
  <w:body>
    <w:p>
      <w:pPr><w:outlineLvl w:val="9"/></w:pPr>
      <w:r><w:t>גוף הטקסט</w:t></w:r>
    </w:p>
  </w:body>
</w:document>''';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('גוף הטקסט'));
      expect(result, isNot(contains('<h6>גוף הטקסט')));
    });

    test('outlineLvl=8 (הרמה החוקית העמוקה ביותר) נחתך ל-<h6>', () {
      final xml =
          '''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document $_xmlNs>
  <w:body>
    <w:p>
      <w:pPr><w:outlineLvl w:val="8"/></w:pPr>
      <w:r><w:t>רמה תשיעית</w:t></w:r>
    </w:p>
  </w:body>
</w:document>''';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('<h6>רמה תשיעית</h6>'));
    });

    test('outlineLvl=9 על הפסקה גובר על pStyle="Heading1"', () {
      final xml =
          '''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document $_xmlNs>
  <w:body>
    <w:p>
      <w:pPr>
        <w:pStyle w:val="Heading1"/>
        <w:outlineLvl w:val="9"/>
      </w:pPr>
      <w:r><w:t>גוף</w:t></w:r>
    </w:p>
  </w:body>
</w:document>''';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('גוף'));
      expect(result, isNot(contains('<h1>גוף')));
    });

    test('outlineLvl על הפסקה גובר על רמת שם הסגנון', () {
      final xml =
          '''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document $_xmlNs>
  <w:body>
    <w:p>
      <w:pPr>
        <w:pStyle w:val="Heading1"/>
        <w:outlineLvl w:val="2"/>
      </w:pPr>
      <w:r><w:t>סעיף</w:t></w:r>
    </w:p>
  </w:body>
</w:document>''';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('<h3>סעיף</h3>'));
      expect(result, isNot(contains('<h1>סעיף')));
    });

    test('outlineLvl מחוץ לטווח על הפסקה אינו חוסם את pStyle', () {
      final xml =
          '''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document $_xmlNs>
  <w:body>
    <w:p>
      <w:pPr>
        <w:pStyle w:val="Heading1"/>
        <w:outlineLvl w:val="-1"/>
      </w:pPr>
      <w:r><w:t>פרק</w:t></w:r>
    </w:p>
  </w:body>
</w:document>''';
      final result = docxToText(_buildDocx(_utf8Xml(xml)), 'ב');
      expect(result, contains('<h1>פרק</h1>'));
    });
  });

  group('docxToText - כותרות לפי styles.xml (styleId מספרי)', () {
    // Word בעברית / המרה מ-HTML: styleId מספרי, השם והמתאר רק בהגדרת הסגנון.
    String docWithStyles(List<(String, String)> paragraphs) {
      final body = paragraphs
          .map(
            (p) =>
                '<w:p><w:pPr><w:pStyle w:val="${p.$1}"/></w:pPr>'
                '<w:r><w:t>${p.$2}</w:t></w:r></w:p>',
          )
          .join();
      return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<w:document $_xmlNs><w:body>$body</w:body></w:document>';
    }

    String stylesXml(String inner) =>
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:styles $_xmlNs>$inner</w:styles>';

    String headingStyle(String id, String name, int outlineLvl) =>
        '<w:style w:type="paragraph" w:styleId="$id">'
        '<w:name w:val="$name"/>'
        '<w:pPr><w:outlineLvl w:val="$outlineLvl"/></w:pPr>'
        '</w:style>';

    test('styleId מספרי עם w:name "heading N" מומר ל-<hN>', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('1', 'פרק'), ('2', 'סימן'), ('3', 'סעיף')])),
          stylesXmlBytes: _utf8Xml(
            stylesXml(
              headingStyle('1', 'heading 1', 0) +
                  headingStyle('2', 'heading 2', 1) +
                  headingStyle('3', 'heading 3', 2),
            ),
          ),
        ),
        'ב',
      );
      expect(result, contains('<h1>פרק</h1>'));
      expect(result, contains('<h2>סימן</h2>'));
      expect(result, contains('<h3>סעיף</h3>'));
    });

    test('styleId מספרי מזוהה דרך outlineLvl גם כשהשם אינו "heading"', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('a5', 'כותרת מותאמת')])),
          stylesXmlBytes: _utf8Xml(
            stylesXml(
              '<w:style w:type="paragraph" w:styleId="a5">'
              '<w:name w:val="כותרת שלי"/>'
              '<w:pPr><w:outlineLvl w:val="1"/></w:pPr>'
              '</w:style>',
            ),
          ),
        ),
        'ב',
      );
      expect(result, contains('<h2>כותרת מותאמת</h2>'));
    });

    test('שם סגנון בעברית ("כותרת 2") ב-styles.xml מומר ל-<h2>', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('7', 'שער')])),
          stylesXmlBytes: _utf8Xml(
            stylesXml(
              '<w:style w:type="paragraph" w:styleId="7">'
              '<w:name w:val="כותרת 2"/></w:style>',
            ),
          ),
        ),
        'ב',
      );
      expect(result, contains('<h2>שער</h2>'));
    });

    test('סגנון תו (character) עם שם heading אינו הופך פסקה לכותרת', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('10', 'טקסט רגיל')])),
          stylesXmlBytes: _utf8Xml(
            stylesXml(
              '<w:style w:type="character" w:styleId="10">'
              '<w:name w:val="heading 1 Char"/></w:style>',
            ),
          ),
        ),
        'ב',
      );
      expect(result, contains('טקסט רגיל'));
      expect(result, isNot(contains('<h1>טקסט רגיל')));
    });

    test('סגנון ללא outlineLvl ובלי שם כותרת נשאר פסקה רגילה', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('NormalWeb', 'גוף'), ('TOC2', 'תוכן')])),
          stylesXmlBytes: _utf8Xml(
            stylesXml(
              '<w:style w:type="paragraph" w:styleId="NormalWeb">'
              '<w:name w:val="Normal (Web)"/></w:style>'
              '<w:style w:type="paragraph" w:styleId="TOC2">'
              '<w:name w:val="toc 2"/></w:style>',
            ),
          ),
        ),
        'ב',
      );
      expect(result, contains('גוף'));
      expect(result, contains('תוכן'));
      expect(result, isNot(contains('<h1>גוף')));
      expect(result, isNot(contains('<h2>תוכן')));
    });

    test('outlineLvl גבוה (>5) נחתך ל-<h6>', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('9', 'עמוק')])),
          stylesXmlBytes: _utf8Xml(stylesXml(headingStyle('9', 'x', 8))),
        ),
        'ב',
      );
      expect(result, contains('<h6>עמוק</h6>'));
    });

    test('styleId שמי (Heading1) עדיין עובד גם כשקיים styles.xml', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('Heading1', 'פרק')])),
          stylesXmlBytes: _utf8Xml(
            stylesXml(headingStyle('Heading1', 'heading 1', 0)),
          ),
        ),
        'ב',
      );
      expect(result, contains('<h1>פרק</h1>'));
    });

    test('סגנון עם outlineLvl=9 ("Body Text") אינו הופך לכותרת', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('BodyText', 'פסקת גוף')])),
          stylesXmlBytes: _utf8Xml(
            stylesXml(headingStyle('BodyText', 'Body Text', 9)),
          ),
        ),
        'ב',
      );
      expect(result, contains('פסקת גוף'));
      expect(result, isNot(contains('<h6>פסקת גוף')));
    });

    test('סגנון יורש (basedOn) מקבל את רמת האב', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('CustomChapter', 'פרק')])),
          stylesXmlBytes: _utf8Xml(
            stylesXml(
              '${headingStyle('Heading1', 'heading 1', 0)}'
              '<w:style w:type="paragraph" w:styleId="CustomChapter">'
              '<w:name w:val="Custom Chapter"/>'
              '<w:basedOn w:val="Heading1"/></w:style>',
            ),
          ),
        ),
        'ב',
      );
      expect(result, contains('<h1>פרק</h1>'));
    });

    test('שרשרת basedOn רב-שלבית נפתרת עד הסוף', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('C', 'סימן')])),
          stylesXmlBytes: _utf8Xml(
            stylesXml(
              '${headingStyle('2', 'heading 2', 1)}'
              '<w:style w:type="paragraph" w:styleId="B">'
              '<w:name w:val="B"/><w:basedOn w:val="2"/></w:style>'
              '<w:style w:type="paragraph" w:styleId="C">'
              '<w:name w:val="C"/><w:basedOn w:val="B"/></w:style>',
            ),
          ),
        ),
        'ב',
      );
      expect(result, contains('<h2>סימן</h2>'));
    });

    test('outlineLvl מפורש בסגנון היורש דוחה את רמת האב', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('Sub', 'תת-פרק')])),
          stylesXmlBytes: _utf8Xml(
            stylesXml(
              '${headingStyle('Heading1', 'heading 1', 0)}'
              '<w:style w:type="paragraph" w:styleId="Sub">'
              '<w:name w:val="Sub"/><w:basedOn w:val="Heading1"/>'
              '<w:pPr><w:outlineLvl w:val="2"/></w:pPr></w:style>',
            ),
          ),
        ),
        'ב',
      );
      expect(result, contains('<h3>תת-פרק</h3>'));
      expect(result, isNot(contains('<h1>תת-פרק')));
    });

    test('סגנון יורש עם outlineLvl=9 מפורש אינו כותרת', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('NotHeading', 'גוף')])),
          stylesXmlBytes: _utf8Xml(
            stylesXml(
              '${headingStyle('Heading1', 'heading 1', 0)}'
              '<w:style w:type="paragraph" w:styleId="NotHeading">'
              '<w:name w:val="Not Heading"/>'
              '<w:basedOn w:val="Heading1"/>'
              '<w:pPr><w:outlineLvl w:val="9"/></w:pPr></w:style>',
            ),
          ),
        ),
        'ב',
      );
      expect(result, contains('גוף'));
      expect(result, isNot(contains('<h1>גוף')));
      expect(result, isNot(contains('<h6>גוף')));
    });

    test('שרשרת basedOn מעגלית אינה תוקעת את ההמרה', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('X', 'טקסט')])),
          stylesXmlBytes: _utf8Xml(
            stylesXml(
              '<w:style w:type="paragraph" w:styleId="X">'
              '<w:name w:val="X"/><w:basedOn w:val="Y"/></w:style>'
              '<w:style w:type="paragraph" w:styleId="Y">'
              '<w:name w:val="Y"/><w:basedOn w:val="X"/></w:style>',
            ),
          ),
        ),
        'ב',
      );
      expect(result, contains('טקסט'));
      expect(result, isNot(contains('<h1>טקסט')));
    });

    test('basedOn על סגנון שאינו קיים אינו קורס', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('Orphan', 'טקסט')])),
          stylesXmlBytes: _utf8Xml(
            stylesXml(
              '<w:style w:type="paragraph" w:styleId="Orphan">'
              '<w:name w:val="Orphan"/><w:basedOn w:val="Missing"/></w:style>',
            ),
          ),
        ),
        'ב',
      );
      expect(result, contains('טקסט'));
    });

    test('basedOn על סגנון תו אינו הופך את היורש לכותרת', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('P', 'טקסט')])),
          stylesXmlBytes: _utf8Xml(
            stylesXml(
              '<w:style w:type="character" w:styleId="HChar">'
              '<w:name w:val="heading 1"/></w:style>'
              '<w:style w:type="paragraph" w:styleId="P">'
              '<w:name w:val="P"/><w:basedOn w:val="HChar"/></w:style>',
            ),
          ),
        ),
        'ב',
      );
      expect(result, contains('טקסט'));
      expect(result, isNot(contains('<h1>טקסט')));
    });

    test('outlineLvl=9 מפורש גובר על שם סגנון דמוי-כותרת', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('1', 'Body')])),
          stylesXmlBytes: _utf8Xml(
            stylesXml(headingStyle('1', 'Heading 1 Draft', 9)),
          ),
        ),
        'ב',
      );
      expect(result, contains('Body'));
      expect(result, isNot(contains('<h1>Body')));
      expect(result, isNot(contains('<h6>Body')));
    });

    test('outlineLvl תקף גובר על רמה אחרת שבשם הסגנון', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('9', 'סימן')])),
          stylesXmlBytes: _utf8Xml(
            stylesXml(headingStyle('9', 'heading 1', 1)),
          ),
        ),
        'ב',
      );
      expect(result, contains('<h2>סימן</h2>'));
      expect(result, isNot(contains('<h1>סימן')));
    });

    test('outlineLvl פגום אינו חוסם את הגיבוי לפי שם הסגנון', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('Q', 'פרק')])),
          stylesXmlBytes: _utf8Xml(
            stylesXml(
              '<w:style w:type="paragraph" w:styleId="Q">'
              '<w:name w:val="heading 1"/>'
              '<w:pPr><w:outlineLvl w:val="abc"/></w:pPr></w:style>',
            ),
          ),
        ),
        'ב',
      );
      expect(result, contains('<h1>פרק</h1>'));
    });

    test('outlineLvl מספרי מחוץ לטווח אינו חוסם את שם הסגנון', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('Q', 'פרק')])),
          stylesXmlBytes: _utf8Xml(
            stylesXml(
              '<w:style w:type="paragraph" w:styleId="Q">'
              '<w:name w:val="heading 1"/>'
              '<w:pPr><w:outlineLvl w:val="10"/></w:pPr></w:style>',
            ),
          ),
        ),
        'ב',
      );
      expect(result, contains('<h1>פרק</h1>'));
    });

    test('styles.xml פגום — ההמרה ממשיכה בלי לקרוס', () {
      final result = docxToText(
        _buildDocx(
          _utf8Xml(docWithStyles([('1', 'טקסט')])),
          stylesXmlBytes: _utf8Xml('<w:styles<<< not xml'),
        ),
        'ב',
      );
      expect(result, contains('טקסט'));
    });
  });
}
