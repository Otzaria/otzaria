import 'dart:math';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';
import 'package:otzaria/widgets/misc/ui_label_nudge.dart';

class AppDropdownField<T> extends StatefulWidget {
  final T? value;
  final List<AppMenuEntry<T>> entries;

  /// פעולות קבועות בראש התפריט, מעל הרשימה הנגללת; לעולם אינן מסומנות כנבחרות.
  final List<AppMenuEntry<T>> pinnedEntries;
  final ValueChanged<T?>? onSelected;

  /// [InputDecoration.labelText] מוצג כתווית מעל השדה ונקרא יחד עמו בקורא
  /// מסך; [InputDecoration.hintText] משמש רמז לחיפוש בתפריט.
  final InputDecoration? decoration;

  /// שם השדה בלי תווית גלויה — לקורא מסך וכ-tooltip. לשדה בסרגל, שאין בו
  /// גובה לתווית מעל הכפתור.
  final String? semanticLabel;
  final bool enabled;
  final bool isExpanded;
  final bool enableSearch;

  /// מעביר לשורות תפריט החיפוש את [AppMenuItemVisibility] לדחיית תצוגות יקרות.
  final bool trackItemVisibility;
  final Widget Function(BuildContext context, T? value)? selectedBuilder;
  final String Function(T value)? labelBuilder;
  final List<String>? filterLabels;
  final List<bool Function(AppMenuEntry<T>)?>? filterPredicates;

  /// אינדקס הצ'יפ שנבחר בפתיחת התפריט (למשל להתאים את הסינון לערך הנוכחי).
  final int initialFilter;
  final double? menuMinWidth;

  /// בונה מותאם לפריטי התפריט (למשל תת-תפריטים). כשמסופק הוא מחליף את
  /// מיפוי ברירת המחדל של [entries]. אינו נתמך יחד עם [enableSearch].
  final List<PopupMenuEntry<T>> Function(
    BuildContext context,
    AppMenuMetrics metrics,
  )?
  menuItemsBuilder;

  const AppDropdownField({
    super.key,
    required this.value,
    required this.entries,
    required this.onSelected,
    this.pinnedEntries = const [],
    this.decoration,
    this.semanticLabel,
    this.enabled = true,
    this.isExpanded = true,
    this.enableSearch = false,
    this.trackItemVisibility = false,
    this.selectedBuilder,
    this.labelBuilder,
    this.filterLabels,
    this.filterPredicates,
    this.initialFilter = 0,
    this.menuMinWidth,
    this.menuItemsBuilder,
  });

  @override
  State<AppDropdownField<T>> createState() => _AppDropdownFieldState<T>();
}

class _AppDropdownFieldState<T> extends State<AppDropdownField<T>> {
  static const double _startPadding = AppTokens.spaceMD;
  static const double _endPadding = AppTokens.spaceSM;
  static const double _arrowGap = 8;

  /// האייקון שיורש הכפתור מ-[FilledButton] (M3).
  static const double _fieldIconSize = 18;

  final GlobalKey _anchorKey = GlobalKey();
  final FocusNode _focusNode = FocusNode();
  bool _menuOpen = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  String get _selectedLabel {
    if (widget.value == null) return '';
    for (final entry in widget.entries) {
      if (entry.value == widget.value) return entry.label;
    }
    if (widget.labelBuilder != null) {
      return widget.labelBuilder!(widget.value as T);
    }
    return '';
  }

  AppMenuEntry<T>? get _selectedEntry {
    if (widget.value == null) return null;
    for (final entry in widget.entries) {
      if (entry.value == widget.value) return entry;
    }
    return null;
  }

  /// הרוחב הדרוש כדי להציג את הפריט הארוך ביותר ברשימה בלי קיצוץ (עם רצפה
  /// אופציונלית מ-[AppDropdownField.menuMinWidth]) — אותו חישוב שקובע גם
  /// את רוחב התפריט הנפתח (calculateAppMenuPreferredWidth).
  double _preferredMenuWidth(BuildContext context) {
    final metrics =
        Theme.of(context).extension<AppMenuMetrics>() ??
        AppMenuMetrics.create(compactMenus: false);
    final computed = calculateAppMenuPreferredWidth(
      metrics,
      [...widget.pinnedEntries, ...widget.entries],
      textScaler: MediaQuery.textScalerOf(context),
    );
    return max(computed, widget.menuMinWidth ?? 0.0);
  }

