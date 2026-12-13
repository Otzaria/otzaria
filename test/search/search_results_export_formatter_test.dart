import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/search/bloc/search_results_export_cubit.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/utils/search_result_book_display.dart';
import 'package:otzaria/search/utils/search_result_copy.dart';
import 'package:otzaria/search/utils/search_results_export_formatter.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import 'search_results_export_test_support.dart';

void main() {
  final settings = SettingsState.initial().copyWith(
    copyWithHeaders: 'none',
    copyHeaderFormat: 'separate_line_before',
    replaceHolyNames: false,
    defaultRemoveNikud: true,
  );

  SearchResultsExportFormatter formatter({
    Future<SearchResultBookDisplay> Function(SearchResult)? load,
    Future<BookProtection> Function(SearchResult)? protection,
  }) => SearchResultsExportFormatter(
    settings: settings,
    loadDisplay: load ?? (_) async => SearchResultBookDisplay.general,
    loadProtection: protection ?? (_) async => BookProtection.none,
    unavailableText: 'טקסט חסר',
  );

  test('כל תוצאה שומרת ספר ומראה מקום גם כשהעתקה רגילה בלי כותרות', () async {
    final result = exportResult(1, text: '<b>שָׁלוֹם</b><br>עולם &amp; אור');
    expect(await formatter().format(result), 'ספר 1, סימן 1\nשלום\nעולם & אור');
    expect(
      formatSearchResultText(
        result: result,
        rawHtml: '<b>טקסט</b>',
        titleText: result.reference,
        settingsState: settings,
      ),
      'טקסט',
      reason: 'העתקה של תוצאה יחידה ממשיכה לכבד העתקה בלי כותרות',
    );
  });

  test('פרופיל הספר גובר על הסרת הניקוד הגלובלית', () async {
    final result = exportResult(1, text: 'שָׁלוֹם');
    final formatted = await formatter(
      load: (_) async => SearchResultBookDisplay(
        isTanach: false,
        bookLayer: TextDisplayLayer({
          TextDisplaySlot.root: const TextDisplayPatch(
            nikud: MarkVisibility.show,
          ),
        }),
      ),
    ).format(result);
    expect(formatted, 'ספר 1, סימן 1\nשָׁלוֹם');
  });

  test('מטמון פרופיל הספר פועל לאורך עמודים ואינו מתבלבל בין מקורות', () async {
    final loads = <String>[];
    final format = formatter(
      load: (r) async {
        loads.add(r.filePath);
        return SearchResultBookDisplay.general;
      },
    );
    await format.format(exportResult(1));
    await format.format(exportResult(1));
    await format.format(exportResult(1, filePath: 'personal:1'));
    expect(loads, ['id:1', 'personal:1']);
  });

  test('טקסט לא זמין מקבל מציין מקום אך המקור נשמר', () async {
    final text = await formatter().format(
      exportResult(3, text: '', status: TextStatus.unavailable),
    );
    expect(text, 'ספר 3, סימן 3\nטקסט חסר');
  });

  for (final level in [1, 2, 99]) {
    test('רמת הגנה $level אינה מתירה ייצוא טקסט גם מתוצאת חיפוש', () async {
      final format = formatter(
        protection: (_) async => BookProtection(level: level),
        load: (_) async => throw StateError('אין לטעון טקסט מוגן'),
      );
      expect(await format.format(exportResult(1)), isNull);
    });
  }

  test('הגנת הספר נשמרת בין עמודים ומופרדת לפי מקור ולא רק כותרת', () async {
    final loads = <String>[];
    final format = formatter(
      protection: (result) async {
        loads.add(result.filePath);
        return BookProtection(level: result.filePath == 'id:1' ? 1 : 0);
      },
    );
    expect(await format.format(exportResult(1)), isNull);
    expect(await format.format(exportResult(1)), isNull);
    expect(
      await format.format(exportResult(1, filePath: 'uid:1')),
      'ספר 1, סימן 1\nתוכן 1',
    );
    expect(loads, ['id:1', 'uid:1']);
  });

  test('כשל מדיניות בעמוד מאוחר עוצר ומסמן חלקי בלי להוסיף את הטקסט', () async {
    final format = formatter(
      protection: (r) async {
        if (r.segment == BigInt.from(2)) throw StateError('מדיניות לא זמינה');
        return BookProtection.none;
      },
    );
    final repository = ExportTestRepository(
      (r) async => [exportResult(r.offset + 1)],
    );
    final export = SearchResultsExportCubit(
      query: 'תוכן',
      total: 3,
      pageSize: 1,
      request: const SearchEngineRequest(query: 'תוכן', facets: ['/']),
      repository: repository,
      formatResult: format.format,
    );
    addTearDown(export.close);
    await export.load();
    expect(repository.pages.map((r) => r.offset), [0, 1]);
    expect(export.state.collected, 1);
    expect(export.state.text, 'ספר 1, סימן 1\nתוכן 1');
    expect(export.state.warnings, {SearchResultsExportWarning.failed});
  });
}
