import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_focus_ring.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/widgets_exports.dart';

/// ריחוף עם טקסט ארוך (#7094), בעיצוב ה-Tooltip של ה-theme: עד [maxLines]
/// שורות מוצגות ואז "…", ולא יותר ממה שנכנס כולו מעל השורה או מתחתיה, כך
/// שהתיבה לא יוצאת מהחלון בשום גודל חלון וגופן.
class _LongTextTooltip extends StatelessWidget {
  const _LongTextTooltip({
    required this.message,
    required this.triggerMode,
    required this.child,
  });

  final String message;
  final TooltipTriggerMode? triggerMode;
  final Widget child;

  static const int maxLines = 16;
  static const double _maxWidth = 480;

  // כמו Tooltip: התיבה במרחק 24 ממרכז השורה, ו-positionDependentBox שומר 10
  // משולי החלון.
  static const double _verticalOffset = 24;
  static const double _screenMargin = 10;

  @override
  Widget build(BuildContext context) {
    final theme = TooltipTheme.of(context);
    return RawTooltip(
      semanticsTooltip: message,
      hoverDelay: const Duration(milliseconds: 300),
      triggerMode:
          triggerMode ?? theme.triggerMode ?? TooltipTriggerMode.longPress,
      ignorePointer: true,
      positionDelegate: (position) => positionDependentBox(
        size: position.overlaySize,
        childSize: position.tooltipSize,
        target: position.target,
        verticalOffset: _verticalOffset,
        preferBelow: true,
      ),
      tooltipBuilder: (context, animation) =>
          FadeTransition(opacity: animation, child: _box(context, theme)),
      child: child,
    );
  }

