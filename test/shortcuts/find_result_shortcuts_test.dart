import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/shortcuts/find_result_shortcuts.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

import '../helpers/memory_settings_cache.dart';

void main() {
  testWidgets('a custom shortcut leaves an Option character to text input', (
    tester,
  ) async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    ShortcutHelper.isMacForTesting = true;
    addTearDown(() => ShortcutHelper.isMacForTesting = null);
    final search = FocusNode();
    addTearDown(search.dispose);
    var next = 0;
    var bookNext = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.f3): () => bookNext++,
              const SingleActivator(LogicalKeyboardKey.keyA, alt: true): () =>
                  bookNext++,
            },
            child: FindResultShortcuts(
              onNext: () => next++,
              onPrevious: () {},
              child: TextField(focusNode: search),
            ),
          ),
        ),
      ),
    );
    await tester.showKeyboard(find.byType(EditableText));
    await tester.sendKeyEvent(LogicalKeyboardKey.f3);
    expect(next, 1);
    expect(bookNext, 0);

    await Settings.setValue(ShortcutValidator.findNextKey, 'f8');
    await tester.sendKeyEvent(LogicalKeyboardKey.f8);
    expect(next, 2);

    await Settings.setValue(ShortcutValidator.findNextKey, 'alt+a');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    final handled = await tester.sendKeyDownEvent(
      LogicalKeyboardKey.keyA,
      character: 'å',
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    expect(next, 2);
    expect(bookNext, 0);
    expect(handled, isFalse);
    expect(search.hasFocus, isTrue);
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  testWidgets('מחוץ ל-Mac קיצור עם Alt פועל גם כשהסמן בשדה החיפוש', (
    tester,
  ) async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    ShortcutHelper.isMacForTesting = false;
    addTearDown(() => ShortcutHelper.isMacForTesting = null);
    await Settings.setValue(ShortcutValidator.findNextKey, 'alt+shift+h');
    var next = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FindResultShortcuts(
            onNext: () => next++,
            onPrevious: () {},
            child: const TextField(autofocus: true),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyH, character: 'H');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    expect(next, 1);
  });

  testWidgets('ב-Windows Ctrl+Alt השמאליים שמפיקים תו נשארים הקלדה', (
    tester,
  ) async {
    ShortcutHelper.isMacForTesting = false;
    ShortcutHelper.isWindowsForTesting = true;
    addTearDown(() {
      ShortcutHelper.isMacForTesting = null;
      ShortcutHelper.isWindowsForTesting = null;
    });
    final ignored = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Focus(
            onKeyEvent: (_, event) {
              if (event.logicalKey == LogicalKeyboardKey.digit4) {
                ignored.add(
                  ShortcutHelper.shouldIgnoreWhileEditing(
                    event,
                    preserveModifiedText: true,
                  ),
                );
              }
              return KeyEventResult.ignored;
            },
            child: const TextField(autofocus: true),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.digit4, character: '₪');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.digit4);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(ignored.first, isTrue);
  });
}
