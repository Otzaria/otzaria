/// ההגדרות של "תיקון קוראים" — מודל, ברירות מחדל ושמירה ב-Settings.
library;

import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/tools/calendar/models/calendar_location.dart';
import 'package:otzaria/tools/tikkun_korim/models/tikkun_models.dart';
import 'package:otzaria/tools/tikkun_korim/models/tikkun_vav_ketia.dart';
import 'package:otzaria/tools/tikkun_korim/repository/tikkun_contracts.dart';
import 'package:otzaria/tools/tikkun_korim/settings/tikkun_stam_fonts.dart';

/// מפתחות השמירה. הערכים זהים לברירות המחדל של התוסף המקורי.
abstract class TikkunSettingsKeys {
  static const stamFont = 'key-tikkun-stam-font';
  static const nikudFont = 'key-tikkun-nikud-font';
  static const lineSpacing = 'key-tikkun-line-spacing';
  static const hideStam = 'key-tikkun-hide-stam';
  static const hideNikud = 'key-tikkun-hide-nikud';
  static const swapColumns = 'key-tikkun-swap-columns';
  static const hideRowBorders = 'key-tikkun-hide-row-borders';
  static const hideDivineName = 'key-tikkun-hide-divine-name';
  static const centerSingleColumn = 'key-tikkun-center-single-column';
  static const startupMode = 'key-tikkun-startup-mode';
  static const nusach = 'key-tikkun-nusach';
  static const decalogueTaam = 'key-tikkun-decalogue-taam';
  static const vavKetia = 'key-tikkun-vav-ketia';
  static const nusachLand = 'key-tikkun-nusach-land';
  static const navState = 'key-tikkun-nav-state';
  static const bookmarks = 'key-tikkun-bookmarks';
  static const zoom = 'key-tikkun-zoom';
}

/// גופני הסת"ם: הערך השמור → משפחת הגופן. ערך שמור שאינו כאן (כמו גופני
/// גוטמן שהוסרו) נפתר לערך הראשון.
const Map<String, String> kTikkunStamFontFamilies = {
  'Ashurit': AppFonts.ashuritFont,
  'Ashkenazi': 'AshkenaziStam',
  'Sefardi': 'SefardiStam',
};

/// גופני הסת"ם אינם כאן — אין בהם מִתאר לניקוד ולטעמים, וערך שמור שלהם
/// נפתר ל-[kTikkunNikudFallbackFamily].
const Map<String, String> kTikkunNikudFontFamilies = {
  'AshuritNikud': AppFonts.ashuritNikudFont,
};

/// גופן מערכת נשמר כ-`System:<משפחה>` — בדיוק כמו בתוסף.
const String kTikkunSystemFontPrefix = 'System:';

/// תחום מחוון מרווח השורות.
const double kTikkunMinLineSpacing = 0.5;
const double kTikkunMaxLineSpacing = 2.0;

/// תחום הזום ומדרגותיו. הזום מגדיל את התצוגה בלבד — הפריסה נגזרת מיחסי ה-em
/// ולכן זהה בכל זום, כמו הגדלה בדפדפן.
const double kTikkunMinZoom = 0.5;
const double kTikkunMaxZoom = 3.0;
const List<double> kTikkunZoomStops = [
  0.5,
  0.67,
  0.8,
  0.9,
  1.0,
  1.1,
  1.25,
  1.5,
  1.75,
  2.0,
  2.5,
  3.0,
];

typedef TikkunSettingsChange = TikkunSettings Function(TikkunSettings);

class TikkunSettings extends Equatable {
  final String stamFont;
  final String nikudFont;

  /// גורם הריווח שבין שורה לשורה; 1.0 הוא ברירת המחדל של התצוגה.
  final double lineSpacing;
  final bool hideStam;
  final bool hideNikud;
  final bool swapColumns;
  final bool hideRowBorders;
  final bool hideDivineName;
  final bool centerSingleColumn;

  /// 'parasha' — פרשת השבוע; 'lastPosition' — המיקום האחרון.
  final String startupMode;

  /// 'ashkenaz' | 'sephard'
  final String nusach;

  final String? _nusachLandOverride;
  final String _defaultNusachLand;

  /// 'israel' | 'diaspora'; בחירה מפורשת גוברת על העיר שנטענה.
  String get nusachLand => _nusachLandOverride ?? _defaultNusachLand;

  /// מערכת הטעמים של עשרת הדברות.
  final TikkunDecalogueTaam decalogueTaam;
  final TikkunVavKetia vavKetia;

  /// הגדלת התצוגה. אינה משנה את הפריסה, ואינה משפיעה על הייצוא ל-PDF.
  final double zoom;

