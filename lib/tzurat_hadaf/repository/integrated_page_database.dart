import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'daf_source_coverage.dart';
import 'talmud_daf_fonts.dart';

typedef IntegratedPageIndex = ({
  List<DafTract> tracts,
  Map<String, List<DafPageRef>> pages,
  DafSourceCoverage coverage,
  Map<String, String> hashes,
  Map<String, DafSquareFace> squareFaces,
});

const _readyEdition = r'''
  e.formatVersion=1 AND e.builtInputHash=e.inputHash
  AND EXISTS(SELECT 1 FROM fixed_page_dependency d WHERE d.editionId=e.id)
  AND (SELECT COUNT(*) FROM fixed_page_dependency d WHERE d.editionId=e.id)
    = json_array_length(e.recipeJson,'$.books')
  AND NOT EXISTS(SELECT 1 FROM json_each(e.recipeJson,'$.books') j
    WHERE NOT EXISTS(SELECT 1 FROM fixed_page_dependency d
      WHERE d.editionId=e.id AND d.bookId=j.value))
  AND NOT EXISTS(SELECT 1 FROM fixed_page_dependency d LEFT JOIN book b ON b.id=d.bookId
    WHERE d.editionId=e.id AND (b.id IS NULL OR b.contentHash=0
      OR CAST(b.contentHash AS TEXT)<>d.contentHash))
''';

/// קובץ הספרייה נפתח לזמן השאילתה בלבד, כדי לא לחסום החלפת ספרייה ב-Windows.
IntegratedPageIndex? readIntegratedPageIndex(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    if (db
        .select(
          "SELECT 1 FROM sqlite_master WHERE type='table' AND name='fixed_page_edition'",
        )
        .isEmpty) {
      return null;
    }
    final records = <String, List<DafCoveredRun>>{};
    final pages = <String, List<DafPageRef>>{};
    final hashes = <String, String>{};
    final rows = db.select('''
      SELECT p.editionId,p.volume,p.page,p.ordinal,p.payloadSha256,p.coverageJson
      FROM fixed_page_page p JOIN fixed_page_edition e ON e.id=p.editionId
      WHERE $_readyEdition
      ORDER BY p.editionId,p.volume,p.ordinal
    ''');
    // מתכון שמצמיד את פרנק־ריהל נבנה ונמדד בגופן הזה.
    final frankRuehl = {
      for (final row in db.select('''
        SELECT e.id FROM fixed_page_edition e WHERE $_readyEdition
          AND EXISTS(SELECT 1 FROM json_each(e.recipeJson,'\$.recipe.fonts') f
            WHERE f.key LIKE 'FrankRuehlCLM%')
      '''))
        row['id'] as String,
    };
    final squareFaces = <String, DafSquareFace>{};
    for (final row in rows) {
      final tract = jsonEncode([row['editionId'], row['volume']]);
      if (frankRuehl.contains(row['editionId'])) {
        squareFaces[tract] = DafSquareFace.frankRuehl;
      }
      final page = row['page'] as String;
      if (row['ordinal'] != (pages[tract]?.length ?? 0)) {
        throw StateError('Fixed-page order is not contiguous and unique');
      }
      final key = DafSourceCoverage.pageKey(tract, page);
      final runs = jsonDecode(row['coverageJson'] as String) as List;
      records[key] = [
        for (final raw in runs)
          _coveredRun((raw as Map).cast<String, dynamic>()),
      ];
      hashes[key] = row['payloadSha256'] as String;
      (pages[tract] ??= []).add(DafPageRef(tract, page, row['ordinal'] as int));
    }
    return (
      tracts: [
        for (final entry in pages.entries.indexed)
          DafTract(entry.$2.key, entry.$1, entry.$2.value.length),
      ],
      pages: pages,
      coverage: DafSourceCoverage(records),
      hashes: hashes,
      squareFaces: squareFaces,
    );
  } finally {
    db.dispose();
  }
}

DafCoveredRun _coveredRun(Map<String, dynamic> value) {
  final raw = value['source'] as Map?;
  return DafCoveredRun(
    value['element'] as int,
    value['run'] as int,
    value['textSha256'] as String,
    reviewedUnrestricted: value['reviewedUnrestricted'] == true,
    source: raw == null
        ? null
        : DafCoveredSource(
            raw['bookId'] as int,
            raw['title'] as String,
            raw['firstLine'] as int,
            raw['lastLine'] as int,
            raw['contentSha256'] as String,
          ),
  );
}

DafPage loadIntegratedPage(String path, DafPageRef ref, String expectedHash) {
  final identity = jsonDecode(ref.tract) as List;
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    final rows = db.select(
      '''
      SELECT p.payload,p.payloadSha256,p.coverageJson FROM fixed_page_page p
      JOIN fixed_page_edition e ON e.id=p.editionId
      WHERE p.editionId=? AND p.volume=? AND p.page=?
        AND $_readyEdition
    ''',
      [identity[0], identity[1], ref.page],
    );
    if (rows.length != 1 || rows.single['payloadSha256'] != expectedHash) {
      throw StateError('Fixed-page edition changed during reading');
    }
    final payload = rows.single['payload'] as String;
    if (DafSourceCoverage.textHash(payload) != expectedHash) {
      throw StateError('Fixed-page payload hash mismatch');
    }
    final value = jsonDecode(payload) as Map<String, dynamic>;
    if (value['tract'] != identity[1] || value['page'] != ref.page) {
      throw StateError('Fixed-page payload identity mismatch');
    }
    value['tract'] = ref.tract;
    final page = DafPage.fromJson(value);
    final records = jsonDecode(rows.single['coverageJson'] as String) as List;
    DafSourceCoverage({
      DafSourceCoverage.pageKey(ref.tract, ref.page): [
        for (final record in records)
          _coveredRun((record as Map).cast<String, dynamic>()),
      ],
    }).verify(page);
    return page;
  } finally {
    db.dispose();
  }
}
