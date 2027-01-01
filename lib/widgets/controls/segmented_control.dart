import 'dart:math' as math;
import 'dart:ui' show clampDouble, lerpDouble;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';
import 'package:otzaria/widgets/text/overflow_tooltip_text.dart';

/// אפשרות יחידה ב-[AppSegmentedControl]
///
/// [icon] — אייקון סטטי, לא מתהפך ב-RTL.
/// [rtlIcon] — אייקון כיווני, מוצג דרך [RtlIcon] ומתהפך ב-RTL לפי הרישום
/// ב-`lib/widgets/misc/rtl_icon.dart`.
class SegmentOption<T> {
  final T value;
  final String label;
  final IconData? icon;
  final IconData? rtlIcon;

  /// הסבר שמוצג בריחוף. בלעדיו אין טולטיפ, חוץ ממקטע שהתווית המלאה לא
  /// מוצגת בו במלואה (נחתכת, או [shortLabel] במקומה) — שם היא מוצגת בריחוף.
  final String? tooltip;

  /// התווית במקטע צר ([AppSegmentedControl.narrowBelowSegmentWidth]), כשהמלאה
  /// לא נכנסת. המלאה מוצגת אז בריחוף (אלא אם סופק [tooltip]).
  final String? shortLabel;

  /// מפתח לתווית — נקודת האחיזה של בדיקות, כי מקטע אינו מקבל מפתח.
  final Key? labelKey;

  /// תת-כותרת המשויכת לאפשרות זו — נלקחת אוטומטית ע"י
  /// [SettingsSegmentedTile] כשלא סופק subtitle מפורש.
  final String? subtitle;

  /// קטע מודגש בתת-הכותרת של האפשרות, אם יש כזה.
  final String? subtitleEmphasis;

  const SegmentOption({
    required this.value,
    required this.label,
    this.icon,
    this.rtlIcon,
    this.tooltip,
    this.shortLabel,
    this.labelKey,
    this.subtitle,
    this.subtitleEmphasis,
  }) : assert(
         icon == null || rtlIcon == null,
         'העבר icon או rtlIcon — לא שניהם יחד',
       );
}

/// הפריסה שנמדדה ל-[AppSegmentedControl.twoRowsWhenClipped].
enum _Fit { full, narrow, clipped }

/// פקד סגמנטד גנרי לשימוש בסרגלי כלים ובהגדרות.
///
/// [height] — גובה קבוע בפיקסלים (ברירת מחדל: null = compact density לסרגלי כלים).
/// [expandToFillWidth] — מלא את כל הרוחב הזמין.
///
/// דוגמה:
/// ```dart
/// AppSegmentedControl<String>(
///   options: const [
///     SegmentOption(value: 'all', label: 'הכל', icon: FluentIcons.library_24_regular),
///     SegmentOption(value: 'done', label: 'הושלם', icon: FluentIcons.checkmark_circle_24_regular),
///   ],
///   currentValue: _filter,
///   onChanged: (v) => setState(() => _filter = v),
/// )
/// ```
class AppSegmentedControl<T> extends StatelessWidget {
  final List<SegmentOption<T>> options;
  final T currentValue;
  final ValueChanged<T> onChanged;
  final bool expandToFillWidth;
  final bool showSelectedIcon;
  final double? height;

  /// Lines a label may wrap to before it is cut with an ellipsis. Above 1,
  /// [height] is a minimum and the control grows when a label wraps.
  final int maxLabelLines;

