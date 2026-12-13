import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/divine_names/utils/divine_name_markers.dart';
import 'package:otzaria/printing/print_content_models.dart';
import 'package:otzaria/search/bloc/search_results_export_cubit.dart';
import 'package:otzaria/search/models/search_results_print_entry.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/search/utils/search_results_print_builder.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' as utils;
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

import 'search_results_export_test_support.dart';

const _profile = TextDisplayProfile(
  holyName: HolyNameDisplay.asIs,
  teamim: TeamimVisibility.show,
);

SearchResult _result(
  int segment, {
  String source = 'id:1',
  String title = 'ספר',
  String? text,
  TextStatus status = TextStatus.ok,
  bool continuesToNextLine = false,
}) => SearchResult(
  id: BigInt.from(segment),
  title: title,
  reference: '$title, סימן $segment',
  text: text ?? 'תוכן $segment',
  segment: BigInt.from(segment),
  isPdf: false,
  filePath: source,
  mergedCount: 1,
  merged: const [],
  textStatus: status,
  continuesToNextLine: continuesToNextLine,
);

typedef _Job = ({
  SearchResultsPrintBuilder builder,
  SearchResultsExportCubit export,
  ExportTestRepository repository,
});

_Job _create(
  List<SearchResult> results, {
  int protectionLevel = 0,
  int pageSize = 200,
  int? total,
  int maxCharacters = SearchResultsPrintBuilder.maxCharacters,
  int reservedCharacters = 0,
  SearchResultsPrintBuilder? builder,
  Future<SearchResultsPrintSource> Function(SearchResult)? loadSource,
}) {
  final printBuilder =
      builder ??
      SearchResultsPrintBuilder(
        settings: SettingsState.initial().copyWith(replaceHolyNames: false),
        unavailableText: 'טקסט אינו זמין',
        loadSource:
            loadSource ??
            (result) async => SearchResultsPrintSource(
              identity: result.filePath,
              protection: BookProtection(level: protectionLevel),
              profile: _profile,
            ),
      );
  final repository = ExportTestRepository(
    (request) async => results
        .skip(request.offset)
        .take(request.limit)
        .toList(growable: false),
  );
  final export = SearchResultsExportCubit.prepared(
    query: 'תוכן',
    total: total ?? results.length,
    request: const SearchEngineRequest(
      query: 'תוכן',
      facets: ['/הלכה'],
      expectedSnapshot: 'print-snapshot',
      order: ResultsOrder.relevance,
      grouping: ResultGrouping.identicalText,
    ),
    repository: repository,
    prepareResult: printBuilder.prepare,
    pageSize: pageSize,
    maxResults: SearchResultsPrintBuilder.maxResults,
    maxCharacters: maxCharacters,
    reservedCharacters: reservedCharacters,
  );
  addTearDown(export.close);
  return (builder: printBuilder, export: export, repository: repository);
}

