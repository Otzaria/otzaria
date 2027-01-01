import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/settings/l10n/settings_text.dart';
import 'package:otzaria/shortcuts/catalog/shortcut_action.dart';
import 'package:otzaria/shortcuts/shortcut_assessment.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/view/shortcut_label.dart';

/// "החזק Ctrl, ובלי לעזוב הקש אות", עם המקש של המערכת.
String howToPressShortcut(BuildContext context) => context.settingsText(
  'החזק {key}, ובלי לעזוב הקש אות',
  args: {'key': ShortcutHelper.usesMacModifiers ? '⌘' : 'Ctrl'},
);

const _editingUses = {
  'ctrl+a': 'סימון הכול',
  'ctrl+c': 'העתקה',
  'ctrl+v': 'הדבקה',
  'ctrl+x': 'גזירה',
  'ctrl+y': 'ביצוע חוזר',
  'ctrl+z': 'ביטול הפעולה האחרונה',
};

/// מה הצירוף עושה כבר היום, חוץ מפעולות שמחזיקות בו. null = כלום.
String? explainShortcutUse(BuildContext context, ShortcutAssessment assessed) {
  final keys = {'keys': isolatedShortcut(assessed.combo)};
  if (!assessed.supported) {
    return context.settingsText('המקש הזה אינו נתמך.');
  }
  if (assessed.systemReserved) {
    return context.settingsText(
      defaultTargetPlatform == TargetPlatform.windows
          ? '{keys} שייך ל-Windows.'
          : '{keys} שייך למערכת ההפעלה.',
      args: keys,
    );
  }
  if (assessed.fixed case final fixed?) {
    final args = {...keys, 'action': '"${context.settingsText(fixed.label)}"'};
    return fixed.rule == FixedShortcutRule.localOnly
        ? context.settingsText(
            'בלוח השנה {keys} פותח את {action}, ולכן קיצור אחר לא יפעל שם.',
            args: args,
          )
        : context.settingsText(
            '{keys} הוא הקיצור הקבוע של {action}.',
            args: args,
          );
  }
  return switch (assessed.risk) {
    ShortcutRisk.editing => context.settingsText(
      '{keys} משמש לעריכת טקסט: {use}.',
      args: {
        ...keys,
        'use': context.settingsText(_editingUses[assessed.combo]!),
      },
    ),
    ShortcutRisk.system => context.settingsText(
      'גם מערכת ההפעלה משתמשת ב-{keys}, וייתכן שלא יגיע לאוצריא.',
      args: keys,
    ),
    ShortcutRisk.typing => context.settingsText(
      'מקש לבד לא פועל בזמן הקלדה, וקל להקיש אותו בטעות.',
    ),
    null => null,
  };
}
