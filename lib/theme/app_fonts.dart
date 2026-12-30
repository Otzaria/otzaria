import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show
        TargetPlatform,
        compute,
        defaultTargetPlatform,
        kIsWeb,
        visibleForTesting;
import 'package:flutter/services.dart' show FontLoader;
import 'package:path/path.dart' as p;
import 'package:otzaria/utils/file/font_file_reader.dart';
import 'package:otzaria/utils/file/native_font_families.dart';
import 'package:otzaria/utils/file/sfnt_bytes.dart';
import 'package:otzaria/utils/file/sfnt_metadata_reader.dart';
import 'package:otzaria/utils/file/system_font_locator.dart';
import 'package:otzaria/utils/file/ttc_face.dart';

/// סיווג גופן לפי סגנון: עם תגיות (serif) או חלק (sans-serif).
enum FontCategory { serif, sansSerif, unknown }

/// רשימת הגופנים הזמינים באפליקציה
class AppFonts {
  AppFonts._();

  /// גופן ברירת מחדל לטקסט ראשי
  static const String defaultFont = 'FrankRuhlCLM';

  /// גודל ברירת המחדל של טקסט הקריאה (`key-font-size`), וגם של "איפוס זום".
  static const double defaultReadingSize = 25;

  /// גופן ברירת מחדל למפרשים
  static const String defaultCommentatorsFont = 'NotoRashiHebrew';

  /// כתב אשורית, מחבילת `otzaria_ashurit`. במשפחת הסת"ם אין מיפוי לניקוד
  /// ולטעמים, ולכן תו מנוקד נופל בה אוטומטית לגופן אחר.
  static const String ashuritFont = 'OtzariaAshurit';
  static const String ashuritNikudFont = 'OtzariaAshuritNikud';

  /// גופנים משתנים (Variable Fonts) עם ציר wght. Flutter לא ממפה
  /// FontWeight.bold לציר הזה אוטומטית — בלי FontVariation מפורש הבולד יוצא
  /// מלאכותי (faux). ראו [boldFontVariations].
  static const Set<String> variableWeightFonts = {
    'Rubik',
    'NotoRashiHebrew',
    'NotoSerifHebrew',
  };

  /// גופני מערכת שזוהו כ-Variable Fonts עם ציר wght בזמן טעינה.
  /// מאוכלס ב-[ensureFontLoaded]; נצרך ל-[boldFontVariations].
  static final Set<String> _variableSystemFonts = {};

  static const _commonWeightVariations = {
    100: [FontVariation('wght', 100)],
    200: [FontVariation('wght', 200)],
    300: [FontVariation('wght', 300)],
    400: [FontVariation('wght', 400)],
    500: [FontVariation('wght', 500)],
    600: [FontVariation('wght', 600)],
    700: [FontVariation('wght', 700)],
    800: [FontVariation('wght', 800)],
    900: [FontVariation('wght', 900)],
  };

  static List<FontVariation> _weightVariations(FontWeight weight) =>
      _commonWeightVariations[weight.value] ??
      [FontVariation('wght', weight.value.toDouble())];

  /// מחזיר את ה-[FontVariation] הנדרש כדי לקבל בולד אמיתי בגופן משתנה,
  /// או null כשאין צורך (גופן לא-משתנה, או משקל לא-מודגש — אז בחירת ה-face
  /// הרגילה של Flutter מטפלת). מוחזר רק ממשקל w600 ומעלה.
  static List<FontVariation>? boldFontVariations(
    String? fontFamily, [
    FontWeight weight = FontWeight.bold,
  ]) {
    if (weight.value < FontWeight.w600.value || !_hasWeightAxis(fontFamily)) {
      return null;
    }
    return _weightVariations(weight);
  }

  /// הצירים של ספאן במשקל [weight] שירש את [inherited]. ציר `wght` מפורש גובר על
  /// [FontWeight], ולכן ספאן קל בתוך גוף מודגש (כותרת עמוקה ב"כתב מודגש") מקבל
  /// ציר במשקל שלו.
  static List<FontVariation>? spanFontVariations(
    String? fontFamily,
    FontWeight weight,
    List<FontVariation>? inherited,
  ) {
    if (inherited == null) return boldFontVariations(fontFamily, weight);
    if (!_hasWeightAxis(fontFamily)) return inherited;
    return _weightVariations(weight);
  }

  static bool _hasWeightAxis(String? fontFamily) {
    if (fontFamily == null) return false;
    fontFamily = _selectedFontFamily(fontFamily);
    return variableWeightFonts.contains(fontFamily) ||
        _variableSystemFonts.contains(fontFamily);
  }

  /// גופנים מובנים שנרשמו ב-pubspec עם קובץ בולד נפרד. ב-face נפרד ציור האות
  /// שונה מה-regular, ולכן כותרת מודגשת נראית כגופן אחר מהגוף.
  static const Set<String> _separateBoldFaceFonts = {
    'FrankRuhlCLM',
    'TaameyFrankCLM',
    'Mekorot',
    'OtzariaAshurit',
    'OtzariaAshuritNikud',
  };

  /// גופני מערכת שנטען עבורם קובץ בולד אחי ב-[_augmentSystemFontWeights].
  /// מאוכלס בזמן ריצה — אצל משתמש אחד לגופן יש קובץ בולד מותקן ואצל אחר לא.
  static final Set<String> _separateBoldSystemFonts = {};

  /// האם הבולד של [fontFamily] מגיע מקובץ נפרד (ולא מעיבוי/ציר של אותו קובץ).
  /// גופן משתנה מחזיר false — הבולד שלו הוא אותו ציור אות על ציר wght.
  static bool hasSeparateBoldFace(String? fontFamily) =>
      fontFamily != null &&
      (_separateBoldFaceFonts.contains(_selectedFontFamily(fontFamily)) ||
          _separateBoldSystemFonts.contains(_selectedFontFamily(fontFamily)));

  static const Set<String> headingTags = {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};

  /// גודל כותרת לפי רמתה, ביחס לגופן הגוף: ככל שהרמה עמוקה יותר — קטנה יותר.
  /// `h4` גדולה מעט מהגוף: בערכות "לבן" ו"אפור" הגוון שלה כמעט כצבע הטקסט,
  /// ובגופן בלי הדגשה רק הגודל מבדיל אותה ממנו.
  static const Map<String, double> headingScale = {
    'h1': 1.9,
    'h2': 1.75,
    'h3': 1.25,
    'h4': 1.1,
    'h5': 0.9,
    'h6': 0.85,
  };

  /// משקל כותרת לפי רמתה, בגופן שאין לו face בולד נפרד: ככל שהרמה עמוקה יותר —
  /// פחות מודגשת. fwfh מדגיש כל כותרת אוטומטית.
  static const Map<String, int> _headingWeight = {
    'h1': 700,
    'h2': 700,
    'h3': 700,
    'h4': 500,
    'h5': 400,
    'h6': 400,
  };

  /// משקל הכותרת ל-`customStylesBuilder` של fwfh, או null לתג שאינו כותרת.
  /// במשפחה עם face בולד נפרד הכותרת נשלפת מקובץ אחר מהגוף — שני ציורי אות באותו
  /// מסך — ולכן נשארת במשקל רגיל, ומובחנת בגודל ובגוון.
  /// '400' ולא 'normal' — fontWeightTryParse של fwfh מזהה רק מספר או 'bold'.
  static String? headingFontWeightOverride(
    String? elementTag,
    String? fontFamily,
  ) {
    if (elementTag == null || !headingTags.contains(elementTag)) return null;
    if (hasSeparateBoldFace(fontFamily)) return '400';
    return '${_headingWeight[elementTag]}';
  }

  /// גודל הכותרת ל-`customStylesBuilder` של fwfh, או null לתג שאינו כותרת.
  static String? headingFontSizeOverride(
    String? elementTag,
    String? fontFamily,
  ) {
    final scale = headingScale[elementTag];
    return scale == null ? null : '${scale}em';
  }

