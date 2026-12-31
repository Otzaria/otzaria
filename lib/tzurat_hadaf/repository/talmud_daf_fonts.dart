import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/utils/file/sfnt_bytes.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'integrated_page_database.dart';

/// קורא קובץ גופן של מהדורה ומאמת את ה-SHA-256 שלו.
typedef EditionFontReader = Future<Uint8List> Function(
  String editionId,
  String name,
  String sha256,
);

/// הגופנים של הדף, גופני המהדורה שנטענו במקום המובנים, ומה שנפל לגופן חלופי.
class TalmudDafFontSet {
  const TalmudDafFontSet(
    this.fonts, {
    this.fallbackRoles = const {},
    this.faces = const {},
    this.fallbackFaces = const {},
  });

  final DafFonts fonts;

  /// הגופנים שעמוד רשאי לבקש בשמם ([DafPage.fonts]): של המהדורה, ובלעדיהם המובנים
  /// באותו שם. רק גופן שנטען מופיע; תפקיד שמבקש גופן חסר נשאר בגופן של [fonts].
  final Map<String, DafFace> faces;

  /// גופני מהדורה שלא נטענו ומוצגים בגופן המובנה באותו שם, שהשורות לא נמדדו בו.
  final Set<String> fallbackFaces;

  /// תפקידים שהגופן שלהם לא נטען והוצגו בגופן אחר של אוצריא. הדף עדיין
  /// מוצג, אבל המדידה שונה.
  final Set<DafFontRole> fallbackRoles;

  bool get isComplete => fallbackRoles.isEmpty;
}

/// הגופן המרובע של מהדורה: OT Vilna של הש"ס, או פרנק־ריהל של דפוסים כמו המשנה ברורה.
enum DafSquareFace { vilna, frankRuehl }

/// טוען את גופני הדף מנכסי האפליקציה, פעם אחת לכל גופן מרובע, רק כשהתצוגה נפתחת.
///
/// המרובע: OT Vilna (`fonts/tzurat_hadaf`) או פרנק־ריהל של האפליקציה. כתב רש"י: Mekorot, אותו גופן
/// שהאפליקציה כבר כוללת. הכותרות בגופן המרובע. הגופנים נרשמים ב-[FontLoader]
/// בשמות משלהם, ולכן הם זמינים גם בבדיקות.
class TalmudDafFontLoader {
  TalmudDafFontLoader._();

  static const squareAssets = [
    'fonts/tzurat_hadaf/OTVilna-Regular.otf',
    'fonts/tzurat_hadaf/OTVilna-Bold.otf',
  ];

  /// SemiBold לטקסט ו-Bold להדגשה: SemiBold הוא המשקל של Mekorot שעובי
  /// הקו ורוחב האותיות שלו קרובים לכתב רש"י של הדפוס.
  static const rashiAssets = [
    'packages/otzaria_mekorot/Mekorot-SemiBold.ttf',
    'packages/otzaria_mekorot/Mekorot-Bold.ttf',
  ];

  static const frankRuehlAssets = [
    'fonts/FrankRuehlCLM-Medium.ttf',
    'fonts/FrankRuehlCLM-Bold.ttf',
  ];

  /// השמות שבהם עמוד מבקש את גופני אוצריא: שם הקובץ של משקל הטקסט.
  static const vilnaFaceName = 'OTVilna-Regular';
  static const vilnaBoldFaceName = 'OTVilna-Bold';
  static const frankRuehlFaceName = 'FrankRuehlCLM-Medium';
  static const rashiFaceName = 'Mekorot-SemiBold';

