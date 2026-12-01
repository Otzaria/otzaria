import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

/// הגופנים של הדף והתפקידים שנפלו לגופן חלופי של האפליקציה.
class TalmudDafFontSet {
  const TalmudDafFontSet(this.fonts, {this.fallbackRoles = const {}});

  final DafFonts fonts;

  /// תפקידים שהגופן שלהם לא נטען והוצגו בגופן אחר של אוצריא. הדף עדיין
  /// מוצג, אבל המדידה שונה.
  final Set<DafFontRole> fallbackRoles;

  bool get isComplete => fallbackRoles.isEmpty;
}

/// טוען את גופני הדף מנכסי האפליקציה, פעם אחת, רק כשהתצוגה נפתחת.
///
/// המרובע: OT Vilna (`fonts/tzurat_hadaf`). כתב רש"י: Mekorot, אותו גופן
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

  static const squareFamily = 'TzuratHadafSquare';
  static const rashiFamily = 'TzuratHadafRashi';

  /// גופני האפליקציה הרשומים ב-pubspec, כשנכס לא נטען, עם קו הבסיס שלהם
  /// בתיבה בגובה שורה 1.
  static const appRashiFamily = 'Mekorot';
  static const appRashiBaseline = 0.80017;
  static const appSquareFamily = 'FrankRuhlCLM';
  static const appSquareBaseline = 0.775;

  static Future<TalmudDafFontSet>? _loaded;

  /// טוען (פעם אחת לכל תהליך) ומחזיר את [DafFonts]. טעינה שנכשלה, או
  /// שנפלה לגופן חלופי, אינה נשמרת, והקריאה הבאה מנסה שוב.
  static Future<TalmudDafFontSet> load({AssetBundle? bundle}) {
    final pending = _loaded;
    if (pending != null) return pending;
    final f = _load(bundle ?? rootBundle);
    _loaded = f;
    f.then<void>(
      (set) {
        if (!set.isComplete && identical(_loaded, f)) _loaded = null;
      },
      onError: (Object _) {
        if (identical(_loaded, f)) _loaded = null;
      },
    );
    return f;
  }

  static Future<TalmudDafFontSet> _load(AssetBundle bundle) async {
    /// רושם את הנכסים שנטענו ומחזיר את הראשון שבהם (null: אף אחד לא נטען).
    Future<Uint8List?> register(String family, List<String> assets) async {
      final bytes = <Uint8List>[];
      for (final a in assets) {
        try {
          final d = await bundle.load(a);
          bytes.add(d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes));
        } catch (e) {
          debugPrint('[TalmudDaf] font asset $a not loaded: $e');
        }
      }
      if (bytes.isEmpty) return null;
      final loader = FontLoader(family);
      for (final b in bytes) {
        loader.addFont(Future.value(ByteData.sublistView(b)));
      }
      await loader.load();
      return bytes.first;
    }

    const defaults = DafFonts();
    final squareData = await register(squareFamily, squareAssets);
    final rashiData = await register(rashiFamily, rashiAssets);
    final square = squareData != null;
    final rashi = rashiData != null;

    final squareName = square ? squareFamily : appSquareFamily;
    // קווי הבסיס נגזרים מטבלאות הקבצים שנטענו בפועל, כך שגרסה אחרת של
    // גופן לא מזיזה את השורות.
    final derived =
        DafFonts(
          square: squareName,
          rashi: rashi ? rashiFamily : appRashiFamily,
          title: squareName,
          fallback: const [appSquareFamily],
          squareSizeAdjust: square ? defaults.squareSizeAdjust : 1.0,
          squareBaseline: square ? defaults.squareBaseline : appSquareBaseline,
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
    return TalmudDafFontSet(
      fonts,
      fallbackRoles: {
        if (!square) ...{DafFontRole.square, DafFontRole.title},
        if (!rashi) DafFontRole.rashi,
      },
    );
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
  static void debugReset() => _loaded = null;
}
