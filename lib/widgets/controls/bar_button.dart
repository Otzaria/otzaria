// lib/widgets/controls/bar_button.dart
// כפתורי סרגל (BarButton) — פריטים בסגנון M3 המשמשים ב-AppTopBar בכל האפליקציה.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/contained_tooltip.dart';
import 'package:otzaria/widgets/controls/shortcut_tooltip.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';

enum _Variant { icon, text }

/// כפתור סרגל בסגנון M3. השתמש בבנאים הממוינים:
/// - [BarButton.icon] — כפתור אייקון (עם [label] אופציונלי) ומצב נבחר [selected].
/// - [BarButton.text] — כפתור טקסט ghost בצבע מושתק המתאים לאייקונים הלא-נבחרים.
class BarButton extends StatelessWidget {
  static const double compactIconButtonSize = 36.0;
  static const double regularIconButtonSize = 40.0;
  static const double outerHorizontalPadding = 2.0;

  /// רוחב כפתור אייקון בסרגל. [touch] — שטח המגע של ערכת הנושא 48
  /// ([isTouch]), והכפתור תופס אותו גם כשהעיגול נשאר 40 או 36.
  static double toolbarWidth(bool compact, {bool touch = false}) =>
      math.max(
        compact ? compactIconButtonSize : regularIconButtonSize,
        touch ? kMinInteractiveDimension : 0.0,
      ) +
      outerHorizontalPadding * 2;

  /// רוחב כפתור עם אייקון בגודל ברירת המחדל ו־[label] בשורה אחת, כולל
  /// הריווח החיצוני. מצב נבחר מודגש ולכן דורש רוחב מתאים בסרגל (#7967).
  static double labeledToolbarWidth(
    BuildContext context,
    String label, {
    required bool compact,
    bool selected = false,
  }) {
    final scaler = MediaQuery.textScalerOf(context);
    // Text מחיל העדפות נגישות גם מעל הסגנון של AnimatedDefaultTextStyle.
    final style =
        _labelStyle(
          compact,
          selected || MediaQuery.boldTextOf(context),
        ).copyWith(
          letterSpacing: MediaQuery.maybeLetterSpacingOverrideOf(context),
          wordSpacing: MediaQuery.maybeWordSpacingOverrideOf(context),
        );
    final labelWidth = TextPainter.computeWidth(
      text: TextSpan(
        text: label,
        style: style,
      ),
      textDirection: Directionality.of(context),
      textScaler: scaler,
      locale: Localizations.maybeLocaleOf(context),
      maxLines: 1,
    );
    // הריווח שבין האייקון לתווית ב-FilledButton.icon.
    final scale = (scaler.scale(14.0) / 14.0).clamp(1.0, 2.0) - 1.0;
    final gap = 8.0 + (4.0 - 8.0) * scale;
    return _labelHorizontalPadding(compact) +
        _defaultIconSize +
        gap +
        labelWidth.ceilToDouble() +
        outerHorizontalPadding * 2;
  }

  static const double _defaultIconSize = 20;

  static double _labelFontSize(bool compact) => compact ? 12 : 14;

  /// הריפוד האופקי של כפתור עם תווית, משני הצדדים — כמו `padding` בבנייה
  /// (bar_button_labeled_width_test מוודא שהם לא נפרדים).
  static double _labelHorizontalPadding(bool compact) =>
      (compact ? 10.0 : 14.0) * 2;

  static TextStyle _labelStyle(bool compact, bool selected) => TextStyle(
    fontSize: _labelFontSize(compact),
    fontWeight: selected ? FontWeight.bold : FontWeight.normal,
  );

  /// האם ערכת הנושא במגע: כפתורי אייקון תופסים 48 (שאלה פתוחה 1).
  static bool isTouch(BuildContext context) =>
      Theme.of(context).materialTapTargetSize == MaterialTapTargetSize.padded;

  final _Variant _variant;

  // null → הכפתור מוצג מושבת (עמעום ולחיצה מנוטרלת).
  final VoidCallback? onPressed;

  // ── icon ──
  final String tooltip;

  /// קיצור המקשים לתצוגה, בשורה שמתחת ל-[tooltip] ([ShortcutTooltip]).
  /// null = אין, וריק = אין כרגע ([ShortcutTooltip.wrapButton]).
  final String? shortcut;
  final IconData? icon;
  final Widget? iconWidget;
  final bool selected;
  final String? label;
  final bool compact;
  final bool flipInRtl;

  /// גודל האייקון, כשברירת המחדל של הסרגל (20) אינה מתאימה לו. אייקוני
  /// אוצריא אינם ממלאים כולם את הקנבס באותה מידה, ואחדים מהם נקראים קטן
  /// מאייקון פלואנט באותו גודל נומינלי.
  final double? iconSize;

  // ── text ──
  final String text;
  final bool isLoading;
  final FocusNode? focusNode;

  /// מספר שורות מרבי לטקסט של [BarButton.text], ומעבר לו שלוש נקודות.
  final int? maxLines;

