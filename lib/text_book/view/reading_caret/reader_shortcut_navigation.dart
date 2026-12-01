import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/shortcuts/configured_shortcut_scope.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/widgets/misc/navigation_key_tracker.dart';

/// Uses the reader's existing navigation notifiers and history policy.
KeyEventResult dispatchReaderShortcut(
  String? shortcut,
  KeyEvent event, {
  required TextBookTab tab,
  required NavigationKeyTracker keys,
}) {
  keys.release(event);
  if (event is KeyUpEvent) return KeyEventResult.ignored;
  final notifier = switch (shortcut) {
    ShortcutValidator.nextSegmentReaderKey => tab.navNextSegmentNotifier,
    ShortcutValidator.prevSegmentReaderKey => tab.navPreviousSegmentNotifier,
    ShortcutValidator.nextTocReaderKey => tab.navNextTocNotifier,
    ShortcutValidator.prevTocReaderKey => tab.navPreviousTocNotifier,
    _ => null,
  };
  if (notifier == null) return KeyEventResult.ignored;
  if (keys.isRepeat(event)) {
    tab.lines.withoutHistory(() => notifier.value++);
  } else {
    notifier.value++;
  }
  return KeyEventResult.handled;
}

ConfiguredShortcutClaim? claimCustomizedReaderShortcut(
  KeyDownEvent event, {
  required TextBookTab tab,
  required NavigationKeyTracker keys,
  required bool hasSelection,
}) {
  if (ShortcutHelper.isEditingText) return null;
  final shortcut = ShortcutValidator.readerShortcutFor(
    event,
    hasSelection: hasSelection,
  );
  if (shortcut == null ||
      ShortcutValidator.getShortcutValue(shortcut) ==
          ShortcutValidator.defaultShortcuts[shortcut]) {
    return null;
  }
  void dispatch(KeyEvent event) =>
      dispatchReaderShortcut(shortcut, event, tab: tab, keys: keys);
  dispatch(event);
  return ConfiguredShortcutClaim(onHeldEvent: dispatch);
}
