import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/shortcuts/key_map.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';

/// [ShortcutHelper.keystrokesOf] חייב לומר בדיוק מה שהזיהוי בפועל עושה, אחרת
/// המסך יאמר "פנוי" על צירוף שכבר מפעיל משהו.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => ShortcutHelper.isMacForTesting = null);

  /// ההקשות האפשריות על כל מקש מוכר, עם המקש הפיזי שלו.
  final presses = [
    for (final MapEntry(key: name, value: logical) in KeyMap.nameToKey.entries)
      (
        logical: logical,
        physical: name == 'plus'
            ? PhysicalKeyboardKey.equal
            : KeyMap.physicalKeyFor(name) ?? PhysicalKeyboardKey.f24,
      ),
  ];

  for (final mac in [false, true]) {
    test('ההקשות זהות למה ש-matchesShortcut מקבל (mac=$mac)', () {
      ShortcutHelper.isMacForTesting = mac;
      for (final modifiers in ['ctrl', 'alt', 'ctrl+shift']) {
        for (final name in KeyMap.nameToKey.keys) {
          final stored = '$modifiers+$name';
          final strokes = ShortcutHelper.keystrokesOf(stored);
          for (final press in presses) {
            for (final shift in [false, true]) {
              final held = [
                if (modifiers.contains('ctrl')) 'ctrl',
                if (shift) 'shift',
                if (modifiers.contains('alt')) 'alt',
              ];
              final control = modifiers.contains('ctrl');
              final matches = ShortcutHelper.matchesShortcut(
                KeyDownEvent(
                  physicalKey: press.physical,
                  logicalKey: press.logical,
                  timeStamp: Duration.zero,
                ),
                stored,
                isControlPressed: control && !mac,
                isMetaPressed: control && mac,
                isShiftPressed: shift,
                isAltPressed: modifiers.contains('alt'),
                isAltGrPressed: false,
              );
              expect(
                strokes.contains([...held, press.logical.keyId].join('+')),
                matches,
                reason: '$stored מול ${held.join('+')}+${press.logical}',
              );
            }
          }
        }
      }
    });
  }

  test('אותיות נשמרות כשמן', () {
    expect(ShortcutHelper.keystrokesOf('ctrl+k'), {'ctrl+k'});
    expect(ShortcutHelper.keystrokesOf(''), isEmpty);
  });
}