  /// הבורר בוחר במדידה את הפריסה הראשונה שבה כל התוויות נכנסות: שורה עם
  /// אייקונים ותוויות מלאות; שורה בלי אייקונים בתוויות הקצרות
  /// ([SegmentOption.shortLabel]); אותן שתיים בריווח הצר של מקטע
  /// ([segmentPadding] עם tight); ורק כשגם אלה נחתכות — שתי שורות (בארבעה:
  /// 2×2) שנראות כפקד אחד, ובהן אותו סדר בחירה ברוחב הכפול של המקטע. המדידה ב-[TextPainter]
  /// בסגנון התווית ובהגדלת הטקסט, מול רוחב המקטע פחות הריווח שלו
  /// ([segmentPadding]) והאייקון. בלי ההגדרה, המקטעים צרים מתחת
  /// ל-[narrowBelowSegmentWidth]. בבורר של שתי אפשרויות עם תוויות קצרות
  /// המדידה יכולה להעביר לפריסה צרה גם מעל הסף.
  final bool twoRowsWhenClipped;

  const AppSegmentedControl({
    super.key,
    required this.options,
    required this.currentValue,
    required this.onChanged,
    this.expandToFillWidth = false,
    this.showSelectedIcon = false,
    this.height,
    this.maxLabelLines = 1,
    this.twoRowsWhenClipped = false,
  });

  /// בלי [twoRowsWhenClipped]: מתחת לרוחב הזה למקטע (רוחב הבורר חלקי מספר
  /// המקטעים) המקטע צר: האייקונים יורדים, ו-[SegmentOption.shortLabel] במקום
  /// התווית, כדי שהתווית תיכנס. בטלפון (320–360) נשארו מ"מדויק" שתי אותיות,
  /// ו"חיפוש חכם" נחתך ל"חיפוש ..." (q12 Q8).
  static const double narrowBelowSegmentWidth = 96;

  /// הריווח האופקי של מקטע עם תווית בלבד — גם בציור ([_buttonStyle]) וגם
  /// במדידה של [twoRowsWhenClipped]. אותם ערכים כמו ברירת המחדל של
  /// TextButton, ובהגדלת טקסט הם קטנים כמו שם (×2: ‏8, ‏×3: ‏4). [tight]:
  /// הריווח הצר, לפני מעבר לשתי שורות (8, ובהגדלה 4).
  static EdgeInsetsGeometry segmentPadding(
    BuildContext context, {
    bool tight = false,
  }) {
    final fontSize = _labelStyle(context)?.fontSize ?? 14;
    return ButtonStyleButton.scaledPadding(
      EdgeInsets.symmetric(
        horizontal: tight ? AppTokens.spaceSM : AppTokens.spaceSMD,
        vertical: AppTokens.spaceSM,
      ),
      EdgeInsets.symmetric(
        horizontal: tight ? AppTokens.spaceXS : AppTokens.spaceSM,
      ),
      const EdgeInsets.symmetric(horizontal: AppTokens.spaceXS),
      MediaQuery.textScalerOf(context).scale(fontSize) / 14,
    );
  }

  /// סגנון התווית במקטע: כמו ב-SegmentedButton, מה-theme ואחרת labelLarge.
  static TextStyle? _labelStyle(BuildContext context) {
    final theme = Theme.of(context);
    return theme.segmentedButtonTheme.style?.textStyle?.resolve(
          const <WidgetState>{},
        ) ??
        theme.textTheme.labelLarge;
  }

  /// הריווח האופקי של מקטע עם אייקון: SegmentedButton קובע אותו בעצמו, כמו
  /// ב-TextButton.icon (‏12 ו-16, ובהגדלת טקסט 4 מכל צד), והרווח בין
  /// האייקון לתווית 8, ובהגדלה ×2 ומעלה 4.
  static double _iconSegmentExtra(BuildContext context) {
    final fontSize = _labelStyle(context)?.fontSize ?? 14;
    final scale = MediaQuery.textScalerOf(context).scale(fontSize) / 14;
    final padding = ButtonStyleButton.scaledPadding(
      const EdgeInsetsDirectional.fromSTEB(
        AppTokens.spaceSMD,
        AppTokens.spaceSM,
        AppTokens.spaceMD,
        AppTokens.spaceSM,
      ),
      const EdgeInsets.symmetric(horizontal: AppTokens.spaceXS),
      const EdgeInsets.symmetric(horizontal: AppTokens.spaceXS),
      scale,
    );
    final gap = lerpDouble(
      AppTokens.spaceSM,
      AppTokens.spaceXS,
      clampDouble(scale, 1, 2) - 1,
    )!;
    return padding.resolve(Directionality.of(context)).horizontal + gap;
  }

