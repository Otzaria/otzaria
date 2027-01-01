import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';

/// עריכת טקסט של פריט אחד ברשימה. מוחזק במסך ולא בשורה, כדי שסינון שמזיז
/// או מסתיר את השורה לא יאבד את מה שהוקלד.
class CompactRowEdit extends ChangeNotifier {
  final textController = TextEditingController();
  final focusNode = FocusNode(debugLabel: 'compactRowEdit');
  Object? _key;

  /// מזהה הפריט הנערך, או null.
  Object? get key => _key;

  /// מתחיל לערוך את הפריט [key]. הטקסט מסומן כולו, כך שהקלדה מחליפה אותו.
  void start(Object key, String text) {
    _key = key;
    textController.value = TextEditingValue(
      text: text,
      selection: TextSelection(baseOffset: 0, extentOffset: text.length),
    );
    notifyListeners();
    // השדה נבנה רק בפריים הבא. autofocus אינו פועל כשהפוקוס כבר בחיפוש.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_key == key && focusNode.context != null) focusNode.requestFocus();
    });
  }

  void stop() {
    if (_key == null) return;
    _key = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _key = null;
    textController.dispose();
    focusNode.dispose();
    super.dispose();
  }
}

/// שדה עריכה במקום תוכן של שורה: Enter או ✓ שומרים, ו-Escape מבטל.
class CompactRowEditor extends StatelessWidget {
  const CompactRowEditor({
    super.key,
    required this.edit,
    required this.label,
    required this.onSubmit,
    required this.onCancel,
  });

  final CompactRowEdit edit;

  /// שם השדה, לרמז ולקורא מסך.
  final String label;
  final ValueChanged<String> onSubmit;
  final VoidCallback onCancel;

  void _submit() => onSubmit(edit.textController.text.trim());

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent ||
            event.logicalKey != LogicalKeyboardKey.escape) {
          return KeyEventResult.ignored;
        }
        onCancel();
        return KeyEventResult.handled;
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppTokens.spaceSM,
          vertical: AppTokens.spaceXS,
        ),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                label: label,
                child: RtlTextField(
                  controller: edit.textController,
                  focusNode: edit.focusNode,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                  decoration: InputDecoration(isDense: true, hintText: label),
                  onSubmitted: (_) => _submit(),
                ),
              ),
            ),
            const SizedBox(width: AppTokens.spaceXS),
            AppIconButton(
              size: AppIconButtonSize.medium,
              icon: const Icon(FluentIcons.checkmark_24_regular),
              tooltip: context.settingsText('שמור'),
              onPressed: _submit,
            ),
          ],
        ),
      ),
    );
  }
}
