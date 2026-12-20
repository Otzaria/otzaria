import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:otzaria/printing/print_content_models.dart';
import 'package:otzaria/text_book/utils/inline_notes_utils.dart';
import 'package:pdf/pdf.dart';

class WordExportService {
  static Uint8List createWordDocument({
    required String title,
    required List<PrintBlock> blocks,
    required PdfPageFormat format,
    required bool isLandscape,
    required double pageMargin,
    String? fontFamily,
    double? fontSize,
  }) {
    ArchiveFile xmlFile(String path, String content) {
      final bytes = utf8.encode(content);
      return ArchiveFile(path, bytes.length, bytes);
    }

    final footnotes = <_WordFootnote>[];
    final hyperlinks = <String, String>{};
    final basePt = fontSize ?? 13.0;
    final fontName = _wordFontNames[fontFamily] ?? fontFamily;

    final archive = Archive()
      ..addFile(xmlFile('[Content_Types].xml', _contentTypesXml))
      ..addFile(xmlFile('_rels/.rels', _rootRelsXml))
      ..addFile(xmlFile('docProps/app.xml', _appXml))
      ..addFile(xmlFile('docProps/core.xml', _buildCoreXml(title)))
      ..addFile(
        xmlFile(
          'word/document.xml',
          _buildDocumentXml(
            title: title,
            blocks: blocks,
            footnotes: footnotes,
            hyperlinks: hyperlinks,
            format: format,
            isLandscape: isLandscape,
            pageMargin: pageMargin,
            basePt: basePt,
          ),
        ),
      )
      ..addFile(
        xmlFile(
          'word/styles.xml',
          _buildStylesXml(
            fontName: fontName ?? 'Times New Roman',
            basePt: basePt,
          ),
        ),
      )
      ..addFile(xmlFile('word/numbering.xml', _numberingXml))
      ..addFile(
        xmlFile('word/footnotes.xml', _buildFootnotesXml(footnotes, basePt)),
      )
      ..addFile(xmlFile('word/header1.xml', _buildHeaderXml(title)))
      ..addFile(xmlFile('word/footer1.xml', _footerXml))
      ..addFile(
        xmlFile(
          'word/_rels/document.xml.rels',
          _buildDocumentRelsXml(hyperlinks),
        ),
      );

    final bytes = ZipEncoder().encode(archive);
    return Uint8List.fromList(bytes);
  }