  /// רוחב האייקון של [o] במקטע: כמו ב-[_buildOptionIcon].
  static double _iconWidth(SegmentOption<Object?> o) =>
      o.icon != null || o.rtlIcon != null
      ? AppTokens.iconSM
      : _missingIconWidth;

  /// מקום ריק לאפשרות בלי אייקון, כשלאחרות יש.
  static const double _missingIconWidth = 18;

  /// הפריסה של האפשרויות במקטע ברוחב [segmentWidth] ([twoRowsWhenClipped]):
  /// [_Fit.full] כשהתוויות המלאות נכנסות עם האייקונים, [_Fit.narrow] כשרק
  /// הקצרות נכנסות בלי אייקונים, ואחרת [_Fit.clipped]. [tight]: בריווח
  /// הצר של [segmentPadding].
  /// נמדד פעם אחת לכל תוויות, רוחב, סגנון, הגדלה והגדרות נגישות של הטקסט:
  /// בנייה חוזרת של בורר שנכנס אינה מודדת שוב.
  _Fit _fitOf(BuildContext context, double segmentWidth, {bool tight = false}) {
    final key = (
      [
        for (final o in options)
          (o.label, o.shortLabel, o.icon != null || o.rtlIcon != null),
      ].join('\u0000'),
      segmentWidth,
      tight,
      showSelectedIcon,
      maxLabelLines,
      MediaQuery.textScalerOf(context),
      _labelStyle(context),
      Directionality.of(context),
      // מה ש-textOverflows לוקח מהסביבה מעבר לסגנון: הגדרות הנגישות של
      // הטקסט והשפה.
      MediaQuery.boldTextOf(context),
      MediaQuery.maybeLetterSpacingOverrideOf(context),
      MediaQuery.maybeWordSpacingOverrideOf(context),
      MediaQuery.maybeLineHeightScaleFactorOverrideOf(context),
      Localizations.maybeLocaleOf(context),
    );
    final cached = _fitCache.remove(key);
    final fit = cached ?? _measureFit(context, segmentWidth, tight: tight);
    _fitCache[key] = fit;
    if (_fitCache.length > 256) _fitCache.remove(_fitCache.keys.first);
    return fit;
  }

  /// גופן שנטען משנה מדידה, ולכן המטמון מתרוקן (כמו ב-newTextOverflowCache).
  static final Map<Object, _Fit> _fitCache = () {
    final cache = <Object, _Fit>{};
    PaintingBinding.instance.systemFonts.addListener(cache.clear);
    return cache;
  }();

  /// מספר המדידות של [_fitOf], לבדיקות.
  @visibleForTesting
  static int debugMeasureCount = 0;

  _Fit _measureFit(
    BuildContext context,
    double segmentWidth, {
    required bool tight,
  }) {
    debugMeasureCount++;
    if (_fullLabelsFit(context, segmentWidth, tight: tight)) return _Fit.full;

    // סימן הבחירה (showSelectedIcon) מוצג גם במקטע צר, במקום האייקון.
    final narrow =
        segmentWidth -
        (showSelectedIcon
            ? _iconSegmentExtra(context) + AppTokens.iconSM
            : segmentPadding(context, tight: tight).horizontal);
    if (options.every(
      (o) => _labelFits(context, o.shortLabel ?? o.label, narrow),
    )) {
      return _Fit.narrow;
    }
    return _Fit.clipped;
  }

  bool _fullLabelsFit(
    BuildContext context,
    double segmentWidth, {
    bool tight = false,
  }) {
    final hasIcons = options.any((o) => o.icon != null || o.rtlIcon != null);
    final labelOnly = segmentPadding(context, tight: tight).horizontal;
    final iconExtra = _iconSegmentExtra(context);
    return options.every((o) {
      final available =
          segmentWidth -
          (hasIcons || showSelectedIcon
              ? iconExtra + _iconWidth(o)
              : labelOnly);
      return _labelFits(context, o.label, available);
    });
  }