  /// גופנים נוספים שעמוד רשאי לבקש בשמם. הם נרשמים עם שאר גופני הדף, ומוצגים
  /// רק בעמוד שמבקש אותם. גם משקל ההדגשה של משפחה אחרת נרשם כאן כגופן בפני
  /// עצמו, כדי שעמוד יוכל לבקש אותו לטקסט רגיל. שם, משפחה ונכסים (משקל הטקסט,
  /// ואחריו משקל ההדגשה אם יש).
  static const extraFaces = <String, (String, List<String>)>{
    vilnaBoldFaceName: (
      'TzuratHadafVilnaBold',
      ['fonts/tzurat_hadaf/OTVilna-Bold.otf'],
    ),
    'RommVilna-Regular': (
      'TzuratHadafRommVilna',
      ['fonts/tzurat_hadaf/RommVilna-Regular.ttf'],
    ),
    'Mekorot-Regular': (
      'TzuratHadafMekorotRegular',
      [
        'packages/otzaria_mekorot/Mekorot-Regular.ttf',
        'packages/otzaria_mekorot/Mekorot-Bold.ttf',
      ],
    ),
    'Mekorot-Light': (
      'TzuratHadafMekorotLight',
      [
        'packages/otzaria_mekorot/Mekorot-Light.ttf',
        'packages/otzaria_mekorot/Mekorot-Bold.ttf',
      ],
    ),
    'Mekorot-Bold': (
      'TzuratHadafMekorotBold',
      ['packages/otzaria_mekorot/Mekorot-Bold.ttf'],
    ),
  };

  /// שמות הגופנים המובנים שעמוד רשאי לבקש.
  static final faceNames = {
    vilnaFaceName,
    frankRuehlFaceName,
    rashiFaceName,
    ...extraFaces.keys,
  };

  static const squareFamily = 'TzuratHadafSquare';
  static const frankRuehlFamily = 'TzuratHadafFrankRuehl';
  static const rashiFamily = 'TzuratHadafRashi';

  /// גופני האפליקציה הרשומים ב-pubspec, כשנכס לא נטען, עם קו הבסיס שלהם
  /// בתיבה בגובה שורה 1.
  static const appRashiFamily = 'Mekorot';
  static const appRashiBaseline = 0.80017;
  static const appSquareFamily = 'FrankRuhlCLM';
  static const appSquareBaseline = 0.775;

  static var _loaded = Expando<Map<DafSquareFace, Future<TalmudDafFontSet>>>();
  static var _families = Expando<Map<String, Future<Uint8List?>>>();
  static var _editionFamilies = <String, Future<DafFontMetrics?>>{};
  static var _familyFaces = <String, List<Uint8List>>{};

  /// קובצי הגופן שנרשמו בשם [family], לשרטוט אותם גליפים בפלט וקטורי.
  static List<Uint8List>? registeredFaces(String family) =>
      _familyFaces[family];

  /// טוען סט לכל גופן מרובע. תפקיד עם גופן חלופי אינו נשמר במטמון הסטים.
  static Future<TalmudDafFontSet> load({
    AssetBundle? bundle,
    DafSquareFace face = DafSquareFace.vilna,
  }) {
    final assets = bundle ?? rootBundle;
    final cache = _loaded[assets] ??= {};
    return _loadCached(
      cache,
      face,
      () => _load(assets, face),
      (set) => set.isComplete && set.faces.length == faceNames.length,
    );
  }

  static Future<T> _loadCached<K, T>(
    Map<K, Future<T>> cache,
    K key,
    Future<T> Function() load,
    bool Function(T) isComplete,
  ) => cache.putIfAbsent(key, () {
    final pending = load();
    void evict() {
      if (identical(cache[key], pending)) cache.remove(key);
    }

    pending.then<void>(
      (value) {
        if (!isComplete(value)) evict();
      },
      onError: (Object _) => evict(),
    );
    return pending;
  });

  /// [read]: הנכסים שכבר נקראו בטעינה הזאת, כדי שמשקל משותף (Mekorot Bold
  /// של כמה משפחות) ייקרא פעם אחת.
  static Future<Uint8List?> _registerFamily(
    AssetBundle bundle,
    String family,
    List<String> assets,
    Map<String, Future<ByteData>> read,
  ) {
    final cache = _families[bundle] ??= {};
    return _loadCached(cache, family, () async {
      final bytes = <ByteData>[];
      for (final asset in assets) {
        try {
          bytes.add(await read.putIfAbsent(asset, () => bundle.load(asset)));
        } catch (error) {
          debugPrint('[TalmudDaf] font asset $asset not loaded: $error');
          return null;
        }
      }
      // רישום חלקי של המשקלים לא מאפשר חזרה בטוחה לגופן בחלון שכבר פתוח.
      final loader = FontLoader(family);
      for (final data in bytes) {
        loader.addFont(Future.value(_shown(data)));
      }
      await loader.load();
      final faces = [
        for (final data in bytes)
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      ];
      _familyFaces[family] = faces;
      return faces.first;
    }, (data) => data != null);
  }