  static String _buildDocumentXml({
    required String title,
    required List<PrintBlock> blocks,
    required List<_WordFootnote> footnotes,
    required Map<String, String> hyperlinks,
    required PdfPageFormat format,
    required bool isLandscape,
    required double pageMargin,
    required double basePt,
  }) {
    final pageWidth = isLandscape ? format.height : format.width;
    final pageHeight = isLandscape ? format.width : format.height;
    final widthTwips = (pageWidth * 20).round();
    final heightTwips = (pageHeight * 20).round();
    final marginTwips = (pageMargin * 20).round();
    final orient = isLandscape ? ' w:orient="landscape"' : '';

    final body = StringBuffer()
      ..write(_paragraphXml(title, 'Title', basePt))
      ..write(_paragraphXml('', 'BodyRtl', basePt));

    for (final block in blocks) {
      final sourceLink = block.sourceLink;
      final linkId =
          sourceLink == null || sourceLink.isEmpty || block.text.trim().isEmpty
          ? null
          : hyperlinks.putIfAbsent(
              sourceLink,
              () => 'rId${hyperlinks.length + 6}',
            );
      body.write(_paragraphForBlock(block, footnotes, basePt, linkId));
    }

    body.write('''
<w:sectPr>
  <w:headerReference w:type="default" r:id="rId2"/>
  <w:footerReference w:type="default" r:id="rId3"/>
  <w:pgSz w:w="$widthTwips" w:h="$heightTwips"$orient/>
  <w:pgMar w:top="$marginTwips" w:right="$marginTwips" w:bottom="$marginTwips" w:left="$marginTwips" w:header="720" w:footer="720" w:gutter="0"/>
  <w:bidi/>
</w:sectPr>''');

    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:wpc="http://schemas.microsoft.com/office/word/2010/wordprocessingCanvas"
 xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006"
 xmlns:o="urn:schemas-microsoft-com:office:office"
 xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"
 xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math"
 xmlns:v="urn:schemas-microsoft-com:vml"
 xmlns:wp14="http://schemas.microsoft.com/office/word/2010/wordprocessingDrawing"
 xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"
 xmlns:w10="urn:schemas-microsoft-com:office:word"
 xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"
 xmlns:w14="http://schemas.microsoft.com/office/word/2010/wordml"
 xmlns:wpg="http://schemas.microsoft.com/office/word/2010/wordprocessingGroup"
 xmlns:wpi="http://schemas.microsoft.com/office/word/2010/wordprocessingInk"
 xmlns:wne="http://schemas.microsoft.com/office/2006/wordml"
 xmlns:wps="http://schemas.microsoft.com/office/word/2010/wordprocessingShape"
 mc:Ignorable="w14 wp14">
  <w:body>
    ${body.toString()}
  </w:body>
</w:document>''';
  }

  /// שורה העטופה כולה בתגית כותרת, למשל `<h2>...</h2>`.
  static final RegExp _headingWrapper = RegExp(
    r'^<h([1-6])[^>]*>([\s\S]*)</h\1>\s*$',
    caseSensitive: false,
  );

  static String _paragraphForBlock(
    PrintBlock block,
    List<_WordFootnote> footnotes,
    double basePt,
    String? linkId,
  ) {
    final text = block.text.trimRight();
    if (text.isEmpty) {
      return _paragraphXml('', 'BodyRtl', basePt);
    }

    switch (block.kind) {
      case PrintBlockKind.heading:
        final level = (block.headingLevel ?? 1).clamp(1, 4);
        return _paragraphXml(
          text,
          'Heading$level',
          basePt,
          footnotes: block.footnotes,
          bookNotes: block.bookNotes,
          registry: footnotes,
          linkId: linkId,
        );
      case PrintBlockKind.text:
        final headingText = text.trim();
        final headingMatch = _headingWrapper.firstMatch(headingText);
        if (headingMatch != null) {
          final level = int.parse(headingMatch.group(1)!).clamp(1, 4);
          return _paragraphXml(
            headingMatch.group(2)!,
            'Heading$level',
            basePt,
            footnotes: block.footnotes,
            bookNotes: block.bookNotes,
            sourceOffset:
                text.length -
                text.trimLeft().length +
                headingText.indexOf('>') +
                1,
            registry: footnotes,
            linkId: linkId,
            accent: block.accent,
          );
        }
        return _paragraphXml(
          text,
          'BodyRtl',
          basePt,
          footnotes: block.footnotes,
          bookNotes: block.bookNotes,
          paragraphLines: block.paragraphLines,
          registry: footnotes,
          linkId: linkId,
          accent: block.accent,
        );
      case PrintBlockKind.commentaryTitle:
        return _paragraphXml(text, 'CommentaryHeading', basePt, linkId: linkId);
      case PrintBlockKind.commentaryGroupTitle:
        return _paragraphXml(
          text,
          'CommentarySubheading',
          basePt,
          linkId: linkId,
        );
      case PrintBlockKind.commentary:
        return _paragraphXml(text, 'CommentaryBody', basePt, linkId: linkId);
    }
  }

  static String _paragraphXml(
    String text,
    String styleId,
    double basePt, {
    List<PrintFootnote> footnotes = const [],
    List<PrintBookNote> bookNotes = const [],
    List<String> paragraphLines = const [],
    int sourceOffset = 0,
    List<_WordFootnote>? registry,
    String? linkId,
    PrintAccent? accent,
  }) {
    if (text.isEmpty) {
      return '''
<w:p>
  <w:pPr>
    <w:pStyle w:val="$styleId"/>
    ${_paragraphPropertiesXml(styleId)}
  </w:pPr>
</w:p>''';
    }

    final buffer = StringBuffer()
      ..write('''
<w:p>
  <w:pPr>
    <w:pStyle w:val="$styleId"/>
    ${_accentXml(accent)}${_paragraphPropertiesXml(styleId)}
  </w:pPr>''');

    if (linkId != null) {
      buffer.write('<w:hyperlink r:id="$linkId" w:history="1">');
    }
    void writeRuns(Iterable<_InlineRun> runs) {
      for (final run in runs) {
        buffer.write(_runXml(run, basePt, hyperlink: linkId != null));
      }
    }

    if (paragraphLines.isEmpty) {
      writeRuns(
        _parseInlineRuns(
          text,
          bookNotes: bookNotes,
          sourceOffset: sourceOffset,
          registry: registry,
        ),
      );
    } else {
      for (final (index, line) in paragraphLines.indexed) {
        if (index > 0) {
          writeRuns(const [_InlineRun(text: ' ', style: _RunStyle())]);
        }
        writeRuns(
          _parseInlineRuns(
            line,
            bookNotes: bookNotesForExport(line),
            registry: registry,
          ),
        );
      }
    }
    if (linkId != null) buffer.write('</w:hyperlink>');

    for (final footnote in footnotes) {
      if (registry == null) continue;
      final id = registry.length + 2;
      registry.add(_WordFootnote(id: id, text: footnote.text));
      buffer.write('''
<w:r>
  <w:rPr><w:rtl/><w:vertAlign w:val="superscript"/></w:rPr>
  <w:footnoteReference w:id="$id"/>
</w:r>''');
    }

    buffer.write('</w:p>');
    return buffer.toString();
  }

  /// מפרק שורת HTML לרצף runs עם עיצוב פנים-שורתי (מודגש, נטוי, עילי וכו').
  /// תגיות לא מוכרות מוסרות אך תוכנן נשמר.
  static List<_InlineRun> _parseInlineRuns(
    String text, {
    List<PrintBookNote> bookNotes = const [],
    int sourceOffset = 0,
    List<_WordFootnote>? registry,
  }) {
    final fragment = html_parser.parseFragment(
      text,
      generateSpans: bookNotes.isNotEmpty,
    );
    final runs = <_InlineRun>[];
    final bodies = bookNotes.isEmpty
        ? null
        : {for (final note in bookNotes) note.start: note};
    final registered = bookNotes.isEmpty ? null : <int>{};
    final markers = bookNotes.isEmpty
        ? null
        : {
            for (final note in bookNotes)
              if (note.markerStart != null) note.markerStart!: note,
          };

    void addBookNote(PrintBookNote note, int markerStart) {
      if (registry == null || registered?.add(note.start) != true) return;
      if (markerStart == runs.length || runs[markerStart].isBreak) {
        // סימן ברוחב אפס שומר הערה ללא סימן מקור בלי להוסיף מספר נראה.
        runs.insert(
          markerStart,
          const _InlineRun(
            text: '\u200B',
            style: _RunStyle(superscript: true),
          ),
        );
      }
      final id = registry.length + 2;
      final mark = runs.sublist(markerStart);
      registry.add(
        _WordFootnote(
          id: id,
          text: text.substring(
            note.start - sourceOffset,
            note.end - sourceOffset,
          ),
          marker: mark,
        ),
      );
      final first = mark.first;
      runs[markerStart] = _InlineRun(
        text: first.text,
        style: first.style,
        footnoteId: id,
      );
    }

    void walk(dom.Node node, _RunStyle style) {
      if (node is dom.Text) {
        final parts = node.data.split('\n');
        for (var i = 0; i < parts.length; i++) {
          if (parts[i].isNotEmpty) {
            runs.add(_InlineRun(text: parts[i], style: style));
          }
          if (i < parts.length - 1) {
            runs.add(const _InlineRun.lineBreak());
          }
        }
        return;
      }
      if (node is dom.Element) {
        final span = node.sourceSpan;
        final offset = span == null ? -1 : span.start.offset + sourceOffset;
        final body = bodies?[offset];
        if (body != null) {
          addBookNote(body, runs.length);
          return;
        }
        final firstRun = runs.length;
        if (node.localName == 'br') {
          runs.add(const _InlineRun.lineBreak());
          return;
        }
        final childStyle = switch (node.localName) {
          'b' || 'strong' => style.copyWith(bold: true),
          'i' || 'em' => style.copyWith(italic: true),
          'u' => style.copyWith(underline: true),
          's' || 'strike' || 'del' => style.copyWith(strike: true),
          'sup' => style.copyWith(superscript: true),
          'sub' => style.copyWith(subscript: true),
          'small' => style.copyWith(small: true),
          'big' => style.copyWith(big: true),
          _ => style,
        };
        for (final child in node.nodes) {
          walk(child, childStyle);
        }
        final marker = markers?[offset];
        if (marker != null) addBookNote(marker, firstRun);
      }
    }

    for (final node in fragment.nodes) {
      walk(node, const _RunStyle());
    }
    for (final note in bookNotes) {
      addBookNote(note, runs.length);
    }
    return runs;
  }

  static String _runXml(
    _InlineRun run,
    double basePt, {
    bool hyperlink = false,
  }) {
    if (run.isBreak) {
      return '<w:r><w:rPr><w:rtl/></w:rPr><w:br/></w:r>';
    }
    final style = run.style;
    final props = StringBuffer();
    if (hyperlink) props.write('<w:rStyle w:val="Hyperlink"/>');
    props.write('<w:rtl/>');
    if (style.bold) props.write('<w:b/><w:bCs/>');
    if (style.italic) props.write('<w:i/><w:iCs/>');
    if (style.underline) props.write('<w:u w:val="single"/>');
    if (style.strike) props.write('<w:strike/>');
    if (style.superscript) {
      props.write('<w:vertAlign w:val="superscript"/>');
    } else if (style.subscript) {
      props.write('<w:vertAlign w:val="subscript"/>');
    }
    if (style.small || style.big) {
      final sz = _halfPoints(basePt * (style.small ? 0.8 : 1.2));
      props.write('<w:sz w:val="$sz"/><w:szCs w:val="$sz"/>');
    }
    final footnoteRef = run.footnoteId == null
        ? ''
        : '<w:footnoteReference w:customMarkFollows="1" w:id="${run.footnoteId}"/>';
    return '<w:r><w:rPr>$props</w:rPr>$footnoteRef'
        '<w:t xml:space="preserve">${_escapeXml(run.text)}</w:t></w:r>';
  }

  /// פס בצבע בצד ימין של הפסקה, ובסגנון [PrintAccentStyle.filled] גם רקע
  /// בגוון שלו. גבולות הפסקה אינם מתהפכים ב-bidi, בשונה מ-jc.
  static String _accentXml(PrintAccent? accent) {
    if (accent == null) return '';
    String hex(int value) =>
        value.toRadixString(16).padLeft(2, '0').toUpperCase();
    final argb = accent.argb;
    final channels = [(argb >> 16) & 0xff, (argb >> 8) & 0xff, argb & 0xff];
    String mixed(double toWhite) =>
        channels.map((c) => hex((c + (255 - c) * toWhite).round())).join();
    final bar = channels.map((c) => hex((c * 0.7).round())).join();
    final shading = accent.style == PrintAccentStyle.filled
        ? '<w:shd w:val="clear" w:color="auto" w:fill="${mixed(0.45)}"/>'
        : '';
    return '<w:pBdr><w:right w:val="single" w:sz="18" w:space="6" '
        'w:color="$bar"/></w:pBdr>$shading';
  }

  static String _paragraphPropertiesXml(String styleId) {
    // בפסקת bidi וורד מחליף בין left ל-right, לכן jc="right" מוצג בפועל
    // משמאל. השמטת jc משאירה את ברירת המחדל (start) שהיא ימין ב-RTL.
    final jc = switch (styleId) {
      'Title' || 'Header' || 'Footer' => '<w:jc w:val="center"/>',
      'BodyRtl' || 'CommentaryBody' => '<w:jc w:val="both"/>',
      _ => '',
    };

    return '<w:bidi/>$jc<w:rPr><w:rtl/></w:rPr>';
  }

  static String _buildFootnotesXml(
    List<_WordFootnote> footnotes,
    double basePt,
  ) {
    final buffer = StringBuffer(
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:footnotes xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:footnote w:id="-1" w:type="separator">
    <w:p><w:r><w:separator/></w:r></w:p>
  </w:footnote>
  <w:footnote w:id="0" w:type="continuationSeparator">
    <w:p><w:r><w:continuationSeparator/></w:r></w:p>
  </w:footnote>''',
    );