  const BarButton.icon({
    super.key,
    required this.tooltip,
    this.shortcut,
    required IconData this.icon,
    this.iconWidget,
    this.iconSize,
    required this.onPressed,
    this.selected = false,
    this.label,
    this.compact = false,
    this.flipInRtl = false,
  }) : _variant = _Variant.icon,
       text = '',
       focusNode = null,
       isLoading = false,
       maxLines = null;

  const BarButton.text({
    super.key,
    required this.text,
    this.icon,
    required this.onPressed,
    this.isLoading = false,
    this.focusNode,
    this.tooltip = '',
    this.maxLines,
  }) : _variant = _Variant.text,
       shortcut = null,
       iconWidget = null,
       iconSize = null,
       selected = false,
       label = null,
       compact = false,
       flipInRtl = false;

  @override
  Widget build(BuildContext context) => switch (_variant) {
    _Variant.icon => _buildIcon(context),
    _Variant.text => _buildText(context),
  };

  // ── text ────────────────────────────────────────────────────────────────

  Widget _buildText(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    // מיזוג עם סגנון התמה (ולא החלפתו) — שומר על roundedShape וה-overlay
    // ומחליף רק את צבע הטקסט/אייקון לגוון המושתק של הסרגל.
    final mergedStyle = (theme.textButtonTheme.style ?? const ButtonStyle())
        .copyWith(
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? theme.disabledColor
                : cs.onSurfaceVariant,
          ),
        );
    return TextButtonTheme(
      data: TextButtonThemeData(style: mergedStyle),
      child: ActionButton.ghost(
        text: text,
        icon: icon,
        focusNode: focusNode,
        onPressed: onPressed,
        isLoading: isLoading,
        tooltip: tooltip.isEmpty ? null : tooltip,
        maxLines: maxLines,
      ),
    );
  }

  // ── icon ────────────────────────────────────────────────────────────────

  Widget _buildIcon(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final bool disabled = onPressed == null;

    final Color bg = selected && !disabled
        ? AppSurfaces.barButtonSelected(cs)
        : Colors.transparent;
    final Color fg = disabled
        ? theme.disabledColor
        : (selected ? cs.onSecondaryContainer : cs.onSurfaceVariant);

    final double iconSize = this.iconSize ?? _defaultIconSize;
    final double minSize = compact
        ? compactIconButtonSize
        : regularIconButtonSize;
    final EdgeInsets padding = compact
        ? const EdgeInsets.symmetric(horizontal: 10.0, vertical: 8.0)
        : const EdgeInsets.symmetric(horizontal: 14.0, vertical: 8.0);

    // IconTheme מאפשר לwidgets מורכבים (RotatedBox, Transform) לרשת את הצבע אוטומטית.
    final Widget iconEl = iconWidget != null
        ? IconTheme(
            data: IconThemeData(color: fg, size: iconSize),
            child: iconWidget!,
          )
        : flipInRtl
        ? RtlIcon(icon!, size: iconSize, color: fg)
        : Icon(icon!, size: iconSize, color: fg);

    Widget button;
    if (label != null) {
      button = FilledButton.icon(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: Colors.transparent,
          foregroundColor: fg,
          padding: padding,
          shape: AppTokens.roundedShape,
          minimumSize: compact ? const Size(0, 36) : const Size(0, 40),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        icon: iconEl,
        label: AnimatedDefaultTextStyle(
          duration: AppMotion.duration(context, AppTokens.animFast),
          style: _labelStyle(compact, selected).copyWith(color: fg),
          child: Text(label!),
        ),
      );
      // ל-FilledButton.icon אין פרמטר tooltip. טולטיפ שחוזר על התווית
      // הגלויה מיותר, ומוצג רק כשהוא מוסיף עליה (הסבר, קיצור מקשים).
      if (shortcut == null && !tooltipRepeatsLabel(tooltip, label)) {
        button = ContainedTooltip(message: tooltip, child: button);
      }
    } else {
      button = IconButton(
        onPressed: onPressed,
        icon: iconEl,
        tooltip: ShortcutTooltip.buttonTooltip(tooltip, shortcut),
        padding: const EdgeInsets.all(8.0),
        constraints: BoxConstraints(minWidth: minSize, minHeight: minSize),
        // הרקע של מצב נבחר על הכפתור עצמו: במגע הוא נשאר 40 בתוך שטח המגע 48.
        style: IconButton.styleFrom(
          backgroundColor: bg,
          animationDuration: AppMotion.duration(context, AppTokens.animFast),
          foregroundColor: fg,
          shape: AppTokens.roundedShape,
          // שטח המגע של ערכת הנושא: 48 במגע, צמוד במחשב (שאלה פתוחה 1).
        ),
      );
    }
    button = ShortcutTooltip.wrapButton(
      label: tooltip,
      shortcut: shortcut,
      button: button,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: outerHorizontalPadding,
      ),
      child: AnimatedContainer(
        duration: AppMotion.duration(context, AppTokens.animFast),
        curve: Curves.easeInOut,
        decoration: BoxDecoration(
          color: label != null ? bg : Colors.transparent,
          borderRadius: AppTokens.borderRadiusAll,
        ),
        child: button,
      ),
    );
  }
}
