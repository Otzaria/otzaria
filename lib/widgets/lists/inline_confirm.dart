import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';

/// שאלת אישור בתוך חלונית, במקום דיאלוג. הפוקוס על "ביטול", ו-Escape מבטל.
class InlineConfirm extends StatefulWidget {
  const InlineConfirm({
    super.key,
    required this.title,
    required this.onCancel,
    required this.onConfirm,
    this.message,
    this.confirmText,
    this.isDestructive = true,
    this.alternativeText,
    this.onAlternative,
  });

  final String title;
  final String? message;

  /// null = "מחק".
  final String? confirmText;
  final bool isDestructive;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  /// אפשרות שנייה לצד [onConfirm].
  final String? alternativeText;
  final VoidCallback? onAlternative;

  @override
  State<InlineConfirm> createState() => _InlineConfirmState();
}

class _InlineConfirmState extends State<InlineConfirm> {
  final _cancelFocus = FocusNode();
  final _previousFocus = FocusManager.instance.primaryFocus;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _cancelFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _cancelFocus.dispose();
    super.dispose();
  }

  void _finish(VoidCallback action) {
    if (_previousFocus?.context?.mounted ?? false) {
      _previousFocus!.requestFocus();
    }
    action();
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    _finish(widget.onCancel);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final confirmText = widget.confirmText ?? context.settingsText('מחק');
    void confirm() => _finish(widget.onConfirm);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKeyEvent,
      child: Semantics(
        container: true,
        liveRegion: true,
        child: ColoredBox(
          color: theme.colorScheme.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppTokens.spaceMD,
              vertical: AppTokens.spaceSMD,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (widget.message case final message?)
                  Text(
                    message,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                const SizedBox(height: AppTokens.spaceSM),
                Wrap(
                  spacing: AppTokens.spaceSM,
                  runSpacing: AppTokens.spaceXS,
                  children: [
                    if (widget.isDestructive)
                      ActionButton.warning(
                        text: confirmText,
                        onPressed: confirm,
                      )
                    else
                      ActionButton.recommended(
                        text: confirmText,
                        onPressed: confirm,
                      ),
                    if (widget.alternativeText case final alternative?)
                      ActionButton.neutral(
                        text: alternative,
                        onPressed: () => _finish(widget.onAlternative!),
                      ),
                    ActionButton.neutral(
                      text: context.settingsText('ביטול'),
                      focusNode: _cancelFocus,
                      onPressed: () => _finish(widget.onCancel),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// גוף של חלונית רשימה: כותרת, שאלת אישור פתוחה והרשימה. Escape מבטל קודם
/// את השאלה, גם כשהפוקוס ברשימה.
class ListPanelBody extends StatelessWidget {
  const ListPanelBody({
    super.key,
    required this.child,
    required this.fill,
    this.header,
    this.confirm,
  });

  final Widget? header;
  final InlineConfirm? confirm;
  final Widget child;

  /// true — הרשימה ממלאת את הגובה; false — הגובה לפי התוכן.
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final confirm = this.confirm;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (confirm == null ||
            event is! KeyDownEvent ||
            event.logicalKey != LogicalKeyboardKey.escape) {
          return KeyEventResult.ignored;
        }
        confirm.onCancel();
        return KeyEventResult.handled;
      },
      child: Column(
        mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?header,
          ?confirm,
          Flexible(fit: fill ? FlexFit.tight : FlexFit.loose, child: child),
        ],
      ),
    );
  }
}
