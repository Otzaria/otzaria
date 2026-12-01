import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/migration/database/query_loader.dart';
import 'package:otzaria/migration/services/external_book_import.dart';
import 'package:otzaria/utils/file/document_converter.dart';
import 'package:otzaria/utils/file/document_format.dart';
import 'package:otzaria/utils/file/docx_cache.dart';
import 'package:path/path.dart' as path;

import '../../utils/file/docx_golden_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'cold import plus indexing conversion benchmark',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'import-cache-benchmark-',
      );
      try {
        await QueryLoader.initialize();
        final queries = QueryLoader.cacheSnapshot;
        for (final lines in [20, 3000]) {
          final files = <String>[];
          for (var i = 0; i < 6; i++) {
            final file = File(path.join(root.path, 'book-$lines-$i.docx'));
            await file.writeAsBytes(
              buildDocx(
                document: documentXml(
                  styledPara('Heading1', 'פרק א') +
                      List.generate(
                        lines,
                        (j) => para('תוכן עברי לבדיקה $i $j'),
                      ).join(),
                ),
              ),
            );
            files.add(file.path);
          }
          final sourceBytes = await Future.wait(
            files.map((file) => File(file).length()),
          );
          List<String>? oracle;
          for (var run = 0; run < 6; run++) {
            for (final cached in run.isEven ? [false, true] : [true, false]) {
              final cachePath = path.join(
                root.path,
                'cache-$lines-$run-$cached.db',
              );
              final clock = Stopwatch()..start();
              final tocHashes = await Isolate.run(() async {
                QueryLoader.seedCache(queries);
                Future<List<String>> prepare() async => [
                  for (final file in files)
                    sha256
                        .convert(
                          utf8.encode(
                            jsonEncode([
                              for (final entry
                                  in (await PreparedExternalBook.prepare(
                                    file,
                                    await File(file).stat(),
                                    DocumentFormat.docx,
                                  )).tocEntries!)
                                [
                                  entry.text,
                                  entry.level,
                                  entry.lineIndex,
                                  entry.parentId,
                                ],
                            ]),
                          ),
                        )
                        .toString(),
                ];
                return cached
                    ? withImportConversionCache(cachePath, prepare)
                    : prepare();
              });
              final importMs = clock.elapsedMilliseconds;
              final textHashes = await Isolate.run(() async {
                QueryLoader.seedCache(queries);
                return withImportConversionCache(
                  cachePath,
                  () async => [
                    for (final file in files)
                      sha256
                          .convert(
                            utf8.encode(
                              await convertDocumentForIndex(
                                File(file),
                                path.basenameWithoutExtension(file),
                                DocumentFormat.docx,
                              ),
                            ),
                          )
                          .toString(),
                  ],
                );
              });
              final hashes = [...tocHashes, ...textHashes];
              oracle ??= hashes;
              expect(
                hashes,
                oracle,
                reason: 'All TOC and indexed text must match',
              );
              // This measures conversion/preparation, not native index construction.
              debugPrint(
                'IMPORT_CONVERSION_BENCH ${jsonEncode({
                  'linesPerBook': lines,
                  'books': files.length,
                  'sourceBytes': sourceBytes,
                  'scope': 'conversion-and-durable-cache-only',
                  'run': run,
                  'warmup': run == 0,
                  'cachedImport': cached,
                  'importMs': importMs,
                  'totalMs': clock.elapsedMilliseconds,
                })}',
              );
            }
          }
        }
      } finally {
        await root.delete(recursive: true);
      }
    },
    skip: !const bool.fromEnvironment('OTZARIA_IMPORT_CACHE_BENCH'),
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
