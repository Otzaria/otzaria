import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

/// מפעיל קיצור "חפש בחלון" לפי ההגדרות, או null כשהמשתמש הסיר אותו. נקרא מתוך
/// build, כדי שהמסך ייבנה מחדש כשהמשתמש משנה את הקיצור.
ShortcutActivator? currentWindowSearchActivator(
  BuildContext context, {
  bool mapCtrlToMeta = true,
}) => configuredActivator(
  context,
  ShortcutValidator.currentWindowSearchKey,
  mapCtrlToMeta: mapCtrlToMeta,
);

/// מפעיל הקיצור של [settingKey], או null כשהמשתמש הסיר אותו.
ShortcutActivator? configuredActivator(
  BuildContext context,
  String settingKey, {
  bool mapCtrlToMeta = true,
}) {
  final shortcut = context.select(
    (SettingsBloc bloc) =>
        bloc.state.shortcuts[settingKey] ??
        ShortcutValidator.defaultShortcuts[settingKey] ??
        '',
  );
  return ShortcutHelper.activatorFromShortcut(
    shortcut,
    mapCtrlToMeta: mapCtrlToMeta,
  );
}
