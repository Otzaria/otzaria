import 'dart:math' show max, min;

import 'package:otzaria/utils/file/file_picker_dialog_options.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/settings/search/settings_anchor.dart';
import 'package:otzaria/settings/widgets/emphasized_settings_text.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';

// ── SettingsCard ──────────────────────────────────────────────────────────────

/// כרטיס הגדרות מעוצב בסגנון Material 3 / Google Account.
///
/// [cardId] — כשנתון, הכרטיס משמש גם כאנכור חיפוש: נרשם ב-registry, נגלל
/// אליו ומבהב בעת ניווט מתוצאת חיפוש (ראה [SettingsAnchor]).
class SettingsCard extends StatelessWidget {
  final dynamic title; // String או Widget
  final String? subtitle;
  final String? subtitleEmphasis;
  final List<Widget> children;
  final String? cardId;

  const SettingsCard({
    super.key,
    this.title,
    this.subtitle,
    this.subtitleEmphasis,
    required this.children,
    this.cardId,
  });

  // כשאין title (null או מחרוזת ריקה) הכותרת מוגדרת בתוך children — בלי כותרת חיצונית.
  bool get _hasTitle =>
      title != null && !(title is String && (title as String).isEmpty);

  /// סגנון כותרת הכרטיס ([AppSectionLabel]), גם לשורות שרוצות להיראות ככותרת.
  static TextStyle? titleStyleOf(BuildContext context) =>
      AppSectionLabel.styleOf(context);

  @override
  Widget build(BuildContext context) {
    final card = _buildCard(context);
    if (cardId != null) return SettingsAnchor(cardId: cardId!, child: card);
    return card;
  }

  /// במצומצם השורות שבכרטיס נמוכות יותר: ריפוד 12 בצדדים, ושורה של 40
  /// בדסקטופ (ריפוד 4 מעל ומתחת) ו-48 במגע (§2.5.6). ברגיל — בלי שינוי.
  static Widget compactRows(BuildContext context, Widget child) {
    // העטיפה קיימת גם ברגיל (בלי ערכים, ולכן בלי שינוי): עץ שמשתנה עם הצפיפות
    // היה בונה מחדש את שורות הכרטיס ומאבד פוקוס, טקסט שהוקלד ו-State.
    final compact = AppDensity.of(context).isCompact;
    final touch = AppDensity.minTapTarget(context) > 40;
    return ListTileTheme.merge(
      contentPadding: compact
          ? const EdgeInsetsDirectional.symmetric(
              horizontal: AppTokens.spaceSMD,
            )
          : null,
      horizontalTitleGap: compact ? AppTokens.spaceSMD : null,
      // במגע הריפוד נשאר, כדי ששורה עם תת-כותרת לא תרד מתחת ל-48.
      minVerticalPadding: compact && !touch ? AppTokens.spaceXS : null,
      visualDensity: compact
          ? VisualDensity(
              horizontal: Theme.of(context).visualDensity.horizontal,
              vertical: touch ? -2 : -4,
            )
          : null,
      child: child,
    );
  }

  Widget _buildCard(BuildContext context) {
    final theme = Theme.of(context);
    final density = AppDensity.of(context);
    final section = compactRows(context, AppCard.section(children: children));

    if (!_hasTitle) return section;

    final titleStyle = titleStyleOf(context);

    // הכותרת מיושרת לטקסט שבשורות (listRowPadding).
    final header = Container(
      width: double.infinity,
      padding: EdgeInsetsDirectional.only(
        start: density.listRowPadding.left,
        end: density.listRowPadding.right,
        top: density.sectionGap,
        bottom: density.titleContentGap,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title is String
              ? AppSectionLabel(title as String)
              : DefaultTextStyle(
                  style: titleStyle ?? const TextStyle(),
                  child: title as Widget,
                ),
          if (subtitle != null) ...[
            SizedBox(height: density.spacing(AppTokens.spaceXS)),
            subtitleEmphasis == null
                ? Text(
                    subtitle!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  )
                : Text.rich(
                    emphasizedSettingsText(subtitle!, subtitleEmphasis!),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
          ],
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        header,
        section,
      ],
    );
  }
}

// ── Helpers לטיפוגרפיה אחידה ──────────────────────────────────────────────────

/// כותרת שורת הגדרה: שורה אחת כרגיל; עד שתי שורות רק בחלון צר או בטקסט
/// מוגדל, כדי שלא תיקטע ב"..." אחרי מילה אחת.
Widget _settingTitle(String text, {bool narrowHost = false}) =>
    _SettingTitle(text, narrowHost: narrowHost);

class _SettingTitle extends StatelessWidget {
  const _SettingTitle(this.text, {this.narrowHost = false});

  final String text;

  /// השורה צרה גם בחלון רחב (למשל בחלונית צדדית), ולכן מותרות עד שלוש
  /// שורות — ברוחב המינימלי של חלונית צפה שתיים לא מספיקות.
  final bool narrowHost;

  /// מתחת לרוחב הזה (חלון צר) מותר לכותרת לעבור לשתי שורות.
  static const double _narrowWidth = 600;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final scaled = media.textScaler.scale(14) / 14 > 1.05;
    final twoLines = media.size.width < _narrowWidth || scaled;
    return Text(
      text,
      style: AppTextStyles.settingTitle,
      maxLines: narrowHost ? 3 : (twoLines ? 2 : 1),
      overflow: TextOverflow.ellipsis,
    );
  }
}

Widget _settingSubtitle(
  String text, {
  String? emphasis,
  Color? color,
  bool ltr = false,
}) {
  final style = color != null
      ? AppTextStyles.settingSubtitle.copyWith(color: color)
      : AppTextStyles.settingSubtitle;
  final direction = ltr ? TextDirection.ltr : null;
  final align = ltr ? TextAlign.end : null;
  return emphasis == null
      ? Text(text, style: style, textDirection: direction, textAlign: align)
      : Text.rich(
          emphasizedSettingsText(text, emphasis),
          style: style,
          textDirection: direction,
          textAlign: align,
        );
}

