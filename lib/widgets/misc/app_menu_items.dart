import 'dart:math';

import 'package:flutter/material.dart';
import 'package:otzaria_context_menu/otzaria_context_menu.dart' as menu;
import 'package:otzaria_context_menu/otzaria_context_menu.dart'
    show AppMenuEntry, AppMenuMetrics;
import 'package:otzaria/widgets/misc/app_menu_presentation.dart';

Widget buildAppMenuRowContent(
  BuildContext context,
  AppMenuMetrics metrics, {
  required String label,
  double? maxWidth,
  Widget? labelWidget,
  IconData? icon,
  Widget? trailing,
  bool isSelected = false,
  bool isDestructive = false,
  bool enabled = true,
  bool reserveTrailingGap = false,
  double trailingReservedWidth = 0,
}) => menu.buildAppMenuRowContent(
  context,
  metrics,
  presentation: createAppMenuPresentation(context, metrics: metrics),
  label: label,
  maxWidth: maxWidth,
  labelWidget: labelWidget,
  icon: icon,
  trailing: trailing,
  isSelected: isSelected,
  isDestructive: isDestructive,
  enabled: enabled,
  reserveTrailingGap: reserveTrailingGap,
  trailingReservedWidth: trailingReservedWidth,
);

PopupMenuEntry<T> buildAppPopupMenuItem<T>(
  BuildContext context,
  AppMenuEntry<T> entry,
  AppMenuMetrics metrics,
  T? selectedValue, {
  Key? key,
}) {
  final isSelected = selectedValue != null && entry.value == selectedValue;

  return PopupMenuItem<T>(
    key: key,
    value: entry.value,
    enabled: entry.enabled,
    height: metrics.itemHeight,
    // padding: EdgeInsets.zero — הריפוד מנוהל ב-buildAppMenuRowContent
    // כדי שהצבע הנבחר יכסה שורה שלמה
    padding: EdgeInsets.zero,
    child: buildAppMenuRowContent(
      context,
      metrics,
      label: entry.label,
      labelWidget: entry.labelWidget,
      icon: entry.icon,
      trailing: entry.trailing,
      isSelected: isSelected,
      isDestructive: entry.isDestructive,
      enabled: entry.enabled,
    ),
  );
}

PopupMenuEntry<T> buildAppCustomPopupMenuItem<T>({
  required BuildContext context,
  required AppMenuMetrics metrics,
  required Widget child,
  bool enabled = false,
  double? height,
  EdgeInsets padding = EdgeInsets.zero,
}) {
  return PopupMenuItem<T>(
    enabled: enabled,
    height: height ?? metrics.itemHeight,
    padding: padding,
    child: child,
  );
}

class AppMenuRowEntry<T> extends PopupMenuEntry<T> {
  final Widget child;

  @override
  final double height;

  const AppMenuRowEntry({
    super.key,
    required this.child,
    required this.height,
  });

  @override
  bool represents(T? value) => false;

  @override
  State<AppMenuRowEntry<T>> createState() => _AppMenuRowEntryState<T>();
}

class _AppMenuRowEntryState<T> extends State<AppMenuRowEntry<T>> {
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      child: SizedBox(height: widget.height, child: widget.child),
    );
  }
}

ButtonStyle buildAppSubmenuItemStyle(
  BuildContext context,
  AppMenuMetrics metrics,
) => menu.buildAppSubmenuItemStyle(
  context,
  metrics,
  presentation: createAppMenuPresentation(context, metrics: metrics),
);

PopupMenuEntry<T> buildAppSubmenuPopupMenuItem<T>({
  required BuildContext context,
  required AppMenuMetrics metrics,
  required String label,
  IconData? icon,
  required List<PopupMenuEntry<T>> menuChildren,
  ValueChanged<T>? onSelected,
}) {
  return buildAppCustomPopupMenuItem<T>(
    context: context,
    metrics: metrics,
    // הכפתור הפנימי הוא שצובע ריחוף ופוקוס ופותח את תת-התפריט. PopupMenuItem
    // מופעל היה צובע שכבת ריחוף נוספת, והשורה נראית כהה משורה רגילה.
    enabled: false,
    // PopupMenuItem מושבת מעמעם כל אייקון שבתוכו ל־0.38; הכפתור הפנימי פעיל,
    // ולכן האייקון והחץ חוזרים לאטימות מלאה.
    child: IconTheme.merge(
      data: const IconThemeData(opacity: 1),
      child: _SubmenuItemWidget<T>(
        metrics: metrics,
        label: label,
        icon: icon,
        menuChildren: menuChildren,
        onSelected: onSelected,
      ),
    ),
  );
}

class _SubmenuItemWidget<T> extends StatefulWidget {
  final AppMenuMetrics metrics;
  final String label;
  final IconData? icon;
  final List<PopupMenuEntry<T>> menuChildren;
  final ValueChanged<T>? onSelected;

  const _SubmenuItemWidget({
    required this.metrics,
    required this.label,
    this.icon,
    required this.menuChildren,
    this.onSelected,
  });

  @override
  State<_SubmenuItemWidget<T>> createState() => _SubmenuItemWidgetState<T>();
}

class _SubmenuItemWidgetState<T> extends State<_SubmenuItemWidget<T>> {
  final _controller = MenuController();

  @override
  Widget build(BuildContext context) {
    final presentation = createAppMenuPresentation(
      context,
      metrics: widget.metrics,
    );
    final itemStyle = buildAppSubmenuItemStyle(context, widget.metrics)
        .copyWith(
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        );
    return menu.AppSubmenuButton(
      controller: _controller,
      presentation: presentation,
      preserveFocus: false,
      maxWidth: min(320, MediaQuery.sizeOf(context).width - 16),
      menuStyle: Theme.of(context).menuTheme.style,
      style: itemStyle,
      menuChildren: [
        for (final entry in widget.menuChildren)
          if (entry is PopupMenuItem<T>)
            MenuItemButton(
              style: itemStyle,
              onPressed: !entry.enabled
                  ? null
                  : () {
                      _controller.close();
                      Navigator.of(context).pop();
                      entry.onTap?.call();
                      final value = entry.value;
                      if (value != null) widget.onSelected?.call(value);
                    },
              child: entry.child ?? const SizedBox.shrink(),
            )
          else
            entry,
      ],
      childBuilder: (context, openToRight) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        // ריחוף כבר פותח את הילד. לחיצה על שורת האב משאירה אותו פתוח
        // לבחירה, במקום להפעיל שוב את toggle הסגירה של SubmenuButton.
        // ה-padding נמצא בתוך השורה, כך שגם לחיצה בשוליה מטופלת כאן.
        onTap: widget.menuChildren.isEmpty ? null : _controller.open,
        child: buildAppMenuRowContent(
          context,
          widget.metrics,
          label: widget.label,
          icon: widget.icon,
          trailing: presentation.submenuArrowBuilder(
            context,
            openToRight,
            widget.metrics.iconSize,
            null,
          ),
        ),
      ),
      child: const SizedBox.shrink(),
    );
  }
}
