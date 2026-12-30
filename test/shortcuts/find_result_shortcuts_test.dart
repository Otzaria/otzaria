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
}