  /// האם [label] נכנס ברוחב [available] בלי להיחתך, בסגנון התווית במקטע.
  bool _labelFits(BuildContext context, String label, double available) =>
      !textOverflows(
        context: context,
        text: label,
        // מודדים כמו התווית בלחצן, כולל ריווח נגישות וגופן הפלטפורמה.
        style: (_labelStyle(context) ?? const TextStyle()).copyWith(
          inherit: false,
        ),
        maxLines: maxLabelLines,
        maxWidth: math.max(available, 0),
        textAlign: TextAlign.center,
        // מילה לא נשברת באמצעה בשום בורר, גם בשתי אפשרויות (issue #8493).
        requireIntactWords: maxLabelLines > 1,
      );

  List<ButtonSegment<T>> _segments(
    List<SegmentOption<T>> shown, {
    required bool narrow,
    bool markSelected = false,
  }) {
    final hasIcons =
        !narrow && options.any((o) => o.icon != null || o.rtlIcon != null);
    return shown.map((o) {
      final label = narrow ? o.shortLabel ?? o.label : o.label;
      // טולטיפ שתלוי בפריסה עוטף את התווית, כדי שהלחצן ישמור על המיקוד.
      final Widget labelWidget;
      if (o.tooltip != null || label != o.label) {
        final text = Text(
          label,
          key: o.labelKey,
          maxLines: maxLabelLines,
          textAlign: TextAlign.center,
          overflow: TextOverflow.ellipsis,
        );
        labelWidget = o.tooltip == null
            ? Tooltip(message: o.label, child: text)
            : text;
      } else {
        labelWidget = OverflowTooltipText(
          key: o.labelKey,
          text: label,
          maxLines: maxLabelLines,
          textAlign: TextAlign.center,
          waitDuration: null,
        );
      }
      return ButtonSegment<T>(
        value: o.value,
        label: _markIf(markSelected && o.value == currentValue, labelWidget),
        icon: hasIcons ? _buildOptionIcon(o) : null,
        tooltip: o.tooltip,
      );
    }).toList();
  }

  static Widget _markIf(bool mark, Widget label) =>
      mark ? _SelectedSegmentMarker(child: label) : label;

  Widget _buildOptionIcon(SegmentOption<T> o) {
    if (o.rtlIcon != null) return RtlIcon(o.rtlIcon!, size: AppTokens.iconSM);
    if (o.icon != null) return Icon(o.icon, size: AppTokens.iconSM);
    return const SizedBox(width: _missingIconWidth);
  }

