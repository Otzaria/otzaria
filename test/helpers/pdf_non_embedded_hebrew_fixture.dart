import 'dart:convert';

/// PDF עם טקסט עברי גלוי בגופן TrueType שאינו מוטמע — כמו מסכתות הבבלי
/// (ABBYY) וקובצי PDF אישיים רבים.
List<int> nonEmbeddedHebrewPdf(
  String fontName, {
  int blankLeadingPages = 0,
  int blankTrailingPages = 0,
  String? trailingFontName,
  bool fixedPitch = true,
  bool variedBlankPages = false,
  bool rotatedBlankPages = false,
}) {
  final letters = [for (var i = 0; i < 27; i++) 0x05D0 + i];
  final diffs = letters
      .map((u) => '/uni${u.toRadixString(16).toUpperCase().padLeft(4, '0')}')
      .join(' ');
  final word = 'שלום';
  final codes = word.runes.map((r) => letters.indexOf(r) + 1);
  final content = StringBuffer('BT /F1 36 Tf\n');
  var x = 400.0;
  for (final code in codes) {
    x -= 20;
    content.write(
      '1 0 0 1 $x 700 Tm (\\${code.toRadixString(8).padLeft(3, '0')}) Tj\n',
    );
  }
  content.write('ET');

  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R '
        '/Resources << /Font << /F1 5 0 R >> >> >>',
    '<< /Length ${content.length} >>\nstream\n$content\nendstream',
    '<< /Type /Font /Subtype /TrueType /BaseFont /$fontName /FirstChar 0 '
        '/LastChar 255 /Widths [${List.generate(256, (i) => fixedPitch ? '500' : '${500 + i % 2}').join(' ')}] '
        '/Encoding << /Type /Encoding /BaseEncoding /WinAnsiEncoding '
        '/Differences [1 $diffs] >> /FontDescriptor 6 0 R >>',
    '<< /Type /FontDescriptor /FontName /$fontName /Flags 32 '
        '/FontBBox [0 -250 1000 850] /ItalicAngle 0 /Ascent 750 '
        '/Descent -250 /CapHeight 700 /StemV 80 >>',
  ];

  final pageNumbers = <int>[];
  void addBlankPages(int count) {
    for (var i = 0; i < count; i++) {
      final width = variedBlankPages ? 595 + i % 3 * 10 : 595;
      final height = variedBlankPages ? 842 - i % 5 * 30 : 842;
      pageNumbers.add(objects.length + 1);
      objects.add(
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $width $height] '
        '${rotatedBlankPages && i.isOdd ? '/Rotate 90 ' : ''}/Resources << >> >>',
      );
    }
  }

  addBlankPages(blankLeadingPages);
  pageNumbers.add(3);
  addBlankPages(blankTrailingPages);
  if (trailingFontName != null) {
    final fontNumber = objects.length + 1;
    objects.add(
      objects[4]
          .replaceAll('/$fontName', '/$trailingFontName')
          .replaceFirst(
            '/FontDescriptor 6 0 R',
            '/FontDescriptor ${fontNumber + 1} 0 R',
          ),
    );
    objects.add(objects[5].replaceAll('/$fontName', '/$trailingFontName'));
    pageNumbers.add(objects.length + 1);
    objects.add(objects[2].replaceFirst('/F1 5 0 R', '/F1 $fontNumber 0 R'));
  }
  objects[1] =
      '<< /Type /Pages /Kids [${pageNumbers.map((n) => '$n 0 R').join(' ')}] '
      '/Count ${pageNumbers.length} >>';

  final out = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(out.length);
    out.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xref = out.length;
  out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    out.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  out.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
    'startxref\n$xref\n%%EOF\n',
  );
  return latin1.encode(out.toString());
}
