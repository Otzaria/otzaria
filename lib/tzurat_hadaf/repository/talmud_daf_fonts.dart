import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// הגופנים של הדף והתפקידים שנפלו לגופן חלופי של האפליקציה.
class TalmudDafFontSet {
  const TalmudDafFontSet(
    this.fonts, {
    this.fallbackRoles = const {},
    this.faces = const {},
  });

  final DafFonts fonts;

  /// הגופנים של אוצריא שעמוד רשאי לבקש בשמם במפתח `fonts` שלו
  /// ([DafPage.fonts]). רק גופן שנטען בפועל מופיע כאן; תפקיד שהעמוד מבקש
  /// בו גופן חסר נשאר בגופן של [fonts].
  final Map<String, DafFace> faces;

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
  static const frankRuehlFaceName = 'FrankRuehlCLM-Medium';
  static const rashiFaceName = 'Mekorot-SemiBold';

  /// גופנים נוספים שעמוד רשאי לבקש בשמם, למשל מהדורת הרמב"ם: Romm Vilna
  /// המרובע ושני משקלים של Mekorot. אין להם תפקיד במהדורות הש"ס: הם נרשמים
  /// עם שאר גופני הדף, ומוצגים רק בעמוד שמבקש אותם. שם, משפחה ונכסים (משקל
  /// הטקסט, ואחריו משקל ההדגשה אם יש).
  static const extraFaces = <String, (String, List<String>)>{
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
  };

  /// כל השמות שעמוד רשאי לבקש.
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
        loader.addFont(Future.value(data));
      }
      await loader.load();
      final first = bytes.first;
      return first.buffer.asUint8List(first.offsetInBytes, first.lengthInBytes);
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
          if (extraData[i] case final data?) name: _faceOf(family, data),
      },
    );
  }

  /// גופן נוסף עם קו הבסיס מהקובץ שנטען. קובץ לא קריא: קו הבסיס של כתב
  /// רש"י, כמו בגופן החלופי של האפליקציה.
  static DafFace _faceOf(String family, Uint8List data) {
    final metrics = metricsOf(data);
    return metrics == null
        ? DafFace(family, baseline: appRashiBaseline)
        : DafFace.fromMetrics(family, metrics);
  }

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
  }
}
