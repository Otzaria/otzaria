import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/data_providers/cache_database_holder.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/indexing/models/index_update_mode.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/migration/database/daos/database.dart';
import 'package:otzaria/migration/database/query_loader.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/migration/services/external_book_import.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/utils/file/document_format.dart';
import 'package:otzaria/utils/file/docx_cache.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';
import 'package:path/path.dart' as path;

import '../../support/search_engine_test_init.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../utils/file/docx_golden_fixtures.dart';

String _digest(Object value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final output = Platform.environment['OTZARIA_IMPORT_INDEXING_PROBE_OUT'];
  test(
    'import cache policy through durable native indexing',
    () async {
      final paragraphs = int.parse(
        Platform.environment['OTZARIA_IMPORT_INDEXING_LINES'] ?? '3000',
      );
      expect(paragraphs, inInclusiveRange(1, 100000));
      const bookCount = 6;
      final expectedHits = bookCount * paragraphs;
      expect(await tryInitSearchEngine(), true, reason: searchEngineSkipReason);
      await QueryLoader.initialize();
      final enginePath = File(searchEngineLoadedLibraryPath!);
      final engineDigest = sha256
          .convert(await enginePath.readAsBytes())
          .toString();
      final root = await Directory.systemTemp.createTemp(
        'import-indexing-probe-',
      );
      AppPaths.debugOverrideDataRootPath(root.path);
      addTearDown(() async {
        await CacheDatabaseHolder.instance.close();
        AppPaths.debugOverrideDataRootPath(null);
        await root.delete(recursive: true);
      });

      final corpus = [
        for (var book = 0; book < bookCount; book++)
          buildDocx(
            document: documentXml(
              styledPara('Heading1', 'פרק א') +
                  List.generate(
                    paragraphs,
                    (line) => para(
                      'benchmarktoken ספר $book שורה $line עם תוכן עברי ארוך '
                      'מספיק לאינדוקס ובדיקת שלמות של הטקסט והמיקומים',
                    ),
                  ).join(),
            ),
          ),
      ];
      expect(corpus.every((bytes) => bytes.length >= 8192), true);
      final manifest = [
        for (final bytes in corpus) sha256.convert(bytes).toString(),
      ];
      final rows = <Map<String, Object?>>[];
      String? oracleHits;
      String? oracleFingerprints;
      String? oracleToc;
      String? oracleCache;

      for (var pass = 0; pass < 6; pass++) {
        final order = pass.isEven ? [false, true] : [true, false];
        for (final primed in order) {
          final directory = await Directory('${root.path}/$pass-$primed')
              .create();
          await Settings.init(cacheProvider: MemoryCacheProvider());
          await Settings.setValue(
            SettingsRepository.keyDatabasesPath,
            directory.path,
          );
          await Settings.setValue(
            SettingsRepository.keyLibraryPath,
            directory.path,
          );
          final cachePath = '${directory.path}/cache.db';
          expect(
            path.normalize(await CacheDatabaseHolder.resolveDbPath()),
            path.normalize(cachePath),
          );
          final index = await Directory('${directory.path}/index').create();
          final engine = await SearchEngine.newInstance(path: index.path);
          final provider = TantivyDataProvider.forTesting(Future.value(engine))
            ..activeIndexPath = index.path
            ..isInitialized.value = true;
          TantivyDataProvider.instance = provider;
          final repository = IndexingRepository(
            provider,
            indexUpdateMode: () => IndexUpdateMode.all,
          );
          await repository.setEconomyIndexing(false);
          final files = <File>[];
          final books = <Book>[];
          for (var book = 0; book < corpus.length; book++) {
            final file = await File('${directory.path}/book$book.docx')
                .writeAsBytes(corpus[book]);
            files.add(file);
            books.add(
              TextBook(
                title: 'book$book',
                filePath: file.path,
                fileType: 'docx',
                source: BookSource.user,
              ),
            );
          }
          final library = Library(categories: [])..books.addAll(books);
          final prepared = <PreparedExternalBook>[];
          Future<void> prepare() async {
            for (final file in files) {
              prepared.add(
                await PreparedExternalBook.prepare(
                  file.path,
                  await file.stat(),
                  DocumentFormat.docx,
                ),
              );
            }
          }

          try {
            final clock = Stopwatch()..start();
            if (primed) {
              await withImportConversionCache(cachePath, prepare);
            } else {
              await prepare();
            }
            final prepareUs = clock.elapsedMicroseconds;
            final result = await repository.runIndexing(
              library,
              books: books,
              onProgress: (_, _) {},
            );
            final indexUs = clock.elapsedMicroseconds - prepareUs;
            await CacheDatabaseHolder.instance.close();
            clock.stop();
            final cacheCloseUs =
                clock.elapsedMicroseconds - prepareUs - indexUs;

            expect(result.isClean, true, reason: '${result.failures}');
            expect(result.indexedBooks, bookCount);
            final cachedTexts = <List<String>>[];
            final cacheDatabase = MyDatabase.withPath(cachePath);
            try {
              final cacheRepository = SeforimRepository(cacheDatabase);
              await cacheRepository.ensureInitialized();
              for (final file in files) {
                final entry = await cacheRepository.getDocxTextCacheEntry(
                  '${file.path}#ooxml-without-images',
                );
                expect(entry, isNotNull);
                expect(entry!.text, isNotEmpty);
                cachedTexts.add([
                  file.uri.pathSegments.last,
                  sha256.convert(utf8.encode(entry.text)).toString(),
                ]);
              }
            } finally {
              await cacheDatabase.closeInBackground();
            }
            final cacheDigest = _digest(cachedTexts);
            final hits = await engine.searchExact(
              query: 'benchmarktoken',
              facets: const [],
              limit: expectedHits + bookCount,
              offset: 0,
              order: ResultsOrder.catalogue,
              matchNikud: false,
              matchTaamim: false,
            );
            expect(hits, hasLength(expectedHits));
            final keysToTitles = {
              for (final book in books)
                BookIdentity.indexedFilePath(book): book.title,
            };
            final fingerprints = await engine.getBookTextFingerprints();
            expect(fingerprints.keys.toSet(), keysToTitles.keys.toSet());
            final stamps = <List<String>>[];
            for (final entry in fingerprints.entries) {
              expect(entry.value, greaterThan(BigInt.zero));
              stamps.add([keysToTitles[entry.key]!, entry.value.toString()]);
            }
            stamps.sort((a, b) => a.first.compareTo(b.first));
            final perBook = <String, int>{};
            final canonicalHits = <String>[];
            for (final hit in hits) {
              expect(hit.title, keysToTitles[hit.filePath]);
              expect(hit.textStatus, TextStatus.ok);
              expect(hit.text, isNotEmpty);
              expect(hit.isPdf, false);
              perBook.update(
                hit.title,
                (count) => count + 1,
                ifAbsent: () => 1,
              );
              canonicalHits.add(
                jsonEncode([
                  hit.title,
                  hit.reference,
                  hit.text,
                  hit.isPdf,
                  hit.continuesToNextLine,
                ]),
              );
            }
            expect(perBook, {
              for (final book in books) book.title: paragraphs,
            });
            canonicalHits.sort();
            final hitDigest = _digest(canonicalHits);
            final fingerprintDigest = _digest(stamps);
            final tocDigest = _digest([
              for (final book in prepared)
                [
                  for (final entry in book.tocEntries ?? [])
                    [
                      entry.text,
                      entry.level,
                      entry.lineIndex,
                      entry.parentId,
                      entry.hasChildren,
                      entry.isLastChild,
                    ],
                ],
            ]);
            oracleHits ??= hitDigest;
            oracleFingerprints ??= fingerprintDigest;
            oracleToc ??= tocDigest;
            oracleCache ??= cacheDigest;
            expect(hitDigest, oracleHits);
            expect(fingerprintDigest, oracleFingerprints);
            expect(tocDigest, oracleToc);
            expect(cacheDigest, oracleCache);
            rows.add({
              'pass': pass,
              'warmup': pass == 0,
              'primedImportCache': primed,
              'elapsedUs': clock.elapsedMicroseconds,
              'prepareUs': prepareUs,
              'indexUs': indexUs,
              'cacheCloseUs': cacheCloseUs,
              'paragraphsPerBook': paragraphs,
              'sourceBytes': [for (final bytes in corpus) bytes.length],
              'books': result.indexedBooks,
              'documentsMatched': hits.length,
              'hitsPerBook': perBook,
              'hitContentSha256': hitDigest,
              'textFingerprintSha256': fingerprintDigest,
              'textFingerprints': {
                for (final stamp in stamps) stamp.first: stamp.last,
              },
              'tocSha256': tocDigest,
              'persistedCacheTextSha256': cacheDigest,
              'persistedCacheEntries': cachedTexts.length,
              'rssBytesAfter': ProcessInfo.currentRss,
              'peakRssBytesProcess': ProcessInfo.maxRss,
            });
          } finally {
            await engine.closeIndexWriter();
            engine.dispose();
            await CacheDatabaseHolder.instance.close();
          }
        }
      }
      await File(output!).writeAsString(
        jsonEncode({
          'schemaVersion': 2,
          'comparison': 'within-candidate cache priming policy ablation; not immutable git baseline',
          'policy': 'scope primes metadata preparation only; indexing retains its ordinary asynchronous cache persistence in both policies',
          'buildMode': 'flutter-test-debug/native-build-hook',
          'scope': 'metadata preparation, repository indexing and cache durability; excludes fixture creation, discovery, UI and verification',
          'cacheState':
              'fresh files/index/cache per observation; OS cache uncontrolled',
          'economy': false,
          'paragraphsPerBook': paragraphs,
          'bookCount': bookCount,
          'sourceBytes': [for (final bytes in corpus) bytes.length],
          'warmupPasses': 1,
          'measuredPasses': 5,
          'order': 'alternating paired policy order, balanced across warmup and measured passes',
          'os': Platform.operatingSystem,
          'dartVersion': Platform.version,
          'processors': Platform.numberOfProcessors,
          'manifest': manifest,
          'loadedEnginePath': enginePath.absolute.path,
          'loadedEngineSha256': engineDigest,
          'rows': rows,
        }),
      );
    },
    skip: output == null
        ? 'Set OTZARIA_IMPORT_INDEXING_PROBE_OUT to measure'
        : false,
    timeout: const Timeout(Duration(minutes: 20)),
  );
}