Widget? _buildSettingIcon(IconData? icon, IconData? rtlIcon, Color? iconColor) {
  if (rtlIcon != null) return RtlIcon(rtlIcon, color: iconColor);
  if (icon != null) return Icon(icon, color: iconColor);
  return null;
}

/// תת-כותרת האפשרות הנבחרת מתוך [options] — משמש את [SettingsDropdownTile] ואת
/// [SettingsSegmentedTile] כדי לא לחייב כל call site לבנות מיפוי value→subtitle.
/// [explicitSubtitle], אם סופק, גובר על תת-הכותרת של האפשרות.
String? _selectedOptionSubtitle<TOption, TValue>({
  required String? explicitSubtitle,
  required TValue value,
  required List<TOption> options,
  required TValue Function(TOption option) valueOf,
  required String? Function(TOption option) subtitleOf,
}) {
  if (explicitSubtitle != null) return explicitSubtitle;
  for (final option in options) {
    if (valueOf(option) == value) return subtitleOf(option);
  }
  return null;
}

// ── Segmented width calculation ────────────────────────────────────────────────
// חישוב רוחב מדויק לפקד ה-Segmented לפי מספר האפשרויות ואורך הטקסט.
// מחושב בנפרד ולא בתוך הwidget כדי שאפשר לקרוא לו גם מ-build() ב-LayoutBuilder.

const _kSegBaseNoIcon = 60.0;
const _kSegBaseWithIcon = 80.0;
const _kSegCharWidth = 8.0;
const _kSegGroupPadding = 24.0;
const _kSegMinWidth = 180.0;
const _kSegMaxWidth = 440.0;

double _segGroupWidth(List<SegmentOption<dynamic>> options) {
  final hasIcons = options.any((o) => o.icon != null || o.rtlIcon != null);
  final maxLen = options
      .map((o) => o.label.length)
      .reduce((a, b) => a > b ? a : b);
  final btnW =
      (hasIcons ? _kSegBaseWithIcon : _kSegBaseNoIcon) +
      maxLen * _kSegCharWidth;
  return (btnW * options.length + _kSegGroupPadding).clamp(
    _kSegMinWidth,
    _kSegMaxWidth,
  );
}

/// Space a segment takes besides its label: the button padding on both
/// sides and the borders.
const _kSegLabelInset = 26.0;

/// An option icon and the gap after it.
const _kSegIconInset = 26.0;

/// [_segGroupWidth], ובמצומצם בחלון צר ([AppDensity.widthScaleOf]) הרוחב
/// שהתוויות צריכות בפועל, במקום ההערכה הנדיבה לפי מספר האותיות.
double _segGroupWidthFor(
  BuildContext context,
  List<SegmentOption<dynamic>> options,
  TextStyle labelStyle,
) {
  final regular = _segGroupWidth(options);
  if (AppDensity.widthScaleOf(context) == 1) return regular;
  final hasIcons = options.any((o) => o.icon != null || o.rtlIcon != null);
  var widest = 0.0;
  for (final option in options) {
    final painter = TextPainter(
      text: TextSpan(text: option.label, style: labelStyle),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    widest = max(widest, painter.width.ceilToDouble());
    painter.dispose();
  }
  final needed =
      (widest + _kSegLabelInset + (hasIcons ? _kSegIconInset : 0)) *
      options.length;
  final floor = AppDensity.widthOf(context, _kSegMinWidth);
  return needed.clamp(min(floor, regular), regular);
}

/// Whether a label would wrap inside its segment when the group is
/// [groupWidth] wide. A wrapped label makes the control taller than a
/// ListTile row, which does not grow with its trailing (issue #1920).
bool _segLabelsWrap(
  List<SegmentOption<dynamic>> options,
  double groupWidth,
  TextStyle labelStyle,
  TextDirection textDirection,
  TextScaler textScaler,
) {
  final hasIcons = options.any((o) => o.icon != null || o.rtlIcon != null);
  final labelWidth =
      groupWidth / options.length -
      _kSegLabelInset -
      (hasIcons ? _kSegIconInset : 0);
  for (final option in options) {
    final painter = TextPainter(
      text: TextSpan(text: option.label, style: labelStyle),
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: 1,
    )..layout(maxWidth: labelWidth);
    final wraps = painter.didExceedMaxLines;
    painter.dispose();
    if (wraps) return true;
  }
  return false;
}

// ── SettingsActionTile ────────────────────────────────────────────────────────

/// עיגול בחירה (radio) לא-אינטראקטיבי — הבחירה מתבצעת בהקשה על השורה כולה.
class _RadioIndicator extends StatelessWidget {
  final bool selected;

  const _RadioIndicator({required this.selected});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = selected ? cs.primary : cs.onSurfaceVariant;
    // תופס בדיוק את שטח אייקון רגיל (24) — כדי שהיישור והמרווח יהיו זהים
    // לשורות עם אייקון, בלי מרווח כפול.
    return SizedBox(
      width: 24,
      height: 24,
      child: Center(
        child: Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: color, width: 2),
          ),
          child: selected
              ? Center(
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: color,
                    ),
                  ),
                )
              : null,
        ),
      ),
    );
  }
}

