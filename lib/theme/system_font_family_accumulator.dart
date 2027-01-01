import 'package:otzaria/theme/font_models.dart';

/// מפריד בין נתיב אוסף למספר ה-face במפתחות הסריקה. NUL אינו חוקי בנתיב.
final String _faceKeySeparator = String.fromCharCode(0);

String systemFontFaceKey(String path, int index) =>
    '$path$_faceKeySeparator$index';

/// מפתח סריקה ← נתיב הקובץ ומספר ה-face שלו (null בקובץ רגיל).
({String path, int? index}) splitSystemFontFaceKey(String key) {
  final at = key.lastIndexOf(_faceKeySeparator);
  if (at < 0) return (path: key, index: null);
  return (
    path: key.substring(0, at),
    index: int.tryParse(key.substring(at + 1)),
  );
}

/// מידע סגנוני של face גופן, נקרא מטבלאות ה-SFNT לצורך התאמת בולד.
class SystemFontFaceStyle {
  final String family;
  final int weightClass;
  final bool bold;
  final bool italic;
  final bool hasWeightAxis;
  final bool monospace;

  const SystemFontFaceStyle({
    required this.family,
    required this.weightClass,
    required this.bold,
    required this.italic,
    required this.hasWeightAxis,
    this.monospace = false,
  });

  /// בולד לפי דגל מפורש (fsSelection/macStyle) או usWeightClass ≥ 600.
  bool get isBoldStyle => bold || weightClass >= 600;
}

/// צובר את ה-faces של משפחה במהלך הסריקה ובוחר את הרגיל והבולד המתאימים.
class SystemFontFamilyAccumulator {
  final String family;
  bool _supportsTaamim = false;
  String? _regularPath;
  int _regularDistance = 1 << 30;
  int _regularWeight = 0;
  bool _regularHasWeightAxis = false;
  String? _boldPath;
  int _boldDistance = 1 << 30;
  FontCategory _category = FontCategory.unknown;
  final Set<String> scripts = {};
  bool monospace = false;

  SystemFontFamilyAccumulator(this.family);

  void addDescription(Set<String> faceScripts, bool faceMonospace) {
    scripts.addAll(faceScripts);
    monospace = monospace || faceMonospace;
  }

  void addFace({
    required String path,
    required SystemFontFaceStyle info,
    required FontCategory category,
    required bool supportsTaamim,
  }) {
    if (supportsTaamim) _supportsTaamim = true;
    final weight = info.weightClass > 0 ? info.weightClass : 400;
    if (info.isBoldStyle) {
      final distance = (weight - 700).abs();
      if (distance < _boldDistance) {
        _boldDistance = distance;
        _boldPath = path;
      }
    } else {
      final distance = (weight - 400).abs();
      if (distance < _regularDistance) {
        _regularDistance = distance;
        _regularPath = path;
        _regularWeight = info.weightClass;
        _regularHasWeightAxis = info.hasWeightAxis;
      }
    }
    if (_category == FontCategory.unknown) _category = category;
  }

  SystemFontFamilyFaces build() {
    // משפחה שקיימת רק בבולד (כמו רוב גופני גוטמן בהתקנות מסוימות) עדיין מוצגת.
    final regular = splitSystemFontFaceKey(_regularPath ?? _boldPath!);
    // בגופן משתנה הבולד מגיע מציר ה-wght, לא מקובץ נפרד.
    final useBoldFace = _regularPath != null && !_regularHasWeightAxis;
    final boldKey = useBoldFace ? _boldPath : null;
    final bold = boldKey == null ? null : splitSystemFontFaceKey(boldKey);
    return SystemFontFamilyFaces(
      family: family,
      regularPath: regular.path,
      regularFaceIndex: regular.index,
      regularWeight: _regularWeight,
      boldPath: bold?.path,
      boldFaceIndex: bold?.index,
      hasWeightAxis: _regularHasWeightAxis,
      category: _category,
      supportsTaamim: _supportsTaamim,
    );
  }
}