  Widget _box(BuildContext context, TooltipThemeData theme) {
    final direction = Directionality.of(context);
    final style = theme.textStyle ?? Theme.of(context).textTheme.bodyMedium!;
    final padding =
        (theme.padding ??
                const EdgeInsets.symmetric(
                  horizontal: AppTokens.spaceSM,
                  vertical: AppTokens.spaceXS,
                ))
            .resolve(direction);
    final margin = (theme.margin ?? EdgeInsets.zero).resolve(direction);
    final border = theme.decoration?.padding.resolve(direction).vertical ?? 0;
    // התיבה נכנסת תמיד מעל השורה או מתחתיה כשגובהה עד מחצית מה שנשאר.
    final room =
        (MediaQuery.sizeOf(context).height -
                2 * (_verticalOffset + _screenMargin)) /
            2 -
        padding.vertical -
        margin.vertical -
        border;
    final painter = TextPainter(
      text: TextSpan(text: message, style: style),
      textDirection: direction,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final lines = (room / painter.preferredLineHeight).floor().clamp(
      1,
      maxLines,
    );
    painter.dispose();
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _maxWidth),
      child: DefaultTextStyle(
        style: style,
        textAlign: theme.textAlign ?? TextAlign.start,
        child: Container(
          decoration: theme.decoration,
          padding: padding,
          margin: margin,
          child: Text(
            message,
            maxLines: lines,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}

/// עוטף רשימת עץ ניווט כך שכניסת הפוקוס אליה (Tab) נופלת על השורה המסומנת
/// ולא על השורה הראשונה: [NavTreeTile] מסומנת מקבלת עדיפות מעבר (order -1),
/// ושאר השורות נשמרות בסדר הקריאה הרגיל.
class NavTreeFocusGroup extends StatelessWidget {
  final Widget child;

  const NavTreeFocusGroup({super.key, required this.child});

  /// עדיפות הרשימה בתוך החלונית — לפני שורת הלשוניות, כדי שכניסת פוקוס
  /// לחלונית (חץ למטה מסרגל החיפוש) תגיע לשורות ולא ללשוניות.
  static const FocusOrder traversalOrder = NumericFocusOrder(0);

  @override
  Widget build(BuildContext context) {
    return FocusTraversalOrder(
      order: traversalOrder,
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: child,
      ),
    );
  }
}

/// שוליים אופקיים בין תוכן עץ הניווט לדופן החלונית. מוגדר כאן פעם אחת —
/// [NavTreeGroupCard] ו-[NavTreeHeader] מיישמים אותו, ואין להוסיף שוליים
/// אופקיים לרשימה בכל חלונית בנפרד.
const double kNavTreeSideInset = 14;

/// שוליים אנכיים בקצות רשימת עץ הניווט.
const EdgeInsets kNavTreeListPadding = EdgeInsets.symmetric(vertical: 6);

/// שורת ניווט מרכזית בעיצוב מסך הספרייה: קופסת אייקון עם
/// [ColorScheme.secondaryContainer], כותרת, מונה ו-[ExpandingChevron].
/// משמשת בעץ ניווט תוצאות החיפוש, בהערות אישיות ובשמור וזכור.
class NavTreeTile extends StatelessWidget {
  final String title;

  /// מאפשר להציג רמז בריחוף כשהשורה עצמה מטפלת בלחיצה ארוכה.
  final TooltipTriggerMode? titleTooltipTriggerMode;

  /// טקסט מלא שמוצג בריחוף על הכותרת גם כשהיא לא נחתכת — למשל כשהכותרת
  /// היא רק תחילת הקטע.
  final String? titleTooltip;

  final String? subtitle;

  /// רמת ההזחה (0 = שורש).
  final int level;

  final bool isSelected;
  final bool isExpanded;
  final bool hasChildren;
  final int? count;

  /// אייקון מותאם (כשלא משתמשים בקופסת תיקייה). נעטף בקופסת האייקון.
  /// null יחד עם [useFolderIcon] כבוי ובלי [leading] — שורה ללא קופסת אייקון.
  final IconData? icon;

  /// קופסת תיקייה פתוחה/סגורה לפי [isExpanded] במקום [icon].
  final bool useFolderIcon;

  /// leading מותאם שמחליף את קופסת האייקון (למשל לוגו קטלוג חיצוני).
  final Widget? leading;

  /// trailing מותאם שמחליף את המונה (למשל כפתור "נקה סינון").
  final Widget? trailing;

  /// כשאינו null — הכרטיס הוא הסינון הפעיל: מוצג כפתור "נקה סינון" (במקום
  /// המונה) שלחיצתו מנקה. משותף לחיפוש, הערות ושמור-וזכור.
  final VoidCallback? onClearFilter;

  final VoidCallback? onTap;
  final VoidCallback? onToggleExpand;

  /// לחיצה ממקדת את השורה, כדי שהחיצים ימשיכו ממנה (#3247). כבוי ברשימות
  /// שהפוקוס בהן צריך להישאר בשדה החיפוש.
  final bool focusOnTap;

  /// הזחה נוספת (למשל לספרים תחת קטגוריה).
  final double extraIndent;

  /// ההזחה לכל רמה ב-[level].
  final double indentPerLevel;

  final FontWeight fontWeight;

  /// השורה מצטמצמת במצב "מצומצם" (צפיפות ממשק). כרגע רק שורות כותרת של
  /// תוכן העניינים ([NavTreeTile.heading], #7855).
  final bool followsDensity;

  const NavTreeTile({
    super.key,
    required this.title,
    required this.level,
    this.titleTooltipTriggerMode,
    this.titleTooltip,
    this.subtitle,
    this.isSelected = false,
    this.isExpanded = false,
    this.hasChildren = false,
    this.count,
    this.icon,
    this.useFolderIcon = true,
    this.leading,
    this.trailing,
    this.onClearFilter,
    this.onTap,
    this.onToggleExpand,
    this.focusOnTap = false,
    this.extraIndent = 0,
    this.indentPerLevel = 12,
    this.fontWeight = FontWeight.w600,
    this.followsDensity = false,
  });

  /// שורת קטגוריה (תיקייה).
  factory NavTreeTile.category({
    Key? key,
    required String title,
    required int level,
    bool isSelected = false,
    bool isExpanded = false,
    bool hasChildren = false,
    int? count,
    Widget? trailing,
    VoidCallback? onClearFilter,
    VoidCallback? onTap,
    VoidCallback? onToggleExpand,
    double indentPerLevel = 12,
  }) {
    return NavTreeTile(
      key: key,
      title: title,
      level: level,
      indentPerLevel: indentPerLevel,
      isSelected: isSelected,
      isExpanded: isExpanded,
      hasChildren: hasChildren,
      count: count,
      trailing: trailing,
      onClearFilter: onClearFilter,
      useFolderIcon: true,
      onTap: onTap,
      onToggleExpand: onToggleExpand,
      fontWeight: level == 0 ? FontWeight.w700 : FontWeight.w600,
    );
  }

  /// שורת פריט-עלה (ספר/פריט).
  factory NavTreeTile.book({
    Key? key,
    required String title,
    required int level,
    String? titleTooltip,
    String? subtitle,
    bool isSelected = false,
    int? count,
    IconData icon = OtzariaIcons.book_24_regular,
    Widget? leading,
    Widget? trailing,
    VoidCallback? onClearFilter,
    VoidCallback? onTap,
    double indentPerLevel = 12,
  }) {
    return NavTreeTile(
      key: key,
      title: title,
      titleTooltip: titleTooltip,
      level: level,
      indentPerLevel: indentPerLevel,
      subtitle: subtitle,
      isSelected: isSelected,
      count: count,
      icon: icon,
      useFolderIcon: false,
      leading: leading,
      trailing: trailing,
      onClearFilter: onClearFilter,
      onTap: onTap,
      extraIndent: 12,
      fontWeight: FontWeight.w500,
    );
  }

  /// שורת כותרת בתוכן עניינים (TOC) של ספר (טקסט או PDF) — טקסט בלבד,
  /// וההזחה לפי [level] בלבד, כדי שכותרות באותה רמה ייושרו לאותו קו.
  factory NavTreeTile.heading({
    Key? key,
    required String title,
    required int level,
    TooltipTriggerMode? titleTooltipTriggerMode,
    String? subtitle,
    bool isSelected = false,
    bool isExpanded = false,
    bool hasChildren = false,
    int? count,
    IconData? icon,
    Widget? leading,
    Widget? trailing,
    VoidCallback? onTap,
    VoidCallback? onToggleExpand,
    bool focusOnTap = false,
  }) {
    return NavTreeTile(
      key: key,
      title: title,
      level: level,
      titleTooltipTriggerMode: titleTooltipTriggerMode,
      subtitle: subtitle,
      isSelected: isSelected,
      isExpanded: isExpanded,
      hasChildren: hasChildren,
      count: count,
      icon: icon,
      useFolderIcon: false,
      leading: leading,
      trailing: trailing,
      onTap: onTap,
      onToggleExpand: onToggleExpand,
      focusOnTap: focusOnTap,
      extraIndent: 0,
      fontWeight: level == 0
          ? FontWeight.w700
          : (level == 1 ? FontWeight.w600 : FontWeight.w500),
      followsDensity: true,
    );
  }

  static const double iconBoxSize = 26;
  static const double iconContentSize = 14;

  /// הכותרת בשורה אחת. עם [titleTooltip] הריחוף מציג אותו תמיד (#7094);
  /// בלעדיו — את הכותרת המלאה רק כשהיא נחתכת.
  Widget _titleText(TextStyle style) {
    final tooltip = titleTooltip;
    if (tooltip == null) {
      return OverflowTooltipText(
        text: title,
        maxLines: 1,
        triggerMode: titleTooltipTriggerMode,
        style: style,
      );
    }
    return _LongTextTooltip(
      message: tooltip,
      triggerMode: titleTooltipTriggerMode,
      child: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      ),
    );
  }

  /// קופסת האייקון התקנית של שורת העץ — ל-[leading] מותאם שתוכנו אינו
  /// [IconData] (למשל לוגו או תמונה).
  static Widget iconBox(BuildContext context, {required Widget child}) {
    return Container(
      width: iconBoxSize,
      height: iconBoxSize,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.secondaryContainer,
        borderRadius: AppTokens.borderRadiusAll,
      ),
      child: Center(child: child),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final indent = level * indentPerLevel + extraIndent;
    final density = followsDensity
        ? AppDensity.of(context)
        : AppDensity.regular;
    final verticalPadding = density.spacing(AppTokens.spaceSM);

    final iconData = useFolderIcon
        ? (isExpanded
              ? FluentIcons.folder_open_24_regular
              : FluentIcons.folder_24_regular)
        : icon;

    final Widget? leadingWidget =
        leading ??
        (iconData == null
            ? null
            : iconBox(
                context,
                child: Icon(
                  iconData,
                  color: cs.onSecondaryContainer,
                  size: iconContentSize,
                ),
              ));

    return Semantics(
      selected: isSelected,
      expanded: hasChildren ? isExpanded : null,
      child: _NavTreeRowSurface(
        isSelected: isSelected,
        onTap: onTap,
        focusOnTap: focusOnTap,
        child: Container(
          // במצומצם השורה יורדת עד יעד הלחיצה של הפלטפורמה, ולא גבוהה
          // מהשורה הרגילה הנמוכה ביותר (42).
          constraints: density.isCompact
              ? BoxConstraints(
                  minHeight: math.min(
                    AppDensity.minTapTarget(context),
                    2 * AppTokens.spaceSM + iconBoxSize,
                  ),
                )
              : null,
          padding: EdgeInsetsDirectional.only(
            start: 12 + indent,
            end: 12,
            top: verticalPadding,
            bottom: verticalPadding,
          ),
          // גובה מזערי כגובה קופסת האייקון — שורה ללא קופסה (TOC) שומרת על
          // אותו קצב רשימה כמו שורה שיש בה קופסה.
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: iconBoxSize),
            child: Row(
              children: [
                if (leadingWidget != null) ...[
                  leadingWidget,
                  const SizedBox(width: 9),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _titleText(
                        AppTextStyles.settingTitle.copyWith(
                          fontWeight: isSelected ? FontWeight.w700 : fontWeight,
                          color: cs.onSurface,
                          fontSize: AppTokens.fontMD,
                        ),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty)
                        OverflowTooltipText(
                          text: subtitle!,
                          maxLines: 1,
                          style: AppTextStyles.settingSubtitle.copyWith(
                            color: cs.onSurfaceVariant,
                            fontSize: AppTokens.fontSM,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (trailing != null)
                  trailing!
                else if (onClearFilter != null)
                  _ClearFilterButton(onTap: onClearFilter!)
                else if (count != null && count! > 0)
                  Text(
                    '($count)',
                    style: TextStyle(
                      fontSize: AppTokens.fontMD,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                if (hasChildren) ...[
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: context.settingsText(isExpanded ? 'כווץ' : 'הרחב'),
                    // המצב שייך לשורה; הכפתור נקרא לפי הפעולה (הרחב/כווץ).
                    icon: ExcludeSemantics(
                      child: ExpandingChevron(
                        isExpanded: isExpanded,
                        style: ExpandingChevronStyle.tree,
                        color: cs.onSurfaceVariant,
                        size: AppTokens.iconSM,
                      ),
                    ),
                    visualDensity: VisualDensity.compact,
                    onPressed: onToggleExpand,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// רקע הבחירה, הריחוף והלחיצה של שורת עץ. המבנה קבוע גם כשהסימון מתחלף:
/// אחרת ה-InkWell נבנה מחדש והפוקוס שעליו הולך לאיבוד.
class _NavTreeRowSurface extends StatefulWidget {
  final bool isSelected;
  final VoidCallback? onTap;
  final bool focusOnTap;
  final Widget child;

  const _NavTreeRowSurface({
    required this.isSelected,
    required this.onTap,
    this.focusOnTap = false,
    required this.child,
  });

  @override
  State<_NavTreeRowSurface> createState() => _NavTreeRowSurfaceState();
}

class _NavTreeRowSurfaceState extends State<_NavTreeRowSurface> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'navTreeRow');

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  // צבע הפוקוס תלוי במצב המקלדת ברגע שהשורה קיבלה את הפוקוס.
  void _onFocusChanged() => setState(() {});

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final onTap = widget.onTap;
    // בתוך [NavTreeFocusGroup] העדיפות מביאה את הפוקוס לשורה המסומנת.
    return FocusTraversalOrder(
      order: NumericFocusOrder(widget.isSelected ? -1 : 0),
      // רקע הבחירה על ה-Material, כדי שהריחוף והלחיצה יצוירו מעליו. הסגנון
      // הנורש נשמר: Material היה מחליף אותו ב-bodyMedium.
      child: Material(
        color: widget.isSelected
            ? AppSurfaces.selectedRow(cs)
            : Colors.transparent,
        textStyle: DefaultTextStyle.of(context).style,
        child: InkWell(
          focusNode: _focusNode,
          // כמו טבעת הפוקוס של הכפתורים (DD-07): רק בניווט מקלדת, לא אחרי לחיצה.
          focusColor: AppFocusRing.isKeyboardFocusVisible
              ? null
              : AppSurfaces.focusedRow(cs, focused: false),
          onTap: onTap == null
              ? null
              : () {
                  if (widget.focusOnTap) _focusNode.requestFocus();
                  onTap();
                },
          hoverColor: AppSurfaces.hoverRow(cs),
          child: widget.child,
        ),
      ),
    );
  }
}

/// כותרת שורש עץ הניווט — יושבת על רקע החלונית (ללא כרטיס/קופסת-אייקון),
/// עם כותרת מודגשת ואופציה לכפתור "נקה סינון" לצדה. משותפת לחיפוש, הערות
/// ושמור-וזכור.
class NavTreeHeader extends StatelessWidget {
  final String title;
  final int? count;
  final bool isSelected;
  final VoidCallback? onTap;
  final VoidCallback? onClearFilter;

  /// פעולה קומפקטית בקצה הכותרת.
  final Widget? trailing;

  const NavTreeHeader({
    super.key,
    required this.title,
    this.count,
    this.isSelected = false,
    this.onTap,
    this.onClearFilter,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasFilter = onClearFilter != null;

    // הכותרת מיושרת לטקסט שבתוך הכרטיסים: שוליי הכרטיס + הזחת השורה.
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(
        kNavTreeSideInset + 12,
        10,
        kNavTreeSideInset + 12,
        8,
      ),
      child: OverflowBar(
        alignment: MainAxisAlignment.spaceBetween,
        spacing: AppTokens.spaceSM,
        overflowSpacing: AppTokens.spaceXS,
        children: [
          OverflowTooltipText(
            text: title,
            maxLines: 1,
            style: AppTextStyles.settingTitle.copyWith(
              fontWeight: FontWeight.w700,
              fontSize: AppTokens.fontMD,
              color: cs.primary,
            ),
          ),
          if (hasFilter || (count != null && count! > 0) || trailing != null)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: AppTokens.spaceXS,
              children: [
                if (hasFilter)
                  _ClearFilterButton(onTap: onClearFilter!)
                else if (count != null && count! > 0)
                  Text(
                    '($count)',
                    style: TextStyle(
                      fontSize: AppTokens.fontMD,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ?trailing,
              ],
            ),
        ],
      ),
    );

    // ריחוף (ולחיצה לניקוי) רק כשיש סינון פעיל — בפינות מעוגלות כמו הכרטיסים.
    if (!hasFilter) return content;
    return Material(
      color: Colors.transparent,
      borderRadius: AppTokens.borderRadiusAll,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppTokens.borderRadiusAll,
        child: content,
      ),
    );
  }
}

/// שורה בכרטיס עץ הניווט שתוכנה חופשי (למשל קטע של תוצאת חיפוש) — מרווחים
/// ורקע בחירה זהים ל-[NavTreeTile], כדי שלשונית החיפוש תיראה כמו לשוניות העץ.
class NavTreeContentRow extends StatelessWidget {
  final Widget child;
  final bool isSelected;
  final VoidCallback? onTap;

  const NavTreeContentRow({
    super.key,
    required this.child,
    this.isSelected = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: isSelected,
      child: _NavTreeRowSurface(
        isSelected: isSelected,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(
            start: 12,
            end: 12,
            top: 10,
            bottom: 10,
          ),
          child: child,
        ),
      ),
    );
  }
}

/// עוטף שורת-ניווט בעיצוב הכרטיס המקובץ של מסך הספרייה: רקע [AppSurfaces.card],
/// מפריד בין שורות ([AppCard.sectionDivider]) ופינות מעוגלות בקצות הקבוצה — כך
/// קבוצה עליונה שלמה (תיקייה + צאצאיה) נראית ככרטיס אחד רציף. משותף לחיפוש,
/// הערות ושמור-וזכור.
class NavTreeGroupCard extends StatelessWidget {
  final bool isGroupStart;
  final bool isGroupEnd;
  final Widget child;

  const NavTreeGroupCard({
    super.key,
    required this.isGroupStart,
    required this.isGroupEnd,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    const radius = Radius.circular(AppTokens.radius);
    return Padding(
      padding: EdgeInsets.only(
        top: isGroupStart ? 2 : 0,
        bottom: isGroupEnd ? 2 : 0,
        left: kNavTreeSideInset,
        right: kNavTreeSideInset,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.vertical(
          top: isGroupStart ? radius : Radius.zero,
          bottom: isGroupEnd ? radius : Radius.zero,
        ),
        child: Material(
          color: AppSurfaces.card(context),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!isGroupStart) AppCard.sectionDivider(context),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

/// כפתור "נקה סינון" — מסמן שהכרטיס הוא הסינון הפעיל ולחיצה מנקה אותו.
/// גובה קבוע כדי לא להגדיל את שורת הכרטיס.
class _ClearFilterButton extends StatelessWidget {
  final VoidCallback onTap;

  const _ClearFilterButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.primaryContainer,
      borderRadius: AppTokens.borderRadiusAll,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 20,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  FluentIcons.dismiss_24_regular,
                  size: 14,
                  color: cs.onPrimaryContainer,
                ),
                const SizedBox(width: 4),
                Text(
                  context.settingsText('נקה סינון'),
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: cs.onPrimaryContainer,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