/// שורת הגדרה רספונסיבית — מקור האמת לפריסה, מרווחים וסגנון כל שורות ההגדרות.
///
/// ### בנאים בסיסיים
/// • `SettingsActionTile(title: widget, ...)` — title גולמי כ-Widget.
/// • `SettingsActionTile.text(title: 'כותרת', ...)` — title ו-subtitle כ-String.
/// • `SettingsActionTile.path(title: '...', path: '...', ...)` — path עם BiDi.
///
/// ### factory methods (נראים כבנאים ב-call site)
/// • `SettingsSwitchTile(...)` — שורה עם [Switch], focus וניהול keyboard.
/// • `SettingsDropdownTile(...)` — שורה עם [AppDropdownField].
/// • `SettingsSegmentedTile(...)` — שורה עם [AppSegmentedControl].
///
/// ### אייקונים
/// • [icon] — אייקון סטטי ([Icon]), לא מתהפך ב-RTL.
/// • [rtlIcon] — אייקון כיווני ([RtlIcon]), מתהפך ב-RTL.
/// • [iconColor] — צבע אופציונלי לאייקון (לאייקונים דינמיים כמו shield_lock).
///
/// ### פריסה
/// - מסך רחב (>=[LayoutBreakpoints.compact]): [ListTile] עם trailing.
/// - מסך צר: כותרת+תת-כותרת למעלה, actions למטה.
class SettingsActionTile extends StatelessWidget {
  final IconData? icon;
  final IconData? rtlIcon;
  final Color? iconColor;
  final Widget title;
  final Widget? subtitle;
  final List<Widget> actions;
  // ווידג'ט שנשאר צמוד לטקסט תמיד (לדוגמה: צ'בֺרן של ExpandableSettingsTile) —
  // בניגוד ל-actions, לא גולש מתחת לטקסט ב-layout האנכי.
  final Widget? pinnedTrailing;
  final VoidCallback? onTap;
  final FocusNode? focusNode;
  final bool enabled;
  // כשהtitle גולש לשורה נוספת, actions יגלשו אוטומטית מתחת לטקסט ולא ידחסו אותו
  final bool responsiveActions;
  // ווידג'ט leading מותאם (למשל רדיו) שגובר על האייקון.
  final Widget? leading;
  // כשהרוחב קטן מזה, ה-actions יורדים מתחת לטקסט. לשורות שהכותרת שלהן
  // ווידג'ט מורכב, שאין לו טקסט גולמי לבדיקת גלישה.
  final double? columnBelowWidth;
  // תמיד כותרת למעלה ו-actions מתחתיה, בכל רוחב. לשורות בחלונית צדדית שניתנת
  // להרחבה, שבה הכפתור לא צריך לקפוץ לצד הטקסט כשמרחיבים אותה.
  final bool stacked;

  /// בפריסה האנכית: הפעולות מתחת לטקסט, בהזחה שלו, ולא מתחת לאייקון.
  final bool actionsUnderText;

  /// false בשורת מתג או רדיו: המנוע של Windows מקריא צומת עם isButton
  /// כ"לחצן" בלי מצב מופעל/מסומן, גם כשהמצב באותו צומת.
  final bool tapIsButton;

  // טקסט גולמי לבדיקת גלישה עם TextPainter — מאוכלס רק ב-.text() ו-.path()
  final String? _rawTitle;
  // תת-כותרת גולמית, לאותה בדיקה — מאוכלסת רק ב-.text().
  final String? _rawSubtitle;

  const SettingsActionTile({
    super.key,
    this.icon,
    this.rtlIcon,
    this.iconColor,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.pinnedTrailing,
    this.onTap,
    this.focusNode,
    this.enabled = true,
    this.responsiveActions = true,
    this.leading,
    this.columnBelowWidth,
    this.stacked = false,
  }) : actionsUnderText = false,
       tapIsButton = true,
       _rawTitle = null,
       _rawSubtitle = null,
       assert(
         icon == null || rtlIcon == null,
         'העבר icon או rtlIcon — לא שניהם יחד',
       );

  SettingsActionTile.text({
    super.key,
    this.icon,
    this.rtlIcon,
    this.iconColor,
    required String title,
    String? subtitle,
    String? subtitleEmphasis,
    bool subtitleLtr = false,
    Color? subtitleColor,
    this.actions = const [],
    this.pinnedTrailing,
    this.onTap,
    this.focusNode,
    this.enabled = true,
    this.responsiveActions = true,
    this.leading,
    this.stacked = false,
    this.actionsUnderText = false,
    this.tapIsButton = true,
    bool narrowHost = false,
  }) : assert(
         icon == null || rtlIcon == null,
         'העבר icon או rtlIcon — לא שניהם יחד',
       ),
       assert(
         subtitleEmphasis == null ||
             (subtitle != null && subtitle.contains(subtitleEmphasis)),
       ),
       columnBelowWidth = null,
       _rawTitle = title,
       _rawSubtitle = subtitle,
       title = _settingTitle(title, narrowHost: narrowHost),
       subtitle = subtitle != null
           ? _settingSubtitle(
               subtitle,
               emphasis: subtitleEmphasis,
               color: subtitleColor,
               ltr: subtitleLtr,
             )
           : null;

  /// שורת בחירה (radio) — עיגול רדיו כ-leading במקום אייקון, כותרת/תת-כותרת,
  /// וכפתורי פעולה אופציונליים ב-[actions] שגולשים מתחת לטקסט במסך צר.
  /// הבחירה מתבצעת בהקשה על כל השורה ([onTap]).
  static Widget radioOption({
    Key? key,
    required String title,
    String? subtitle,
    bool subtitleLtr = false,
    required bool selected,
    VoidCallback? onTap,
    List<Widget> actions = const [],
  }) => Semantics(
    key: key,
    checked: selected,
    inMutuallyExclusiveGroup: true,
    child: SettingsActionTile.text(
      title: title,
      subtitle: subtitle,
      subtitleLtr: subtitleLtr,
      leading: _RadioIndicator(selected: selected),
      actions: actions,
      onTap: onTap,
      tapIsButton: false,
    ),
  );

  /// קונסטרקטור ייעודי לנתיבי קבצים — מאכוף LTR ומוסיף סימני U+200E אחרי מפרידים.
  /// [responsiveActions] מופעל כברירת מחדל כדי שהכפתורים לא ידחסו את הנתיב.
  SettingsActionTile.path({
    super.key,
    this.icon,
    this.rtlIcon,
    this.iconColor,
    required String title,
    required String? path,
    required String placeholder,
    String? description,
    this.actions = const [],
    this.pinnedTrailing,
    this.onTap,
    this.focusNode,
    this.enabled = true,
    this.responsiveActions = true,
    this.leading,
  }) : assert(
         icon == null || rtlIcon == null,
         'העבר icon או rtlIcon — לא שניהם יחד',
       ),
       columnBelowWidth = null,
       stacked = false,
       actionsUnderText = false,
       tapIsButton = true,
       _rawTitle = title,
       _rawSubtitle = description,
       title = _settingTitle(title),
       subtitle = _pathSubtitle(path, placeholder, description);

