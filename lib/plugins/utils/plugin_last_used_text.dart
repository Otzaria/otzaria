import 'package:flutter/widgets.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart';

/// "שימוש אחרון" בתאריך עברי, ובאנגלית בתאריך לועזי.
String pluginLastUsedText(BuildContext context, DateTime lastUsed) {
  final date = SettingsTextScope.languageOf(context) == SettingsLanguage.source
      ? getHebrewDateFormattedAsString(lastUsed)
      : calendarDayKey(lastUsed);
  return context.settingsText('שימוש אחרון: {date}', args: {'date': date});
}