  static ButtonStyle _buttonStyle(
    BuildContext context,
    ColorScheme cs, {
    required bool tight,
    required BorderRadius radius,
  }) => ButtonStyle(
    padding: WidgetStatePropertyAll(segmentPadding(context, tight: tight)),
    foregroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.selected)) {
        return cs.onSecondaryContainer;
      }
      return cs.onSurfaceVariant;
    }),
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.selected)) {
        return cs.secondaryContainer;
      }
      return cs.surface;
    }),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: radius),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        // ברוחב לא חסום (בתוך Row) הבורר ברוחבו הטבעי, ואינו צר.
        if (!constraints.hasBoundedWidth) {
          return _build(context, cs, options, narrow: false, tight: false);
        }
        final segmentWidth = constraints.maxWidth / options.length;
        if (!twoRowsWhenClipped || options.length <= 2) {
          // תווית קצרה מוצגת גם כשהמלאה לא נכנסת במדידה, ולא נחתכת.
          final narrow =
              segmentWidth < narrowBelowSegmentWidth ||
              (options.length == 2 &&
                  options.any((o) => o.shortLabel != null) &&
                  !_fullLabelsFit(context, segmentWidth));
          // כשהתוויות נכנסות, הפריסה בדיוק כמו קודם. מילה לא נשברת ולא
          // נחתכת: אחרת אותו סדר כמו ב-[twoRowsWhenClipped] (#8493).
          final fit = _fitOf(context, segmentWidth);
          if (fit == _Fit.full ||
              (narrow && fit == _Fit.narrow) ||
              _fitOf(context, constraints.maxWidth) == _Fit.clipped) {
            // גם אפשרות בשורה לבדה לא תיכנס: הפריסה של היום, והתווית המלאה
            // בריחוף.
            return _build(context, cs, options, narrow: narrow, tight: false);
          }
        }
        // שורה אחת, ואם צריך בריווח הצר, לפני שתי שורות (PR #8506).
        for (final tight in const [false, true]) {
          final fit = _fitOf(context, segmentWidth, tight: tight);
          if (fit != _Fit.clipped) {
            return _build(
              context,
              cs,
              options,
              narrow: fit == _Fit.narrow,
              tight: tight,
            );
          }
        }
        return _buildRows(context, cs, constraints.maxWidth);
      },
    );
  }

  /// [twoRowsWhenClipped]: שני בוררים זה מעל זה, באותו סגנון, צמודים כפקד
  /// אחד: קו משותף ביניהם ([_JoinedRows]), ועיגול רק בפינות החיצוניות. הנבחר
  /// מסומן בשורה שלו, והשורה השנייה בלי בחירה. החצים עוברים בין המקטעים כמו
  /// בשורה אחת (ובין השורות למעלה ולמטה), ו-Tab בסדר הקריאה.
  /// כשגם שתי שורות אינן מספיקות (וכך תמיד בשתי אפשרויות): אפשרות אחת בכל
  /// שורה, באותה מסגרת.
  Widget _buildRows(
    BuildContext context,
    ColorScheme cs,
    double width,
  ) {
    // הכי הרבה אפשרויות בשורה שבו התוויות נכנסות; אם אין כזה, שתי שורות.
    final twoRows = math.max((options.length + 1) ~/ 2, 1);
    var perRow = twoRows;
    while (perRow > 1 && _fitOf(context, width / perRow) == _Fit.clipped) {
      perRow = (perRow + 1) ~/ 2;
    }
    if (_fitOf(context, width / perRow) == _Fit.clipped) perRow = twoRows;
    if (perRow >= options.length) perRow = 1;
    final rows = [
      for (var i = 0; i < options.length; i += perRow)
        options.sublist(i, math.min(i + perRow, options.length)),
    ];
    // באותה פריסה בכל השורות: אם צריך, גם כאן התוויות הקצרות בלי אייקונים.
    final narrow = _fitOf(context, width / perRow) != _Fit.full;
    final corner = AppTokens.borderRadiusAll.topLeft;
    BorderRadius radiusOf(int i) => BorderRadius.vertical(
      top: i == 0 ? corner : Radius.zero,
      bottom: i == rows.length - 1 ? corner : Radius.zero,
    );
    return FocusTraversalGroup(
      child: _JoinedRows(
        inset: _tapTargetVerticalPadding(context, _style(context, cs)) / 2,
        frontRow: rows.indexWhere((r) => r.any((o) => o.value == currentValue)),
        children: [
          for (var i = 0; i < rows.length; i++)
            _build(
              context,
              cs,
              rows[i],
              narrow: narrow,
              tight: false,
              radius: radiusOf(i),
            ),
        ],
      ),
    );
  }

  Widget _build(
    BuildContext context,
    ColorScheme cs,
    List<SegmentOption<T>> shown, {
    required bool narrow,
    required bool tight,
    BorderRadius radius = AppTokens.borderRadiusAll,
  }) {
    final split = shown.length != options.length;
    // "לבן" בבהיר: המקטע הנבחר מסומן גם בקו דק סביבו (q-white-selected).
    final selectedBorder = AppSurfaces.selectedBorder(context);
    final style = _style(context, cs, tight: tight, radius: radius);
    final button = SegmentedButton<T>(
      segments: _segments(
        shown,
        narrow: narrow,
        markSelected: selectedBorder != null,
      ),
      // בשתי שורות הנבחר נמצא רק באחת מהן, והשנייה בלי בחירה.
      selected: {
        if (!split || shown.any((o) => o.value == currentValue)) currentValue,
      },
      // בשתי שורות השורה בלי הנבחר היא בלי בחירה. בחירה ריקה מגיעה אז רק
      // מלחיצה על הנבחר, והיא לא משנה דבר.
      emptySelectionAllowed: split,
      expandedInsets: expandToFillWidth || split ? EdgeInsets.zero : null,
      onSelectionChanged: (Set<T> selection) {
        if (selection.isNotEmpty) onChanged(selection.first);
      },
      showSelectedIcon: showSelectedIcon,
      selectedIcon: const Icon(
        FluentIcons.checkmark_24_regular,
        size: AppTokens.iconSM,
      ),
      style: style,
    );
    if (selectedBorder == null) return button;
    return _SelectedSegmentFrame(
      color: selectedBorder,
      verticalInset: _tapTargetVerticalPadding(context, style) / 2,
      radius: radius,
      child: button,
    );
  }

  /// הסגנון של בורר אחד: [_buttonStyle] עם הגובה.
  ButtonStyle _style(
    BuildContext context,
    ColorScheme cs, {
    bool tight = false,
    BorderRadius radius = AppTokens.borderRadiusAll,
  }) {
    final style = _buttonStyle(context, cs, tight: tight, radius: radius);
    if (height == null) {
      return style.copyWith(visualDensity: VisualDensity.compact);
    }
    return style.copyWith(
      minimumSize: WidgetStateProperty.all(Size(0, height!)),
      maximumSize: WidgetStateProperty.all(
        Size(double.infinity, maxLabelLines > 1 ? double.infinity : height!),
      ),
    );
  }

  /// הריווח האנכי שה-SegmentedButton מוסיף לאזור המגע (MaterialTapTargetSize
  /// .padded, ברירת המחדל בטלפון ובטאבלט): המקטעים ממלאים אותו, אבל המסגרת
  /// שלו מצוירת בלעדיו. אותו חישוב כמו ב-_SegmentedButtonState.build של
  /// Flutter. במחשב (shrinkWrap) הוא 0.
  static double _tapTargetVerticalPadding(
    BuildContext context,
    ButtonStyle style,
  ) {
    final theme = Theme.of(context);
    final themeStyle = theme.segmentedButtonTheme.style;
    final tapTarget =
        style.tapTargetSize ??
        themeStyle?.tapTargetSize ??
        theme.materialTapTargetSize;
    if (tapTarget == MaterialTapTargetSize.shrinkWrap) return 0;
    final dy =
        (style.visualDensity ??
                themeStyle?.visualDensity ??
                theme.visualDensity)
            .baseSizeAdjustment
            .dy;
    final padding =
        (style.padding ?? themeStyle?.padding)?.resolve(const {}) ??
        EdgeInsets.zero;
    final fontSize =
        (style.textStyle ?? themeStyle?.textStyle)
            ?.resolve(const {})
            ?.fontSize ??
        theme.textTheme.labelLarge?.fontSize ??
        20;
    final buttonHeight = math.max(
      fontSize + padding.vertical + dy * 2,
      40 + dy,
    );
    return math.max(0, kMinInteractiveDimension + dy - buttonHeight);
  }
}