void main() {
  test('כל 451 המופעים נשמרים עם מקור נפרד ובסדר המקורי', () async {
    final job = _create(List.generate(451, _result));
    await job.export.load();
    expect(job.repository.pages.map((page) => page.offset), [0, 200, 400]);
    expect(job.repository.pages.map((page) => page.limit), [200, 200, 51]);
    expect(job.repository.pages.every((page) => page.grouping == null), isTrue);
    expect(
      job.repository.pages.every(
        (page) => page.order == ResultsOrder.relevance,
      ),
      isTrue,
    );
    expect(
      job.repository.pages.every(
        (page) => page.expectedSnapshot == 'print-snapshot',
      ),
      isTrue,
    );
    expect(job.export.state.collected, 451);
    expect(job.export.state.isPartial, isFalse);
    expect(
      job.builder.entries.map((entry) => entry.segment),
      List.generate(451, BigInt.from),
    );
    expect(job.builder.blocks, hasLength(902));
    expect(job.builder.blocks.first.kind, PrintBlockKind.heading);
    expect(job.builder.blocks.last.text, 'תוכן 450');
    await job.export.load();
    expect(job.builder.entries, hasLength(451));
  });

  test('רמה 1 מאפשרת הדפסה ו־PDF מעל 40 קטעים, בלי ייצוא עריך', () async {
    final job = _create(List.generate(45, _result), protectionLevel: 1);
    await job.export.load();
    expect(job.export.state.collected, 45);
    expect(job.export.state.isPartial, isFalse);
    expect(job.builder.protection.allowsPdfExport, isTrue);
    expect(job.builder.protection.allowsEditableExport, isFalse);
  });

  for (final level in [2, 99]) {
    test('רמה $level סופרת 40 קטעי מקור, לא שורות או בלוקים', () async {
      final job = _create([
        _result(0, text: List.filled(100, 'שורה<br>נוספת').join('\n')),
        ...List.generate(42, (index) => _result(index + 1)),
      ], protectionLevel: level);
      await job.export.load();
      expect(job.export.state.collected, 40);
      expect(job.builder.entries, hasLength(40));
      expect(job.builder.blocks, hasLength(80));
      expect(job.builder.entries.last.segment, BigInt.from(39));
      expect(job.export.state.warnings, {
        SearchResultsExportWarning.restrictedBook,
      });
      expect(job.builder.protection.allowsPdfExport, isFalse);
      expect(job.builder.protection.allowsEditableExport, isFalse);
    });
  }

  test('התאמות חוצות שורה נספרות במכסת המקור לפי שורות ייחודיות', () async {
    final job = _create(
      [
        for (var i = 0; i <= 40; i += 2)
          _result(i, text: 'ראשונה<br>שנייה', continuesToNextLine: true),
        _result(39, text: 'שורה שכבר כלולה'),
        _result(41, text: 'שורה מעבר למכסה'),
      ],
      protectionLevel: 2,
    );
    await job.export.load();
    expect(job.export.state.collected, 21);
    expect(job.builder.entries.last.segment, BigInt.from(39));
    expect(job.builder.blocks.last.text, 'שורה שכבר כלולה');
    expect(job.export.state.warnings, {
      SearchResultsExportWarning.restrictedBook,
    });
  });

  test('שני ספרים בשם זהה מקבלים מכסה נפרדת לפי זהות מקור', () async {
    final job = _create([
      for (var segment = 0; segment < 42; segment++) ...[
        _result(segment, source: 'id:1'),
        _result(segment, source: 'db:fixture:1'),
      ],
    ], protectionLevel: 2);
    await job.export.load();
    expect(job.export.state.collected, 80);
    for (final source in ['id:1', 'db:fixture:1']) {
      expect(
        job.builder.entries.where((entry) => entry.sourceIdentity == source),
        hasLength(40),
      );
    }
    expect(job.builder.entries.take(4).map((entry) => entry.sourceIdentity), [
      'id:1',
      'db:fixture:1',
      'id:1',
      'db:fixture:1',
    ]);
  });

  test(
    'כפילות בין עמודים אינה מתקבלת פעמיים, טקסט זהה מספר אחר נשמר',
    () async {
      final first = _result(0);
      final job = _create([
        first,
        _result(1),
        first,
        _result(0, source: 'db:fixture:1'),
      ], pageSize: 2);
      await job.export.load();
      expect(job.builder.entries, hasLength(3));
      expect(job.export.state.collected, 3);
      expect(job.export.state.warnings, {
        SearchResultsExportWarning.missingResults,
      });
      expect(job.builder.entries.last.sourceIdentity, 'db:fixture:1');
    },
  );

  test('גבול התווים מודד את הבלוקים הסופיים ולא מחייב מקור שנדחה', () async {
    final first = _result(1, text: 'טקסט &lt;מילולי&gt; &amp; אחר');
    final builder = SearchResultsPrintBuilder(
      settings: SettingsState.initial().copyWith(replaceHolyNames: false),
      unavailableText: 'טקסט אינו זמין',
      loadSource: (result) async => SearchResultsPrintSource(
        identity: result.filePath,
        protection: BookProtection(level: result.filePath == 'id:2' ? 2 : 0),
        profile: _profile,
      ),
    );
    final prepared = (await builder.prepare(first))!;
    expect(builder.entries, isEmpty);
    final job = _create(
      [
        first,
        _result(2, source: 'id:2'),
      ],
      builder: builder,
      maxCharacters: prepared.characterCount,
    );
    await job.export.load();
    expect(job.export.state.collected, 1);
    expect(builder.entries, hasLength(1));
    expect(builder.entries.single.characterCount, prepared.characterCount);
    expect(job.export.state.warnings, {SearchResultsExportWarning.sizeLimit});
    expect(builder.protection, BookProtection.none);
    expect(
      utils.stripHtmlIfNeeded(builder.blocks.last.text),
      'טקסט <מילולי> & אחר',
    );
  });

  test('ביטול בזמן הכנת מקור אינו מקבל את הרשומה המאוחרת', () async {
    final pending = Completer<SearchResultsPrintSource>();
    var waiting = false;
    final job = _create(
      [
        _result(1),
        _result(2, source: 'id:2'),
      ],
      pageSize: 1,
      loadSource: (result) async {
        if (result.filePath == 'id:2') {
          waiting = true;
          return pending.future;
        }
        return SearchResultsPrintSource(
          identity: result.filePath,
          protection: BookProtection.none,
          profile: _profile,
        );
      },
    );
    final loading = job.export.load();
    for (var i = 0; i < 100 && !waiting; i++) {
      await pumpEventQueue();
    }
    expect(waiting, isTrue);
    await job.export.cancel();
    pending.complete(
      const SearchResultsPrintSource(
        identity: 'id:2',
        protection: BookProtection(level: 2),
        profile: _profile,
      ),
    );
    await loading;
    expect(job.export.state.collected, 1);
    expect(job.builder.entries, hasLength(1));
    expect(job.builder.protection, BookProtection.none);
    expect(job.export.state.warnings, {SearchResultsExportWarning.cancelled});
    expect(job.repository.cancelled, hasLength(1));
  });

  test('שינוי מקור בזמן ההכנה פוסל את העמוד ואת מדיניותו', () async {
    final pending = Completer<SearchResultsPrintSource>();
    final started = Completer<void>();
    var changed = false;
    final job = _create(
      [_result(1), _result(2, source: 'id:2'), _result(3, source: 'id:3')],
      pageSize: 1,
      loadSource: (result) async {
        if (result.filePath == 'id:2') {
          started.complete();
          return pending.future;
        }
        return SearchResultsPrintSource(
          identity: result.filePath,
          protection: BookProtection.none,
          profile: _profile,
        );
      },
    );
    job.repository.onVerifySnapshot = (_) async {
      if (changed) throw const SearchSnapshotChanged();
    };
    final loading = job.export.load();
    await started.future;
    changed = true;
    pending.complete(
      const SearchResultsPrintSource(
        identity: 'id:2',
        protection: BookProtection(level: 2),
        profile: _profile,
      ),
    );
    await loading;
    expect(job.export.state.collected, 1);
    expect(job.export.state.text, isEmpty);
    expect(job.builder.entries.map((entry) => entry.sourceIdentity), ['id:1']);
    expect(job.builder.protection, BookProtection.none);
    expect(job.export.state.warnings, {
      SearchResultsExportWarning.indexChanged,
    });
    expect(job.repository.pages.map((page) => page.offset), [0, 1]);
  });

  test('כשל אימות מקור אינו מתיר תוכן כברירת מחדל', () async {
    for (final error in [
      const SearchSnapshotChanged(),
      StateError('source unavailable'),
    ]) {
      final job = _create([_result(1)], loadSource: (_) async => throw error);
      await job.export.load();
      expect(job.builder.entries, isEmpty);
      expect(job.export.state.collected, 0);
      expect(job.export.state.warnings, {
        error is SearchSnapshotChanged
            ? SearchResultsExportWarning.indexChanged
            : SearchResultsExportWarning.failed,
      });
    }
  });

  test('טקסט חסר מסומן בפלט חלקי עם המקור שלו', () async {
    final job = _create([_result(1, status: TextStatus.unavailable, text: '')]);
    await job.export.load();
    expect(job.builder.blocks.first.text, contains('ספר'));
    expect(job.builder.blocks.last.text, 'טקסט אינו זמין');
    expect(job.export.state.warnings, {
      SearchResultsExportWarning.unavailableText,
    });
  });

  test('כל ספר שומר את פרופיל הייצוא שלו לפני שילוב הפלט', () async {
    const text = 'שָׁלוֹם, עוֹלָם!';
    final job = _create(
      [
        _result(1, text: text),
        _result(1, source: 'id:2', text: text),
      ],
      loadSource: (result) async => SearchResultsPrintSource(
        identity: result.filePath,
        protection: BookProtection.none,
        profile: result.filePath == 'id:1'
            ? _profile.copyWith(
                nikud: MarkVisibility.hide,
                punctuation: MarkVisibility.hide,
              )
            : _profile,
      ),
    );
    await job.export.load();
    expect(job.builder.blocks[1].text, 'שלום עולם');
    expect(job.builder.blocks[3].text, text);
    expect(SearchResultsPrintBuilder.preparedProfile.removeNikud, isFalse);
    expect(SearchResultsPrintBuilder.preparedProfile.replaceHolyNames, isFalse);
  });

  test('סמני שמות נפתרים לפי המקור לפני הסרת ההדגשה המקוננת', () async {
    final text = '${divineNameMarkerOpen(5)}אל<span>הים</span></span>';
    final job = _create(
      [
        _result(1, text: text),
        _result(1, source: 'id:2', text: text),
      ],
      loadSource: (result) async => SearchResultsPrintSource(
        identity: result.filePath,
        protection: BookProtection.none,
        profile: result.filePath == 'id:1'
            ? _profile.copyWith(divineNames: DivineNamesDisplay.substitute)
            : _profile,
      ),
    );
    await job.export.load();
    expect(job.builder.blocks[1].text, 'אלקים');
    expect(job.builder.blocks[3].text, 'אלהים');
    expect(
      job.builder.blocks.every((block) => !block.text.contains('<')),
      isTrue,
    );
  });

  test('מתוך 50,000 התאמות נשלפים ומוכנים רק 1,000 להדפסה', () async {
    final job = _create(List.generate(1000, _result), total: 50000);
    await job.export.load();
    expect(job.export.state.collected, 1000);
    expect(job.builder.entries, hasLength(1000));
    expect(job.repository.pages.map((page) => page.offset), [
      0,
      200,
      400,
      600,
      800,
    ]);
    expect(job.repository.pages.map((page) => page.limit), List.filled(5, 200));
    expect(job.export.state.warnings, {SearchResultsExportWarning.sizeLimit});
    expect(job.export.state.text, isEmpty);
  });

  test('התקציב סופר יחידות UTF-16 לפני קבלת מטען', () async {
    for (final maximum in [2, 3]) {
      var accepted = 0;
      final export = SearchResultsExportCubit.prepared(
        query: 'א',
        total: 1,
        request: const SearchEngineRequest(query: 'א', facets: ['/']),
        repository: ExportTestRepository((_) async => [_result(1)]),
        maxCharacters: maximum,
        prepareResult: (_) async => PreparedSearchResultExport(
          text: 'א🙂',
          onAccepted: () => accepted++,
        ),
      );
      addTearDown(export.close);
      await export.load();
      expect(accepted, maximum == 3 ? 1 : 0);
      expect(export.state.collected, accepted);
    }
  });

  test('חריגה בקבלה אינה מוסיפה טקסט או מגדילה את המונה', () async {
    final accepted = <BigInt>[];
    final export = SearchResultsExportCubit.prepared(
      query: 'א',
      total: 2,
      request: const SearchEngineRequest(query: 'א', facets: ['/']),
      repository: ExportTestRepository((_) async => [_result(1), _result(2)]),
      prepareResult: (result) async => PreparedSearchResultExport(
        text: result.text,
        onAccepted: () {
          if (result.segment == BigInt.from(2)) {
            throw StateError('accept failed');
          }
          accepted.add(result.segment);
        },
      ),
    );
    addTearDown(export.close);
    await export.load();
    expect(export.state.collected, 1);
    expect(export.state.text, 'תוכן 1');
    expect(accepted, [BigInt.one]);
    expect(export.state.warnings, {SearchResultsExportWarning.failed});
  });

  test('כותרות המסמך השמורות בתקציב אינן נעקפות על ידי גוף קטן', () async {
    final job = _create(
      [_result(1)],
      maxCharacters: 100,
      reservedCharacters: 100,
    );
    await job.export.load();
    expect(job.export.state.collected, 0);
    expect(job.builder.entries, isEmpty);
    expect(job.export.state.warnings, {SearchResultsExportWarning.sizeLimit});
  });
}
