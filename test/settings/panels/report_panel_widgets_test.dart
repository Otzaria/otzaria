import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/panels/report_panel_widgets.dart';

void main() {
  for (final enabled in [false, true]) {
    testWidgets('כפתורי התור במקלדת: enabled=$enabled', (tester) async {
      final pressed = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: buildPendingQueueToolbar(
              canSend: enabled,
              hasReports: enabled,
              onSend: () => pressed.add('send'),
              isSending: false,
              onClear: () => pressed.add('clear'),
              isClearing: false,
            ),
          ),
        ),
      );
      for (var i = 0; i < 2; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(pressed, unorderedEquals(enabled ? ['send', 'clear'] : []));
    });
  }
}