  static Widget _pathSubtitle(
    String? path,
    String placeholder,
    String? description,
  ) {
    final hasPath = path != null && path.isNotEmpty;
    final pathText = _settingSubtitle(
      hasPath ? _formatPath(path) : placeholder,
      ltr: hasPath,
    );
    if (description == null) return pathText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        pathText,
        const SizedBox(height: AppTokens.spaceXS),
        _settingSubtitle(description),
      ],
    );
  }

  // ── Internals ──────────────────────────────────────────────────────────────

  static final RegExp _pathSeparatorRegExp = RegExp(r'[/\\]');

  static String _formatPath(String path) =>
      path.replaceAllMapped(_pathSeparatorRegExp, (m) => '${m[0]!}‎');

  Widget? _buildIcon() =>
      leading ?? _buildSettingIcon(icon, rtlIcon, iconColor);

  Widget? _buildTrailing() {
    if (actions.isEmpty) return pinnedTrailing;
    final actionsWrap = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: actions,
    );
    if (pinnedTrailing == null) return actionsWrap;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [actionsWrap, const SizedBox(width: 8), pinnedTrailing!],
    );
  }

  Widget _buildListTile() => _KeyboardFocusRow(
    focusNode: focusNode,
    builder: (node, keyboardFocused, cs) => ListTile(
      focusNode: node,
      focusColor: AppSurfaces.focusedRow(cs, focused: keyboardFocused),
      enabled: enabled,
      onTap: onTap,
      internalAddSemanticForOnTap: tapIsButton,
      leading: _buildIcon(),
      title: title,
      subtitle: subtitle,
      trailing: _buildTrailing(),
    ),
  );

  // בודק עם TextPainter אם הטקסט יגלוש כשה-actions יהיו ב-trailing.
  // אומדן שמרני לרוחב הactions כדי להטות לצד של Column (לא ידחוס את הטקסט).
  bool _wouldTextOverflow(
    double containerWidth,
    TextDirection textDirection,
    TextScaler textScaler,
  ) {
    if (_rawTitle == null) return false;
    const iconAreaWidth = 56.0;
    const hPadding = 32.0;
    final actionsEst = actions.length * 170.0;
    final pinnedEst = pinnedTrailing != null ? 48.0 : 0.0;
    final textWidth =
        containerWidth -
        iconAreaWidth -
        hPadding -
        actionsEst -
        pinnedEst -
        8.0;
    if (textWidth <= 80) return true;

    final titlePainter = TextPainter(
      text: TextSpan(text: _rawTitle, style: AppTextStyles.settingTitle),
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: 1,
    )..layout(maxWidth: textWidth);
    if (titlePainter.didExceedMaxLines) return true;

    // תת-כותרת ארוכה שנדחסת לטור צר לצד הכפתורים נשברת לשורות רבות; אז
    // הכפתורים יורדים מתחתיה.
    final rawSubtitle = _rawSubtitle;
    if (rawSubtitle != null && actions.isNotEmpty) {
      final subtitlePainter = TextPainter(
        text: TextSpan(text: rawSubtitle, style: AppTextStyles.settingSubtitle),
        textDirection: textDirection,
        textScaler: textScaler,
        maxLines: 2,
      )..layout(maxWidth: textWidth);
      if (subtitlePainter.didExceedMaxLines) return true;
    }

    return false;
  }

  Widget _buildColumnLayout(BuildContext context) {
    final iconWidget = _buildIcon();
    final actionsWrap = Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.start,
      children: actions,
    );
    final density = AppDensity.of(context);
    // הזחה שנקבעה ל-ListTile (שורות בתוך קטע) חלה גם על הפריסה האנכית.
    final themedPadding = ListTileTheme.of(context).contentPadding;
    Widget content = Padding(
      padding:
          themedPadding?.add(
            EdgeInsets.symmetric(vertical: density.listRowPadding.top),
          ) ??
          density.listRowPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            // הכפתור הקבוע גבוה משורת הכותרת, ולכן לידו הכול ממורכז כמו
            // ב-ListTile, והאייקון והכפתור באותו קו.
            crossAxisAlignment:
                pinnedTrailing != null &&
                    !(actionsUnderText && actions.isNotEmpty)
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              if (iconWidget != null) ...[
                iconWidget,
                // כמו horizontalTitleGap של השורה ([SettingsCard.compactRows]).
                SizedBox(
                  width: density.isCompact
                      ? AppTokens.spaceSMD
                      : AppTokens.spaceMD,
                ),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    title,
                    if (subtitle != null) ...[
                      SizedBox(height: density.spacing(AppTokens.spaceXS)),
                      subtitle!,
                    ],
                    if (actionsUnderText && actions.isNotEmpty) actionsWrap,
                  ],
                ),
              ),
              if (pinnedTrailing != null) ...[
                const SizedBox(width: 8),
                pinnedTrailing!,
              ],
            ],
          ),
          if (!actionsUnderText && actions.isNotEmpty) ...[
            SizedBox(height: density.spacing(AppTokens.spaceSMD)),
            actionsWrap,
          ],
        ],
      ),
    );
    if (!enabled) {
      // כמו ListTile מושבת: טקסט ואייקונים באפור גם בפריסה האנכית.
      final disabled = Theme.of(context).disabledColor;
      content = IconTheme.merge(
        data: IconThemeData(color: disabled),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: disabled),
          child: content,
        ),
      );
    }
    if (onTap == null) return content;
    // _buildListTile מעביר onTap ל-ListTile; ב-layout האנכי אין ListTile,
    // אז ה-InkWell הוא מה שמאפשר ללחוץ על השורה (למשל לפתוח ExpandableSection).
    return _KeyboardFocusRow(
      focusNode: focusNode,
      builder: (node, keyboardFocused, cs) => InkWell(
        onTap: enabled ? onTap : null,
        focusNode: node,
        focusColor: AppSurfaces.focusedRow(cs, focused: keyboardFocused),
        child: content,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (stacked) return _buildColumnLayout(context);
    if (!responsiveActions) return _buildListTile();
    return LayoutBuilder(
      builder: (context, constraints) =>
          (columnBelowWidth != null &&
                  constraints.maxWidth < columnBelowWidth!) ||
              _wouldTextOverflow(
                constraints.maxWidth,
                Directionality.of(context),
                MediaQuery.textScalerOf(context),
              )
          ? _buildColumnLayout(context)
          : _buildListTile(),
    );
  }
}