  static Future<TalmudDafFontSet> _load(
    AssetBundle bundle,
    DafSquareFace face,
  ) async {
    const defaults = DafFonts();
    final vilna = face == DafSquareFace.vilna;
    final family = vilna ? squareFamily : frankRuehlFamily;
    // שני הגופנים המרובעים נרשמים, כדי שעמוד יוכל לבקש כל אחד מהם.
    final read = <String, Future<ByteData>>{};
    final fontData = await Future.wait([
      _registerFamily(bundle, squareFamily, squareAssets, read),
      _registerFamily(bundle, frankRuehlFamily, frankRuehlAssets, read),
      _registerFamily(bundle, rashiFamily, rashiAssets, read),
      for (final (family, assets) in extraFaces.values)
        _registerFamily(bundle, family, assets, read),
    ]);
    final extraData = fontData.sublist(3);
    final vilnaData = fontData[0];
    final frankRuehlData = fontData[1];
    final squareData = vilna ? vilnaData : frankRuehlData;
    final rashiData = fontData[2];
    final square = squareData != null;
    final rashi = rashiData != null;

    final squareName = square ? family : appSquareFamily;
    // קווי הבסיס נגזרים מטבלאות הקבצים שנטענו בפועל, כך שגרסה אחרת של
    // גופן לא מזיזה את השורות.
    final derived =
        DafFonts(
          square: squareName,
          rashi: rashi ? rashiFamily : appRashiFamily,
          title: squareName,
          fallback: const [appSquareFamily],
          squareSizeAdjust: square && vilna ? defaults.squareSizeAdjust : 1.0,
          squareBaseline: square && vilna
              ? defaults.squareBaseline
              : appSquareBaseline,
          rashiBaseline: rashi ? defaults.rashiBaseline : appRashiBaseline,
        ).withMetrics(
          square: metricsOf(squareData),
          rashi: metricsOf(rashiData),
        );
    // הכותרות בגופן המרובע, באותו גודל ועם קו הבסיס שלו.
    final fonts = derived.copyWith(
      titleBaseline: derived.squareBaseline,
      titleSizeAdjust: derived.squareSizeAdjust,
    );
    final vilnaMetrics = metricsOf(vilnaData);
    final frankRuehlMetrics = metricsOf(frankRuehlData);
    return TalmudDafFontSet(
      fonts,
      fallbackRoles: {
        if (!square) ...{DafFontRole.square, DafFontRole.title},
        if (!rashi) DafFontRole.rashi,
      },
      faces: {
        if (vilnaData != null)
          vilnaFaceName: DafFace(
            squareFamily,
            baseline:
                vilnaMetrics?.baseline(sizeAdjust: defaults.squareSizeAdjust) ??
                defaults.squareBaseline,
            sizeAdjust: defaults.squareSizeAdjust,
          ),
        if (frankRuehlData != null)
          frankRuehlFaceName: frankRuehlMetrics == null
              ? const DafFace(frankRuehlFamily, baseline: appSquareBaseline)
              : DafFace.fromMetrics(frankRuehlFamily, frankRuehlMetrics),
        if (rashi)
          rashiFaceName: DafFace(
            rashiFamily,
            baseline: fonts.rashiBaseline,
            sizeAdjust: fonts.rashiSizeAdjust,
          ),
        for (final (i, MapEntry(key: name, value: (family, _)))
            in extraFaces.entries.indexed)
          if (extraData[i] case final data?) name: _faceOf(name, family, data),
      },
    );
  }

