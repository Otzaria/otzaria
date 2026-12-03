import 'dart:convert';

import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/divine_names/utils/divine_name_markers.dart';
import 'package:otzaria/printing/print_content_models.dart';
import 'package:otzaria/search/bloc/search_results_export_cubit.dart';
import 'package:otzaria/search/models/search_results_print_entry.dart';
import 'package:otzaria/search/utils/result_text_status.dart';
import 'package:otzaria/search/utils/snippet_builder.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/utils/text/copy_utils.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

class SearchResultsPrintBuilder {
  SearchResultsPrintBuilder({
    required this.settings,
    required this.loadSource,
    required this.unavailableText,
  });

  // פריסת ההדפסה מחזיקה מסמך שלם; התקציב קטן משל TXT ונמדד בטקסט הבלוקים.
  static const maxResults = 1000;
  static const maxCharacters = 256 * 1024;

  // כל מקור כבר עבר את פרופיל הייצוא שלו לפני שהספרים משולבים במסמך.
  static const preparedProfile = TextDisplayProfile(
    holyName: HolyNameDisplay.asIs,
    teamim: TeamimVisibility.show,
  );

  final SettingsState settings;
  final Future<SearchResultsPrintSource> Function(SearchResult) loadSource;
  final String unavailableText;
  final _sources = <(String, String), Future<SearchResultsPrintSource>>{};
  final _segments = <String, Set<(BigInt, bool)>>{};
  final _entries = <SearchResultsPrintEntry>[];

  List<SearchResultsPrintEntry> get entries => List.unmodifiable(_entries);

  List<PrintBlock> get blocks => List.unmodifiable(
    _entries.expand((entry) => entry.blocks),
  );

  BookProtection get protection => _entries.fold(
    BookProtection.none,
    (current, entry) => current.strictest(entry.protection),
  );

  Future<PreparedSearchResultExport?> prepare(SearchResult result) async {
    final source = await _sources.putIfAbsent(
      (result.filePath, result.title),
      () => loadSource(result),
    );
    final limit = source.protection.maxPrintSegments;
    final hasText = hasCopyableResultText(result);
    final covered = limit == null
        ? const <(BigInt, bool)>[]
        : [
            (result.segment, result.isPdf),
            if (hasText && result.continuesToNextLine)
              (result.segment + BigInt.one, result.isPdf),
          ];
    final segments = _segments[source.identity];
    if (limit != null &&
        (segments?.length ?? 0) +
                covered
                    .where((segment) => !(segments?.contains(segment) ?? false))
                    .length >
            limit) {
      return null;
    }

    final html = hasText
        ? applyTextDisplayProfile(
            resolveDivineNameMarkers(
              result.text,
              substituteOtherNames:
                  source.profile.divineNames == DivineNamesDisplay.substitute,
              holyNameStyle: source.profile.replaceHolyNames
                  ? source.profile.holyNameStyle
                  : null,
            ),
            source.profile,
          )
        : unavailableText;
    final plain =
        SnippetBuilder.annotatedPlainText(html) ??
        utils.stripHtmlPreservingBreaks(html);
    final bookName = _reference(result.title);
    final reference = CopyUtils.referencePath(
      bookName: bookName,
      reference: _reference(result.reference),
    );
    final title = reference.isEmpty ? bookName : '$bookName — $reference';
    final entry = SearchResultsPrintEntry(
      sourceIdentity: source.identity,
      segment: result.segment,
      isPdf: result.isPdf,
      protection: source.protection,
      blocks: [
        PrintBlock(
          kind: PrintBlockKind.heading,
          headingLevel: 3,
          text: const HtmlEscape().convert(title),
        ),
        PrintBlock(
          kind: PrintBlockKind.text,
          text: const HtmlEscape().convert(plain.replaceAll('\n', ' ')),
        ),
      ],
    );
    return PreparedSearchResultExport.blocks(
      characterCount: entry.characterCount,
      onBudgeted: limit == null
          ? null
          : () => _segments
                .putIfAbsent(source.identity, () => {})
                .addAll(covered),
      onAccepted: () => _entries.add(entry),
    );
  }

  String _reference(String value) => settings.replaceHolyNames
      ? utils.replaceHolyNames(value, style: settings.holyNameStyle)
      : value;
}
