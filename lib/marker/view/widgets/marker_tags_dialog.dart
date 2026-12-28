import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/core/messages/marker_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/marker/models/marker_highlight.dart';
import 'package:otzaria/marker/services/marker_actions.dart';
import 'package:otzaria/marker/view/widgets/marker_dialogs.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';
import 'package:otzaria/widgets/dialogs/input_dialog.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';

/// שינוי שם, מיזוג ומחיקה של תגיות בכל הסימונים. שם קיים ממזג את שתי
/// התגיות לאחת.
Future<void> showMarkerTagsDialog(
  BuildContext context, {
  @visibleForTesting MarkerActions? actions,
}) async {
  final source = actions ?? MarkerActions.instance;
  final tags = await source.tags();
  if (!context.mounted) return;
  await showDialogUntilTornDown<void>(
    context: context,
    builder: (dialogContext) => AppDialogFrame(
      title: 'ניהול תגיות',
      icon: FluentIcons.tag_24_regular,
      scrollable: true,
      actions: [
        ActionButton.neutral(
          text: 'סגור',
          onPressed: () => Navigator.of(dialogContext).pop(),
        ),
      ],
      child: _TagsList(initial: tags, actions: source),
    ),
  );
}

class _TagsList extends StatefulWidget {
  final List<({String tag, int count})> initial;
  final MarkerActions actions;

  const _TagsList({required this.initial, required this.actions});

  @override
  State<_TagsList> createState() => _TagsListState();
}

class _TagsListState extends State<_TagsList> {
  late List<({String tag, int count})> _tags = widget.initial;

  Future<void> _replace(String from, String? to) async {
    try {
      final changed = await widget.actions.replaceTag(from, to);
      UiSnack.showQuick(MarkerMessages.tagReplaced(changed));
      final tags = await widget.actions.tags();
      if (mounted) setState(() => _tags = tags);
    } catch (error) {
      debugPrint('Marker tag change failed: $error');
      UiSnack.showError(MarkerMessages.saveFailed);
    }
  }

  Future<void> _rename(String tag) async {
    final text = await showInputDialog(
      context: context,
      title: 'שינוי שם תגית',
      subtitle: 'שם של תגית קיימת ימזג את שתיהן',
      labelText: 'שם התגית',
      initialValue: tag,
      icon: FluentIcons.tag_24_regular,
    );
    if (text == null) return;
    final name = MarkerHighlight.normalizeTags([text]);
    // פסיק מפצל את השם לכמה תגיות, והשינוי הוא לתגית אחת.
    if (name.length > 1) {
      UiSnack.show(MarkerMessages.tagNameOne);
      return;
    }
    if (name.length == 1 && name.single != tag) {
      await _replace(tag, name.single);
    }
  }

  Future<void> _delete(String tag, int count) async {
    final confirmed = await confirmMarkerAction(
      context,
      title: 'להסיר את התגית?',
      content: count == 1
          ? 'התגית "$tag" תוסר מהסימון. הסימון עצמו יישאר.'
          : 'התגית "$tag" תוסר מ-$count סימונים. הסימונים עצמם יישארו.',
      confirmText: context.settingsText('הסר'),
    );
    if (confirmed) await _replace(tag, null);
  }

  @override
  Widget build(BuildContext context) {
    if (_tags.isEmpty) {
      return const OtzariaEmptyState(
        icon: FluentIcons.tag_24_regular,
        title: 'אין עדיין תגיות',
        isCompact: true,
        scrollable: false,
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final tag in _tags)
          ListTile(
            title: Text(tag.tag),
            subtitle: Text(
              tag.count == 1 ? 'סימון אחד' : '${tag.count} סימונים',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIconButton(
                  size: AppIconButtonSize.medium,
                  tooltip: 'שינוי שם',
                  onPressed: () => _rename(tag.tag),
                  icon: const Icon(FluentIcons.edit_24_regular),
                ),
                AppIconButton(
                  size: AppIconButtonSize.medium,
                  tooltip: 'הסרת התגית',
                  onPressed: () => _delete(tag.tag, tag.count),
                  icon: const Icon(FluentIcons.delete_24_regular),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