  /// [set] שבו גופני המהדורה מהמסד גוברים על גופן מובנה באותו שם: העמודים נמדדו
  /// בקבצים שהמהדורה נושאת. גופן שלא נטען נשאר מובנה ונרשם ביומן, ובלעדיו חסר.
  /// קובץ שמשמש גם כהדגשה של גופן אחר נרשם גם בשמו, כי עמוד רשאי לבקש אותו.
  static Future<TalmudDafFontSet> withEditionFaces(
    TalmudDafFontSet set,
    Map<String, IntegratedFontFace> fonts,
    EditionFontReader read,
  ) async {
    if (fonts.isEmpty) return set;
    final wanted = fonts.values.toList();
    // קובץ ההדגשה משותף לכמה משפחות, ונקרא פעם אחת.
    final files = <String, Future<Uint8List>>{};
    Future<Uint8List> readOnce(String edition, String name, String sha256) =>
        files.putIfAbsent(sha256, () => read(edition, name, sha256));
    final loaded = await Future.wait([
      for (final font in wanted) _editionFace(font, readOnce),
    ]);
    final fallbackFaces = {
      for (final (i, font) in wanted.indexed)
        if (loaded[i] == null && set.faces.containsKey(font.name)) font.name,
    };
    if (fallbackFaces.isNotEmpty) {
      ErrorLogFile.appendInBackground(
        title: '[TalmudDaf] edition fonts shown in built-in faces',
        error: StateError(
          'Edition fonts not loaded: ${fallbackFaces.join(', ')}',
        ),
        details: {'Edition': wanted.first.editionId},
      );
    }
    return TalmudDafFontSet(
      set.fonts,
      fallbackRoles: set.fallbackRoles,
      fallbackFaces: fallbackFaces,
      faces: {
        ...set.faces,
        for (final (i, font) in wanted.indexed) font.name: ?loaded[i],
      },
    );
  }

  static var _reportedMissing = <String>{};

  /// גופן שעמוד מבקש ואינו בסט מצויר בגופן חלופי, והשורות עלולות לא לשמור על רוחבן.
  /// נרשם ביומן פעם אחת לכל מהדורה ושם גופן; מחזיר אם נרשם עכשיו.
  static bool reportMissingFaces(String edition, Set<String> missing) {
    final fresh = [
      for (final name in missing)
        if (_reportedMissing.add('$edition|$name')) name,
    ];
    if (fresh.isEmpty) return false;
    ErrorLogFile.appendInBackground(
      title: '[TalmudDaf] page fonts missing',
      error: StateError('Missing faces: ${fresh.join(', ')}'),
      details: {'Edition': edition},
    );
    return true;
  }

  static ByteData _shown(TypedData font) =>
      Platform.isWindows ? smoothed(font) : ByteData.sublistView(font);

  /// עותק להצגה שבו טבלת gasp ישנה מבקשת החלקה גם לגובה. בלעדיה Windows מצייר
  /// אותיות קטנות של פרנק־ריהל משוננות.
  @visibleForTesting
  static ByteData smoothed(TypedData font) {
    final bytes = Uint8List.fromList(Uint8List.sublistView(font));
    final data = ByteData.sublistView(bytes);
    for (var i = 0; i < bytes.sfntU16(4); i++) {
      final entry = 12 + 16 * i;
      if (bytes.sfntTag(entry) != 'gasp') continue;
      final gasp = bytes.sfntU32(entry + 8);
      if (bytes.sfntU16(gasp) != 0) break;
      data.setUint16(gasp, 1);
      for (var r = 0; r < bytes.sfntU16(gasp + 2); r++) {
        final flags = gasp + 6 + 4 * r;
        if (flags + 2 > bytes.length) break;
        data.setUint16(flags, bytes.sfntU16(flags) | 0xA);
      }
      break;
    }
    return data;
  }

  static final _sha256 = RegExp(r'^[0-9a-f]{64}$');

