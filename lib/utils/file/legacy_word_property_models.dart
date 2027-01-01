import 'package:otzaria/utils/text/inline_style.dart';

/// היסטי המבנים שהשכבה קוראת, מטבלת המצביעים של ה-FIB.
class LegacyWordPropertyLocations {
  final int stshOffset;
  final int stshLength;
  final int papxOffset;
  final int papxLength;
  final int chpxOffset;
  final int chpxLength;

  const LegacyWordPropertyLocations({
    required this.stshOffset,
    required this.stshLength,
    required this.papxOffset,
    required this.papxLength,
    required this.chpxOffset,
    required this.chpxLength,
  });
}

/// מאפייני פסקה. `null` בשדה = אין קביעה מפורשת.
class LegacyParagraphProperties {
  /// רמת הכותרת 1–6, אם הפסקה היא כותרת.
  final int? headingLevel;

  /// יישור מפורש. רק `center` נשמר — ראו `_alignmentFor`.
  final String? textAlign;

  /// הפסקה יושבת בתוך טבלה, ו-[isRowEnd] מסמן את סוף השורה.
  final bool inTable;
  final bool isRowEnd;

  const LegacyParagraphProperties({
    this.headingLevel,
    this.textAlign,
    this.inTable = false,
    this.isRowEnd = false,
  });

  static const LegacyParagraphProperties none = LegacyParagraphProperties();
}

/// מאפייני תווים.
class LegacyCharacterProperties {
  final bool bold;
  final bool italic;
  final bool underline;
  final UnderlineKind underlineKind;
  final bool underlineThick;
  final String? underlineColor;
  final bool strike;
  final bool doubleStrike;

  /// טקסט מוסתר (`sprmCFVanish`) — קיים במסמך ואינו אמור להיראות.
  final bool hidden;

  /// צבע הטקסט והמרקר, כערכי CSS מוכנים.
  final String? color;
  final String? highlight;

  /// `super` / `sub` / `null`.
  final String? verticalAlign;

  /// היסט התמונה בזרם `Data` (`sprmCPicLocation`), כשה-run הוא placeholder
  /// של תמונה מוטמעת.
  final int? pictureOffset;

  const LegacyCharacterProperties({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.underlineKind = UnderlineKind.single,
    this.underlineThick = false,
    this.underlineColor,
    this.strike = false,
    this.doubleStrike = false,
    this.hidden = false,
    this.color,
    this.highlight,
    this.verticalAlign,
    this.pictureOffset,
  });

  static const LegacyCharacterProperties plain = LegacyCharacterProperties();

  bool get isPlain =>
      !bold &&
      !italic &&
      !underline &&
      !strike &&
      !doubleStrike &&
      color == null &&
      highlight == null &&
      verticalAlign == null;

  /// תגי הפתיחה והסגירה, נבנים יחד כדי שיישארו מסונכרנים.
  ({String open, String close}) get tags {
    final open = StringBuffer();
    final close = <String>[];
    void wrap(({String open, String close}) pair) {
      open.write(pair.open);
      close.insert(0, pair.close);
    }

    if (bold) wrap((open: '<b>', close: '</b>'));
    if (italic) wrap((open: '<i>', close: '</i>'));
    if (underline) {
      wrap(
        underlineTags(
          kind: underlineKind,
          color: underlineColor,
          thick: underlineThick,
        ),
      );
    }
    if (strike || doubleStrike) wrap(strikeTags(doubleLine: doubleStrike));
    final marker = highlight;
    if (marker != null) wrap(highlightTags(marker));
    if (verticalAlign == 'super') wrap((open: '<sup>', close: '</sup>'));
    if (verticalAlign == 'sub') wrap((open: '<sub>', close: '</sub>'));
    final textColor = color;
    if (textColor != null) wrap(colorTags(textColor));
    return (open: open.toString(), close: close.join());
  }

  String get openTags => tags.open;

  String get closeTags => tags.close;

  @override
  bool operator ==(Object other) =>
      other is LegacyCharacterProperties &&
      other.bold == bold &&
      other.italic == italic &&
      other.underline == underline &&
      other.underlineKind == underlineKind &&
      other.underlineThick == underlineThick &&
      other.underlineColor == underlineColor &&
      other.strike == strike &&
      other.doubleStrike == doubleStrike &&
      other.hidden == hidden &&
      other.color == color &&
      other.highlight == highlight &&
      other.verticalAlign == verticalAlign &&
      other.pictureOffset == pictureOffset;

  @override
  int get hashCode => Object.hash(
    bold,
    italic,
    underline,
    underlineKind,
    underlineThick,
    underlineColor,
    strike,
    doubleStrike,
    hidden,
    color,
    highlight,
    verticalAlign,
    pictureOffset,
  );
}
