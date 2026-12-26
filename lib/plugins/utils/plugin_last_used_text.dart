import 'package:flutter/widgets.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart';

/// "שימוש אחרון" בתאריך עברי, ובאנגלית בתאריך לועזי.
String pluginLastUsedText(BuildContext context, DateTime lastUsed) {
  String two(int value) => value.toString().padLeft(2, '0');
  final date = SettingsTextScope.languageOf(context) == SettingsLanguage.source
      ? getHebrewDateFormattedAsString(lastUsed)
      : '${lastUsed.year}-${two(lastUsed.month)}-${two(lastUsed.day)}';
  return context.settingsText('שימוש אחרון: {date}', args: {'date': date});
}