  /// המשפחה נגזרת מה-SHA של הקבצים, כך ששתי מהדורות עם אותו שם וקבצים
  /// שונים לא דורסות זו את זו, ואותם קבצים נרשמים פעם אחת לתהליך.
  static Future<DafFace?> _editionFace(
    IntegratedFontFace font,
    EditionFontReader read,
  ) async {
    final bold = font.boldName;
    final boldSha = font.boldSha256;
    if (!_sha256.hasMatch(font.sha256) ||
        (bold != null && (boldSha == null || !_sha256.hasMatch(boldSha)))) {
      debugPrint('[TalmudDaf] edition font ${font.name} is incomplete');
      return null;
    }
    final family = ['TzuratHadafEdition', font.sha256, ?boldSha].join('-');
    final registered = await _loadCached(_editionFamilies, family, () async {
      try {
        final files = [
          await read(font.editionId, font.name, font.sha256),
          if (bold != null) await read(font.editionId, bold, boldSha!),
        ];
        final metrics = _editionMetrics(files.first);
        if (metrics == null ||
            (bold != null && _editionMetrics(files.last) == null)) {
          debugPrint('[TalmudDaf] edition font ${font.name} is not readable');
          return null;
        }
        final loader = FontLoader(family);
        for (final data in files) {
          loader.addFont(Future.value(_shown(data)));
        }
        await loader.load();
        _familyFaces[family] = files;
        return metrics;
      } catch (error) {
        debugPrint('[TalmudDaf] edition font ${font.name} not loaded: $error');
        return null;
      }
    }, (metrics) => metrics != null);
    if (registered == null) return null;
    // קנה המידה שייך לשם בעמוד, גם אם אותם בתים רשומים בשם נוסף.
    return DafFace.fromMetrics(
      family,
      registered,
      sizeAdjust: _sizeAdjustOf(font.name),
    );
  }

  /// גם בקובץ קטוע ייתכנו מדדים תקינים, ו־FontLoader לא תמיד מדווח על דחייה.
  static DafFontMetrics? _editionMetrics(Uint8List data) {
    final metrics = metricsOf(data);
    if (metrics == null) return null;
    final bytes = ByteData.sublistView(data);
    // כמו קורא המדדים, באוסף גופנים בודקים את הגופן הראשון.
    final base = bytes.getUint32(0) == 0x74746366 ? bytes.getUint32(12) : 0;
    final count = bytes.getUint16(base + 4);
    for (var i = 0; i < count; i++) {
      final entry = base + 12 + 16 * i;
      final end = bytes.getUint32(entry + 8) + bytes.getUint32(entry + 12);
      if (end > data.length) return null;
    }
    return metrics;
  }

  /// גופן נוסף עם קו הבסיס מהקובץ שנטען. קובץ לא קריא: קו הבסיס של כתב
  /// רש"י, כמו בגופן החלופי של האפליקציה.
  static DafFace _faceOf(String name, String family, Uint8List data) {
    final metrics = metricsOf(data);
    final sizeAdjust = _sizeAdjustOf(name);
    return metrics == null
        ? DafFace(family, baseline: appRashiBaseline, sizeAdjust: sizeAdjust)
        : DafFace.fromMetrics(family, metrics, sizeAdjust: sizeAdjust);
  }

  /// קנה המידה של גופן שהעמוד אינו קובע לו מידה משלו: שני המשקלים של OT Vilna
  /// מוקטנים כמו הגופן המרובע של הדף.
  static double _sizeAdjustOf(String name) =>
      name == vilnaFaceName || name == vilnaBoldFaceName
      ? const DafFonts().squareSizeAdjust
      : 1.0;

  /// המדדים האנכיים מקובץ הגופן; null לקובץ חסר או לא קריא (נשאר קו הבסיס
  /// שנקבע מראש).
  @visibleForTesting
  static DafFontMetrics? metricsOf(Uint8List? data) {
    if (data == null) return null;
    try {
      return DafFontMetrics.fromFontData(data);
    } on FormatException {
      return null;
    } on RangeError {
      return null;
    }
  }

  @visibleForTesting
  static void debugReset() {
    _loaded = Expando();
    _families = Expando();
    _editionFamilies = {};
    _familyFaces = {};
    _reportedMissing = {};
  }
}