  /// רוחב הכפתור: כמו התפריט. במצומצם רצפת הרוחב של התפריט נמוכה והריפוד שלו
  /// קטן מזה של הכפתור, ולכן הכפתור מקבל את מה שהתווית שלו צריכה.
  double _preferredFieldWidth(BuildContext context) {
    final menuWidth = _preferredMenuWidth(context);
    final metrics = Theme.of(context).extension<AppMenuMetrics>();
    if (metrics == null || !metrics.compactMenus) return menuWidth;
    const fieldChrome =
        _startPadding + _endPadding + _arrowGap + _fieldIconSize;
    final menuChrome =
        metrics.itemPadding.horizontal + metrics.iconSize + metrics.iconGap;
    final content = calculateAppMenuPreferredWidth(
      metrics.copyWith(menuMinWidth: 0),
      [...widget.pinnedEntries, ...widget.entries],
      textScaler: MediaQuery.textScalerOf(context),
    );
    // המידה כבר כוללת סימן בחירה וריפוד של תפריט: מחליפים אותם בחץ ובריפוד
    // של הכפתור. הסגנון של הכפתור (labelLarge) מרווח מעט יותר בין האותיות.
    final letterSpacing = MediaQuery.textScalerOf(context).scale(4);
    return max(menuWidth, content + fieldChrome - menuChrome + letterSpacing);
  }

  Future<void> _openSelectionMenu() async {
    if (_menuOpen ||
        !widget.enabled ||
        widget.onSelected == null ||
        (widget.entries.isEmpty && widget.pinnedEntries.isEmpty)) {
      return;
    }
    final anchorContext = _anchorKey.currentContext;
    if (anchorContext == null) return;

    _menuOpen = true;
    final T? selected;
    try {
      selected = widget.enableSearch
          ? await showAnchoredAppSearchMenu<T>(
              context: context,
              anchorContext: anchorContext,
              entries: widget.entries,
              initialValue: widget.value,
              trackItemVisibility: widget.trackItemVisibility,
              searchHint:
                  widget.decoration?.hintText ??
                  widget.decoration?.labelText ??
                  widget.semanticLabel ??
                  context.settingsText('חיפוש'),
              filterLabels: widget.filterLabels,
              filterPredicates: widget.filterPredicates,
              initialFilter: widget.initialFilter,
              menuMinWidth: widget.menuMinWidth,
            )
          : await showAnchoredAppMenu<T>(
              context: context,
              anchorContext: anchorContext,
              initialValue: widget.value,
              minWidth: _preferredMenuWidth(context),
              itemsBuilder: (metrics) =>
                  widget.menuItemsBuilder?.call(context, metrics) ??
                  widget.entries
                      .map<PopupMenuEntry<T>>(
                        (entry) => buildAppPopupMenuItem<T>(
                          context,
                          entry,
                          metrics,
                          widget.value,
                        ),
                      )
                      .toList(),
              pinnedItemsBuilder: (metrics) => [
                for (final entry in widget.pinnedEntries)
                  buildAppPopupMenuItem<T>(context, entry, metrics, null),
              ],
            );
    } finally {
      _menuOpen = false;
    }

    if (!mounted) return;
    // דחיית הפוקוס לפריים הבא — showMenu/push מחזירים Future לפני שאנימציית
    // הסגירה מסיימת; requestFocus() שמוקדם מדי מובס ע"י ה-FocusManager.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isCurrent != false) {
        _focusNode.requestFocus();
      }
    });
    if (selected != null) widget.onSelected?.call(selected);
  }

  @override
  Widget build(BuildContext context) {
    assert(widget.pinnedEntries.isEmpty || !widget.enableSearch);
    final effectiveEnabled =
        widget.enabled &&
        widget.onSelected != null &&
        (widget.entries.isNotEmpty || widget.pinnedEntries.isNotEmpty);

    final selectedEntry = _selectedEntry;
    final customLabelWidget = widget.selectedBuilder?.call(
      context,
      widget.value,
    );

    final content = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (selectedEntry?.icon != null) ...[
          RtlIcon(selectedEntry!.icon!),
          const SizedBox(width: 8),
        ],
        Flexible(
          child:
              customLabelWidget ??
              UiLabelNudge(
                child: Text(
                  _selectedLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
        ),
      ],
    );

    final button = FilledButton.tonal(
      focusNode: _focusNode,
      onPressed: effectiveEnabled ? _openSelectionMenu : null,
      style: FilledButton.styleFrom(
        minimumSize: const Size(double.infinity, 40),
        padding: const EdgeInsetsDirectional.fromSTEB(
          _startPadding,
          0,
          _endPadding,
          0,
        ),
      ),
      // הרוחב הסופי נקבע ע"י ההורה (Expanded/SizedBox למטה) — לכן תמיד
      // ממלאים אותו במלואו, כדי שהחץ יישאר צמוד לקצה הכפתור.
      child: Builder(
        builder: (context) {
          // האייקון בגודל של הכפתור (IconTheme שלו), ולכן נקרא מתוכו.
          // מרכז השטח של התווית רחוק ממרכז הכפתור בחצי ההפרש בין הצדדים:
          // בסוף ריווח, חץ ורווח; בהתחלה ריווח בלבד.
          final shift =
              (_endPadding +
                  (IconTheme.of(context).size ?? 24) +
                  _arrowGap -
                  _startPadding) /
              2;
          return Row(
            mainAxisSize: MainAxisSize.max,
            children: [
              Expanded(
                child: _CenterOnButton(shift: shift, child: content),
              ),
              const SizedBox(width: _arrowGap),
              Icon(FluentIcons.chevron_down_24_regular),
            ],
          );
        },
      ),
    );

    if (widget.isExpanded) {
      return _withLabel(context, KeyedSubtree(key: _anchorKey, child: button));
    }

    // ללא isExpanded: הכפתור רחב כמו התפריט הנפתח (לפי הפריט הארוך ביותר),
    // אך לא יותר מהמקום שההורה מקצה לו.
    final preferredWidth = _preferredFieldWidth(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth
            ? min(preferredWidth, constraints.maxWidth)
            : preferredWidth;
        return SizedBox(
          width: width,
          child: _withLabel(
            context,
            KeyedSubtree(key: _anchorKey, child: button),
          ),
        );
      },
    );
  }

  /// התווית מעל הכפתור; התפריט נפתח מהכפתור עצמו ([_anchorKey]).
  Widget _withLabel(BuildContext context, Widget field) {
    final semanticLabel = widget.semanticLabel;
    if (semanticLabel != null) {
      return Tooltip(
        message: semanticLabel,
        child: MergeSemantics(
          child: Semantics(label: semanticLabel, child: field),
        ),
      );
    }
    final label = widget.decoration?.labelText;
    if (label == null || label.isEmpty) return field;
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(
              start: AppTokens.spaceXS,
              bottom: AppTokens.labelFieldGap,
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          field,
        ],
      ),
    );
  }
}