/// מסמן את התווית של המקטע הנבחר, כדי ש-[_SelectedSegmentFrame] ימצא אותו.
class _SelectedSegmentMarker extends SingleChildRenderObjectWidget {
  const _SelectedSegmentMarker({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSelectedSegmentMarker();
}

class _RenderSelectedSegmentMarker extends RenderProxyBox {}

/// קו דק סביב המקטע הנבחר, מעל המסגרת והמפרידים של SegmentedButton (שאינו
/// מצייר מסגרת למקטע בודד). המקטע הוא ה-Material של הלחצן שמכיל את התווית
/// המסומנת. הקו העליון והתחתון הם המסגרת המעוגלת של הבורר כולו, חתוכה
/// לרוחב המקטע, ולכן במקטע שבקצה הפינות מעוגלות כמו הבורר. הצדדים הפנימיים
/// על קו המפריד. [verticalInset]: ריווח אזור המגע מעל המסגרת ומתחתיה, שהמקטע
/// ממלא והמסגרת לא. [radius]: העיגול של מסגרת הבורר.
class _SelectedSegmentFrame extends SingleChildRenderObjectWidget {
  const _SelectedSegmentFrame({
    required this.color,
    required this.verticalInset,
    required this.radius,
    required super.child,
  });

  final Color color;
  final double verticalInset;
  final BorderRadius radius;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSelectedSegmentFrame(color, verticalInset, radius);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSelectedSegmentFrame renderObject,
  ) {
    renderObject
      ..color = color
      ..verticalInset = verticalInset
      ..radius = radius;
  }
}

class _RenderSelectedSegmentFrame extends RenderProxyBox {
  _RenderSelectedSegmentFrame(this._color, this._verticalInset, this._radius);