    for (final footnote in footnotes) {
      buffer.write('''
  <w:footnote w:id="${footnote.id}">
    <w:p>
      <w:pPr><w:pStyle w:val="FootnoteText"/></w:pPr>''');
      final marker = footnote.marker;
      if (marker == null) {
        buffer.write(
          '''
      <w:r><w:rPr><w:rtl/><w:vertAlign w:val="superscript"/></w:rPr><w:footnoteRef/></w:r>
      <w:r><w:rPr><w:rtl/></w:rPr><w:t xml:space="preserve"> ${_escapeXml(footnote.text)}</w:t></w:r>''',
        );
      } else {
        for (final run in marker) {
          buffer.write(_runXml(run, basePt - 3));
        }
        buffer.write(
          _runXml(
            const _InlineRun(text: ' ', style: _RunStyle()),
            basePt - 3,
          ),
        );
        for (final run in _parseInlineRuns(footnote.text)) {
          buffer.write(_runXml(run, basePt - 3));
        }
      }
      buffer.write('''
    </w:p>
  </w:footnote>''');
    }

    buffer.write('\n</w:footnotes>');
    return buffer.toString();
  }

  static String _buildCoreXml(String title) {
    final escapedTitle = _escapeXml(title);
    final now = DateTime.now().toUtc().toIso8601String();
    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties"
 xmlns:dc="http://purl.org/dc/elements/1.1/"
 xmlns:dcterms="http://purl.org/dc/terms/"
 xmlns:dcmitype="http://purl.org/dc/dcmitype/"
 xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <dc:title>$escapedTitle</dc:title>
  <dc:creator>Otzaria</dc:creator>
  <cp:lastModifiedBy>Otzaria</cp:lastModifiedBy>
  <dcterms:created xsi:type="dcterms:W3CDTF">$now</dcterms:created>
  <dcterms:modified xsi:type="dcterms:W3CDTF">$now</dcterms:modified>
</cp:coreProperties>''';
  }

  static String _buildHeaderXml(String title) {
    final escapedTitle = _escapeXml(title);
    return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:hdr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:p>
    <w:pPr>
      <w:pStyle w:val="Header"/>
    </w:pPr>
    <w:r>
      <w:t xml:space="preserve">$escapedTitle</w:t>
    </w:r>
  </w:p>
</w:hdr>''';
  }

  static String _escapeXml(String value) {
    return value
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  static String _buildDocumentRelsXml(Map<String, String> hyperlinks) {
    final links = StringBuffer();
    for (final entry in hyperlinks.entries) {
      links.write(
        '<Relationship Id="${entry.value}" '
        'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink" '
        'Target="${_escapeXml(entry.key)}" TargetMode="External"/>',
      );
    }
    return _documentRelsXml.replaceFirst(
      '</Relationships>',
      '$links</Relationships>',
    );
  }
}