/// מילוי הפוקוס וטבעתו (DD-06) מופיעים רק בניווט מקלדת, גם כשצומת הפוקוס
/// נשאר על השורה אחרי לחיצת עכבר.
class _KeyboardFocusRow extends StatefulWidget {
  const _KeyboardFocusRow({this.focusNode, required this.builder});

  final FocusNode? focusNode;
  final Widget Function(
    FocusNode focusNode,
    bool keyboardFocused,
    ColorScheme colors,
  )
  builder;

  @override
  State<_KeyboardFocusRow> createState() => _KeyboardFocusRowState();
}

class _KeyboardFocusRowState extends State<_KeyboardFocusRow> {
  FocusNode? _ownedNode;

  @override
  void dispose() {
    _ownedNode?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final node =
        widget.focusNode ??
        (_ownedNode ??= FocusNode(debugLabel: 'settings_row'));
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([node, AppFocusRing.keyboardFocusChanges]),
      builder: (context, _) {
        // נקרא גם בלי פוקוס: הקריאה הראשונה רושמת את מאזיני המקלדת.
        final keyboardFocused =
            AppFocusRing.isKeyboardFocusVisible && node.hasFocus;
        return DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: keyboardFocused
              ? AppSurfaces.focusRingDecoration(cs)
              : const BoxDecoration(),
          child: widget.builder(
            node,
            keyboardFocused,
            cs,
          ),
        );
      },
    );
  }
}

// ── SettingsSwitchTile ────────────────────────────────────────────────────────

/// שורת on/off עם [Switch]: הקשה על כל השורה, Enter ו־Space מחליפים מצב.
class SettingsSwitchTile extends StatefulWidget {
  final IconData? icon;
  final IconData? rtlIcon;
  final Color? iconColor;
  final String title;
  final String? subtitle;
  final bool subtitleLtr;
  final Color? subtitleColor;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enabled;

  /// פעולות קטנות לפני המתג; במסך צר הן והמתג יורדים מתחת לטקסט.
  final List<Widget> extraActions;

  const SettingsSwitchTile({
    super.key,
    this.icon,
    this.rtlIcon,
    this.iconColor,
    required this.title,
    this.subtitle,
    this.subtitleLtr = false,
    this.subtitleColor,
    required this.value,
    this.onChanged,
    this.enabled = true,
    this.extraActions = const [],
  });

  @override
  State<SettingsSwitchTile> createState() => _SettingsSwitchTileState();
}

class _SettingsSwitchTileState extends State<SettingsSwitchTile> {
  /// ריפוד השורה (32), אייקון (56), מתג (68) ולפחות 120 לטקסט.
  static const double _iconlessBelowWidth = 276;

  /// גם בלי האייקון אין 120 לטקסט לצד המתג (32 + 68 + 120).
  static const double _stackedBelowWidth = 220;

  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(debugLabel: 'switch_tile');
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _toggle() {
    if (!widget.enabled || widget.onChanged == null) return;
    widget.onChanged!(!widget.value);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_focusNode.canRequestFocus) _focusNode.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        // Enter על כפתור מ-extraActions שייך לכפתור, לא למתג.
        if (!_focusNode.hasPrimaryFocus) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.space) {
          _toggle();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      // בחלונית צרה (כמו הגדרות צורת הדף) לא נשאר לטקסט מקום בין האייקון
      // למתג והוא נשבר אות-אות. אז השורה מוותרת על האייקון, והכותרת עד שלוש
      // שורות — המתג נשאר לצד הטקסט, שורה אחת להגדרה אחת. ברוחב המינימלי
      // של החלונית גם זה לא מספיק: המתג יורד לשורה משלו, בהזחה של הטקסט,
      // והאייקון נשאר (issue #7664).
      child: LayoutBuilder(
        builder: (context, constraints) => _buildTile(
          narrow: constraints.maxWidth < _iconlessBelowWidth,
          stacked: constraints.maxWidth < _stackedBelowWidth,
        ),
      ),
    );
  }

  Widget _buildTile({required bool narrow, required bool stacked}) =>
      _mergeRowSemantics(
        SettingsActionTile.text(
          icon: narrow && !stacked ? null : widget.icon,
          rtlIcon: narrow && !stacked ? null : widget.rtlIcon,
          stacked: stacked,
          actionsUnderText: stacked,
          iconColor: widget.iconColor,
          narrowHost: narrow,
          title: widget.title,
          subtitle: widget.subtitle,
          subtitleLtr: widget.subtitleLtr,
          subtitleColor: widget.subtitleColor,
          enabled: widget.enabled,
          focusNode: _focusNode,
          // עם פעולות נוספות הכותרת עלולה להיקטע במסך צר; אז הן יורדות מתחתיה.
          responsiveActions: widget.extraActions.isNotEmpty,
          onTap: widget.enabled && widget.onChanged != null
              ? () => _toggle()
              : null,
          tapIsButton: widget.extraActions.isNotEmpty,
          actions: [
            ...widget.extraActions,
            ExcludeFocus(
              child: Switch(
                value: widget.value,
                onChanged: widget.enabled && widget.onChanged != null
                    ? (_) => _toggle()
                    : null,
              ),
            ),
          ],
        ),
      );

  // צומת סמנטי אחד לשורה: שם, תיאור ומצב. בלי המיזוג הקורא מקריא את הטקסט
  // כ"כפתור" ואת המתג בנפרד; עם extraActions המיזוג היה בולע את כפתוריהן.
  Widget _mergeRowSemantics(Widget tile) =>
      widget.extraActions.isEmpty ? MergeSemantics(child: tile) : tile;
}

