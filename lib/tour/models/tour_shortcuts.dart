// לתחזוקת הסיור המודרך ראו: docs/guided_tour_developer_guide.md

import 'package:flutter/widgets.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/tour/models/tour_step.dart';

/// תוויות הניווט עם מפתח ההגדרה של הקיצור של כל אחת. התוויות זהות לאלו
/// שבסרגל הניווט, כדי שהתרגום יהיה אחד.
const List<(String label, String settingKey)> _navigationShortcuts = [
  ('ספרייה', 'key-shortcut-open-library-browser'),
  ('איתור', 'key-shortcut-open-find-ref'),
  ('עיון', 'key-shortcut-open-reading-screen'),
  ('חיפוש', 'key-shortcut-open-new-search'),
  ('כלים', 'key-shortcut-open-more'),
  ('הגדרות', 'key-shortcut-open-settings'),
];

const Map<TourShortcutHint, String> _singleShortcuts = {
  TourShortcutHint.library: 'key-shortcut-open-library-browser',
  TourShortcutHint.findRef: 'key-shortcut-open-find-ref',
  TourShortcutHint.reading: 'key-shortcut-open-reading-screen',
  TourShortcutHint.navPane: 'key-shortcut-toggle-nav-pane',
  TourShortcutHint.commentatorsPane: 'key-shortcut-toggle-commentators-pane',
  TourShortcutHint.addBookmark: ShortcutValidator.addBookmarkKey,
  TourShortcutHint.bookSearch: ShortcutValidator.currentWindowSearchKey,
  TourShortcutHint.search: 'key-shortcut-open-new-search',
  TourShortcutHint.tools: 'key-shortcut-open-more',
  TourShortcutHint.settings: 'key-shortcut-open-settings',
};

/// הטקסט שממלא את `{shortcut}` בגוף שלב הסיור, או `null` כשאין קיצור
/// (השלב בלי קיצור, או שהמשתמש ביטל את כל הקיצורים שלו).
///
/// [context] - דרוש לתרגום תוויות הניווט לשפת ההגדרות.
String? tourShortcutText(BuildContext context, TourShortcutHint hint) {
  if (hint == TourShortcutHint.none) return null;
  if (hint == TourShortcutHint.mainNavigation) {
    final parts = [
      for (final (label, settingKey) in _navigationShortcuts)
        if (_read(settingKey) case final shortcut?)
          '${context.settingsText(label)} $shortcut',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }
  return _read(_singleShortcuts[hint]!);
}

/// גוף השלב מתורגם ועם הקיצור במקומו. כשאין קיצור נחתכת הפסקה שלו, כדי
/// שלא יוצג "קיצור:" ריק או `{shortcut}` גולמי.
String tourBodyText(BuildContext context, String body, TourShortcutHint hint) {
  final shortcut = tourShortcutText(context, hint);
  final text = context.settingsText(
    body,
    args: shortcut == null ? null : {'shortcut': shortcut},
  );
  return shortcut == null
      ? text.replaceFirst(RegExp(r'\n\n[^\n]*\{shortcut\}[^\n]*'), '')
      : text;
}

String? _read(String key) {
  final value = ShortcutValidator.getShortcutValue(key);
  return value == null ? null : ShortcutHelper.formatShortcutForDisplay(value);
}