const String _contentTypesXml =
    '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
  <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
  <Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>
  <Override PartName="/word/footnotes.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footnotes+xml"/>
  <Override PartName="/word/header1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml"/>
  <Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/>
  <Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>
  <Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>
</Types>''';

const String _rootRelsXml =
    '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
  <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>
  <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>
</Relationships>''';

const String _documentRelsXml =
    '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
  <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/header" Target="header1.xml"/>
  <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer1.xml"/>
  <Relationship Id="rId4" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>
  <Relationship Id="rId5" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footnotes" Target="footnotes.xml"/>
</Relationships>''';

const String _appXml =
    '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties"
 xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes">
  <Application>Otzaria</Application>
</Properties>''';

const String _footerXml =
    '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:ftr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:p>
    <w:pPr>
      <w:pStyle w:val="Footer"/>
    </w:pPr>
    <w:r><w:t xml:space="preserve">עמוד </w:t></w:r>
    <w:r><w:fldChar w:fldCharType="begin"/></w:r>
    <w:r><w:instrText xml:space="preserve"> PAGE </w:instrText></w:r>
    <w:r><w:fldChar w:fldCharType="separate"/></w:r>
    <w:r><w:t>1</w:t></w:r>
    <w:r><w:fldChar w:fldCharType="end"/></w:r>
    <w:r><w:t xml:space="preserve"> מתוך </w:t></w:r>
    <w:r><w:fldChar w:fldCharType="begin"/></w:r>
    <w:r><w:instrText xml:space="preserve"> NUMPAGES </w:instrText></w:r>
    <w:r><w:fldChar w:fldCharType="separate"/></w:r>
    <w:r><w:t>1</w:t></w:r>
    <w:r><w:fldChar w:fldCharType="end"/></w:r>
    <w:r><w:t xml:space="preserve">  |  הודפס מתוך אוצריא</w:t></w:r>
  </w:p>
