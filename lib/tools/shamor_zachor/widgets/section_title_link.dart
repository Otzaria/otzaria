import 'package:flutter/material.dart';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/theme/theme_exports.dart';

/// כותרת הלכה שלחיצה עליה פותחת את הספר במקומה.
class SectionTitleLink extends StatefulWidget {
  final String label;
  final String tooltip;
  final TextStyle style;
  final VoidCallback? onOpen;

  const SectionTitleLink({
    super.key,
    required this.label,
    required this.tooltip,
    required this.style,
    required this.onOpen,
  });

  @override
  State<SectionTitleLink> createState() => _SectionTitleLinkState();
}

class _SectionTitleLinkState extends State<SectionTitleLink> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final onOpen = widget.onOpen;
    final primary = Theme.of(context).colorScheme.primary;
    final text = Text(
      widget.label,
      style: (_hovered || _focused) && onOpen != null
          ? widget.style.copyWith(
              color: primary,
              decoration: TextDecoration.underline,
              decorationColor: primary,
            )
          : widget.style,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      softWrap: false,
    );
    if (onOpen == null) return text;

    // רק הכותרת לחיצה ולא כל השורה, כדי שלחיצה ליד התיבות לא תפתח ספר.
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Semantics(
        link: true,
        button: true,
        child: Tooltip(
          message: widget.tooltip,
          child: InkWell(
            mouseCursor: SystemMouseCursors.click,
            onHover: (hovered) => setState(() => _hovered = hovered),
            onFocusChange: (focused) => setState(() => _focused = focused),
            onTap: onOpen,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: text),
                // מקום קבוע לאייקון, כדי שהכותרת לא תתקצר רק בריחוף.
                Padding(
                  padding: const EdgeInsetsDirectional.only(
                    start: AppTokens.spaceXS,
                  ),
                  child: Visibility.maintain(
                    visible: _hovered || _focused,
                    child: Icon(
                      FluentIcons.open_24_regular,
                      size: AppTokens.iconSM,
                      color: primary,
                    ),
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
