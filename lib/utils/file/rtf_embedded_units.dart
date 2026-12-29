part of 'rtf_to_otzaria.dart';

extension _RtfEmbeddedUnits on _RtfParser {
  void _emitFootnote() {
    var body = _trimBreaks(_footnote.toString());
    final candidate = _footnoteMark;
    var prefix = candidate;
    var mark = '';
    _footnote.clear();
    _footnoteMark = '';
    final echo = RegExp(r'^<sup>\s*(\S+?)\s*</sup>\s*').firstMatch(body);
    if (candidate.isNotEmpty && echo != null) {
      final fullMark = echo[1]!;
      final trimmed = candidate.trimRight();
      if (trimmed.endsWith(fullMark)) {
        prefix = trimmed.substring(0, trimmed.length - fullMark.length);
        mark = fullMark;
      } else if (fullMark.startsWith(trimmed) && trimmed.isNotEmpty) {
        prefix = '';
        mark = fullMark;
        _footnoteMarkRest = fullMark.substring(trimmed.length);
      }
      if (mark.isNotEmpty) body = body.substring(echo.end);
    }
    if (prefix.isNotEmpty) {
      _paragraph.write(
        '${_footnoteMarkTags.open}$prefix${_footnoteMarkTags.close}',
      );
    }
    if (body.isEmpty && mark.isEmpty) return;
    _paragraph.write(
      otzariaFootnote(mark.isEmpty ? '${_footnoteNumber++}' : mark, body),
    );
  }

  /// תיבת-טקסט צפה — אותה מסגרת שממיר ה-Word מייצר, כדי שהקורא יזהה אותה
  /// בלי לדעת מאיזה פורמט הגיעה.
  ///
  /// המסגרת מצוירת רק כששייף הצהיר עליה (`fLine` שאינו 0), בדיוק כמו ב-ODT:
  /// מסמך מעוצב בנוי גם מתיבות פריסה בלתי-נראות.
  void _emitTextBox() {
    final body = _trimBreaks(_textBox.toString());
    _textBox.clear();
    if (body.isEmpty) return;
    if (_shapeProperties['fLine'] == '0') {
      _paragraph.write(body);
      return;
    }
    _paragraph.write(
      '<div style="border: 1px solid #999; padding: 8px; '
      'margin: 4px 0;">$body</div>',
    );
  }

  /// [enclosing] הוא היעד שאליו חוזרים. Word עוטף כל תמונה פעמיים —
  /// `{\*\shppict …}` והעתק תאימות `{\nonshppict …}` — והשני יושב בקבוצה
  /// נבלעת; בלי הבדיקה אותה תמונה נפלטת פעמיים.
  void _emitPicture(_Destination enclosing) {
    final mime = _pictureMime;
    final hexLength = _pictureHexLength;
    _pictureMime = null;
    if (enclosing == _Destination.skip) {
      _pictureHex.clear();
      _pictureHexLength = 0;
      return;
    }
    _pictureHexLength = 0;
    final isPicture = _isPicture;
    _isPicture = false;
    if (!isPicture || hexLength < 2) {
      _pictureHex.clear();
      return;
    }
    // תמונה שחורגת מהתקרה נשארת כתג ריק, כדי שמבנה השורות יישמר.
    if (mime == null ||
        !embedImages ||
        hexLength ~/ 2 > EmbeddedMediaLimits.maxImageBytes) {
      _pictureHex.clear();
      _writeToDestination(otzariaImage(''), destination: enclosing);
      return;
    }

    final hex = _pictureHex.toString().replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
    _pictureHex.clear();
    final bytes = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < bytes.length; i++) {
      final value = int.tryParse(hex.substring(i * 2, i * 2 + 2), radix: 16);
      if (value == null) return;
      bytes[i] = value;
    }
    _writeToDestination(
      otzariaImage('data:$mime;base64,${base64Encode(bytes)}'),
      destination: enclosing,
    );
  }
}
