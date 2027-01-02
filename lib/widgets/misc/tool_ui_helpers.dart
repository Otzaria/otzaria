// lib/widgets/misc/tool_ui_helpers.dart
//
// עזרי UI משותפים למסכי כלים.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/misc/page_keys.dart';
import 'package:otzaria/widgets/misc/progressive_scrolling.dart';

/// עוטף תוכן כלי עם אפשרות למרכוז אופקי והגבלת רוחב.
class ToolPanelWrapper extends StatelessWidget {
  final Widget child;
  final bool centerContent;
  final bool paintBackground;

  const ToolPanelWrapper({
    super.key,
    required this.child,
    this.centerContent = true,
    this.paintBackground = false,
  });

  @override
  Widget build(BuildContext context) {
    Widget content = child;

    if (centerContent) {
      content = Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: LayoutConstraints.panelContentMaxWidth,
          ),
          child: child,
        ),
      );
    }

    if (!paintBackground) {
      return content;
    }

    return ColoredBox(
      color: AppSurfaces.panelBackground(context),
      child: content,
    );
  }
}

/// מקשי הגלילה של גוף כלי: [handlePageKeysOf], [handleLineKeys] ורווח קדימה.
/// צירוף עם מקש אחר (Ctrl+PageDown, Shift+רווח) נשאר לקיצורים.
KeyEventResult handleToolPageKey(
  FocusNode node,
  KeyEvent event,
  ScrollController controller,
) {
  if (event.logicalKey != LogicalKeyboardKey.space) {
    return isPageKey(event)
        ? handlePageKeysOf(controller, event)
        : handleLineKeys(node, event);
  }
  if (event is KeyUpEvent || !ShortcutHelper.hasNoModifiers) {
    return KeyEventResult.ignored;
  }
  if (controller.hasClients) {
    animatePageScroll(controller.position, forward: true);
  }
  return KeyEventResult.handled;
}