  /// רווח לפני הכותרת ואחריה (פיקסלים לוגיים). נוסף סביב שורת הכותרת, כי שוליים
  /// של fwfh נחתכים בקצות הגוף. ככל שהרמה עמוקה יותר — פחות רווח.
  static (double top, double bottom) headingSpacing(String tag) =>
      switch (tag) {
        'h1' => (16, 8),
        'h2' => (18, 8),
        'h3' => (12, 4),
        'h4' => (8, 3),
        _ => (6, 2),
      };

  static bool get _supportsSystemFonts {
    if (kIsWeb) return false;
    // Android: קובצי הגופנים של המערכת ב-/system/fonts קריאים לכל אפליקציה.
    // iOS: ארגז החול לא חושף אותם; נסרקת רק תיקיית הגופנים שהמשתמש ייבא.
    return defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.android ||
        _supportsNativeFamilies;
  }

  /// iOS: גופני המערכת אינם קבצים נגישים, אבל המנוע מצייר אותם לפי שם. שמות
  /// המשפחות מגיעים מערוץ נייטיבי ומוצגים בלבד ([FontInfo.displayOnly]).
  static bool get _supportsNativeFamilies =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// האם אפשר לייבא קובץ גופן מהמשתמש (בפלטפורמה שאין בה גישה לגופני המערכת).
  static bool get supportsUserFontImport => _supportsNativeFamilies;

  /// מקור שמות המשפחות של המערכת. ניתן להחלפה בבדיקות.
  static NativeFontFamilySource nativeFontFamilySource =
      const ChannelNativeFontFamilySource();

  static Map<String, NativeFontFamily>? _nativeFamilies;
  static Future<void>? _nativeFamiliesLoad;
  static List<FontInfo> _displayOnlyFonts = const [];
  static Set<String> _displayOnlyNames = const {};

  /// האם [family] הוא גופן מערכת שמוכר בשמו בלבד: מוצג, אך אין לו בתים להדפסה,
  /// לייצוא PDF, לטיקון ולתוספים. גופן שיובא כקובץ אינו כזה.
  static bool isDisplayOnly(String family) =>
      _displayOnlyNames.contains(family);

  static Future<void> _loadNativeFamilies() {
    if (!_supportsNativeFamilies || _nativeFamilies != null) {
      return Future.value();
    }
    return _nativeFamiliesLoad ??= () async {
      List<NativeFontFamily> list;
      try {
        list = await nativeFontFamilySource.hebrewFamilies();
      } catch (_) {
        list = const [];
      }
      _nativeFamilies = {for (final family in list) family.family: family};
      _rebuildDisplayOnly();
    }();
  }

  /// מחשב מחדש אילו משפחות מערכת מוצגות בלבד: אלה שאין להן גופן מובנה או
  /// קובץ שיובא באותו שם.
  static void _rebuildDisplayOnly() {
    _taamimSupportByFamily = null;
    final native = _nativeFamilies;
    if (native == null || !_supportsNativeFamilies) {
      _displayOnlyFonts = const [];
      _displayOnlyNames = const {};
      return;
    }
    final taken = {
      for (final font in _bundledFonts) font.value.toLowerCase(),
      for (final name in fontPaths.keys) name.toLowerCase(),
      for (final font in _systemFontsHebrewCache ?? const <FontInfo>[])
        font.value.toLowerCase(),
    };
    final fonts = [
      for (final family in native.values)
        if (!taken.contains(family.family.toLowerCase()))
          FontInfo(
            value: family.family,
            label: family.family,
            supportsTaamim: family.supportsTaamim,
            displayOnly: true,
          ),
    ]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    _displayOnlyFonts = fonts;
    _displayOnlyNames = {for (final font in fonts) font.value};
  }

  /// רשימת הגופנים המובנים (מוטמעים באפליקציה / רשימת ברירת מחדל)
  /// הערה: לא כוללת גופני מערכת כלל; בדסקטופ הם נטענים/מסוננים אוטומטית.
  static const List<FontInfo> _bundledFonts = [
    FontInfo(
      value: 'TaameyDavidCLM',
      label: 'דוד',
      category: FontCategory.serif,
    ),
    FontInfo(
      value: 'TaameyFrankCLM',
      label: 'טעמי פרנק',
      category: FontCategory.serif,
    ),
    FontInfo(
      value: 'FrankRuhlCLM',
      label: 'פרנק-רוהל',
      category: FontCategory.serif,
    ),
    FontInfo(
      value: 'TaameyAshkenaz',
      label: 'טעמי אשכנז',
      category: FontCategory.serif,
    ),
    FontInfo(value: 'KeterYG', label: 'כתר', category: FontCategory.serif),
    FontInfo(value: 'Shofar', label: 'שופר', category: FontCategory.sansSerif),
    FontInfo(
      value: 'NotoSerifHebrew',
      label: 'נוטו',
      category: FontCategory.serif,
    ),
    FontInfo(value: 'Tinos', label: 'טינוס', category: FontCategory.serif),
    FontInfo(
      value: 'NotoRashiHebrew',
      label: 'רש"י נוטו',
      category: FontCategory.serif,
    ),
    FontInfo(
      value: 'Mekorot',
      label: 'רש"י',
      category: FontCategory.serif,
    ),
    // רוביק הוא הגופן המובנה היחיד שאינו ממפה טעמים (נאכף בבדיקה).
    FontInfo(
      value: 'Rubik',
      label: 'רוביק',
      category: FontCategory.sansSerif,
      supportsTaamim: false,
    ),
  ];

  static List<FontInfo>? _systemFontsHebrewCache;
  static Map<String, SystemFontFamilyFaces>? _systemFamiliesCache;
  static Map<String, SystemFontFamilyFaces>? _pluginSystemFamiliesCache;
  static Map<String, String>? _systemFontAliasCache;
  static Future<void>? _warmUpFuture;
  static final Map<String, SystemFontFamilyFaces> _earlySystemFamilies = {};

  static const String _systemRenderPrefix = 'OtzariaSystem:';
  static final Map<String, String> _systemRenderFamilies = {};

  /// שם רינדור מבודד: גופן מערכת נבחר רק מתוך הקבצים שאומתו ונטענו באפליקציה.
  static String? renderFontFamily(String? selectedFamily) {
    if (selectedFamily == null ||
        selectedFamily.isEmpty ||
        fontPaths.containsKey(selectedFamily) ||
        selectedFamily == ashuritFont ||
        selectedFamily == ashuritNikudFont ||
        selectedFamily == 'AshkenaziStam' ||
        selectedFamily == 'SefardiStam' ||
        selectedFamily.startsWith(_systemRenderPrefix) ||
        _displayOnlyNames.contains(selectedFamily)) {
      return selectedFamily;
    }
    return _systemRenderFamilies.putIfAbsent(
      selectedFamily,
      () => '$_systemRenderPrefix$selectedFamily',
    );
  }

  static String _selectedFontFamily(String family) =>
      family.startsWith(_systemRenderPrefix)
      ? family.substring(_systemRenderPrefix.length)
      : family;

  /// רשימת כל הגופנים הזמינים לבחירה ב-UI.
  /// בדסקטופ: מתווספים גם גופנים שמותקנים במערכת.
  /// בשאר הפלטפורמות: נשארים עם הרשימה המובנית.
  /// גופני המערכת מצטרפים רק אחרי [warmUpSystemFontsCache] — סריקה כאן חסמה
  /// את ה-UI עשרות שניות בדיסק איטי (#3379).
  static List<FontInfo> get availableFonts => [
    ..._bundledFonts,
    if (_supportsSystemFonts) ...?_systemFontsHebrewCache,
    if (_supportsNativeFamilies) ..._displayOnlyFonts,
  ];

  /// [availableFonts] בלי גופנים לתצוגה בלבד: רק גופנים שיש להם בתים, לצרכנים
  /// שחייבים אותם (הדפסה).
  static List<FontInfo> get fontsWithFiles => [
    for (final font in availableFonts)
      if (!font.displayOnly) font,
  ];