</w:ftr>''';

const String _numberingXml =
    '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:abstractNum w:abstractNumId="0">
    <w:multiLevelType w:val="hybridMultilevel"/>
    <w:lvl w:ilvl="0">
      <w:start w:val="1"/>
      <w:numFmt w:val="decimal"/>
      <w:lvlText w:val="%1."/>
      <w:lvlJc w:val="right"/>
      <w:pPr><w:bidi/><w:ind w:left="360" w:hanging="360"/></w:pPr>
    </w:lvl>
  </w:abstractNum>
  <w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>
</w:numbering>''';

/// שמות הגופנים כפי שהם מותקנים במערכת, לפי מזהה המשפחה באפליקציה.
/// אם הגופן לא מותקן אצל המשתמש, וורד יבחר גופן חלופי אוטומטית.
const Map<String, String> _wordFontNames = {
  'TaameyDavidCLM': 'Taamey David CLM',
  'FrankRuhlCLM': 'Frank Ruehl CLM',
  'TaameyFrankCLM': 'Taamey Frank Taamim Fix',
  'TaameyAshkenaz': 'Taamey Ashkenaz',
  'KeterYG': 'Keter YG',
  'Shofar': 'Shofar',
  'NotoSerifHebrew': 'Noto Serif Hebrew',
  'Tinos': 'Tinos',
  'NotoRashiHebrew': 'Noto Rashi Hebrew',
  'Mekorot': 'Mekorot',
  'Rubik': 'Rubik',
};

