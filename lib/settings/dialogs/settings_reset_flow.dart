import 'package:flutter/material.dart';

import 'package:otzaria/core/app_runtime_reset.dart';
import 'package:otzaria/core/messages/settings_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/plugins/view/webview_environment_holder.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/services/safer_mode_guard.dart';
import 'package:otzaria/settings/services/settings_reset.dart';
import 'package:otzaria/shortcuts/shortcut_preferences.dart';
import 'package:otzaria/widgets/misc/restart_widget.dart';
import 'package:otzaria/widgets/widgets_exports.dart';

/// מסלול "איפוס הגדרות": סיסמה, אישור, גיבוי, מחיקה וטעינה מחדש.
abstract final class SettingsResetFlow {
  /// סטטי: כל החלונות חולקים את אותן הגדרות, ולכן רץ איפוס אחד בכולם.
  static bool _running = false;

  static Future<void> run(BuildContext context) async {
    if (_running) return;
    _running = true;
    try {
      await _run(context);
    } finally {
      _running = false;
    }
  }

  static Future<void> _run(BuildContext context) async {
    if (!await verifySaferModePassword(context) || !context.mounted) return;

    final confirmed = await showWarningDialog(
      context: context,
      title: context.settingsText('לאפס את ההגדרות?'),
      content: context.settingsText(
        'המראה, הכתב, החלוניות, קיצורי המקשים ושאר ההעדפות יחזרו למצב '
        'ההתחלתי. גם סיסמת מצב סייפר, כתובת הדוא"ל לדיווחים וההסכמה לחיפוש '
        'החכם יימחקו.\n\n'
        'לא ישתנו: הספרים, הסימניות, ההיסטוריה, ההערות, "שמור וזכור", אירועי '
        'לוח השנה, התיקיות שהוספת והבחירה במצב מנותק.\n\n'
        'לפני האיפוס יישמר גיבוי.',
      ),
      cancelText: context.settingsText('ביטול'),
      confirmText: context.settingsText('אפס הגדרות'),
    );
    if (confirmed != true || !context.mounted) return;

    await ShortcutPreferences.reset(() => _resetPreferences(context));
  }

  static Future<void> _resetPreferences(BuildContext context) async {
    if (!context.mounted) return;
    if (!await _backupOrConfirmWithout(context) || !context.mounted) return;

    try {
      await _withProgress(context, resetRuntimeStateForAppRestart);
      if (!context.mounted) return;
      await _withProgress(context, () async {
        await SettingsReset.clearPreferences();
        await refreshRuntimePreferencesAfterSettingsReset();
      });
    } catch (error, stackTrace) {
      debugPrint('Settings reset failed: $error\n$stackTrace');
      UiSnack.showError(SettingsMessages.settingsResetFailed);
      return;
    }
    if (!context.mounted) return;
    RestartWidget.restartApp(
      context,
      afterRestart: WebViewEnvironmentHolder.disposeForAppRestart,
    );
  }

  /// האם להמשיך באיפוס: הגיבוי נשמר, או שהמשתמש אישר לאפס בלעדיו.
  static Future<bool> _backupOrConfirmWithout(BuildContext context) async {
    try {
      await _withProgress(context, SettingsReset.createBackup);
      return true;
    } catch (error, stackTrace) {
      debugPrint('Backup before settings reset failed: $error\n$stackTrace');
    }
    if (!context.mounted) return false;
    final confirmed = await showWarningDialog(
      context: context,
      title: context.settingsText('הגיבוי לא נשמר'),
      content: context.settingsText(
        'לא ניתן היה לשמור גיבוי מלא של ההגדרות. שום דבר לא נמחק. אפשר לבטל, '
        'או לאפס בלי גיבוי.',
      ),
      subtitle: context.settingsText('פעולה זו אינה הפיכה!'),
      cancelText: context.settingsText('ביטול'),
      confirmText: context.settingsText('אפס בלי גיבוי'),
    );
    return confirmed == true;
  }

  static Future<void> _withProgress(
    BuildContext context,
    Future<void> Function() task,
  ) => runWithBlockingProgress(
    context: context,
    title: context.settingsText('איפוס הגדרות'),
    message: context.settingsText('האיפוס מתבצע כעת. אין לסגור את התוכנה.'),
    task: task,
  );
}