  /// האם [availableFonts] כבר כולל את גופני המערכת (או שאין כאלה בפלטפורמה).
  static bool get systemFontsReady =>
      (!_supportsSystemFonts || _systemFontsHebrewCache != null) &&
      (!_supportsNativeFamilies || _nativeFamilies != null);

  /// טעמי המקרא בטקסט המרונדר. תווי הניקוד (מ-U+05B0) אינם בטווח — גופן
  /// שאין בו טעמים בלבד ממשיך לשמש לטקסט מנוקד.
  static final RegExp _taamimPattern = RegExp('[֑-֯]');

  static Map<String, bool>? _taamimSupportByFamily;

  static Map<String, bool> _taamimSupportMap() {
    final cached = _taamimSupportByFamily;
    if (cached != null) return cached;
    final map = <String, bool>{
      for (final font in _bundledFonts)
        font.value.toLowerCase(): font.supportsTaamim,
      for (final family in _earlySystemFamilies.values)
        family.family.toLowerCase(): family.supportsTaamim,
      for (final font in _displayOnlyFonts)
        font.value.toLowerCase(): font.supportsTaamim,
    };
    for (final font in _systemFontsHebrewCache ?? const <FontInfo>[]) {
      map[font.value.toLowerCase()] = font.supportsTaamim;
    }
    return _taamimSupportByFamily = map;
  }

  /// האם [fontFamily] ממפה את טעמי המקרא. גופן שאינו מוכר (סריקת המערכת עוד
  /// לא הסתיימה) מוחזר כתומך — אזהרה שגויה גרועה מהחמצה.
  static bool familySupportsTaamim(String? fontFamily) {
    if (fontFamily == null || fontFamily.isEmpty) return true;
    return _taamimSupportMap()[_selectedFontFamily(fontFamily).toLowerCase()] ??
        true;
  }

  /// הגופן שבו יוצג [text]: הגופן שנבחר, או [defaultFont] כשהטקסט מכיל טעמים
  /// והגופן הנבחר אינו ממפה אותם. נפילה לגליף בודד אינה פתרון — הטעם היה
  /// מגיע מגופן אחר מהאות שהוא יושב עליה, ומיקומו נשבר.
  static String? taamimSafeFontFamily(String? fontFamily, String text) {
    if (fontFamily == null || familySupportsTaamim(fontFamily)) {
      return fontFamily;
    }
    return _taamimPattern.hasMatch(text) ? defaultFont : fontFamily;
  }

  /// [style] אחרי החלת [taamimSafeFontFamily] על הגופן שבו.
  static TextStyle taamimSafeStyle(TextStyle style, String text) {
    final family = renderFontFamily(
      taamimSafeFontFamily(style.fontFamily, text),
    );
    return family == style.fontFamily
        ? style
        : style.copyWith(fontFamily: family);
  }

  /// סורק ברקע (compute isolate) את גופני המערכת התומכים בעברית לקאש.
  /// בטוח לקריאה מרובה — אם הקאש כבר חם או שכבר רצה משימת חימום, חוזר מיידית.
  static Future<void> warmUpSystemFontsCache() {
    if (_systemFontsHebrewCache != null) {
      return _warmUpFuture ?? Future.value();
    }
    if (!_supportsSystemFonts) return Future.value();
    return _warmUpFuture ??= _runWarmUp();
  }

  static Future<void> _runWarmUp() async {
    try {
      // קודם השמות מהמערכת (מהיר): [systemFontsReady] נהיה true רק עם הסריקה.
      await _loadNativeFamilies();
      final result =
          await (debugScanAll?.call() ?? compute(_scanSystemFonts, null));
      await Future.wait(_storeScan(result));
    } catch (_) {
      _warmUpFuture = null;
    }
  }

  /// סורק מחדש את הגופנים (אחרי ייבוא קובץ) ומחליף את הקאש בבת אחת, כך שהרשימה
  /// לא מתרוקנת באמצע. לפני החימום הראשון זה פשוט החימום.
  static Future<void> refreshSystemFonts() async {
    if (!_supportsSystemFonts) return;
    if (_systemFontsHebrewCache == null) return warmUpSystemFontsCache();
    final scan =
        await (debugScanAll?.call() ?? compute(_scanSystemFonts, null));
    _systemFontsHebrewCache = scan.fonts;
    _systemFamiliesCache = scan.families;
    _pluginSystemFamiliesCache = scan.allFamilies;
    _systemFontAliasCache = scan.aliases;
    _systemFontFileMap = null;
    _rebuildDisplayOnly();
  }

  /// משפחות הגופן בעלות אותיות עבריות שבקובץ [path] (גם באוסף), לפי הסדר של
  /// הרשימה. ריק כשהקובץ פגום, חסר, או בלי עברית.
  static Future<List<String>> hebrewFamiliesInFile(String path) async {
    try {
      return await compute(_hebrewFamiliesInFile, path);
    } catch (_) {
      return const [];
    }
  }

  static List<String> _hebrewFamiliesInFile(String path) {
    final bytes = SfntMetadataReader.readSync(path);
    if (bytes == null) return const [];
    return [
      for (final font in _buildScan(_expandCollection(path, bytes)).fonts)
        font.value,
    ];
  }

  static List<Future<void>> _storeScan(SystemFontScanResult scan) {
    if (_systemFontsHebrewCache != null) return const [];
    _systemFontsHebrewCache = scan.fonts;
    _taamimSupportByFamily = null;
    _systemFamiliesCache = scan.families;
    _pluginSystemFamiliesCache = scan.allFamilies;
    _systemFontAliasCache = scan.aliases;
    _rebuildDisplayOnly();
    final completions = <Future<void>>[];
    for (final name in _earlySystemFamilies.keys) {
      final family = scan.families[name];
      if (family == null) continue;
      final completion = _loadingSystemFonts[name]!.then((_) {
        _loadingSystemFonts.remove(name);
        return ensureFontLoaded(name);
      });
      _loadingSystemFonts[name] = completion;
      completions.add(completion);
    }
    _earlySystemFamilies.clear();
    return completions;
  }

  /// רץ גם ב-isolate נפרד דרך `compute`. עם [family]: רק הקבצים שמזכירים אותה.
  static SystemFontScanResult _scanSystemFonts([String? family]) {
    try {
      return _buildScan(_installedFacesLazily(family));
    } catch (_) {
      // אם אין גישה לגופני מערכת מסיבה כלשהי, נחזיר תוצאה ריקה.
      return const SystemFontScanResult.empty();
    }
  }

  /// עצל בכוונה: הבייטים של כל גופן משתחררים לפני קריאת הבא, במקום להחזיק
  /// את כל הגופנים המותקנים בזיכרון בבת אחת (מאות MB במחשב עם Office).
  static Iterable<MapEntry<String, Uint8List>> _installedFacesLazily(
    String? family,
  ) sync* {
    for (final path in SystemFontLocator.installedFontPaths(family)) {
      final bytes = SfntMetadataReader.readSync(path);
      if (bytes == null) continue;
      yield* _expandCollection(path, bytes);
    }
  }

  /// קובץ רגיל: רשומה אחת. אוסף (`.ttc`/`.otc`): רשומה לכל face, עם גופן
  /// עצמאי כבתים ומפתח שנושא את מספר ה-face. כך כל face נקלט כמשפחה בפני עצמה
  /// (ב-macOS ה-face העברי אינו בהכרח הראשון באוסף), ו-[SystemFontFamilyFaces]
  /// מחלץ אותו לקובץ רק כשצריך.
  static Iterable<MapEntry<String, Uint8List>> _expandCollection(
    String path,
    Uint8List bytes,
  ) sync* {
    final count = collectionFaceCount(bytes);
    if (count == 0) {
      yield MapEntry(path, bytes);
      return;
    }
    for (var index = 0; index < count; index++) {
      // הבתים כאן הם מטא-דאטה קומפקטי: טבלאות הגליפים לא נכללו בו.
      final face = extractCollectionFaceFromBytes(
        bytes,
        index,
        skipMissingTables: true,
      );
      if (face != null) yield MapEntry(_faceKey(path, index), face);
    }
  }