// ── SettingsDropdownTile ──────────────────────────────────────────────────────

/// שורה עם [AppDropdownField]. בלי [subtitle] מוצג ה־[AppMenuEntry.subtitle]
/// של האפשרות הנבחרת.
class SettingsDropdownTile<T> extends StatelessWidget {
  final IconData? icon;
  final IconData? rtlIcon;
  final String title;
  final String? subtitle;
  final T? value;
  final List<AppMenuEntry<T>> entries;
  final ValueChanged<T?> onSelected;
  final bool enableSearch;
  final bool stacked;

  const SettingsDropdownTile({
    super.key,
    this.icon,
    this.rtlIcon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.entries,
    required this.onSelected,
    this.enableSearch = false,
    this.stacked = false,
  });

  @override
  Widget build(BuildContext context) {
    return SettingsActionTile.text(
      icon: icon,
      rtlIcon: rtlIcon,
      stacked: stacked,
      title: title,
      subtitle: _selectedOptionSubtitle<AppMenuEntry<T>, T?>(
        explicitSubtitle: subtitle,
        value: value,
        options: entries,
        valueOf: (e) => e.value,
        subtitleOf: (e) => e.subtitle,
      ),
      actions: [
        AppDropdownField<T>(
          value: value,
          entries: entries,
          onSelected: onSelected,
          enableSearch: enableSearch,
          isExpanded: false,
        ),
      ],
    );
  }
}

// ── SettingsSegmentedTile ─────────────────────────────────────────────────────

/// שורה עם [AppSegmentedControl]: במסך רחב עד 440, במסך צר ברוחב מלא.
/// כשלאפשרויות יש אייקונים, אייקון השורה עוקב אחרי הבחירה ([icon] ברירת מחדל).
class SettingsSegmentedTile<T> extends StatefulWidget {
  final IconData? icon;
  final IconData? rtlIcon;
  final Color? iconColor;
  final String title;
  final String? subtitle;
  final List<SegmentOption<T>> options;
  final T currentValue;
  final ValueChanged<T> onChanged;

  const SettingsSegmentedTile({
    super.key,
    this.icon,
    this.rtlIcon,
    this.iconColor,
    required this.title,
    this.subtitle,
    required this.options,
    required this.currentValue,
    required this.onChanged,
  });

  @override
  State<SettingsSegmentedTile<T>> createState() =>
      _SettingsSegmentedTileState<T>();
}

class _SettingsSegmentedTileState<T> extends State<SettingsSegmentedTile<T>> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'segmented_tile');
  int _focusedIndex = 0;

  @override
  void initState() {
    super.initState();
    _syncFocusedIndex();
  }

  @override
  void didUpdateWidget(covariant SettingsSegmentedTile<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentValue != widget.currentValue ||
        oldWidget.options != widget.options) {
      _syncFocusedIndex();
    }
  }

  void _syncFocusedIndex() {
    final idx = widget.options.indexWhere(
      (o) => o.value == widget.currentValue,
    );
    _focusedIndex = idx < 0 ? 0 : idx;
  }

  // כשלאפשרויות יש אייקונים משלהן, אייקון הכרטיס עוקב אחרי הבחירה הנוכחית
  // (כמו בהתראות לוח שנה) — במקום להישאר קבוע לפי [SettingsActionTile.icon]/[rtlIcon].
  bool get _iconTracksSelection =>
      widget.options.any((o) => o.icon != null || o.rtlIcon != null);

  ({IconData? icon, IconData? rtlIcon}) get _leadingIcons {
    if (!_iconTracksSelection) {
      return (icon: widget.icon, rtlIcon: widget.rtlIcon);
    }
    final selected = widget.options.firstWhere(
      (o) => o.value == widget.currentValue,
      orElse: () => widget.options.first,
    );
    if (selected.rtlIcon != null) {
      return (icon: null, rtlIcon: selected.rtlIcon);
    }
    if (selected.icon != null) return (icon: selected.icon, rtlIcon: null);
    return (icon: widget.icon, rtlIcon: widget.rtlIcon);
  }

  /// [widget.subtitle], אם סופק, גובר על תת-הכותרת של האפשרות הנבחרת.
  String? get _resolvedSubtitle => _selectedOptionSubtitle<SegmentOption<T>, T>(
    explicitSubtitle: widget.subtitle,
    value: widget.currentValue,
    options: widget.options,
    valueOf: (o) => o.value,
    subtitleOf: (o) => o.subtitle,
  );

  String? get _resolvedSubtitleEmphasis {
    if (widget.subtitle != null) return null;
    for (final option in widget.options) {
      if (option.value == widget.currentValue) return option.subtitleEmphasis;
    }
    return null;
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent ev) {
    // מקטע ממוקד מטפל במקשים דרך הפקד עצמו.
    if (ev is! KeyDownEvent || !_focusNode.hasPrimaryFocus) {
      return KeyEventResult.ignored;
    }
    if (ev.logicalKey == LogicalKeyboardKey.arrowRight) {
      setState(
        () => _focusedIndex = (_focusedIndex + 1) % widget.options.length,
      );
      return KeyEventResult.handled;
    }
    if (ev.logicalKey == LogicalKeyboardKey.arrowLeft) {
      setState(
        () => _focusedIndex =
            (_focusedIndex - 1 + widget.options.length) % widget.options.length,
      );
      return KeyEventResult.handled;
    }
    if (ev.logicalKey == LogicalKeyboardKey.enter ||
        ev.logicalKey == LogicalKeyboardKey.space) {
      widget.onChanged(widget.options[_focusedIndex].value);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final density = AppDensity.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        // A segment label is the button's text style with the setting title
        // style over it.
        final labelStyle =
            (Theme.of(context).textTheme.labelLarge ?? const TextStyle()).merge(
              AppTextStyles.settingTitle,
            );
        final groupWidth = _segGroupWidthFor(
          context,
          widget.options,
          labelStyle,
        );
        // A label that wraps beside the title would be cut, so the control
        // moves below the title, where the row grows with it.
        final isNarrow =
            constraints.maxWidth < LayoutBreakpoints.compact ||
            _segLabelsWrap(
              widget.options,
              groupWidth,
              labelStyle,
              Directionality.of(context),
              MediaQuery.textScalerOf(context),
            );

        final control = Focus(
          focusNode: _focusNode,
          skipTraversal: true,
          child: AppSegmentedControl<T>(
            options: widget.options,
            currentValue: widget.currentValue,
            onChanged: widget.onChanged,
            expandToFillWidth: isNarrow,
            showSelectedIcon: false,
            height: 40,
            // במסך רחב השורה בגובה קבוע: רק במצב הצר, שבו הפקד יושב מתחת
            // לכותרת, תווית יכולה להישבר לשתי שורות. אחרת פקד אחד נראה גבוה
            // מהאחרים בכרטיס (issue #1956).
            maxLabelLines: isNarrow ? 2 : 1,
            // בחלונית צרה גם ברוחב מלא המקטעים צרים מהמילים שבתוויות, והן
            // נשברו אות-אות ונקטעו; אז האפשרויות בשתי שורות (issue #7664).
            twoRowsWhenClipped: isNarrow,
          ),
        );

        if (!isNarrow) {
          // מסך רחב: פקד ה-Segmented ב-trailing, ברוחב המחושב לפי תוכן
          return Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _handleKeyEvent,
            child: SettingsActionTile.text(
              icon: _leadingIcons.icon,
              rtlIcon: _leadingIcons.rtlIcon,
              title: widget.title,
              subtitle: _resolvedSubtitle,
              subtitleEmphasis: _resolvedSubtitleEmphasis,
              actions: [
                SizedBox(width: groupWidth, child: control),
              ],
            ),
          );
        }

        // מסך צר: כותרת + תת-כותרת ב-ListTile, פקד ה-Segmented מתחת (רוחב מלא)
        return Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _handleKeyEvent,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                leading: _buildSettingIcon(
                  _leadingIcons.icon,
                  _leadingIcons.rtlIcon,
                  widget.iconColor,
                ),
                title: _settingTitle(
                  widget.title,
                  narrowHost:
                      constraints.maxWidth <
                      _SettingsSwitchTileState._iconlessBelowWidth,
                ),
                subtitle: _resolvedSubtitle != null
                    ? _settingSubtitle(
                        _resolvedSubtitle!,
                        emphasis: _resolvedSubtitleEmphasis,
                      )
                    : null,
              ),
              Padding(
                padding: EdgeInsetsDirectional.only(
                  start: density.listRowPadding.left,
                  end: density.listRowPadding.right,
                  bottom: density.spacing(AppTokens.spaceSMD),
                ),
                child: control,
              ),
            ],
          ),
        );
      },
    );
  }
}

