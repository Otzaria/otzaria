import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/core/messages/messages_exports.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/dialogs/app_dialogs.dart';
import 'package:otzaria/widgets/navigation/responsive_action_bar.dart';

/// קביעת ברירת מחדל לחלונית המפרשים של הספר, בתפריטי קוראי טקסט ו-PDF.
ActionButtonData buildCommentaryOpeningAction(
  BuildContext context, {
  required Book book,
}) => ActionButtonData(
  widget: const SizedBox.shrink(),
  icon: FluentIcons.panel_right_24_regular,
  tooltip: context.settingsText('פתיחת מפרשים בספר זה'),
  onPressed: () => showCommentaryOpeningDialog(context: context, book: book),
);

/// הבחירה נשמרת לספר בלבד; היא אינה פותחת או סוגרת את החלונית הנוכחית.
Future<void> showCommentaryOpeningDialog({
  required BuildContext context,
  required Book book,
}) async {
  if (!context.mounted) return;
  final window = AppWindowKeys.of(context);
  bool? saved;
  try {
    saved = await PerBookSettings.loadDefaultCommentaryOpen(book);
  } catch (error, stack) {
    debugPrint('Failed to read commentary opening preference: $error\n$stack');
    if (context.mounted) {
      UiSnack.showError(CommonMessages.loadFailed, window: window);
    }
    return;
  }
  if (!context.mounted) return;
  bool? choice = saved;
  final globalDefault =
      Settings.getValue<bool>(SettingsRepository.keyDefaultCommentaryOpen) ??
      false;
  final confirmed = await showTwoActionsDialog(
    context: context,
    title: context.settingsText('פתיחת מפרשים בספר זה'),
    icon: FluentIcons.panel_right_24_regular,
    size: AppDialogSize.medium,
    confirmText: context.settingsText('שמור'),
    customContent: StatefulBuilder(
      builder: (context, setState) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(book.title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: AppTokens.spaceSM),
          Text(
            context.settingsText(
              'הבחירה תחול בפתיחות הבאות של ספר זה. פתיחה אוטומטית דורשת מפרשים נבחרים ותצוגת מפרשים בצד.',
            ),
          ),
          const SizedBox(height: AppTokens.spaceMD),
          Wrap(
            spacing: AppTokens.spaceSM,
            runSpacing: AppTokens.spaceSM,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(context.settingsText('פתח אוטומטית')),
              Semantics(
                label: context.settingsText('פתח אוטומטית'),
                child: Switch(
                  key: const ValueKey('book-commentary-opening'),
                  value: choice ?? globalDefault,
                  onChanged: (value) => setState(() => choice = value),
                ),
              ),
              FilterChip(
                key: const ValueKey('book-commentary-opening-inherit'),
                label: Text(context.settingsText('לפי ההגדרה הכללית')),
                selected: choice == null,
                onSelected: (inherit) => setState(
                  () => choice = inherit ? null : globalDefault,
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  if (confirmed != true || !context.mounted) return;
  try {
    await PerBookSettings.setDefaultCommentaryOpen(book, choice);
    if (context.mounted) {
      UiSnack.show(CommonMessages.savedSuccessfully, window: window);
    }
  } catch (error, stack) {
    debugPrint('Failed to save commentary opening preference: $error\n$stack');
    if (context.mounted) {
      UiSnack.showError(
        SettingsMessages.perBookSettingsSaveError,
        window: window,
      );
    }
  }
}