  @visibleForTesting
  static List<MapEntry<String, Uint8List>> debugExpandCollection(
    String path,
    Uint8List bytes,
  ) => _expandCollection(path, bytes).toList();

  /// מקבץ קבצי גופן למשפחות לפי שם המשפחה מטבלת ה-name.
  static SystemFontScanResult _buildScan(
    Iterable<MapEntry<String, Uint8List>> faces,
  ) {
    final builders = <String, _FamilyAccumulator>{};
    final allBuilders = <String, _FamilyAccumulator>{};
    final aliases = <String, String>{};
    for (final face in faces) {
      final bytes = face.value;
      final info = _sfntFaceInfo(bytes);
      if (info == null || info.italic) continue;
      // p.windows מפרק גם נתיבי \ וגם / — נתיבי ה-registry של Windows מגיעים
      // עם \ גם כשהקוד (ובדיקותיו) רץ על פלטפורמה אחרת.
      final sourcePath = _splitFaceKey(face.key).path;
      final family = info.family.trim().isNotEmpty
          ? info.family.trim()
          : p.windows.basenameWithoutExtension(sourcePath);
      final allAcc = allBuilders.putIfAbsent(
        family.toLowerCase(),
        () => _FamilyAccumulator(family),
      );
      allAcc.addFace(
        path: face.key,
        info: info,
        category: FontCategory.unknown,
        supportsTaamim: false,
      );
      allAcc.addDescription(_sfntScripts(bytes), info.monospace);
      if (!_sfntSupportsHebrew(bytes) || !_sfntMapsSpace(bytes)) continue;
      final acc = builders.putIfAbsent(
        family.toLowerCase(),
        () => _FamilyAccumulator(family),
      );
      acc.addFace(
        path: face.key,
        info: info,
        category: _sfntCategory(bytes),
        supportsTaamim: _sfntSupportsTaamim(bytes),
      );
      aliases[p.windows.basenameWithoutExtension(sourcePath).toLowerCase()] =
          family;
    }

    // הסקריפטים וה-pitch נאספים מכל ה-faces של המשפחה, גם מאלה שלא נכנסו
    // לרשימת הבחירה (בלי עברית); הם מיועדים לרשימת המשפחות של התוספים.
    final allFamilies = <String, SystemFontFamilyFaces>{
      for (final entry in allBuilders.entries)
        entry.value.family: (builders[entry.key] ?? entry.value)
            .build()
            .withDescription(
              scripts: entry.value.scripts,
              monospace: entry.value.monospace,
            ),
    };
    final fonts = <FontInfo>[];
    final families = <String, SystemFontFamilyFaces>{};
    for (final acc in builders.values) {
      final familyFaces = acc.build();
      families[familyFaces.family] = familyFaces;
      fonts.add(
        FontInfo(
          value: familyFaces.family,
          label: familyFaces.family,
          category: familyFaces.category,
          supportsTaamim: familyFaces.supportsTaamim,
        ),
      );
    }
    fonts.sort(
      (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
    );
    return SystemFontScanResult(
      fonts: fonts,
      families: families,
      allFamilies: allFamilies,
      aliases: aliases,
    );
  }

  /// שם המשפחה עבור ערך שמור ישן (שם קובץ מהסריקה הקודמת), או null.
  static String? legacySystemFontDisplayName(String value) =>
      _systemFontAliasCache?[value.toLowerCase()];

  static Uint8List? _readFontBytesSync(String path) {
    try {
      return Uint8List.fromList(FontFileReader.readBytesSync(path));
    } catch (_) {
      return null;
    }
  }

  /// גופנים עבריים לזיהוי: U+0590–05FF (עברית) ו-U+FB1D–FB4F (צורות תצוגה).
  static bool _sfntSupportsHebrew(Uint8List data) => _sfntCoversAny(
    data,
    (start, end) =>
        end >= start &&
        ((end >= 0x0590 && start <= 0x05FF) ||
            (end >= 0xFB1D && start <= 0xFB4F)),
  );

  /// הסקריפטים ש-cmap של הגופן מכסה, בשמות של `fonts.listInstalled`.
  static Set<String> _sfntScripts(Uint8List data) {
    final found = <String>{};
    _sfntCoversAny(data, (start, end) {
      if (end < start) return false;
      for (final range in _scriptRanges) {
        if (end >= range.start && start <= range.end) found.add(range.name);
      }
      // false תמיד: ממשיכים לעבור על כל הטווחים במקום לעצור בראשון.
      return false;
    });
    return found;
  }

  static const List<({String name, int start, int end})> _scriptRanges = [
    (name: 'latin', start: 0x41, end: 0x5A),
    (name: 'latin', start: 0x61, end: 0x7A),
    (name: 'hebrew', start: 0x0590, end: 0x05FF),
    (name: 'hebrew', start: 0xFB1D, end: 0xFB4F),
    (name: 'arabic', start: 0x0600, end: 0x06FF),
    (name: 'arabic', start: 0x0750, end: 0x077F),
    (name: 'cyrillic', start: 0x0400, end: 0x04FF),
    (name: 'greek', start: 0x0370, end: 0x03FF),
    (name: 'cjk', start: 0x3040, end: 0x30FF),
    (name: 'cjk', start: 0x4E00, end: 0x9FFF),
    (name: 'cjk', start: 0xAC00, end: 0xD7AF),
    (name: 'thai', start: 0x0E00, end: 0x0E7F),
  ];

  /// טעמי המקרא: U+0591–U+05AF. הזיהוי הוא ברמת ה-cmap בלבד — גופן שממפה את
  /// הטעמים אך אינו ממקם אותם כראוי (GPOS) ייחשב כאן תומך.
  static bool _sfntSupportsTaamim(Uint8List data) => _sfntCoversAny(
    data,
    (start, end) => end >= start && end >= 0x0591 && start <= 0x05AF,
  );

  /// גליף רווח חסר עלול לשבור פריסה של סמני הערות בלתי נראים.
  static bool _sfntMapsSpace(Uint8List data) => _sfntCoversAny(
    data,
    (start, end) => start <= 0x20 && end >= 0x20,
    0,
    0x20,
  );

  /// האם ה-cmap של הגופן מכסה טווח שעליו [overlaps] מחזיר true.
  /// [base] = היסט תחילת ה-Offset Table של הגופן. ב-TTC ה-offsets בטבלאות
  /// מוחלטים (יחסית לקובץ), לכן נשמר על כל ה-data ומקדמים רק את ה-base.
  static bool _sfntCoversAny(
    Uint8List data,
    bool Function(int start, int end) overlaps, [
    int base = 0,
    int? codePoint,
  ]) {
    // TTC (TrueType Collection): magic "ttcf" at offset 0.
    // numFonts at offset 8; font offsets start at offset 12.
    if (base == 0 && data.length >= 16 && data.sfntTag(0) == 'ttcf') {
      final numFonts = data.sfntU32(8);
      if (numFonts <= 0) return false;
      // FontLoader טוען את ה-face הראשון; רווח ב-face אחר אינו מגן עליו.
      final facesToCheck = codePoint == null ? numFonts : 1;
      for (int i = 0; i < facesToCheck; i++) {
        final offsetPos = 12 + i * 4;
        if (offsetPos + 4 > data.length) break;
        final fontOffset = data.sfntU32(offsetPos);
        if (fontOffset <= 0 || fontOffset >= data.length) continue;
        if (_sfntCoversAny(data, overlaps, fontOffset, codePoint)) {
          return true;
        }
      }
      return false;
    }

    // Offset table (ב-base; היסטי הטבלאות מוחלטים בתוך data).
    if (base + 12 > data.length) return false;
    final numTables = data.sfntU16(base + 4);
    if (numTables <= 0) return false;

    // Table records
    int cmapOffset = -1;
    int cmapLength = -1;
    final tableDirOffset = base + 12;
    final recordSize = 16;
    final dirSize = tableDirOffset + numTables * recordSize;
    if (dirSize > data.length) return false;

    for (int i = 0; i < numTables; i++) {
      final rec = tableDirOffset + i * recordSize;
      final tag = data.sfntTag(rec);
      if (tag == 'cmap') {
        cmapOffset = data.sfntU32(rec + 8);
        cmapLength = data.sfntU32(rec + 12);
        break;
      }
    }
    if (cmapOffset < 0 || cmapLength <= 0) return false;
    if (cmapOffset + cmapLength > data.length) return false;

    final cmapEnd = cmapOffset + cmapLength;

    // cmap header
    if (cmapOffset + 4 > data.length) return false;
    final cmapNumTables = data.sfntU16(cmapOffset + 2);
    if (cmapNumTables <= 0) return false;

    // Choose best subtable.
    // Prefer: (platform 0) then (platform 3, enc 10) then (platform 3, enc 1)
    final encodingRecordsOffset = cmapOffset + 4;
    final encodingRecordSize = 8;
    final encDirSize =
        encodingRecordsOffset + cmapNumTables * encodingRecordSize;
    if (encDirSize > cmapEnd) return false;

    int? bestSubtableOffset;
    int bestRank = 999;
    for (int i = 0; i < cmapNumTables; i++) {
      final rec = encodingRecordsOffset + i * encodingRecordSize;
      final platformId = data.sfntU16(rec);
      final encodingId = data.sfntU16(rec + 2);
      final subOffset = data.sfntU32(rec + 4);
      if (subOffset < 0) continue;
      final abs = cmapOffset + subOffset;
      if (abs < cmapOffset || abs + 2 > cmapEnd) continue;

      int rank = 999;
      if (platformId == 0) {
        rank = 0;
      } else if (platformId == 3 && encodingId == 10) {
        rank = 1;
      } else if (platformId == 3 && encodingId == 1) {
        rank = 2;
      }

      if (rank < bestRank) {
        bestRank = rank;
        bestSubtableOffset = abs;
      }
    }

    if (bestSubtableOffset == null) return false;
    final format = data.sfntU16(bestSubtableOffset);
    if (format < 0) return false;

    if (format == 4) {
      // Format 4 (BMP)
      final length = data.sfntU16(bestSubtableOffset + 2);
      if (length < 16) return false;
      final subtableEnd = bestSubtableOffset + length;
      if (subtableEnd > cmapEnd) return false;

      final segCountX2 = data.sfntU16(bestSubtableOffset + 6);
      if (segCountX2 <= 0 || (segCountX2 % 2) != 0) return false;
      final segCount = segCountX2 ~/ 2;

      final endCodesOffset = bestSubtableOffset + 14;
      final reservedPadOffset = endCodesOffset + segCount * 2;
      final startCodesOffset = reservedPadOffset + 2;
      final idDeltasOffset = startCodesOffset + segCount * 2;
      final idRangeOffsetOffset = idDeltasOffset + segCount * 2;
      if (idRangeOffsetOffset + segCount * 2 > subtableEnd) return false;

      for (int i = 0; i < segCount; i++) {
        final endCode = data.sfntU16(endCodesOffset + i * 2);
        final startCode = data.sfntU16(startCodesOffset + i * 2);
        if (endCode < 0 || startCode < 0) continue;

        // End sentinel often uses 0xFFFF.
        if (endCode == 0xFFFF && startCode == 0xFFFF) continue;
        if (!overlaps(startCode, endCode)) continue;
        if (codePoint == null) return true;
        final delta = data.sfntU16(idDeltasOffset + i * 2);
        final rangePosition = idRangeOffsetOffset + i * 2;
        final rangeOffset = data.sfntU16(rangePosition);
        if (rangeOffset == 0) return ((codePoint + delta) & 0xffff) != 0;
        final glyphPosition =
            rangePosition + rangeOffset + (codePoint - startCode) * 2;
        if (glyphPosition < idRangeOffsetOffset + segCount * 2 ||
            glyphPosition + 2 > subtableEnd) {
          return false;
        }
        final glyph = data.sfntU16(glyphPosition);
        return glyph != 0 && ((glyph + delta) & 0xffff) != 0;
      }
      return false;
    }

    if (format == 12) {
      // Format 12 (full Unicode)
      // u16 format, u16 reserved, u32 length, u32 language, u32 nGroups
      final length = data.sfntU32(bestSubtableOffset + 4);
      if (length < 16) return false;
      final subtableEnd = bestSubtableOffset + length;
      if (subtableEnd > cmapEnd) return false;

      final nGroups = data.sfntU32(bestSubtableOffset + 12);
      if (nGroups <= 0) return false;
      final groupsOffset = bestSubtableOffset + 16;
      const groupSize = 12;
      if (groupsOffset + nGroups * groupSize > subtableEnd) return false;

      for (int i = 0; i < nGroups; i++) {
        final off = groupsOffset + i * groupSize;
        final startChar = data.sfntU32(off);
        final endChar = data.sfntU32(off + 4);
        if (startChar < 0 || endChar < 0) continue;
        if (!overlaps(startChar, endChar)) continue;
        if (codePoint == null) return true;
        return data.sfntU32(off + 8) + codePoint - startChar != 0;
      }
      return false;
    }

    // Unsupported cmap format (0, 6, 10, 13, 14...).
    return false;
  }

  /// מזהה סגנון גופן (serif / sans-serif) מטבלת OS/2.
  /// מסתמך על sFamilyClass, ונופל ל-PANOSE כגיבוי. אצל גופנים עבריים
  /// רבים השדות ריקים — ואז מוחזר [FontCategory.unknown].
  static FontCategory _sfntCategory(Uint8List data, [int base = 0]) {
    // TTC: נבדק את הגופן הראשון בלבד לצורך הסיווג.
    if (base == 0 && data.length >= 16 && data.sfntTag(0) == 'ttcf') {
      final numFonts = data.sfntU32(8);
      for (int i = 0; i < numFonts; i++) {
        final offsetPos = 12 + i * 4;
        if (offsetPos + 4 > data.length) break;
        final fontOffset = data.sfntU32(offsetPos);
        if (fontOffset <= 0 || fontOffset >= data.length) continue;
        final cat = _sfntCategory(data, fontOffset);
        if (cat != FontCategory.unknown) return cat;
      }
      return FontCategory.unknown;
    }

    // Offset table (ב-base; היסטי הטבלאות מוחלטים בתוך data).
    if (base + 12 > data.length) return FontCategory.unknown;
    final numTables = data.sfntU16(base + 4);
    if (numTables <= 0) return FontCategory.unknown;

    final tableDirOffset = base + 12;
    const recordSize = 16;
    if (tableDirOffset + numTables * recordSize > data.length) {
      return FontCategory.unknown;
    }

    int os2Offset = -1;
    for (int i = 0; i < numTables; i++) {
      final rec = tableDirOffset + i * recordSize;
      if (data.sfntTag(rec) == 'OS/2') {
        os2Offset = data.sfntU32(rec + 8);
        break;
      }
    }
    if (os2Offset < 0 || os2Offset + 42 > data.length) {
      return FontCategory.unknown;
    }

    // sFamilyClass (int16 @ 30) — הבייט הגבוה הוא מזהה המחלקה.
    final familyClass = data.sfntU16(os2Offset + 30);
    if (familyClass >= 0) {
      final classId = (familyClass >> 8) & 0xFF;
      switch (classId) {
        case 1: // Oldstyle Serifs
        case 2: // Transitional Serifs
        case 3: // Modern Serifs
        case 4: // Clarendon Serifs
        case 5: // Slab Serifs
        case 7: // Freeform Serifs
          return FontCategory.serif;
        case 8: // Sans Serif
          return FontCategory.sansSerif;
      }
    }

    // גיבוי: PANOSE (@ 32). bFamilyType==2 (Latin Text) → bSerifStyle מבחין.
    final familyType = data[os2Offset + 32];
    final serifStyle = data[os2Offset + 33];
    if (familyType == 2) {
      if (serifStyle >= 2 && serifStyle <= 10) return FontCategory.serif;
      if (serifStyle >= 11 && serifStyle <= 13) return FontCategory.sansSerif;
    }

    return FontCategory.unknown;
  }

  /// מיפוי גופנים לנתיבי קבצים (לשימוש בהדפסה)
  static const Map<String, String> fontPaths = {
    'TaameyDavidCLM': 'fonts/TaameyDavidCLM-Medium.ttf',
    'FrankRuhlCLM': 'fonts/FrankRuehlCLM-Medium.ttf',
    'TaameyFrankCLM': 'fonts/TaameyFrankTaamimFix-Regular.ttf',
    'TaameyAshkenaz': 'fonts/TaameyAshkenaz-Medium.ttf',
    'KeterYG': 'fonts/KeterYG-Medium.ttf',
    'Shofar': 'fonts/ShofarRegular.ttf',
    'NotoSerifHebrew': 'fonts/NotoSerifHebrew-VariableFont_wdth,wght.ttf',
    'Tinos': 'fonts/Tinos-Regular.ttf',
    'NotoRashiHebrew': 'fonts/NotoRashiHebrew-VariableFont_wght.ttf',
    'Mekorot': 'packages/otzaria_mekorot/Mekorot-Light.ttf',
    'Rubik': 'fonts/Rubik-VariableFont_wght.ttf',
  };

  /// קובץ ה-face הבולד של גופן מובנה, למשפחות שנרשמו ב-pubspec עם קובץ נפרד.
  /// צרכן חיצוני שמקבל רק את ה-regular (WebView של תוסף) מסנתז בולד מרוח.
  static const Map<String, String> boldFontPaths = {
    'FrankRuhlCLM': 'fonts/FrankRuehlCLM-Bold.ttf',
    'TaameyFrankCLM': 'fonts/TaameyFrankTaamimFix-Bold.ttf',
    'Mekorot': 'packages/otzaria_mekorot/Mekorot-Bold.ttf',
    ashuritFont: 'packages/otzaria_ashurit/OtzariaAshurit-Bold.otf',
    ashuritNikudFont: 'packages/otzaria_ashurit/OtzariaAshuritNikud-Bold.otf',
  };

  /// ה-faces של גופן מערכת שאותר בסריקה, או null כשאינו מוכר.
  /// דורש שהקאש יהיה חם — ראו [warmUpSystemFontsCache].
  static SystemFontFamilyFaces? systemFamilyFaces(String fontFamily) =>
      _systemFamiliesCache?[fontFamily];

  /// כל משפחות הגופנים שהסריקה מצאה, עם סקריפטים ורוחב קבוע, ל-`fonts.listInstalled`.
  /// null כשהקאש עוד לא חם — ראו [warmUpSystemFontsCache].
  static List<SystemFontFamilyFaces>? installedFamilies() =>
      _pluginSystemFamiliesCache?.values.toList();

  /// ה-faces של כל גופן מערכת שהסריקה יכולה לקרוא, לתוספים שמבקשים את הבייטים.
  static SystemFontFamilyFaces? pluginSystemFamilyFaces(String fontFamily) =>
      _pluginSystemFamiliesCache?[fontFamily];

  /// כמו [pluginSystemFamilyFaces], בהשוואה שמתעלמת מרישיות ומכל מה שאינו
  /// אות לטינית או ספרה — כך נכתבים שמות גופן בתוך PDF ("LevenimMT").
  static SystemFontFamilyFaces? pluginSystemFamilyFacesByCompactName(
    String name,
  ) {
    final key = _compactFontName(name);
    if (key.isEmpty) return null;
    for (final faces
        in _pluginSystemFamiliesCache?.values ??
            const <SystemFontFamilyFaces>[]) {
      if (_compactFontName(faces.family) == key) return faces;
    }
    return null;
  }

  static String _compactFontName(String name) =>
      name.replaceAll(RegExp('[^A-Za-z0-9]'), '').toLowerCase();

  /// גופני מערכת שכבר נטענו (או בתהליך טעינה) — מונע טעינה כפולה ברשימה גדולה.
  static final Map<String, Future<void>> _loadingSystemFonts = {};

  /// טוען גופן מערכת (אם קיים) כדי שניתן יהיה להשתמש בו ב-TextStyle.
  /// אם הגופן כבר מוטמע באפליקציה או שאין תמיכה בגופני מערכת - לא עושה כלום.
  /// הטעינה ממוזכרת: קריאות חוזרות לאותו גופן חולקות את אותו Future.
  static Future<void> ensureFontLoaded(String fontFamily) {
    if (fontFamily.isEmpty) return Future.value();
    if (fontPaths.containsKey(fontFamily)) return Future.value();
    if (!_supportsSystemFonts) return Future.value();

    return _loadingSystemFonts.putIfAbsent(fontFamily, () async {
      try {
        // גופן שמוכר בשמו בלבד מצויר ישירות על ידי המנוע; אין מה לטעון.
        await _loadNativeFamilies();
        if (isDisplayOnly(fontFamily)) {
          _loadingSystemFonts.remove(fontFamily);
          return;
        }
        var family = _systemFamiliesCache?[fontFamily];
        if (_systemFontsHebrewCache == null) {
          final targeted =
              await (debugScanFamily?.call(fontFamily) ??
                  compute(_scanSystemFonts, fontFamily));
          family = _systemFamiliesCache?[fontFamily];
          if (_systemFontsHebrewCache == null) {
            final candidate = targeted.families[fontFamily];
            // רק regular במשקל 400 בטוח להצגה לפני איתור שאר המשפחה.
            if (candidate != null && candidate.regularWeight == 400) {
              family = candidate;
              _earlySystemFamilies[fontFamily] = candidate;
              _taamimSupportByFamily = null;
            }
          }
        }
        if (family == null) {
          await warmUpSystemFontsCache();
          family = _systemFamiliesCache?[fontFamily];
        }
        if (family != null) {
          await _loadFamilyFaces(fontFamily, family);
          return;
        }
        // תאימות לאחור: ערך שמור מגרסה קודמת הוא שם קובץ של גופן מערכת —
        // נטען רק אם הסריקה קיבלה את הקובץ.
        if (_systemFontAliasCache?.containsKey(fontFamily.toLowerCase()) !=
            true) {
          _loadingSystemFonts.remove(fontFamily);
          return;
        }
        final alias = _systemFontAliasCache![fontFamily.toLowerCase()]!;
        await _loadFamilyFaces(fontFamily, _systemFamiliesCache![alias]!);
      } catch (_) {
        // אם הטעינה נכשלה, מסירים מהקאש כדי לאפשר ניסיון חוזר בעתיד.
        _loadingSystemFonts.remove(fontFamily);
        _earlySystemFamilies.remove(fontFamily);
        _taamimSupportByFamily = null;
        return;
      }
      await _augmentSystemFontWeights(fontFamily);
    });
  }

  /// טוען את ה-face הרגיל של המשפחה, ואם קיים face בולד — גם אותו תחת אותו
  /// שם, כך שהמנוע יבחר בו אוטומטית למשקלים מודגשים.
  static Future<void> _loadFamilyFaces(
    String name,
    SystemFontFamilyFaces family,
  ) async {
    final regularPath = await family.regularPath;
    final regular = await _readFontFace(regularPath, family.regularFaceIndex);
    if (regular == null) {
      throw StateError('font file unreadable or missing space: $regularPath');
    }
    final loader = FontLoader(renderFontFamily(name)!)
      ..addFont(Future.value(ByteData.sublistView(regular)));
    final boldPath = await family.boldPath;
    final bold = boldPath == null
        ? null
        : await _readFontFace(boldPath, family.boldFaceIndex);
    if (bold != null) {
      loader.addFont(Future.value(ByteData.sublistView(bold)));
    }
    await loader.load();
    if (family.hasWeightAxis) _variableSystemFonts.add(name);
    if (bold != null) _separateBoldSystemFonts.add(name);
  }

  static Future<Uint8List?> _readFontFace(
    String path,
    int? collectionIndex,
  ) async => collectionIndex == null
      ? _readUsableFontBytes(path)
      : compute(_readUsableFontBytes, path);

  static Uint8List? _readUsableFontBytes(String path) {
    final bytes = _readFontBytesSync(path);
    return bytes != null && _sfntMapsSpace(bytes) ? bytes : null;
  }

  /// אחרי טעינת ה-face הרגיל של גופן מערכת, מנסה להעשיר את המשפחה בבולד אמיתי:
  /// גופן משתנה עם ציר wght → מסומן ל-[boldFontVariations]; אחרת נטען קובץ
  /// בולד נפרד (למשל "arialbd") תחת אותו שם משפחה, כדי שהמנוע יבחר בו לבולד.
  /// לעולם לא זורק — כישלון כאן אינו משפיע על טעינת ה-face הרגיל.
  static Future<void> _augmentSystemFontWeights(String fontFamily) async {
    try {
      final map = await (_systemFontFileMap ??= compute(
        _buildSystemFontFileMap,
        null,
      ));
      final selfPath = map[fontFamily];
      if (selfPath == null) return;
      final selfBytes = SfntMetadataReader.readSync(selfPath);
      if (selfBytes == null) return;
      final selfInfo = _sfntFaceInfo(selfBytes);
      if (selfInfo == null) return;

      // גופן משתנה: אין קובץ בולד נפרד — הבולד מגיע דרך FontVariation('wght').
      if (selfInfo.hasWeightAxis) {
        _variableSystemFonts.add(fontFamily);
        return;
      }

      for (final entry in map.entries) {
        if (entry.key == fontFamily) continue;
        if (!_isPlausibleBoldBasename(fontFamily, entry.key)) continue;
        final bytes = _readFontBytesSync(entry.value);
        if (bytes == null) continue;
        final info = _sfntFaceInfo(bytes);
        if (info == null ||
            !_isBoldSibling(selfInfo, info) ||
            !_sfntMapsSpace(bytes)) {
          continue;
        }
        await (FontLoader(
          renderFontFamily(fontFamily)!,
        )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
        _separateBoldSystemFonts.add(fontFamily);
        return;
      }
    } catch (_) {
      // איתור/טעינת הבולד נכשל — משאירים את הגופן הרגיל כפי שנטען.
    }
  }

  /// קובצי הגופנים המותקנים לפי שם הקובץ בלי סיומת (למשל "arialbd").
  static Future<Map<String, String>>? _systemFontFileMap;

  /// בלי אוספים: זיווג בולד לפי שם קובץ שייך לקבצים של face אחד, ובאוסף הבולד
  /// כבר נבחר בסריקה עצמה.
  static Map<String, String> _buildSystemFontFileMap(Object? _) => {
    for (final path in SystemFontLocator.installedFontPaths())
      if (!SystemFontLocator.isCollectionFile(path))
        p.basenameWithoutExtension(path): path,
  };

  /// סיומות בסיס-שם נפוצות ל-face בולד ב-Windows (אחרי נרמול): arial→arialbd,
  /// segoeui→segoeuib, times→timesbd.
  static const List<String> _boldBasenameSuffixes = ['bold', 'bd', 'b'];

  static String _normalizeFontName(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  /// סינון מוקדם (מחרוזות בלבד, ללא קריאת קבצים): האם [candidate] נראה כמו
  /// שם קובץ הבולד של [selected]. האימות הסופי נעשה מול טבלאות ה-SFNT.
  static bool _isPlausibleBoldBasename(String selected, String candidate) {
    final s = _normalizeFontName(selected);
    final c = _normalizeFontName(candidate);
    if (s.isEmpty || c == s) return false;
    for (final suffix in _boldBasenameSuffixes) {
      if (c == '$s$suffix') return true;
    }
    return false;
  }

  /// האם [candidate] הוא ה-face הבולד (הלא-נטוי) של אותה משפחה כמו [regular].
  static bool _isBoldSibling(_FontFaceInfo regular, _FontFaceInfo candidate) {
    if (candidate.italic || !candidate.isBoldStyle) return false;
    final rf = regular.family.toLowerCase().trim();
    final cf = candidate.family.toLowerCase().trim();
    if (rf.isEmpty || cf.isEmpty) return false;
    return rf == cf;
  }

  /// קורא מטבלאות ה-SFNT את שם המשפחה, מחלקת המשקל וסימוני בולד/נטוי/ציר-wght.
  /// מחזיר null אם המבנה פגום. אינו תומך ב-TTC (המאתר מחזיר ttf/otf בלבד).
  static _FontFaceInfo? _sfntFaceInfo(Uint8List data) {
    if (data.length < 12) return null;
    final numTables = data.sfntU16(4);
    if (numTables <= 0) return null;
    const dir = 12;
    if (dir + numTables * 16 > data.length) return null;

    int os2 = -1, head = -1, name = -1, fvar = -1, post = -1;
    for (int i = 0; i < numTables; i++) {
      final rec = dir + i * 16;
      switch (data.sfntTag(rec)) {
        case 'OS/2':
          os2 = data.sfntU32(rec + 8);
        case 'head':
          head = data.sfntU32(rec + 8);
        case 'name':
          name = data.sfntU32(rec + 8);
        case 'fvar':
          fvar = data.sfntU32(rec + 8);
        case 'post':
          post = data.sfntU32(rec + 8);
      }
    }

    // post.isFixedPitch (offset 12): שאינו אפס = רוחב קבוע.
    final monospace =
        post >= 0 && post + 16 <= data.length && data.sfntU32(post + 12) != 0;

    int weightClass = 0;
    bool bold = false;
    bool italic = false;
    if (os2 >= 0 && os2 + 64 <= data.length) {
      final w = data.sfntU16(os2 + 4);
      if (w > 0) weightClass = w;
      final fsSel = data.sfntU16(os2 + 62);
      if (fsSel >= 0) {
        italic = (fsSel & 0x01) != 0;
        bold = (fsSel & 0x20) != 0;
      }
    }
    if (head >= 0 && head + 46 <= data.length) {
      final macStyle = data.sfntU16(head + 44);
      if (macStyle >= 0) {
        bold = bold || (macStyle & 0x01) != 0;
        italic = italic || (macStyle & 0x02) != 0;
      }
    }

    final family = _readSfntFamilyName(data, name);

    bool hasWeightAxis = false;
    if (fvar >= 0 && fvar + 16 <= data.length) {
      final axesOffset = data.sfntU16(fvar + 4);
      final axisCount = data.sfntU16(fvar + 8);
      final axisSize = data.sfntU16(fvar + 10);
      if (axesOffset > 0 && axisCount > 0 && axisSize >= 4) {
        final axesBase = fvar + axesOffset;
        for (int i = 0; i < axisCount; i++) {
          if (data.sfntTag(axesBase + i * axisSize) == 'wght') {
            hasWeightAxis = true;
            break;
          }
        }
      }
    }

    return _FontFaceInfo(
      family: family,
      weightClass: weightClass,
      bold: bold,
      italic: italic,
      hasWeightAxis: hasWeightAxis,
      monospace: monospace,
    );
  }

  /// שם המשפחה מטבלת ה-name. מעדיף typographic family (nameID 16) על-פני
  /// שם המשפחה הבסיסי (nameID 1), כך ש-Regular ו-Bold מקבלים שם זהה.
  /// בכל nameID מועדפת רשומת Windows (platform 3) — Windows מקבץ לפיה, ובגופני
  /// Medium רבים רשומות פלטפורמה 0/1 נושאות את שם הבסיס וממזגות משפחות שונות.
  static String _readSfntFamilyName(Uint8List data, int nameOffset) {
    if (nameOffset < 0 || nameOffset + 6 > data.length) return '';
    final count = data.sfntU16(nameOffset + 2);
    final storageOffset = nameOffset + data.sfntU16(nameOffset + 4);
    if (count <= 0) return '';
    final recordsBase = nameOffset + 6;
    if (recordsBase + count * 12 > data.length) return '';

    String? typographicWindows;
    String? typographic;
    String? basicWindows;
    String? basic;
    for (int i = 0; i < count; i++) {
      final rec = recordsBase + i * 12;
      final nameId = data.sfntU16(rec + 6);
      if (nameId != 1 && nameId != 16) continue;
      final platformId = data.sfntU16(rec);
      final length = data.sfntU16(rec + 8);
      final strOffset = storageOffset + data.sfntU16(rec + 10);
      if (length <= 0 || strOffset + length > data.length) continue;

      final String decoded;
      if (platformId == 1) {
        decoded = String.fromCharCodes(
          data.sublist(strOffset, strOffset + length),
        );
      } else {
        // platform 0/3: UTF-16BE.
        final units = <int>[];
        for (int j = 0; j + 1 < length; j += 2) {
          units.add((data[strOffset + j] << 8) | data[strOffset + j + 1]);
        }
        decoded = String.fromCharCodes(units);
      }
      if (decoded.trim().isEmpty) continue;
      if (nameId == 16) {
        if (platformId == 3) {
          typographicWindows ??= decoded;
        } else {
          typographic ??= decoded;
        }
      } else {
        if (platformId == 3) {
          basicWindows ??= decoded;
        } else {
          basic ??= decoded;
        }
      }
    }
    return (typographicWindows ?? typographic ?? basicWindows ?? basic ?? '')
        .trim();
  }

  @visibleForTesting
  static bool debugSfntSupportsHebrew(Uint8List data) =>
      _sfntSupportsHebrew(data);

  @visibleForTesting
  static bool debugSfntSupportsTaamim(Uint8List data) =>
      _sfntSupportsTaamim(data);

  @visibleForTesting
  static FontCategory debugSfntCategory(Uint8List data) => _sfntCategory(data);

  @visibleForTesting
  static List<FontInfo>? get debugSystemFontsHebrewCache =>
      _systemFontsHebrewCache;

  @visibleForTesting
  static Map<String, bool>? get debugTaamimSupportCache =>
      _taamimSupportByFamily;

  @visibleForTesting
  static set debugSystemFontsHebrewCache(List<FontInfo>? cache) {
    _systemFontsHebrewCache = cache;
    _rebuildDisplayOnly();
  }

  /// מחליף את סריקת הגופנים המלאה (חימום ורענון) בתוצאה מוכנה, בלי isolate.
  @visibleForTesting
  static Future<SystemFontScanResult> Function()? debugScanAll;

  @visibleForTesting
  static Future<SystemFontScanResult> Function(String)? debugScanFamily;

  @visibleForTesting
  static Future<void>? get debugWarmUpFuture => _warmUpFuture;

  @visibleForTesting
  static set debugWarmUpFuture(Future<void>? future) => _warmUpFuture = future;

  /// מדמה גופן מערכת שנטען לו קובץ בולד אחי, בלי תלות בגופנים מותקנים.
  @visibleForTesting
  static void debugMarkSeparateBoldSystemFont(String fontFamily) {
    _separateBoldSystemFonts.add(fontFamily);
  }

  @visibleForTesting
  static void debugResetSystemFontsCache() {
    _systemFontsHebrewCache = null;
    _taamimSupportByFamily = null;
    _systemFamiliesCache = null;
    _pluginSystemFamiliesCache = null;
    _systemFontAliasCache = null;
    _warmUpFuture = null;
    _systemFontFileMap = null;
    _earlySystemFamilies.clear();
    _loadingSystemFonts.clear();
    debugScanFamily = null;
    _variableSystemFonts.clear();
    _separateBoldSystemFonts.clear();
    _nativeFamilies = null;
    _nativeFamiliesLoad = null;
    _rebuildDisplayOnly();
  }

  /// מריץ את קיבוץ ה-faces על נתונים סינתטיים, בלי תלות בגופנים מותקנים.
  @visibleForTesting
  static SystemFontScanResult debugBuildScan(
    List<MapEntry<String, Uint8List>> faces,
  ) => _buildScan(faces);

  /// מאחסן תוצאת סריקה כאילו הגיעה מחימום הקאש (לבדיקת מסלולי התצוגה).
  @visibleForTesting
  static Future<void> debugStoreScan(SystemFontScanResult scan) async {
    await Future.wait(_storeScan(scan));
  }

  @visibleForTesting
  static int debugFontWeightClass(Uint8List data) =>
      _sfntFaceInfo(data)?.weightClass ?? 0;

  @visibleForTesting
  static bool debugFontIsBoldStyle(Uint8List data) =>
      _sfntFaceInfo(data)?.isBoldStyle ?? false;

  @visibleForTesting
  static bool debugFontIsItalic(Uint8List data) =>
      _sfntFaceInfo(data)?.italic ?? false;

  @visibleForTesting
  static String debugFontFamilyName(Uint8List data) =>
      _sfntFaceInfo(data)?.family ?? '';

  @visibleForTesting
  static bool debugFontHasWeightAxis(Uint8List data) =>
      _sfntFaceInfo(data)?.hasWeightAxis ?? false;

  @visibleForTesting
  static bool debugIsPlausibleBoldBasename(String selected, String candidate) =>
      _isPlausibleBoldBasename(selected, candidate);

  /// מפענח את שני הקבצים ומחזיר האם [candidate] הוא ה-face הבולד של [regular].
  @visibleForTesting
  static bool debugIsBoldSibling(Uint8List regular, Uint8List candidate) {
    final r = _sfntFaceInfo(regular);
    final c = _sfntFaceInfo(candidate);
    if (r == null || c == null) return false;
    return _isBoldSibling(r, c);
  }
}

/// מפריד בין נתיב אוסף למספר ה-face במפתחות הסריקה. NUL אינו חוקי בנתיב.
final String _faceKeySeparator = String.fromCharCode(0);

String _faceKey(String path, int index) => '$path$_faceKeySeparator$index';

/// מפתח סריקה ← נתיב הקובץ ומספר ה-face שלו (null בקובץ רגיל).
({String path, int? index}) _splitFaceKey(String key) {
  final at = key.lastIndexOf(_faceKeySeparator);
  if (at < 0) return (path: key, index: null);
  return (
    path: key.substring(0, at),
    index: int.tryParse(key.substring(at + 1)),
  );
}

/// מידע סגנוני של face גופן, נקרא מטבלאות ה-SFNT לצורך התאמת בולד.
class _FontFaceInfo {
  final String family;
  final int weightClass;
  final bool bold;
  final bool italic;
  final bool hasWeightAxis;
  final bool monospace;

  const _FontFaceInfo({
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

/// צובר את ה-faces של משפחה במהלך הסריקה ובוחר את הרגיל והבולד המתאימים.
class _FamilyAccumulator {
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

  _FamilyAccumulator(this.family);

  void addDescription(Set<String> faceScripts, bool faceMonospace) {
    scripts.addAll(faceScripts);
    monospace = monospace || faceMonospace;
  }

  void addFace({
    required String path,
    required _FontFaceInfo info,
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
    final regular = _splitFaceKey(_regularPath ?? _boldPath!);
    // בגופן משתנה הבולד מגיע מציר ה-wght, לא מקובץ נפרד.
    final useBoldFace = _regularPath != null && !_regularHasWeightAxis;
    final boldKey = useBoldFace ? _boldPath : null;
    final bold = boldKey == null ? null : _splitFaceKey(boldKey);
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