  BorderRadius _radius;
  set radius(BorderRadius value) {
    if (value == _radius) return;
    _radius = value;
    markNeedsPaint();
  }

  Color _color;
  set color(Color value) {
    if (value == _color) return;
    _color = value;
    markNeedsPaint();
  }

  double _verticalInset;
  set verticalInset(double value) {
    if (value == _verticalInset) return;
    _verticalInset = value;
    markNeedsPaint();
  }

  RenderObject? _findMarker(RenderObject node) {
    if (node is _RenderSelectedSegmentMarker) return node;
    RenderObject? found;
    node.visitChildren((c) => found ??= _findMarker(c));
    return found;
  }

  /// המלבן של המקטע הנבחר, בקואורדינטות של הבורר.
  Rect? _segmentRect() {
    final marker = child == null ? null : _findMarker(child!);
    RenderObject? node = marker?.parent;
    while (node != null && node != this && node is! RenderPhysicalShape) {
      node = node.parent;
    }
    if (node is! RenderPhysicalShape || !node.hasSize) return null;
    return MatrixUtils.transformRect(
      node.getTransformTo(this),
      Offset.zero & node.size,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    final seg = _segmentRect();
    if (seg == null) return;
    const w = AppTokens.borderThin;
    final r = Rect.fromLTRB(
      seg.left,
      seg.top + _verticalInset,
      seg.right,
      seg.bottom - _verticalInset,
    ).shift(offset);
    final control = Rect.fromLTRB(
      offset.dx,
      r.top,
      offset.dx + size.width,
      r.bottom,
    );
    final paint = Paint()
      ..color = _color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w;
    final atLeft = r.left <= control.left + w;
    final atRight = r.right >= control.right - w;
    final canvas = context.canvas
      ..save()
      ..clipRect(
        Rect.fromLTRB(
          atLeft ? control.left : r.left - w / 2,
          control.top,
          atRight ? control.right : r.right + w / 2,
          control.bottom,
        ),
      )
      ..drawRRect(
        _radius.toRRect(control.deflate(w / 2)),
        paint,
      );
    if (!atLeft) {
      canvas.drawLine(Offset(r.left, r.top), Offset(r.left, r.bottom), paint);
    }
    if (!atRight) {
      canvas.drawLine(Offset(r.right, r.top), Offset(r.right, r.bottom), paint);
    }
    canvas.restore();
  }
}

/// שתי שורות של [AppSegmentedControl.twoRowsWhenClipped] כפקד אחד: השנייה
/// עולה על הראשונה כך שהמסגרות נוגעות בקו אחד. [inset]: ריווח אזור המגע מעל
/// כל מסגרת ומתחתיה (ראו [AppSegmentedControl._tapTargetVerticalPadding]).
/// לחיצה הולכת לשורה שבצד שלה של הקו המשותף. [frontRow] מצוירת אחרונה, כדי
/// שהקו של הנבחר לא יוסתר בקו של השורה השנייה.
class _JoinedRows extends MultiChildRenderObjectWidget {
  const _JoinedRows({
    required this.inset,
    required this.frontRow,
    required super.children,
  });