/// ממרכז את התווית על כל רוחב הכפתור, ולא רק על השטח שבין הקצה לחץ: הכפתור
/// הוא כמוסה אחת, והחץ הוא סימן בצד. [shift] הוא המרחק ממרכז השטח של
/// התווית למרכז הכפתור, לכיוון החץ.
/// תווית ארוכה זזה פחות, עד שהיא נוגעת בשטח של החץ, ולכן לעולם אינה נחתכת
/// מוקדם יותר משהייתה נחתכת בלי המרכוז.
class _CenterOnButton extends SingleChildRenderObjectWidget {
  const _CenterOnButton({required this.shift, required super.child});

  final double shift;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderCenterOnButton(shift, Directionality.of(context));

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderCenterOnButton renderObject,
  ) {
    renderObject
      ..shift = shift
      ..textDirection = Directionality.of(context);
  }
}

class _RenderCenterOnButton extends RenderShiftedBox {
  _RenderCenterOnButton(this._shift, this._textDirection) : super(null);

  double _shift;
  set shift(double value) {
    if (value == _shift) return;
    _shift = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  Size _sizeFor(BoxConstraints constraints, Size childSize) =>
      constraints.constrain(
        Size(
          constraints.hasBoundedWidth ? constraints.maxWidth : childSize.width,
          childSize.height,
        ),
      );

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final child = this.child;
    if (child == null) return constraints.smallest;
    return _sizeFor(constraints, child.getDryLayout(constraints.loosen()));
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(constraints.loosen(), parentUsesSize: true);
    size = _sizeFor(constraints, child.size);
    final free = max(0.0, size.width - child.size.width);
    // לכיוון החץ (הקצה הסופי), אבל לא מעבר לשטח של התווית.
    final toEnd = max(-free / 2, min(_shift, free / 2));
    final dx = _textDirection == TextDirection.rtl
        ? free / 2 - toEnd
        : free / 2 + toEnd;
    (child.parentData! as BoxParentData).offset = Offset(
      dx,
      (size.height - child.size.height) / 2,
    );
  }
}
