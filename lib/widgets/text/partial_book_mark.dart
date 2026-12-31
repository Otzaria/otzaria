import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/theme/theme_exports.dart';

/// דף שרק חלקו מלא, ליד שם של ספר שיש בו רק חלק מהסימנים שבמקור. סימון ולא כפתור:
/// לחיצה עליו מגיעה לשורה שמתחתיו.
///
/// ב-[Row] ליד השם מיישרים אותו לפי קו הבסיס; באמצע טקסט משתמשים ב-[inline].
class PartialBookMark extends StatelessWidget {
  const PartialBookMark({
    super.key,
    required this.style,
    this.isBeforeName = false,
  });

  /// הסגנון של השם שהסימון לידו.
  final TextStyle? style;

  /// הרווח בין הסימון לשם הוא בצד של השם.
  final bool isBeforeName;

  static const IconData icon = FluentIcons.document_split_hint_24_filled;

  static const double _size = AppTokens.iconXS;
  static const double _gap = AppTokens.spaceXS;

  /// מרכז האותיות העבריות מעל קו הבסיס, ביחס לגודל הגופן. מרכז השורה גבוה
  /// ממנו, כי הוא כולל את המקום לאותיות גבוהות.
  static const double _letterCenter = 0.3;

  static double _fontSize(BuildContext context, TextStyle? style) =>
      DefaultTextStyle.of(context).style.merge(style).fontSize ??
      kDefaultFontSize;

  /// קו הבסיס של הסימון, מראש האייקון: כך מרכזו יושב על מרכז האותיות.
  static double _baseline(double fontSize) =>
      _size / 2 + _letterCenter * fontSize;

  /// המקום שהסימון תופס, כולל הרווח ובהגדלת הטקסט הנוכחית.
  static PlaceholderDimensions dimensionsOf(
    BuildContext context,
    TextStyle? style,
  ) {
    final fontSize = _fontSize(context, style);
    final scale = MediaQuery.textScalerOf(context).scale(fontSize) / fontSize;
    return PlaceholderDimensions(
      size: const Size(_size + _gap, _size) * scale,
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      baselineOffset: _baseline(fontSize) * scale,
    );
  }

  /// הסימון בתוך [Text.rich], אחרי שם בסגנון [style].
  static InlineSpan inline(BuildContext context, TextStyle? style) =>
      _span(context, style, withTooltip: true);

  static WidgetSpan _span(
    BuildContext context,
    TextStyle? style, {
    bool withTooltip = false,
    bool isBeforeName = false,
  }) {
    final label = context.settingsText('ספר חלקי');
    final mark = Icon(
      icon,
      size: _size,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      semanticLabel: label,
    );
    return WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      style: style,
      child: _WithBaseline(
        baseline: _baseline(_fontSize(context, style)),
        child: Padding(
          padding: isBeforeName
              ? const EdgeInsetsDirectional.only(end: _gap)
              : const EdgeInsetsDirectional.only(start: _gap),
          child: withTooltip ? _tooltip(label, mark) : mark,
        ),
      ),
    );
  }

  static Widget _tooltip(String label, Widget child) => Tooltip(
    message: label,
    // קורא מסך שומע את התווית של האייקון.
    excludeFromSemantics: true,
    child: child,
  );

  @override
  Widget build(BuildContext context) => _tooltip(
    context.settingsText('ספר חלקי'),
    Text.rich(
      TextSpan(
        children: [
          // נותן לשורה את הגובה ואת קו הבסיס של השם.
          const TextSpan(text: '\u200B', semanticsLabel: ''),
          _span(context, style, isBeforeName: isBeforeName),
        ],
      ),
      style: style,
      maxLines: 1,
      softWrap: false,
    ),
  );
}

/// נותן לאייקון קו בסיס, שאין לו משלו.
class _WithBaseline extends SingleChildRenderObjectWidget {
  const _WithBaseline({required this.baseline, required super.child});

  final double baseline;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderWithBaseline(baseline);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderWithBaseline).baseline = baseline;
}

class _RenderWithBaseline extends RenderProxyBox {
  _RenderWithBaseline(this._baseline);

  double _baseline;
  set baseline(double value) {
    if (_baseline == value) return;
    _baseline = value;
    markNeedsLayout();
  }

  @override
  double computeDistanceToActualBaseline(TextBaseline baseline) => _baseline;

  @override
  double computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) => _baseline;
}