  const TikkunSettings({
    this.stamFont = 'Ashurit',
    this.nikudFont = 'AshuritNikud',
    this.lineSpacing = 1.0,
    this.hideStam = false,
    this.hideNikud = false,
    this.swapColumns = false,
    this.hideRowBorders = false,
    this.hideDivineName = false,
    this.centerSingleColumn = false,
    this.startupMode = 'parasha',
    this.nusach = 'ashkenaz',
    String? nusachLand,
    String calendarLand = 'israel',
    this.decalogueTaam = TikkunDecalogueTaam.merged,
    this.vavKetia = TikkunVavKetia.auto,
    this.zoom = 1.0,
  }) : _nusachLandOverride = nusachLand,
       _defaultNusachLand = calendarLand;

  /// בדיוק אחד מהטורים מוסתר — רק אז ההחלפה המהירה והמירכוז רלוונטיים.
  bool get isSingleColumn => hideStam != hideNikud;

  /// טור יחיד ממורכז — הטור תופס את רוחב העמוד במקום להישאר במקומו.
  bool get showsSingleCenteredColumn => centerSingleColumn && isSingleColumn;

  String get stamFontFamily =>
      _resolveFamily(stamFont, kTikkunStamFontFamilies);

  /// גופן שאין בו מִתאר לסימנים אינו יכול לשמש את הטור המנוקד — גם כשהוא
  /// נבחר במפורש.
  String get nikudFontFamily {
    final family = _resolveFamily(nikudFont, kTikkunNikudFontFamilies);
    return kTikkunUnpointedFamilies.contains(family)
        ? kTikkunNikudFallbackFamily
        : family;
  }

  static String _resolveFamily(String value, Map<String, String> builtIn) =>
      value.startsWith(kTikkunSystemFontPrefix)
      ? value.substring(kTikkunSystemFontPrefix.length)
      : builtIn[value] ?? builtIn.values.first;

  TikkunSettings copyWith({
    String? stamFont,
    String? nikudFont,
    double? lineSpacing,
    bool? hideStam,
    bool? hideNikud,
    bool? swapColumns,
    bool? hideRowBorders,
    bool? hideDivineName,
    bool? centerSingleColumn,
    String? startupMode,
    String? nusach,
    String? nusachLand,
    TikkunDecalogueTaam? decalogueTaam,
    TikkunVavKetia? vavKetia,
    double? zoom,
  }) => TikkunSettings(
    stamFont: stamFont ?? this.stamFont,
    nikudFont: nikudFont ?? this.nikudFont,
    lineSpacing: lineSpacing ?? this.lineSpacing,
    hideStam: hideStam ?? this.hideStam,
    hideNikud: hideNikud ?? this.hideNikud,
    swapColumns: swapColumns ?? this.swapColumns,
    hideRowBorders: hideRowBorders ?? this.hideRowBorders,
    hideDivineName: hideDivineName ?? this.hideDivineName,
    centerSingleColumn: centerSingleColumn ?? this.centerSingleColumn,
    startupMode: startupMode ?? this.startupMode,
    nusach: nusach ?? this.nusach,
    nusachLand: nusachLand ?? _nusachLandOverride,
    calendarLand: _defaultNusachLand,
    decalogueTaam: decalogueTaam ?? this.decalogueTaam,
    vavKetia: vavKetia ?? this.vavKetia,
    zoom: zoom ?? this.zoom,
  );

  @override
  List<Object?> get props => [
    stamFont,
    nikudFont,
    lineSpacing,
    hideStam,
    hideNikud,
    swapColumns,
    hideRowBorders,
    hideDivineName,
    centerSingleColumn,
    startupMode,
    nusach,
    nusachLand,
    _nusachLandOverride,
    decalogueTaam,
    vavKetia,
    zoom,
  ];
}

/// קריאה וכתיבה של ההגדרות ומצב הניווט דרך `Settings` של אוצריא.
class TikkunSettingsStore {
  const TikkunSettingsStore();