  final double inset;
  final int frontRow;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderJoinedRows(inset, frontRow);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderJoinedRows renderObject,
  ) {
    renderObject
      ..inset = inset
      ..frontRow = frontRow;
  }
}

class _RenderJoinedRows extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, MultiChildLayoutParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, MultiChildLayoutParentData> {
  _RenderJoinedRows(this._inset, this._frontRow);

  double _inset;
  set inset(double value) {
    if (value == _inset) return;
    _inset = value;
    markNeedsLayout();
  }

  int _frontRow;
  set frontRow(int value) {
    if (value == _frontRow) return;
    _frontRow = value;
    markNeedsPaint();
  }

  /// כמה השורה הבאה עולה: ריווח המגע מתחת למסגרת ומעליה, ועובי הקו.
  double get _overlap => 2 * _inset + AppTokens.borderThin;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! MultiChildLayoutParentData) {
      child.parentData = MultiChildLayoutParentData();
    }
  }

  Size _layout(BoxConstraints constraints, {required bool dry}) {
    final rowConstraints = BoxConstraints.tightFor(width: constraints.maxWidth);
    var y = 0.0;
    var child = firstChild;
    while (child != null) {
      final data = child.parentData! as MultiChildLayoutParentData;
      if (child != firstChild) y -= _overlap;
      final Size size;
      if (dry) {
        size = child.getDryLayout(rowConstraints);
      } else {
        child.layout(rowConstraints, parentUsesSize: true);
        size = child.size;
        data.offset = Offset(0, y);
      }
      y += size.height;
      child = data.nextSibling;
    }
    return constraints.constrain(Size(constraints.maxWidth, y));
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _layout(constraints, dry: true);

  @override
  void performLayout() => size = _layout(constraints, dry: false);

  @override
  void paint(PaintingContext context, Offset offset) {
    final rows = getChildrenAsList();
    final front = _frontRow.clamp(0, rows.length - 1);
    for (var i = 0; i < rows.length; i++) {
      if (i != front) _paintRow(context, offset, rows[i]);
    }
    if (rows.isNotEmpty) _paintRow(context, offset, rows[front]);
  }

  static void _paintRow(PaintingContext context, Offset offset, RenderBox row) {
    final data = row.parentData! as MultiChildLayoutParentData;
    context.paintChild(row, offset + data.offset);
  }

  /// גבול המגע והסמנטיקה נמצא במרכז הקו המשותף בין השורות.
  double _boundaryBefore(RenderBox row) {
    final data = row.parentData! as MultiChildLayoutParentData;
    return data.offset.dy + _overlap / 2;
  }

  @override
  Rect? describeSemanticsClip(RenderObject? child) {
    if (child is! RenderBox) return null;
    final data = child.parentData! as MultiChildLayoutParentData;
    final next = data.nextSibling;
    return Rect.fromLTRB(
      0,
      child == firstChild ? 0 : _boundaryBefore(child),
      size.width,
      next == null ? size.height : _boundaryBefore(next),
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    var child = firstChild;
    while (child != null) {
      final data = child.parentData! as MultiChildLayoutParentData;
      final next = data.nextSibling;
      if (next == null || position.dy < _boundaryBefore(next)) {
        return result.addWithPaintOffset(
          offset: data.offset,
          position: position,
          hitTest: (result, transformed) =>
              child!.hitTest(result, position: transformed),
        );
      }
      child = next;
    }
    return false;
  }
}
