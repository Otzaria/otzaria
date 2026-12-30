import 'package:flutter/material.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/theme/app_input_tokens.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/theme/layout_tokens.dart';

/// צפיפות הממשק (ההגדרה "צפיפות ממשק"), כחלק מערכת הנושא.
///
/// נבנה ב-[AppThemeData] מתוך ההגדרה, ולכן כל רכיב שקורא [AppDensity.of]
/// נבנה מחדש מיד כשהיא משתנה.
@immutable
class AppDensity extends ThemeExtension<AppDensity> {
  const AppDensity({required this.isCompact});

  static const regular = AppDensity(isCompact: false);
  static const compact = AppDensity(isCompact: true);

  /// הצפיפות של ה-Theme הקרוב; Theme שלא נבנה ב-[AppThemeData] הוא רגיל.
  static AppDensity of(BuildContext context) =>
      Theme.of(context).extension<AppDensity>() ?? regular;

  final bool isCompact;

  /// חלון קטן ל"אוטומטי". בטלפון ובטאבלט: הצד הקצר מתחת ל-600. במחשב: רוחב
  /// מתחת ל-600 או גובה מתחת ל-480, ולא הצד הקצר (1366×768 ב-125% מוגדל הוא
  /// 1093×566 ונשאר רגיל). כל חלון מחליט לפי גודלו.
  static bool isSmallWindow(Size size) => DeviceChrome.isMobile
      ? size.shortestSide < LayoutBreakpoints.compact
      : size.width < LayoutBreakpoints.compact ||
            size.height < LayoutBreakpoints.compactHeight;

  /// גובה השורה הראשית של הסרגל העליון.
  double get topBarHeight => isCompact ? 44 : 56;

  /// גובה שדה קלט.
  double get fieldHeight => AppInputTokens.height(isCompact);

  /// שורת הכותרת של החלון, ושורת הכרטיסיות שמתחתיה בחלון צר.
  double get captionHeight => isCompact
      ? LayoutConstraints.windowCaptionHeightCompact
      : LayoutConstraints.windowCaptionHeight;

  /// גוף הכרטיסיה בשורת הכותרת.
  double get tabBodyHeight => isCompact
      ? LayoutConstraints.tabBodyHeightCompact
      : LayoutConstraints.tabBodyHeight;

  /// סרגל הניווט התחתון. במצומצם בלי תוויות ([BottomNavLabels]).
  double get bottomNavigationBarHeight => isCompact
      ? LayoutConstraints.bottomNavigationBarHeightCompact
      : LayoutConstraints.bottomNavigationBarHeight;

  /// מינימום יעד לחיצה של שורה (סעיף 2.5.6): 48 במגע, 40 בדסקטופ.
  static double minTapTarget(BuildContext context) =>
      Theme.of(context).materialTapTargetSize == MaterialTapTargetSize.padded
      ? kMinInteractiveDimension
      : 40;

  /// ריווח לפי הצפיפות: [regular] ברגיל, ובמצומצם צעד אחד למטה בסולם הריווח
  /// (16 ו-12 ל-8, 8 ל-4, 4 ל-2). [regular] הוא ערך מ-[AppTokens].
  ///
  /// הערך תלוי בצפיפות, ולכן הוא כאן ולא ב-[AppTokens] (DESIGN_SYSTEM §2.0).
  /// חל על ריווח כלים ופריטים בלבד, לא על גודל טקסט התוכן.
  double spacing(double regular) {
    if (!isCompact) return regular;
    return switch (regular) {
      AppTokens.spaceMD || AppTokens.spaceSMD => AppTokens.spaceSM,
      AppTokens.spaceSM => AppTokens.spaceXS,
      AppTokens.spaceXS => AppTokens.space2XS,
      _ => regular,
    };
  }

  @override
  AppDensity copyWith({bool? isCompact}) =>
      AppDensity(isCompact: isCompact ?? this.isCompact);

  @override
  AppDensity lerp(AppDensity? other, double t) =>
      other != null && t >= 0.5 ? other : this;

  @override
  bool operator ==(Object other) =>
      other is AppDensity && other.isCompact == isCompact;

  @override
  int get hashCode => isCompact.hashCode;
}

/// בונה את [builder] לפי [AppDensity.isSmallWindow] של החלון, ובונה מחדש רק
/// כשהתשובה מתהפכת, לא בכל שינוי גודל: ב-App נבנית בו ערכת הנושא, ובנייה
/// שלה בכל פריים של גרירת גודל החלון הייתה בונה מחדש את כל האפליקציה.
///
/// [builder] מקבל רק את התשובה, ולא context: תלות אחרת שהייתה נקראת דרכו
/// לא הייתה מרעננת את התוצאה השמורה.
class SmallWindowBuilder extends StatefulWidget {
  const SmallWindowBuilder({super.key, required this.builder});

  final Widget Function(bool isSmallWindow) builder;

  @override
  State<SmallWindowBuilder> createState() => _SmallWindowBuilderState();
}

class _SmallWindowBuilderState extends State<SmallWindowBuilder> {
  bool? _isSmall;
  Widget? _built;
  MediaQueryData? _shown;

  @override
  void didUpdateWidget(SmallWindowBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    _built = null;
  }

  @override
  Widget build(BuildContext context) {
    final live = MediaQuery.of(context);
    // חלון ממוזער מקבל 0×0 (ב-Windows): בלי זה האפליקציה עברה לצפיפות
    // קומפקטית ולניווט צדדי, פירקה את התוכן הגלוי ובנתה הכול שוב בשחזור
    // (issue #5994). בזמן המזעור העץ נשאר בגודל האחרון שהוצג.
    if (_shown == null || !live.size.isEmpty) _shown = live;
    final shown = _shown!;
    final isSmall = AppDensity.isSmallWindow(shown.size);
    if (_built == null || isSmall != _isSmall) {
      _isSmall = isSmall;
      _built = widget.builder(isSmall);
    }
    return MediaQuery(
      data: shown,
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: shown.size.width,
        maxWidth: shown.size.width,
        minHeight: shown.size.height,
        maxHeight: shown.size.height,
        // מחוץ לחלון בגודל אפס אין מה להקריא.
        child: ExcludeSemantics(excluding: live.size.isEmpty, child: _built),
      ),
    );
  }
}

/// קורא ל-[onChanged] כשה-[AppDensity] של ה-Theme משתנה, פעם אחת לכל שינוי,
/// אחרי הפריים: כשהחלון עובר את הסף של [AppDensity.isSmallWindow] והצפיפות
/// שבפועל מתהפכת בלי שההגדרה השתנתה. בבנייה הראשונה אין קריאה.
///
/// ה-Theme משתנה רק כשערכת הנושא נבנית מחדש ([SmallWindowBuilder]), ולא בכל
/// פריים של שינוי גודל; גם במעבר המונפש בין ערכות הנושא הצפיפות מתהפכת פעם
/// אחת ([AppDensity.lerp]).
class AppDensityListener extends StatefulWidget {
  const AppDensityListener({
    super.key,
    required this.onChanged,
    required this.child,
  });

  final ValueChanged<AppDensity> onChanged;
  final Widget child;

  @override
  State<AppDensityListener> createState() => _AppDensityListenerState();
}

class _AppDensityListenerState extends State<AppDensityListener> {
  AppDensity? _density;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final density = AppDensity.of(context);
    final previous = _density;
    _density = density;
    if (previous == null || previous == density) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _density == density) widget.onChanged(density);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
