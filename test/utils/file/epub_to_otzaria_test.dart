import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/utils/file/document_conversion_exceptions.dart';
import 'package:otzaria/utils/file/epub_to_otzaria.dart';
import 'package:otzaria/utils/file/toc_parser.dart';

// ─── helpers ──────────────────────────────────────────────────────────────────

const _containerXml = '''
<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0"
    xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf"
        media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>''';

/// בונה EPUB מינימלי תקין: container.xml, OPF עם manifest/spine, ופרקים.
Uint8List _buildEpub({
  required Map<String, String> chapters,
  List<String>? spineOrder,
  Map<String, List<int>>? binaryFiles,
  String? extraManifest,
  String? extraSpine,
  String? extraMetadata,
}) {
  final order = spineOrder ?? chapters.keys.toList();

  final manifestItems = StringBuffer();
  var i = 0;
  for (final name in chapters.keys) {
    manifestItems.writeln(
      '<item id="c$i" href="$name" media-type="application/xhtml+xml"/>',
    );
    i++;
  }
  if (extraManifest != null) manifestItems.writeln(extraManifest);

  final spineItems = StringBuffer();
  for (final name in order) {
    final idx = chapters.keys.toList().indexOf(name);
    spineItems.writeln('<itemref idref="c$idx"/>');
  }
  if (extraSpine != null) spineItems.writeln(extraSpine);

  final opf =
      '''
<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0"
    unique-identifier="uid">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:identifier id="uid">test-book</dc:identifier>
    <dc:title>ספר בדיקה</dc:title>
${extraMetadata ?? ''}
  </metadata>
  <manifest>
$manifestItems
  </manifest>
  <spine>
$spineItems
  </spine>
</package>''';

  final encoder = ZipEncoder();
  final archive = Archive();
  void addText(String path, String content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  addText('META-INF/container.xml', _containerXml);
  addText('OEBPS/content.opf', opf);
  for (final entry in chapters.entries) {
    addText('OEBPS/${entry.key}', entry.value);
  }
  for (final entry in (binaryFiles ?? const <String, List<int>>{}).entries) {
    archive.addFile(
      ArchiveFile('OEBPS/${entry.key}', entry.value.length, entry.value),
    );
  }
  return Uint8List.fromList(encoder.encode(archive));
}

String _xhtml(String body) =>
    '''
<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"
    xmlns:epub="http://www.idpf.org/2007/ops">
<head><title>פרק</title></head>
<body>$body</body>
</html>''';

// ─── tests ────────────────────────────────────────────────────────────────────

void main() {
  group('epubToText - מבנה בסיסי', () {
    test('שורת הפתיחה היא h1 עם שם הספר', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml('<p>שלום עולם</p>'),
        },
      );
      final result = epubToText(epub, 'ספר בדיקה');
      final lines = result.split('\n');

      expect(lines.first, '<h1>ספר בדיקה</h1>');
      expect(lines, contains('שלום עולם'));
    });

    test('פרקים מומרים לפי סדר ה-spine, לא לפי סדר הקבצים', () {
      final epub = _buildEpub(
        chapters: {
          'b.xhtml': _xhtml('<p>שני</p>'),
          'a.xhtml': _xhtml('<p>ראשון</p>'),
        },
        spineOrder: ['a.xhtml', 'b.xhtml'],
      );
      final result = epubToText(epub, 'ספר');

      expect(result.indexOf('ראשון'), lessThan(result.indexOf('שני')));
    });

    test('EPUB פגום (לא ZIP) זורק חריגה מוקלדת', () {
      // פלט "כותרת בלבד" נראה כספר תקין וריק: הוא נשמר במטמון ל-90 יום,
      // מאונדקס, ומסמן כל הערה אישית מעבר לשורה 1 כחסרה — לצמיתות.
      expect(
        () => epubToText(Uint8List.fromList([1, 2, 3, 4]), 'ספר פגום'),
        throwsA(isA<CorruptedDocumentException>()),
      );
    });

    test('פריט spine עם linear="no" מדולג', () {
      final epub = _buildEpub(
        chapters: {
          'main.xhtml': _xhtml('<p>תוכן ראשי</p>'),
          'cover.xhtml': _xhtml('<p>עמוד שער</p>'),
        },
        spineOrder: ['main.xhtml'],
        extraSpine: '<itemref idref="c1" linear="no"/>',
      );
      final result = epubToText(epub, 'ספר');

      expect(result, contains('תוכן ראשי'));
      expect(result, isNot(contains('עמוד שער')));
    });

    test('spine שמפנה לאותו פרק פעמיים אינו מכפיל את התוכן', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml('<p>תוכן יחיד</p>'),
        },
        spineOrder: ['ch1.xhtml', 'ch1.xhtml'],
      );
      final result = epubToText(epub, 'ספר');

      expect(RegExp('תוכן יחיד').allMatches(result).length, 1);
    });

    test('מסמך הניווט (properties="nav") מדולג', () {
      final epub = _buildEpub(
        chapters: {
          'main.xhtml': _xhtml('<p>תוכן</p>'),
          // הקובץ קיים בארכיון — בלי הדילוג על nav תוכנו היה נכנס לספר.
          'nav.xhtml': _xhtml('<p>תוכן ניווט</p>'),
        },
        spineOrder: ['main.xhtml'],
        extraManifest:
            '<item id="nav" href="nav.xhtml" properties="nav" '
            'media-type="application/xhtml+xml"/>',
        extraSpine: '<itemref idref="nav"/>',
      );
      final result = epubToText(epub, 'ספר');
      expect(result, contains('תוכן'));
      expect(result, isNot(contains('תוכן ניווט')));
    });
  });

  group('epubToText - קידוד', () {
    test('פרק בקידוד UTF-16LE (עם BOM) מפוענח לעברית תקינה', () {
      final xhtml = _xhtml('<p>בדיקת קידוד</p>');
      final utf16Bytes = <int>[0xFF, 0xFE];
      for (final unit in xhtml.codeUnits) {
        utf16Bytes.add(unit & 0xFF);
        utf16Bytes.add((unit >> 8) & 0xFF);
      }
      final epub = _buildEpub(
        chapters: {},
        binaryFiles: {'ch1.xhtml': utf16Bytes},
        extraManifest:
            '<item id="u16" href="ch1.xhtml" '
            'media-type="application/xhtml+xml"/>',
        extraSpine: '<itemref idref="u16"/>',
      );
      final result = epubToText(epub, 'ספר');

      expect(result, contains('בדיקת קידוד'));
    });
  });

  group('epubToText - כותרות', () {
    test('כותרות מוסטות רמה אחת מטה (h1 בפרק → h2) לטובת תוכן העניינים', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml('<h1>פרק א</h1><h2>סימן א</h2><p>גוף</p>'),
        },
      );
      final result = epubToText(epub, 'ספר');
      final lines = result.split('\n');

      expect(lines, contains('<h2>פרק א</h2>'));
      expect(lines, contains('<h3>סימן א</h3>'));
    });

    test('h6 בפרק נשאר h6 (clamp)', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml('<h6>עמוק</h6>'),
        },
      );
      final result = epubToText(epub, 'ספר');
      expect(result, contains('<h6>עמוק</h6>'));
    });
  });

  group('epubToText - עיצוב inline', () {
    test(
      'strong/em ממופים ל-b/i, ותגיות שאינן נתמכות נשמטות אך תוכנן נשמר',
      () {
        final epub = _buildEpub(
          chapters: {
            'ch1.xhtml': _xhtml(
              '<p><strong>מודגש</strong> <em>נטוי</em> <span class="x">רגיל</span></p>',
            ),
          },
        );
        final result = epubToText(epub, 'ספר');

        expect(result, contains('<b>מודגש</b>'));
        expect(result, contains('<i>נטוי</i>'));
        expect(result, contains('רגיל'));
        expect(result, isNot(contains('<span')));
      },
    );

    test('תווי < > & בתוכן עוברים escape', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml('<p>א &lt;ב&gt; &amp; ג</p>'),
        },
      );
      final result = epubToText(epub, 'ספר');
      expect(result, contains('א &lt;ב&gt; &amp; ג'));
    });

    test('קישור רגיל הופך לטקסט (בלי תגית a)', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<p>ראה <a href="http://x.com">כאן</a> בהמשך</p>',
          ),
        },
      );
      final result = epubToText(epub, 'ספר');

      expect(result, contains('ראה כאן בהמשך'));
      expect(result, isNot(contains('<a ')));
    });

    test('script/style אינם תוכן', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<p>תוכן</p><style>p { color: red; }</style>'
            '<script>alert(1)</script>',
          ),
        },
      );
      final result = epubToText(epub, 'ספר');

      expect(result, contains('תוכן'));
      expect(result, isNot(contains('color')));
      expect(result, isNot(contains('alert')));
    });

    test('script סוגר-עצמי (<script/>) אינו בולע את שאר הפרק', () {
      // ב-XHTML זה חוקי, אבל בפרסינג HTML תג script לא באמת נסגר —
      // בלי הנרמול כל התוכן שאחריו נבלע כטקסט סקריפט (קבצי kobo).
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml':
              '<?xml version="1.0" encoding="UTF-8"?>'
              '<html xmlns="http://www.w3.org/1999/xhtml">'
              '<head><title>פרק</title>'
              '<script type="text/javascript" src="../js/kobo.js"/>'
              '</head>'
              '<body><p>תוכן אחרי הסקריפט</p></body></html>',
        },
      );
      final result = epubToText(epub, 'ספר');

      expect(result, contains('תוכן אחרי הסקריפט'));
      expect(result, isNot(contains('kobo')));
    });
  });

  group('epubToText - רשימות וטבלאות', () {
    test('רשימה ממוספרת מרונדרת עם מספרים ותבליטים עם נקודה', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<ol><li>ראשון</li><li>שני</li></ol><ul><li>תבליט</li></ul>',
          ),
        },
      );
      final result = epubToText(epub, 'ספר');
      final lines = result.split('\n');

      expect(lines, contains('1. ראשון'));
      expect(lines, contains('2. שני'));
      expect(lines, contains('• תבליט'));
    });

    test('רשימה מקוננת מקבלת הזחה', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml('<ol><li>אב<ol><li>בן</li></ol></li></ol>'),
        },
      );
      final result = epubToText(epub, 'ספר');
      final lines = result.split('\n');

      expect(lines, contains('1. אב'));
      expect(lines, contains('\u00a0\u00a0\u00a0\u00a01. בן'));
    });

    test('טבלה מקוננת מרונדרת בתוך התא ולא משוטחת לשורות הטבלה החיצונית', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<table>'
            '<tr><td>חיצוני<table><tr><td>פנימי</td></tr></table></td></tr>'
            '<tr><td>שורה שנייה</td></tr>'
            '</table>',
          ),
        },
      );
      final result = epubToText(epub, 'ספר');
      final tableLine = result
          .split('\n')
          .firstWhere((l) => l.startsWith('<table'), orElse: () => '');

      // הטבלה הפנימית שלמה בתוך התא, והתוכן שלה לא מוכפל.
      expect(tableLine, contains('פנימי'));
      expect(RegExp('פנימי').allMatches(tableLine).length, 1);
      // לטבלה החיצונית בדיוק 2 שורות ישירות + שורת הטבלה הפנימית = 3 <tr>.
      expect(RegExp('<tr>').allMatches(tableLine).length, 3);
    });

    test('ערכי colspan/rowspan לא-מספריים או לא-חיוביים נדחים', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<table><tr>'
            "<td colspan='2&quot; onclick=&quot;evil()'>תא</td>"
            '<td rowspan="abc">שני</td>'
            '<td colspan="0" rowspan="-1">שלישי</td>'
            '</tr></table>',
          ),
        },
      );
      final result = epubToText(epub, 'ספר');

      expect(result, isNot(contains('onclick')));
      expect(result, isNot(contains('evil')));
      expect(result, isNot(contains('rowspan')));
      expect(result, isNot(contains('colspan')));
      expect(result, contains('תא'));
      expect(result, contains('שני'));
      expect(result, contains('שלישי'));
    });

    test('טבלה נשמרת כשורת פלט אחת עם colspan', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<table><tr><td colspan="2">רחב</td></tr>'
            '<tr><td>א</td><td>ב</td></tr></table>',
          ),
        },
      );
      final result = epubToText(epub, 'ספר');
      final tableLine = result
          .split('\n')
          .firstWhere((l) => l.startsWith('<table'), orElse: () => '');

      expect(tableLine, contains('colspan="2"'));
      expect(tableLine, contains('רחב'));
      expect(tableLine, contains('</table>'));
    });
  });

  group('epubToText - תמונות', () {
    test('תמונה מה-manifest מוטמעת כ-data URI', () {
      const pngBytes = [0x89, 0x50, 0x4E, 0x47]; // PNG header prefix
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml('<p><img src="img/pic.png" alt=""/></p>'),
        },
        binaryFiles: {'img/pic.png': pngBytes},
        extraManifest:
            '<item id="pic" href="img/pic.png" media-type="image/png"/>',
      );
      final result = epubToText(epub, 'ספר');

      expect(
        result,
        contains('data:image/png;base64,${base64Encode(pngBytes)}'),
      );
    });

    test('תמונה מעל תקרת הגודל אינה מוטמעת (מניעת ניפוח זיכרון/מטמון)', () {
      final hugeImage = List<int>.filled(4 * 1024 * 1024 + 1, 0x42);
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml('<p>לפני</p><img src="big.png"/><p>אחרי</p>'),
        },
        binaryFiles: {'big.png': hugeImage},
        extraManifest: '<item id="big" href="big.png" media-type="image/png"/>',
      );
      final result = epubToText(epub, 'ספר');

      expect(result, isNot(contains('<img')));
      expect(result, contains('לפני'));
      expect(result, contains('אחרי'));
    });

    test('תמונה עם כתובת חיצונית (http) אינה מוטמעת ואינה מפילה', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<p>טקסט</p><img src="https://example.com/pic.png"/>',
          ),
        },
      );
      final result = epubToText(epub, 'ספר');

      expect(result, isNot(contains('<img')));
      expect(result, contains('טקסט'));
    });

    test('תמונת כריכה בעטיפת SVG‏ (<svg><image>) מוטמעת', () {
      const png = [0x89, 0x50, 0x4E, 0x47];
      final epub = _buildEpub(
        chapters: {
          'cover.xhtml': _xhtml(
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 600 800">'
            '<image xlink:href="img/cover.png" width="600" height="800"/>'
            '</svg>',
          ),
          'ch1.xhtml': _xhtml('<p>תוכן</p>'),
        },
        binaryFiles: {'img/cover.png': png},
        extraManifest:
            '<item id="cimg" href="img/cover.png" media-type="image/png"/>',
      );
      final result = epubToText(epub, 'ספר');

      expect(result, contains('data:image/png;base64,${base64Encode(png)}'));
    });

    test('כריכה מוצהרת (cover-image) שדולגה מוזרקת אחרי הכותרת', () {
      const png = [0x89, 0x50, 0x4E, 0x47, 0x01];
      // עמוד הכריכה linear="no" ולכן מדולג — הכריכה מגיעה מה-manifest.
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml('<p>תוכן הספר</p>'),
        },
        binaryFiles: {'img/cover.png': png},
        extraManifest:
            '<item id="cimg" href="img/cover.png" '
            'media-type="image/png" properties="cover-image"/>',
      );
      final result = epubToText(epub, 'ספר');
      final lines = result.split('\n');

      expect(lines[1], startsWith('<img src="data:image/png'));
      expect(
        RegExp(base64Encode(png)).allMatches(result).length,
        1,
      );
    });

    test('מנרמל רווחי XML במאפייני כריכה ב-OPF', () {
      const png = [0x89, 0x50, 0x4E, 0x47, 0x01];
      final epub = _buildEpub(
        chapters: {'ch1.xhtml': _xhtml('<p>תוכן הספר</p>')},
        binaryFiles: {'img/cover.png': png},
        extraManifest:
            '<item id="cimg" href="img/cover.png" '
            'media-type="image/png" properties="\tcover-image\r\n"/>',
      );
      final result = epubToText(epub, 'ספר');

      expect(result.split('\n')[1], startsWith('<img src="data:image/png'));
      expect(RegExp(base64Encode(png)).allMatches(result), hasLength(1));
    });

    test('כריכה שכבר מופיעה בפרק אינה מוזרקת שוב (אין כפילות)', () {
      const png = [0x89, 0x50, 0x4E, 0x47, 0x02];
      final epub = _buildEpub(
        chapters: {
          'cover.xhtml': _xhtml('<p><img src="img/cover.png"/></p>'),
          'ch1.xhtml': _xhtml('<p>תוכן</p>'),
        },
        binaryFiles: {'img/cover.png': png},
        extraManifest:
            '<item id="cimg" href="img/cover.png" '
            'media-type="image/png" properties="cover-image"/>',
      );
      final result = epubToText(epub, 'ספר');

      expect(RegExp(base64Encode(png)).allMatches(result).length, 1);
    });

    test('כריכת EPUB2‏ (meta name="cover") מזוהה ומוזרקת', () {
      const png = [0x89, 0x50, 0x4E, 0x47, 0x03];
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml('<p>תוכן</p>'),
        },
        binaryFiles: {'img/old_cover.png': png},
        extraManifest:
            '<item id="oldcover" href="img/old_cover.png" '
            'media-type="image/png"/>',
        extraMetadata: '<meta name="cover" content="oldcover"/>',
      );
      final result = epubToText(epub, 'ספר');

      expect(result, contains(base64Encode(png)));
    });

    test('תמונה חסרה בארכיון לא מפילה את ההמרה', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml('<p>לפני</p><img src="missing.png"/><p>אחרי</p>'),
        },
      );
      final result = epubToText(epub, 'ספר');

      expect(result, contains('לפני'));
      expect(result, contains('אחרי'));
      expect(result, isNot(contains('<img')));
    });

    test('מצב ללא הטמעת תמונות משמר placeholder ללא Base64', () {
      const png = [0x89, 0x50, 0x4E, 0x47, 0x01];
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<p>לפני</p><img src="img/p.png"/><p>אחרי</p>',
          ),
        },
        binaryFiles: {'img/p.png': png},
        extraManifest:
            '<item id="pic" href="img/p.png" media-type="image/png"/>',
      );

      final result = epubToText(epub, 'ספר', embedImages: false);

      expect(result, contains('<img src="" style="max-width: 100%;"/>'));
      expect(result, isNot(contains('base64,')));
      expect(result.split('\n'), hasLength(4));
    });

    test('תקציב מצטבר חוסם תמונות נוספות גם כשהן קטנות בנפרד', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<img src="img/a.png"/><img src="img/b.png"/>',
          ),
        },
        binaryFiles: {
          'img/a.png': [1, 2, 3, 4],
          'img/b.png': [5, 6, 7, 8],
        },
        extraManifest:
            '<item id="a" href="img/a.png" media-type="image/png"/>'
            '<item id="b" href="img/b.png" media-type="image/png"/>',
      );

      final result = epubToText(
        epub,
        'ספר',
        maxTotalEmbeddedImageBytes: 4,
      );

      expect(RegExp('base64,').allMatches(result), hasLength(1));
    });
  });

  group('epubToText - הערות שוליים', () {
    test('הערות ממוספרות בסגנון InDesign (קישור-חזרה בגוף ההערה)', () {
      // המבנה המדויק שגרם להיעלמות ההערות: קישור-החזרה שבגוף ההערה מצביע
      // אל סַמָּן ההפניה שבטקסט, וזוהה בטעות כהפניה שבולעת את הסַמָּן.
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<p>טקסט עם הערה'
            '<a id="footnote-001-backlink" class="_idFootnoteLink" '
            'href="ch1.xhtml#footnote-001">1</a> ממוספרת.</p>'
            '<section class="_idFootnotes" role="doc-endnotes" '
            'epub:type="endnotes"><ol>'
            '<li id="footnote-001" class="_idFootnote"><p>'
            '<a class="_idFootnoteAnchor" role="doc-backlink" '
            'href="ch1.xhtml#footnote-001-backlink">1</a>'
            '\tגוף ההערה הממוספרת.</p></li>'
            '</ol></section>',
          ),
        },
      );
      final result = epubToText(epub, 'ספר');

      // הסַמָּן נשאר בטקסט והגוף מוזרק בפורמט ההערות.
      expect(result, contains('<sup class="footnote-marker">1</sup>'));
      expect(result, contains('גוף ההערה הממוספרת'));
      expect(result, contains('טקסט עם הערה'));
      // הגוף מופיע פעם אחת בלבד — רשימת ההערות שבסוף הפרק מדוכאת.
      expect(RegExp('גוף ההערה הממוספרת').allMatches(result).length, 1);
    });

    test('הערת כוכבית עם עוגן ריק, הפנייתה בתוך כותרת (ביו של מחבר)', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<h3>שם המחבר<a id="anchor-back"></a>'
            '<a href="ch1.xhtml#anchor-note"><span class="up">*</span></a>'
            '</h3>'
            '<p>גוף המאמר.</p>'
            '<p class="footnote"><a id="anchor-note"></a>'
            '<a href="ch1.xhtml#anchor-back">*</a>'
            '\tביוגרפיה של המחברת.</p>',
          ),
        },
      );
      final result = epubToText(epub, 'ספר');
      final lines = result.split('\n');

      // שורת הכותרת נקייה מגוף ההערה, והגוף מופיע בשורה נפרדת אחריה.
      final headingIdx = lines.indexWhere((l) => l.startsWith('<h4'));
      expect(headingIdx, greaterThan(0));
      expect(lines[headingIdx], contains('שם המחבר'));
      expect(lines[headingIdx], isNot(contains('ביוגרפיה')));
      expect(
        lines[headingIdx + 1],
        '<i class="footnote">ביוגרפיה של המחברת.</i>',
      );
      // פסקת ההערה שבסוף הפרק מדוכאת — הגוף מופיע פעם אחת בלבד.
      expect(RegExp('ביוגרפיה').allMatches(result).length, 1);
      expect(result, contains('גוף המאמר.'));
    });

    test('הערה סמנטית (epub:type) מוזרקת בפורמט ההערות של אוצריא', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<p>גוף<a epub:type="noteref" href="#fn1">1</a> המשך</p>'
            '<aside epub:type="footnote" id="fn1"><p>תוכן ההערה</p></aside>',
          ),
        },
      );
      final result = epubToText(epub, 'ספר');

      expect(result, contains('<sup class="footnote-marker">1</sup>'));
      expect(result, contains('<i class="footnote">תוכן ההערה</i>'));
      // גוף ההערה אינו מופיע גם כפסקה נפרדת.
      expect(RegExp('תוכן ההערה').allMatches(result).length, 1);
    });

    test('noteref מפורש לעוגן ריק מטפס לבלוק גוף ההערה', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<p>גוף<a epub:type="noteref" href="#fn1">1</a> המשך</p>'
            '<p><a id="fn1"></a>1. גוף ההערה</p>',
          ),
        },
      );

      final result = epubToText(epub, 'ספר');

      expect(result, contains('<sup class="footnote-marker">1</sup>'));
      expect(result, contains('<i class="footnote">גוף ההערה</i>'));
      expect(RegExp('גוף ההערה').allMatches(result), hasLength(1));
    });

    test('הערה מבוססת-קישור (בלי epub:type בכלל): סמן מספרי + דיכוי היעד', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<p>גוף הטקסט<a href="#fn1">1</a> ממשיך כאן.</p>'
            '<p id="fn1">1. זה גוף ההערה <a href="#ref1">↩</a></p>',
          ),
        },
      );
      final result = epubToText(epub, 'ספר');

      expect(result, contains('<sup class="footnote-marker">1</sup>'));
      // הסמן הכפול ("1.") וקישור-החזרה (↩) הוסרו מגוף ההערה.
      expect(result, contains('<i class="footnote">זה גוף ההערה</i>'));
      // היעד לא מופיע גם כפסקה נפרדת.
      expect(RegExp('זה גוף ההערה').allMatches(result).length, 1);
      expect(result, isNot(contains('↩')));
    });

    test('הערה בקובץ נפרד (חוצת-פרקים) מוזרקת ומדוכאת בקובץ ההערות', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<p>טקסט עם הפניה<a href="notes.xhtml#n1">2</a>.</p>',
          ),
          'notes.xhtml': _xhtml(
            '<p>כותרת ההערות</p>'
            '<p id="n1">[2] תוכן ההערה המרוחקת</p>',
          ),
        },
      );
      final result = epubToText(epub, 'ספר');

      expect(result, contains('<sup class="footnote-marker">2</sup>'));
      expect(result, contains('<i class="footnote">תוכן ההערה המרוחקת</i>'));
      expect(RegExp('תוכן ההערה המרוחקת').allMatches(result).length, 1);
      // תוכן שאינו הערה בקובץ ההערות נשאר.
      expect(result, contains('כותרת ההערות'));
    });

    test('href עם פרמטרי שאילתה (?v=1) נפתר לעוגן הנכון', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<p>טקסט<a href="notes.xhtml?v=1#q1">3</a>.</p>',
          ),
          'notes.xhtml': _xhtml('<p id="q1">3. הערה עם שאילתה</p>'),
        },
      );
      final result = epubToText(epub, 'ספר');

      expect(result, contains('<sup class="footnote-marker">3</sup>'));
      expect(result, contains('<i class="footnote">הערה עם שאילתה</i>'));
    });

    test('סמן אות עברית (א) מזוהה כהפניית הערה', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<p>דין ראשון<a href="#he1">א</a>.</p>'
            '<p id="he1">א. מקור הדין</p>',
          ),
        },
      );
      final result = epubToText(epub, 'ספר');

      expect(result, contains('<sup class="footnote-marker">א</sup>'));
      expect(result, contains('<i class="footnote">מקור הדין</i>'));
    });

    test('קישור-סַמָּן לכותרת אינו הופך אותה להערה — הכותרת נשמרת', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<p>ראה סימן<a href="#sec">א</a>.</p>'
            '<h2 id="sec">קצר</h2>'
            '<p>תוכן הסימן.</p>',
          ),
        },
      );
      final result = epubToText(epub, 'ספר');

      expect(result, contains('<h3>קצר</h3>'));
      expect(result, isNot(contains('footnote-marker')));
      expect(RegExp('קצר').allMatches(result).length, 1);
    });

    test('קישור עם טקסט ארוך (ניווט פנימי) אינו מזוהה כהערה והיעד נשמר', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<p>ראה <a href="#sec2">בפרק הבא על הלכות שבת</a>.</p>'
            '<h2 id="sec2">הלכות שבת</h2>'
            '<p>תוכן הפרק.</p>',
          ),
        },
      );
      final result = epubToText(epub, 'ספר');

      expect(result, isNot(contains('footnote-marker')));
      expect(result, contains('ראה בפרק הבא על הלכות שבת'));
      expect(result, contains('<h3>הלכות שבת</h3>'));
    });

    test('סמן מספרי שמצביע על יעד ארוך (קישור לפרק) אינו הופך להערה', () {
      final longText = 'תוכן ארוך מאוד. ' * 200; // מעל תקרת ההיריסטיקה
      final epub = _buildEpub(
        chapters: {
          'toc.xhtml': _xhtml('<p>פרק <a href="ch1.xhtml#c1">1</a></p>'),
          'ch1.xhtml': _xhtml('<div id="c1"><p>$longText</p></div>'),
        },
      );
      final result = epubToText(epub, 'ספר');

      expect(result, isNot(contains('footnote-marker')));
      expect(result, contains('תוכן ארוך מאוד.'));
    });

    test('קישור חיצוני (http) עם fragment אינו מסווג כהערה', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<p>ראה<a href="https://example.com/page#fn1">1</a> במקור</p>'
            '<p id="fn1">פסקה מקומית שאינה קשורה</p>',
          ),
        },
      );
      final result = epubToText(epub, 'ספר');

      expect(result, isNot(contains('footnote-marker')));
      // הפסקה המקומית לא דוכאה בטעות.
      expect(result, contains('פסקה מקומית שאינה קשורה'));
    });

    test('קישור לעוגן של הערה מזוהה גם בלי epub:type על הקישור', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<p>גוף<a href="#fn1">א</a></p>'
            '<div epub:type="rearnote" id="fn1">הערה</div>',
          ),
        },
      );
      final result = epubToText(epub, 'ספר');

      expect(result, contains('<sup class="footnote-marker">א</sup>'));
      expect(result, contains('<i class="footnote">הערה</i>'));
    });
  });

  group('epubToText - תוכן עניינים מ-NCX/nav', () {
    const ncx = '''
<?xml version="1.0" encoding="UTF-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
  <navMap>
    <navPoint id="n1" playOrder="1">
      <navLabel><text>שער ראשון</text></navLabel>
      <content src="ch1.xhtml"/>
      <navPoint id="n2" playOrder="2">
        <navLabel><text>סימן א</text></navLabel>
        <content src="ch1.xhtml#s1"/>
      </navPoint>
    </navPoint>
  </navMap>
</ncx>''';

    test('ספר בלי תגיות כותרת מקבל כותרות מסונתזות מה-NCX', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<p>שער ראשון</p>'
            '<p>פתיחה לשער.</p>'
            '<p id="s1">דין ראשון בסימן.</p>',
          ),
        },
        binaryFiles: {'toc.ncx': utf8.encode(ncx)},
        extraManifest:
            '<item id="ncx" href="toc.ncx" '
            'media-type="application/x-dtbncx+xml"/>',
      );
      final result = epubToText(epub, 'ספר');
      final lines = result.split('\n');

      expect(lines, contains('<h2>שער ראשון</h2>'));
      expect(lines, contains('<h3>סימן א</h3>'));
      // פסקת-הכותרת הכפולה דולגה, ושאר התוכן נשמר בסדר.
      expect(RegExp('שער ראשון').allMatches(result).length, 1);
      expect(
        result.indexOf('<h3>סימן א</h3>'),
        lessThan(result.indexOf('דין ראשון')),
      );
    });

    test('ספר שיש לו כותרות אמיתיות אינו מקבל כפילות מה-NCX', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml('<h1>שער ראשון</h1><p>תוכן.</p>'),
        },
        binaryFiles: {'toc.ncx': utf8.encode(ncx)},
        extraManifest:
            '<item id="ncx" href="toc.ncx" '
            'media-type="application/x-dtbncx+xml"/>',
      );
      final result = epubToText(epub, 'ספר');

      expect(RegExp('שער ראשון').allMatches(result).length, 1);
      expect(result, contains('<h2>שער ראשון</h2>'));
    });

    test('תוכן עניינים מוטמע קובע: כותרת שאינה בו מודרת מה-TOC', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<h1>שער ראשון</h1>'
            '<p>תוכן.</p>'
            '<h2>כותרת עיצובית שאינה ב-TOC</h2>'
            '<p id="s1">דין ראשון בסימן.</p>',
          ),
        },
        binaryFiles: {'toc.ncx': utf8.encode(ncx)},
        extraManifest:
            '<item id="ncx" href="toc.ncx" '
            'media-type="application/x-dtbncx+xml"/>',
      );
      final result = epubToText(epub, 'ספר');
      final lines = result.split('\n');

      // הכותרת המודרת נשמרת חזותית עם סימון ההדרה.
      expect(
        lines,
        contains('<h3 $kTocExcludeAttr>כותרת עיצובית שאינה ב-TOC</h3>'),
      );
      // תוכן העניינים שנבנה מהתוכן משקף בדיוק את ה-NCX: שער ראשון > סימן א.
      final toc = TocParser.parseEntriesFromContent(result);
      expect(toc, hasLength(1)); // <h1> שם הספר
      final bookRoot = toc.first;
      expect(bookRoot.children.map((e) => e.text), ['שער ראשון']);
      expect(
        bookRoot.children.first.children.map((e) => e.text),
        ['סימן א'],
      );
    });

    test('כותרת שהיא יעד עוגן ב-TOC מקבלת את רמת ה-TOC', () {
      const anchoredNcx = '''
<?xml version="1.0" encoding="UTF-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
  <navMap>
    <navPoint id="n1" playOrder="1">
      <navLabel><text>שער ראשון</text></navLabel>
      <content src="ch1.xhtml"/>
      <navPoint id="n2" playOrder="2">
        <navLabel><text>סימן א</text></navLabel>
        <content src="ch1.xhtml#s1"/>
      </navPoint>
    </navPoint>
  </navMap>
</ncx>''';
      final epub = _buildEpub(
        chapters: {
          // הכותרת הפנימית h5 — אבל ב-TOC היא ברמה 3 (בת של הפרק).
          'ch1.xhtml': _xhtml(
            '<h1>שער ראשון</h1>'
            '<p>תוכן.</p>'
            '<h5 id="s1">סימן א</h5>'
            '<p>דין ראשון.</p>',
          ),
        },
        binaryFiles: {'toc.ncx': utf8.encode(anchoredNcx)},
        extraManifest:
            '<item id="ncx" href="toc.ncx" '
            'media-type="application/x-dtbncx+xml"/>',
      );
      final result = epubToText(epub, 'ספר');
      final lines = result.split('\n');

      expect(lines, contains('<h2>שער ראשון</h2>'));
      expect(lines, contains('<h3>סימן א</h3>'));
    });

    test('מסמך ניווט EPUB3 (nav) משמש לסינתוז כשאין NCX', () {
      const nav = '''
<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"
    xmlns:epub="http://www.idpf.org/2007/ops">
<body><nav epub:type="toc"><ol>
  <li><a href="ch1.xhtml">פרק הפתיחה</a>
    <ol><li><a href="ch1.xhtml#p2">חלק שני</a></li></ol>
  </li>
</ol></nav></body>
</html>''';
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<p>תוכן ראשון.</p><p id="p2">תוכן שני.</p>',
          ),
        },
        binaryFiles: {'nav.xhtml': utf8.encode(nav)},
        extraManifest:
            '<item id="nav" href="nav.xhtml" properties="nav" '
            'media-type="application/xhtml+xml"/>',
      );
      final result = epubToText(epub, 'ספר');
      final lines = result.split('\n');

      expect(lines, contains('<h2>פרק הפתיחה</h2>'));
      expect(lines, contains('<h3>חלק שני</h3>'));
      expect(
        result.indexOf('<h3>חלק שני</h3>'),
        lessThan(result.indexOf('תוכן שני')),
      );
    });
  });

  group('epubToText - עטיפות בלוק', () {
    test('div עוטף עם בלוקים פנימיים שקוף; div עם inline בלבד הופך לשורה', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml(
            '<div class="wrapper"><p>פסקה</p></div>'
            '<div>טקסט חשוף</div>',
          ),
        },
      );
      final result = epubToText(epub, 'ספר');
      final lines = result.split('\n');

      expect(lines, contains('פסקה'));
      expect(lines, contains('טקסט חשוף'));
      expect(result, isNot(contains('<div')));
    });

    test('רווחים לבנים (הזחות ושורות של ה-XHTML) מכווצים לרווח יחיד', () {
      final epub = _buildEpub(
        chapters: {
          'ch1.xhtml': _xhtml('<p>מילה\n      ראשונה</p>'),
        },
      );
      final result = epubToText(epub, 'ספר');
      expect(result, contains('מילה ראשונה'));
    });
  });
}
