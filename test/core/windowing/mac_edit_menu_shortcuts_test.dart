import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/mac_menu_bar.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';

Iterable<PlatformMenuItem> _actionItems(PlatformMenu menu) sync* {
  for (final group in menu.menus.whereType<PlatformMenuItemGroup>()) {
    for (final member in group.members) {
      if (member.onSelected != null) yield member;
    }
  }
}

/// SingleActivator אינו מגדיר ==, ולכן משווים תיאור טקסטואלי שלו.
String? _describe(MenuSerializableShortcut? shortcut) {
  if (shortcut == null) return null;
  final a = shortcut as SingleActivator;
  return [
    if (a.control) 'Ctrl',
    if (a.alt) 'Alt',
    if (a.shift) 'Shift',
    if (a.meta) 'Cmd',
    a.trigger.keyLabel,
  ].join('+');
}

Map<String, String?> _shortcuts(PlatformMenu menu) => {
  for (final item in _actionItems(menu)) item.label: _describe(item.shortcut),
};

void main() {
  test('פריטי "עריכה" מצהירים על מקשי Cmd כמקובל במק', () {
    final menu = buildMacEditMenu(language: SettingsLanguage.hebrew);
    expect(_shortcuts(menu), {
      'בטל': 'Cmd+Z',
      'בצע שוב': 'Shift+Cmd+Z',
      'גזור': 'Cmd+X',
      'העתק': 'Cmd+C',
      'הדבק': 'Cmd+V',
      'בחר הכל': 'Cmd+A',
    });
  });
}
