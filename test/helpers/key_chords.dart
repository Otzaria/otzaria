import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';

/// שליחת צירופי מקשים דרך מסלול המקלדת המלא.
extension KeyChords on WidgetTester {
  /// מקיש [key] (ועוד [repeats] אירועי החזקה) בזמן ש-[modifiers] לחוצים.
  /// מחזיר האם ההקשה הראשונה טופלה.
  Future<bool> sendKeyChord(
    LogicalKeyboardKey key,
    List<LogicalKeyboardKey> modifiers, {
    int repeats = 0,
    String? character,
  }) async {
    for (final modifier in modifiers) {
      await sendKeyDownEvent(modifier);
    }
    final handled = await sendKeyDownEvent(key, character: character);
    for (var i = 0; i < repeats; i++) {
      await sendKeyRepeatEvent(key, character: character);
    }
    await sendKeyUpEvent(key);
    for (final modifier in modifiers.reversed) {
      await sendKeyUpEvent(modifier);
    }
    return handled;
  }

  /// AltGr כמו ב-Windows: Control סינתטי יחד עם Alt ימני.
  Future<bool> sendAltGrChord(
    LogicalKeyboardKey key, {
    String? character,
  }) async {
    ShortcutHelper.isWindowsForTesting = true;
    try {
      return await sendKeyChord(key, const [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.altRight,
      ], character: character);
    } finally {
      ShortcutHelper.isWindowsForTesting = null;
    }
  }
}

/// עטיפות סביב [inner] שהן בעצמן תחנות Tab. עטיפה שרק מאזינה למקשים אינה
/// אמורה להיות כזו: המיקוד עליה בלתי נראה וההקלדה אובדת.
List<FocusNode> focusStopsAround(FocusNode inner) => inner.ancestors
    .takeWhile((node) => node is! FocusScopeNode)
    .where((node) => node.canRequestFocus && !node.skipTraversal)
    .toList();

/// שולח מקש פיזי [physical] שהפריסה מדווחת עליו [logical], במסלול שבו המנוע
/// מוסר אירועים. נחוץ לתווים שאין להם מקש בסימולציה הרגילה.
Future<bool> sendPhysicalKey(
  WidgetTester tester,
  PhysicalKeyboardKey physical,
  LogicalKeyboardKey logical, {
  String? character,
}) async {
  bool send(ui.KeyEventType type) =>
      // ignore: deprecated_member_use
      ServicesBinding.instance.keyEventManager.handleKeyData(
        ui.KeyData(
          timeStamp: Duration.zero,
          type: type,
          physical: physical.usbHidUsage,
          logical: logical.keyId,
          character: type == ui.KeyEventType.down ? character : null,
          synthesized: true,
        ),
      );
  final handled = send(ui.KeyEventType.down);
  send(ui.KeyEventType.up);
  await tester.idle();
  return handled;
}

/// AltGr כמו ב-Linux: מקש Alt הימני מדווח כ-AltGraph, שאין לו סימולציה ב-tester.
void holdAltGraph(bool pressed) {
  const logicalKey = LogicalKeyboardKey.altGraph;
  const physicalKey = PhysicalKeyboardKey.altRight;
  HardwareKeyboard.instance.handleKeyEvent(
    pressed
        ? const KeyDownEvent(
            logicalKey: logicalKey,
            physicalKey: physicalKey,
            timeStamp: Duration.zero,
          )
        : const KeyUpEvent(
            logicalKey: logicalKey,
            physicalKey: physicalKey,
            timeStamp: Duration.zero,
          ),
  );
}
