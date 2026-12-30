import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/printing/print_content_models.dart';
import 'package:otzaria/printing/word_export_service.dart';
import 'package:pdf/pdf.dart';
import 'package:xml/xml.dart';

const _wordNamespace =
    'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
const _relationshipNamespace =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

void main() {
  test('פסקת Word משמרת בפענוח JSON ובייצוא שורות, קישור והערות', () {
    const lines = [
      '<b>פסוק ראשון</b><sup>א</sup><i class="footnote">הערת ספר ראשונה</i>',
      'פסוק שני<sup>ב</sup><i class="footnote">הערת ספר שנייה</i>',
    ];
    const link = 'otzaria://open/book/21?index=4';
    final original = PrintBlock(
      kind: PrintBlockKind.text,
      text: lines.join(' '),
      paragraphLines: lines,
      sourceLink: link,
      footnotes: const [PrintFootnote(text: 'הערה אישית')],
    );
    final block = PrintBlock.fromJson(
      jsonDecode(jsonEncode(original.toJson())) as Map<String, Object?>,
    );
    expect(block.toJson(), original.toJson());

    final bytes = WordExportService.createWordDocument(
      title: 'בדיקה',
      blocks: [block],
      format: PdfPageFormat.a4,
      isLandscape: false,
      pageMargin: 20,
    );
    final archive = ZipDecoder().decodeBytes(bytes);
    XmlDocument readXml(String path) => XmlDocument.parse(
      utf8.decode(archive.findFile(path)!.content as List<int>),
    );

    final document = readXml('word/document.xml');
    final hyperlink = document
        .findAllElements('hyperlink', namespaceUri: _wordNamespace)
        .single;
    final elements = hyperlink.findAllElements(
      't',
      namespaceUri: _wordNamespace,
    );
    expect(
      elements.map((node) => node.innerText).join(),
      'פסוק ראשוןא פסוק שניב',
    );
    expect(
      document.findAllElements(
        'footnoteReference',
        namespaceUri: _wordNamespace,
      ),
      hasLength(3),
    );
    expect(
      readXml('word/footnotes.xml')
          .findAllElements('footnote', namespaceUri: _wordNamespace)
          .map((node) => node.innerText.trim()),
      containsAll(<Matcher>[
        contains('הערת ספר ראשונה'),
        contains('הערת ספר שנייה'),
        contains('הערה אישית'),
      ]),
    );
    final id = hyperlink.getAttribute(
      'id',
      namespaceUri: _relationshipNamespace,
    );
    expect(id, isNotNull);
    final relationship = readXml('word/_rels/document.xml.rels')
        .rootElement
        .childElements
        .singleWhere((node) => node.getAttribute('Id') == id);
    expect(relationship.getAttribute('Target'), link);
  });
}
