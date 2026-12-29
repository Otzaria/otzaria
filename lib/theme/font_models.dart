import 'package:otzaria/utils/file/system_font_locator.dart';

/// סיווג גופן לפי סגנון: עם תגיות (serif) או חלק (sans-serif).
enum FontCategory { serif, sansSerif, unknown }

/// תוצאת סריקת גופני המערכת: הרשימה ל-UI, מפת המשפחות לטעינה,
/// ומפת כינויים (שם קובץ ← משפחה) לתאימות עם ערכים שמורים ישנים.
class SystemFontScanResult {
  final List<FontInfo> fonts;
  final Map<String, SystemFontFamilyFaces> families;
  final Map<String, SystemFontFamilyFaces> allFamilies;
  final Map<String, String> aliases;

  const SystemFontScanResult({
    required this.fonts,
    required this.families,
    required this.allFamilies,
    required this.aliases,
  });

  const SystemFontScanResult.empty()
    : fonts = const [],
      families = const {},
      allFamilies = const {},
      aliases = const {};
}

/// נתיבי ה-faces של משפחת גופן מערכת אחת, כפי שנבחרו בסריקה.
class SystemFontFamilyFaces {
  final String family;
  final String _regularSource;
  final String? _boldSource;

  /// מספר ה-face כשהגופן נמצא באוסף (`.ttc`/`.otc`), אחרת null.
  final int? regularFaceIndex;
  final int? boldFaceIndex;
  final int regularWeight;
  final bool hasWeightAxis;
  final FontCategory category;
  final bool supportsTaamim;

  /// הסקריפטים שהמשפחה מכסה (`latin`, `hebrew`, ...) וסימון רוחב קבוע, לרשימת
  /// המשפחות שתוספים מקבלים. נאספים בסריקה; ריק כשלא נסרק.
  final List<String> scripts;
  final bool monospace;

  const SystemFontFamilyFaces({
    required this.family,
    required String regularPath,
    this.regularFaceIndex,
    this.regularWeight = 0,
    String? boldPath,
    this.boldFaceIndex,
    this.hasWeightAxis = false,
    this.category = FontCategory.unknown,
    this.supportsTaamim = true,
    this.scripts = const [],
    this.monospace = false,
  }) : _regularSource = regularPath,
       _boldSource = boldPath;

  /// נתיב לקובץ גופן עצמאי של ה-face הרגיל. גופן שבאוסף מחולץ לקובץ בפעם
  /// הראשונה שקוראים לנתיב, ולכן כל צרכן (טעינה, PDF, הדפסה, תוספים) מקבל את
  /// ה-face הנכון.
  Future<String> get regularPath =>
      SystemFontLocator.faceFilePath(_regularSource, regularFaceIndex);

  /// כמו [regularPath], ל-face הבולד, או null כשאין.
  Future<String?> get boldPath async {
    final source = _boldSource;
    return source == null
        ? null
        : SystemFontLocator.faceFilePath(source, boldFaceIndex);
  }

  SystemFontFamilyFaces withDescription({
    required Iterable<String> scripts,
    required bool monospace,
  }) => SystemFontFamilyFaces(
    family: family,
    regularPath: _regularSource,
    regularFaceIndex: regularFaceIndex,
    regularWeight: regularWeight,
    boldPath: _boldSource,
    boldFaceIndex: boldFaceIndex,
    hasWeightAxis: hasWeightAxis,
    category: category,
    supportsTaamim: supportsTaamim,
    scripts: (scripts.toSet().toList()..sort()),
    monospace: monospace,
  );
}

/// מידע על גופן
class FontInfo {
  final String value;
  final String label;
  final FontCategory category;

  /// האם הגופן ממפה את טעמי המקרא (U+0591–U+05AF).
  final bool supportsTaamim;

  /// גופן מערכת שהאפליקציה מכירה בשמו בלבד (iOS): אפשר להציג בו טקסט, אך אין
  /// לו בתים להדפסה, לייצוא PDF, לטיקון ולתוספים.
  final bool displayOnly;

  const FontInfo({
    required this.value,
    required this.label,
    this.category = FontCategory.unknown,
    this.supportsTaamim = true,
    this.displayOnly = false,
  });
}
