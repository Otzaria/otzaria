import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

/// מפעיל קיצור "חפש בחלון" לפי ההגדרות, או null כשהמשתמש הסיר אותו. נקרא מתוך
/// build, כדי שהמסך ייבנה מחדש כשהמשתמש משנה את הקיצור.
ShortcutActivator? currentWindowSearchActivator(BuildContext context) =>
    configuredActivators(
      context,
      ShortcutValidator.currentWindowSearchKey,
    ).firstOrNull;

/// כל מפעילי הקיצור של [settingKey], כולל לוח הספרות. ריק כשהמשתמש הסיר אותו.
List<ShortcutActivator> configuredActivators(
  BuildContext context,
  String settingKey,
) => ShortcutHelper.activatorsFromShortcut(
  context.select(
    (SettingsBloc bloc) =>
        bloc.state.shortcuts[settingKey] ??
        ShortcutValidator.defaultShortcuts[settingKey] ??
        '',
  ),
);
