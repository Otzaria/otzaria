import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/search/utils/result_text_status.dart';
import 'package:otzaria/search/utils/search_result_book_display.dart';
import 'package:otzaria/search/utils/search_result_copy.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

class SearchResultsExportFormatter {
  SearchResultsExportFormatter({
    required this.settings,
    required this.loadDisplay,
    required this.loadProtection,
    required this.unavailableText,
  });

  final SettingsState settings;
  final Future<SearchResultBookDisplay> Function(SearchResult) loadDisplay;
  final Future<BookProtection> Function(SearchResult) loadProtection;
  final String unavailableText;
  final _displays = <(String, String), Future<SearchResultBookDisplay>>{};
  final _protections = <(String, String), Future<BookProtection>>{};

  Future<String?> format(SearchResult result) async {
    final protection = await _protections.putIfAbsent((
      result.filePath,
      result.title,
    ), () => loadProtection(result));
    // הפלט משותף ללוח ול-TXT, ולכן כפוף לאותה הגבלת ייצוא של הקורא.
    if (!protection.allowsEditableExport) return null;
    final display = await _displays.putIfAbsent((
      result.filePath,
      result.title,
    ), () => loadDisplay(result));
    final profile = display.profile(settings.textDisplayPolicy);
    var html = hasCopyableResultText(result)
        ? utils.removeMarks(
            result.text,
            nikud: profile.removeNikud,
            teamim: profile.removeTeamim,
          )
        : unavailableText;
    if (profile.replaceHolyNames) {
      html = utils.replaceHolyNames(html, style: profile.holyNameStyle);
    }
    final reference = settings.replaceHolyNames
        ? utils.replaceHolyNames(
            result.reference,
            style: settings.holyNameStyle,
          )
        : result.reference;
    return formatSearchResultText(
      result: result,
      rawHtml: html,
      titleText: reference,
      settingsState: settings,
      includeSource: true,
    );
  }
}