int _halfPoints(double pt) => (pt.clamp(6.0, 200.0) * 2).round();

/// הרצות הייצוא מסומנות `w:rtl`, ולכן וורד קורא להן את מאפייני ה-complex
/// script: הדגשה/נטייה בסגנון חייבות `w:bCs`/`w:iCs` או שלא יחולו על עברית.
String _buildStylesXml({
  required String fontName,
  required double basePt,
}) {
  final f = fontName
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('"', '&quot;');
  String sz(double pt) => '${_halfPoints(pt)}';

  return '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:docDefaults>
    <w:rPrDefault>
      <w:rPr>
        <w:rFonts w:ascii="$f" w:hAnsi="$f" w:cs="$f"/>
        <w:lang w:bidi="he-IL"/>
      </w:rPr>
    </w:rPrDefault>
    <w:pPrDefault>
      <w:pPr>
        <w:bidi/>
      </w:pPr>
    </w:pPrDefault>
  </w:docDefaults>
  <w:style w:type="character" w:styleId="Hyperlink">
    <w:name w:val="Hyperlink"/>
    <w:rPr><w:color w:val="0563C1"/><w:u w:val="single"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:default="1" w:styleId="Normal">
    <w:name w:val="Normal"/>
    <w:qFormat/>
    <w:pPr>
      <w:bidi/>
      <w:spacing w:after="140" w:line="300" w:lineRule="auto"/>
    </w:pPr>
    <w:rPr>
      <w:rFonts w:ascii="$f" w:hAnsi="$f" w:cs="$f"/>
      <w:sz w:val="${sz(basePt)}"/>
      <w:szCs w:val="${sz(basePt)}"/>
    </w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Title">
    <w:name w:val="Title"/>
    <w:basedOn w:val="Normal"/>
    <w:qFormat/>
    <w:pPr>
      <w:bidi/>
      <w:spacing w:before="120" w:after="240"/>
      <w:jc w:val="center"/>
    </w:pPr>
    <w:rPr>
      <w:b/><w:bCs/>
      <w:sz w:val="${sz(basePt + 4)}"/>
      <w:szCs w:val="${sz(basePt + 4)}"/>
    </w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading1">
    <w:name w:val="Heading 1"/>
    <w:basedOn w:val="Normal"/>
    <w:qFormat/>
    <w:pPr><w:bidi/><w:spacing w:before="220" w:after="120"/></w:pPr>
    <w:rPr><w:b/><w:bCs/><w:color w:val="1F3B6D"/><w:sz w:val="${sz(basePt + 2)}"/><w:szCs w:val="${sz(basePt + 2)}"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading2">
    <w:name w:val="Heading 2"/>
    <w:basedOn w:val="Normal"/>
    <w:qFormat/>
    <w:pPr><w:bidi/><w:spacing w:before="180" w:after="100"/></w:pPr>
    <w:rPr><w:b/><w:bCs/><w:color w:val="365F91"/><w:sz w:val="${sz(basePt + 1)}"/><w:szCs w:val="${sz(basePt + 1)}"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading3">
    <w:name w:val="Heading 3"/>
    <w:basedOn w:val="Normal"/>
    <w:qFormat/>
    <w:pPr><w:bidi/><w:spacing w:before="160" w:after="80"/></w:pPr>
    <w:rPr><w:b/><w:bCs/><w:color w:val="5A5A5A"/><w:sz w:val="${sz(basePt)}"/><w:szCs w:val="${sz(basePt)}"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading4">
    <w:name w:val="Heading 4"/>
    <w:basedOn w:val="Normal"/>
    <w:qFormat/>
    <w:pPr><w:bidi/><w:spacing w:before="140" w:after="70"/></w:pPr>
    <w:rPr><w:b/><w:bCs/><w:i/><w:iCs/><w:sz w:val="${sz(basePt - 1)}"/><w:szCs w:val="${sz(basePt - 1)}"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="BodyRtl">
    <w:name w:val="Body RTL"/>
    <w:basedOn w:val="Normal"/>
    <w:qFormat/>
    <w:pPr>
      <w:bidi/>
      <w:spacing w:after="140" w:line="320" w:lineRule="auto"/>
      <w:jc w:val="both"/>
    </w:pPr>
    <w:rPr>
      <w:sz w:val="${sz(basePt)}"/>
      <w:szCs w:val="${sz(basePt)}"/>
    </w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="CommentaryHeading">
    <w:name w:val="Commentary Heading"/>
    <w:basedOn w:val="Normal"/>
    <w:pPr><w:bidi/><w:spacing w:before="180" w:after="80"/></w:pPr>
    <w:rPr><w:b/><w:bCs/><w:color w:val="6A4C1F"/><w:sz w:val="${sz(basePt - 1)}"/><w:szCs w:val="${sz(basePt - 1)}"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="CommentarySubheading">
    <w:name w:val="Commentary Subheading"/>
    <w:basedOn w:val="Normal"/>
    <w:pPr><w:bidi/><w:spacing w:before="80" w:after="60"/><w:ind w:left="240"/></w:pPr>
    <w:rPr><w:b/><w:bCs/><w:sz w:val="${sz(basePt - 2)}"/><w:szCs w:val="${sz(basePt - 2)}"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="CommentaryBody">
    <w:name w:val="Commentary Body"/>
    <w:basedOn w:val="BodyRtl"/>
    <w:pPr><w:bidi/><w:spacing w:after="100" w:line="300" w:lineRule="auto"/><w:ind w:left="360"/><w:jc w:val="both"/></w:pPr>
    <w:rPr><w:color w:val="444444"/><w:sz w:val="${sz(basePt - 1)}"/><w:szCs w:val="${sz(basePt - 1)}"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="FootnoteText">
    <w:name w:val="Footnote Text"/>
    <w:basedOn w:val="Normal"/>
    <w:pPr><w:bidi/><w:spacing w:after="80" w:line="260" w:lineRule="auto"/></w:pPr>
    <w:rPr><w:sz w:val="${sz(basePt - 3)}"/><w:szCs w:val="${sz(basePt - 3)}"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Header">
    <w:name w:val="Header"/>
    <w:basedOn w:val="Normal"/>
    <w:pPr><w:bidi/><w:spacing w:after="0"/><w:jc w:val="center"/></w:pPr>
    <w:rPr><w:color w:val="6E6E6E"/><w:sz w:val="${sz(basePt - 3)}"/><w:szCs w:val="${sz(basePt - 3)}"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Footer">
    <w:name w:val="Footer"/>
    <w:basedOn w:val="Normal"/>
    <w:pPr><w:bidi/><w:spacing w:after="0"/><w:jc w:val="center"/></w:pPr>
    <w:rPr><w:color w:val="6E6E6E"/><w:sz w:val="${sz(basePt - 4)}"/><w:szCs w:val="${sz(basePt - 4)}"/></w:rPr>
  </w:style>
</w:styles>''';
}

class _RunStyle {
  final bool bold;
  final bool italic;
  final bool underline;
  final bool strike;
  final bool superscript;
  final bool subscript;
  final bool small;
  final bool big;

  const _RunStyle({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.superscript = false,
    this.subscript = false,
    this.small = false,
    this.big = false,
  });

  _RunStyle copyWith({
    bool? bold,
    bool? italic,
    bool? underline,
    bool? strike,
    bool? superscript,
    bool? subscript,
    bool? small,
    bool? big,
  }) {
    return _RunStyle(
      bold: bold ?? this.bold,
      italic: italic ?? this.italic,
      underline: underline ?? this.underline,
      strike: strike ?? this.strike,
      superscript: superscript ?? this.superscript,
      subscript: subscript ?? this.subscript,
      small: small ?? this.small,
      big: big ?? this.big,
    );
  }
}

class _InlineRun {
  final String text;
  final _RunStyle style;
  final bool isBreak;
  final int? footnoteId;

  const _InlineRun({
    required this.text,
    required this.style,
    this.footnoteId,
  }) : isBreak = false;

  const _InlineRun.lineBreak()
    : text = '',
      style = const _RunStyle(),
      footnoteId = null,
      isBreak = true;
}

class _WordFootnote {
  final int id;
  final String text;
  final List<_InlineRun>? marker;

  const _WordFootnote({
    required this.id,
    required this.text,
    this.marker,
  });
}