// ── PathTarget ───────────────────────────────────────────────────────────────

/// יעד נתיב בתפריט "אפשרויות מיקום" — תווית + נתיב (למשל שורש/ספרייה/אינדקס).
/// כשמסופקת רשימה כזו, "פתח תיקייה" ו"העתק נתיב" נפתחים כתת-תפריט של היעדים.
class PathTarget {
  final String label;
  final String path;
  const PathTarget({required this.label, required this.path});
}

// ── SettingsPathTile ──────────────────────────────────────────────────────────

/// שורת נתיב תיקייה עם כפתור "אפשרויות מיקום" ותפריט פעולות.
/// [clearPathEnabled] false: "הסרת מיקום שמור" מושבת בתפריט.
/// [simpleButtonWhenEmpty]: בלי נתיב מוצג כפתור "הגדר מיקום".
class SettingsPathTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String currentPath;
  final String placeholder;
  // הסבר קבוע מתחת לנתיב (או ל-placeholder).
  final String? description;
  final Future<void> Function(String newPath) onFolderChanged;
  final VoidCallback onOpenFolder;
  final VoidCallback? onClearPath;
  final Future<void> Function(BuildContext)? requestChangeLocation;
  final bool simpleButtonWhenEmpty;
  final bool clearPathEnabled;
  final List<PathTarget>? pathTargets;
  final void Function(String path)? onOpenPath;
  final String changeLocationLabel;
  final String? directoryPurpose;

  const SettingsPathTile({
    super.key,
    required this.icon,
    required this.title,
    required this.currentPath,
    this.placeholder = 'לא נבחר מיקום',
    this.description,
    required this.onFolderChanged,
    required this.onOpenFolder,
    this.onClearPath,
    this.requestChangeLocation,
    this.simpleButtonWhenEmpty = true,
    this.clearPathEnabled = true,
    this.pathTargets,
    this.onOpenPath,
    this.changeLocationLabel = 'שינוי מיקום...',
    this.directoryPurpose,
  });

  @override
  Widget build(BuildContext context) {
    return SettingsActionTile.path(
      icon: icon,
      title: title,
      path: currentPath.isNotEmpty ? currentPath : null,
      placeholder: placeholder,
      description: description,
      actions: [
        _PathMenuButton(
          currentPath: currentPath,
          onFolderChanged: onFolderChanged,
          onOpenFolder: onOpenFolder,
          onClearPath: onClearPath,
          requestChangeLocation: requestChangeLocation,
          simpleButtonWhenEmpty: simpleButtonWhenEmpty,
          clearPathEnabled: clearPathEnabled,
          pathTargets: pathTargets,
          onOpenPath: onOpenPath,
          changeLocationLabel: changeLocationLabel,
          directoryPurpose: directoryPurpose,
        ),
      ],
    );
  }
}

// ── _PathMenuButton ───────────────────────────────────────────────────────────

class _PathMenuButton extends StatefulWidget {
  final String currentPath;
  final Future<void> Function(String newPath) onFolderChanged;
  final VoidCallback onOpenFolder;
  final VoidCallback? onClearPath;
  final Future<void> Function(BuildContext)? requestChangeLocation;
  final bool simpleButtonWhenEmpty;
  final bool clearPathEnabled;
  final List<PathTarget>? pathTargets;
  final void Function(String path)? onOpenPath;
  final String changeLocationLabel;
  final String? directoryPurpose;