  TikkunSettings load() {
    const d = TikkunSettings();
    return TikkunSettings(
      stamFont:
          Settings.getValue<String>(TikkunSettingsKeys.stamFont) ?? d.stamFont,
      nikudFont:
          Settings.getValue<String>(TikkunSettingsKeys.nikudFont) ??
          d.nikudFont,
      lineSpacing:
          Settings.getValue<double>(TikkunSettingsKeys.lineSpacing) ??
          d.lineSpacing,
      hideStam:
          Settings.getValue<bool>(TikkunSettingsKeys.hideStam) ?? d.hideStam,
      hideNikud:
          Settings.getValue<bool>(TikkunSettingsKeys.hideNikud) ?? d.hideNikud,
      swapColumns:
          Settings.getValue<bool>(TikkunSettingsKeys.swapColumns) ??
          d.swapColumns,
      hideRowBorders:
          Settings.getValue<bool>(TikkunSettingsKeys.hideRowBorders) ??
          d.hideRowBorders,
      hideDivineName:
          Settings.getValue<bool>(TikkunSettingsKeys.hideDivineName) ??
          d.hideDivineName,
      centerSingleColumn:
          Settings.getValue<bool>(TikkunSettingsKeys.centerSingleColumn) ??
          d.centerSingleColumn,
      startupMode:
          Settings.getValue<String>(TikkunSettingsKeys.startupMode) ??
          d.startupMode,
      nusach: Settings.getValue<String>(TikkunSettingsKeys.nusach) ?? d.nusach,
      nusachLand: Settings.getValue<String>(TikkunSettingsKeys.nusachLand),
      calendarLand: _calendarLand() ?? d.nusachLand,
      decalogueTaam: TikkunDecalogueTaam.byId(
        Settings.getValue<String>(TikkunSettingsKeys.decalogueTaam),
      ),
      vavKetia: TikkunVavKetia.byId(
        Settings.getValue<String>(TikkunSettingsKeys.vavKetia),
      ),
      zoom: (Settings.getValue<double>(TikkunSettingsKeys.zoom) ?? d.zoom)
          .clamp(kTikkunMinZoom, kTikkunMaxZoom),
    );
  }

  /// שמות המפתחות שהשתנו באחסון ו-[load] תלוי בהם, מכל מסך או חלון.
  Stream<String> get changes => Settings.changes.where(
    (key) =>
        key == SettingsRepository.keySelectedCity ||
        _storedValues(const TikkunSettings()).containsKey(key),
  );

  /// שומר את [s]. עם [previous] נכתב רק מה שהשתנה ממנו: אותן הגדרות נערכות גם
  /// במסך ההגדרות, וכתיבת כולן הייתה דורסת את מה שנבחר שם.
  Future<void> save(TikkunSettings s, {TikkunSettings? previous}) async {
    final before = previous == null
        ? const <String, Object?>{}
        : _storedValues(previous);
    for (final MapEntry(:key, :value) in _storedValues(s).entries) {
      // null: המנהג נגזר מהעיר, ואין לקבע אותו.
      if (value == null || value == before[key]) continue;
      await Settings.setValue<Object>(key, value);
    }
  }

  static Map<String, Object?> _storedValues(TikkunSettings s) => {
    TikkunSettingsKeys.zoom: s.zoom,
    TikkunSettingsKeys.stamFont: s.stamFont,
    TikkunSettingsKeys.nikudFont: s.nikudFont,
    TikkunSettingsKeys.lineSpacing: s.lineSpacing,
    TikkunSettingsKeys.hideStam: s.hideStam,
    TikkunSettingsKeys.hideNikud: s.hideNikud,
    TikkunSettingsKeys.swapColumns: s.swapColumns,
    TikkunSettingsKeys.hideRowBorders: s.hideRowBorders,
    TikkunSettingsKeys.hideDivineName: s.hideDivineName,
    TikkunSettingsKeys.centerSingleColumn: s.centerSingleColumn,
    TikkunSettingsKeys.startupMode: s.startupMode,
    TikkunSettingsKeys.nusach: s.nusach,
    TikkunSettingsKeys.nusachLand: s._nusachLandOverride,
    TikkunSettingsKeys.decalogueTaam: s.decalogueTaam.id,
    TikkunSettingsKeys.vavKetia: s.vavKetia.id,
  };

  /// מנהג הקריאות לפי העיר שנבחרה בלוח השנה, אם נבחרה.
  static String? _calendarLand() {
    final city = Settings.getValue<String>(SettingsRepository.keySelectedCity);
    if (city == null) return null;
    return isCityInIsrael(city) ? 'israel' : 'diaspora';
  }

  TikkunNavState loadNavState() {
    final raw = Settings.getValue<String>(TikkunSettingsKeys.navState);
    if (raw == null || raw.isEmpty) return const TikkunNavState();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const TikkunNavState();
      return TikkunNavState.fromJson(Map<String, dynamic>.from(decoded));
    } on FormatException {
      return const TikkunNavState();
    }
  }

  Future<void> saveNavState(TikkunNavState state) => Settings.setValue<String>(
    TikkunSettingsKeys.navState,
    jsonEncode(state.toJson()),
  );

  List<TikkunBookmark> loadBookmarks() {
    final raw = Settings.getValue<String>(TikkunSettingsKeys.bookmarks);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [for (final item in decoded) ?TikkunBookmark.fromJson(item)];
    } on FormatException {
      return const [];
    }
  }

  Future<void> saveBookmarks(List<TikkunBookmark> bookmarks) =>
      Settings.setValue<String>(
        TikkunSettingsKeys.bookmarks,
        jsonEncode([for (final b in bookmarks) b.toJson()]),
      );
}
