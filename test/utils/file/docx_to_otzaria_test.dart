import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/utils/section_search_utils.dart';
import 'package:otzaria/utils/file/docx_to_otzaria.dart';
import 'package:otzaria/utils/file/document_conversion_exceptions.dart';

part 'docx_to_otzaria_basics_cases.dart';
part 'docx_to_otzaria_formatting_cases.dart';
part 'docx_to_otzaria_structure_cases.dart';

// ─── helpers ──────────────────────────────────────────────────────────────────

// Builds a minimal valid DOCX (ZIP) whose word/document.xml is the given bytes.
Uint8List _buildDocx(
  List<int> documentXmlBytes, {
  List<int>? footnotesXmlBytes,
  List<int>? stylesXmlBytes,
  List<int>? settingsXmlBytes,
}) {
  final encoder = ZipEncoder();
  final archive = Archive();
  archive.addFile(
    ArchiveFile('word/document.xml', documentXmlBytes.length, documentXmlBytes),
  );
  if (footnotesXmlBytes != null) {
    archive.addFile(
      ArchiveFile(
        'word/footnotes.xml',
        footnotesXmlBytes.length,
        footnotesXmlBytes,
      ),
    );
  }
  if (stylesXmlBytes != null) {
    archive.addFile(
      ArchiveFile('word/styles.xml', stylesXmlBytes.length, stylesXmlBytes),
    );
  }
  if (settingsXmlBytes != null) {
    archive.addFile(
      ArchiveFile(
        'word/settings.xml',
        settingsXmlBytes.length,
        settingsXmlBytes,
      ),
    );
  }
  return Uint8List.fromList(encoder.encode(archive));
}

// Builds document.xml bytes from a plain UTF-8 XML string.
List<int> _utf8Xml(String text) => utf8.encode(text);

// Builds document.xml bytes that declare UTF-8 in the header but embed
// Hebrew text in Windows-1255 encoding — the exact situation that triggered
// the original bug with בדיקה.docx.
List<int> _cp1255Xml(
  String asciiPrefix,
  List<int> hebrewCp1255Bytes,
  String asciiSuffix,
) {
  return [
    ...utf8.encode(asciiPrefix),
    ...hebrewCp1255Bytes,
    ...utf8.encode(asciiSuffix),
  ];
}

const _xmlNs =
    'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"';

String _simpleDocXml(String innerText) =>
    '''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document $_xmlNs>
  <w:body>
    <w:p>
      <w:r>
        <w:t>$innerText</w:t>
      </w:r>
    </w:p>
  </w:body>
</w:document>''';

// Windows-1255 bytes for "בדיקה"
// ב=0xE1, ד=0xE3, י=0xE9, ק=0xF7, ה=0xE4
const _cp1255Bedika = [0xE1, 0xE3, 0xE9, 0xF7, 0xE4];

// ─── tests ────────────────────────────────────────────────────────────────────

void main() {
  _basicTests();

  _formattingTests();

  _structureTests();
}