  const _PathMenuButton({
    required this.currentPath,
    required this.onFolderChanged,
    required this.onOpenFolder,
    this.onClearPath,
    this.requestChangeLocation,
    this.simpleButtonWhenEmpty = true,
    this.clearPathEnabled = true,
    this.pathTargets,
    this.onOpenPath,
    this.changeLocationLabel = 'שינוי מיקום...',
    this.directoryPurpose,
  });

  @override
  State<_PathMenuButton> createState() => _PathMenuButtonState();
}

class _PathMenuButtonState extends State<_PathMenuButton> {
  bool _isLoading = false;

  Future<void> _pickAndChange() async {
    final path = await withFilePickerOwner(
      context,
      (picker) => picker.getDirectoryPath(
        windowsOptions: modalWindowsOptions(context),
        linuxOptions: kModalLinuxOptions,
      ),
      directoryPurpose: widget.directoryPurpose,
    );
    if (path == null || !mounted) return;
    setState(() => _isLoading = true);
    try {
      await widget.onFolderChanged(path);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _showMenu(BuildContext anchorContext) async {
    final hasPath = widget.currentPath.isNotEmpty;
    final targets = widget.pathTargets;
    final hasTargets = targets != null && targets.isNotEmpty;
    final platform = Theme.of(context).platform;
    final entries = <AppMenuEntry<_PathMenuAction>>[
      // במובייל אין מנהל קבצים שבו openInFileManager יכול לפתוח תיקייה.
      if (platform != TargetPlatform.android && platform != TargetPlatform.iOS)
        AppMenuEntry(
          value: _PathMenuAction.openFolder,
          label: context.settingsText(
            hasTargets ? 'פתח תיקייה...' : 'פתח תיקייה',
          ),
          icon: FluentIcons.folder_open_24_regular,
          enabled: hasPath || hasTargets,
        ),
      AppMenuEntry(
        value: _PathMenuAction.changeLocation,
        label: context.settingsText(widget.changeLocationLabel),
        icon: FluentIcons.folder_arrow_right_24_regular,
      ),
      AppMenuEntry(
        value: _PathMenuAction.copyPath,
        label: context.settingsText(
          hasTargets ? 'העתק נתיב...' : 'העתק נתיב',
        ),
        icon: FluentIcons.copy_24_regular,
        enabled: hasPath || hasTargets,
      ),
      // מוצג תמיד כשיש onClearPath; מושבת אם clearPathEnabled=false
      if (widget.onClearPath != null)
        AppMenuEntry(
          value: _PathMenuAction.clearPath,
          label: context.settingsText('הסרת מיקום שמור'),
          icon: FluentIcons.dismiss_24_regular,
          enabled: widget.clearPathEnabled,
        ),
    ];

    final selected = await showAnchoredAppMenu<_PathMenuAction>(
      context: context,
      anchorContext: anchorContext,
      itemsBuilder: (m) => entries
          .map(
            (e) => buildAppPopupMenuItem<_PathMenuAction>(context, e, m, null),
          )
          .toList(),
    );

    if (selected == null || !mounted || !anchorContext.mounted) return;

    switch (selected) {
      case _PathMenuAction.openFolder:
        if (hasTargets) {
          await _showTargetSubMenu(anchorContext, open: true);
        } else {
          widget.onOpenFolder();
        }
      case _PathMenuAction.changeLocation:
        await _handleChangeLocation();
      case _PathMenuAction.copyPath:
        if (hasTargets) {
          await _showTargetSubMenu(anchorContext, open: false);
        } else {
          await Clipboard.setData(ClipboardData(text: widget.currentPath));
          UiSnack.showSuccess(CommonMessages.pathCopied);
        }
      case _PathMenuAction.clearPath:
        widget.onClearPath?.call();
    }
  }

  /// תת-תפריט לבחירת יעד (שורש/ספרייה/אינדקס) עבור פתיחה או העתקה.
  Future<void> _showTargetSubMenu(
    BuildContext anchorContext, {
    required bool open,
  }) async {
    final targets = widget.pathTargets!;
    if (!mounted) return;
    final selected = await showAnchoredAppMenu<int>(
      context: context,
      anchorContext: anchorContext,
      itemsBuilder: (m) => [
        for (var i = 0; i < targets.length; i++)
          buildAppPopupMenuItem<int>(
            context,
            AppMenuEntry(
              value: i,
              label: targets[i].label,
              icon: open
                  ? FluentIcons.folder_open_24_regular
                  : FluentIcons.copy_24_regular,
              enabled: targets[i].path.isNotEmpty,
            ),
            m,
            null,
          ),
      ],
    );
    if (selected == null) return;
    final path = targets[selected].path;
    if (path.isEmpty) return;
    if (open) {
      widget.onOpenPath?.call(path);
    } else {
      await Clipboard.setData(ClipboardData(text: path));
      UiSnack.showSuccess(CommonMessages.pathCopied);
    }
  }

  Future<void> _handleChangeLocation() async {
    if (widget.requestChangeLocation != null) {
      await widget.requestChangeLocation!(context);
    } else {
      await _pickAndChange();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.currentPath.isEmpty && widget.simpleButtonWhenEmpty) {
      return ActionButton.recommended(
        text: context.settingsText('הגדר מיקום'),
        isLoading: _isLoading,
        // דיאלוג שינוי המיקום ברור יותר מבורר תיקייה ישיר; כשאין
        // requestChangeLocation נופלים לבורר. בלי מיקום נוכחי הדיאלוג
        // ממילא מסתיר את אפשרות העברת התוכן.
        onPressed: _isLoading ? null : _handleChangeLocation,
        icon: FluentIcons.folder_arrow_right_24_regular,
      );
    }
    return Builder(
      builder: (buttonContext) => ActionButton.neutral(
        text: context.settingsText('אפשרויות מיקום'),
        icon: FluentIcons.folder_arrow_right_24_regular,
        isLoading: _isLoading,
        onPressed: _isLoading ? null : () => _showMenu(buttonContext),
      ),
    );
  }
}

enum _PathMenuAction { openFolder, changeLocation, copyPath, clearPath }
