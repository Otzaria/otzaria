import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/cache_database_holder.dart';
import 'package:otzaria/data/book_identity.dart';
import 'package:otzaria/data/data_providers/tantivy_data_provider.dart';
import 'package:otzaria/indexing/models/index_update_mode.dart';
import 'package:otzaria/indexing/repository/indexing_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/migration/services/external_book_import.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/utils/file/document_format.dart';
import 'package:otzaria/utils/file/document_converter.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../../integration_test/support/installed_plugin_pdf_fixture.dart';
import '../../support/search_engine_test_init.dart';
import '../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final output = Platform.environment['OTZARIA_INDEXING_PROBE_OUT'];
  test(
    'isolated native indexing measurement',
    () async {
      final pdfPageCount = int.parse(
        Platform.environment['OTZARIA_INDEXING_PROBE_PDF_PAGES'] ?? '4',
      );
      expect(pdfPageCount, greaterThan(0));
      expect(await tryInitSearchEngine(), true, reason: searchEngineSkipReason);
      final loadedEngine = File(searchEngineLoadedLibraryPath!);
      final loadedEngineDigest = sha256
          .convert(await loadedEngine.readAsBytes())
          .toString();
      final root = await Directory.systemTemp.createTemp('indexing-probe-');
      final oldModule = Pdfrx.pdfiumModulePath;
      final module = Platform.isWindows
          ? 'pdfium.dll'
          : Platform.isMacOS
          ? 'libpdfium_dart.dylib'
          : 'libpdfium.so';
      Pdfrx.pdfiumModulePath = File(
        'build/native_assets/${Platform.operatingSystem}/$module',
      ).absolute.path;
      await pdfrxInitialize(tmpPath: root.path);
      AppPaths.debugOverrideDataRootPath(root.path);
      addTearDown(() async {
        await CacheDatabaseHolder.instance.close();
        AppPaths.debugOverrideDataRootPath(null);
        Pdfrx.pdfiumModulePath = oldModule;
        await root.delete(recursive: true);
      });
      final rows = <Map<String, Object?>>[];
      final manifest = <String, String>{};
      for (final economy in [false, true]) {
        for (final kind in ['txt', 'docx', 'pdf', 'pdf-recovery']) {
          final directory = await Directory('${root.path}/$kind-$economy')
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
          final index = await Directory('${directory.path}/index').create();
          final engine = await SearchEngine.newInstance(path: index.path);
          final provider = TantivyDataProvider.forTesting(Future.value(engine))
            ..activeIndexPath = index.path
            ..isInitialized.value = true;
          TantivyDataProvider.instance = provider;
          final repository = IndexingRepository(
            provider,
            indexPdfBooks: () => true,
            indexUpdateMode: () => IndexUpdateMode.all,
          );
          await repository.setEconomyIndexing(economy);
          final pdf = kind.startsWith('pdf');
          final extension = pdf ? 'pdf' : kind;
          final books = <Book>[];
          final texts = List.generate(
            1000,
            (i) =>
                'benchmarktoken שורה מספר $i עם תוכן ארוך מספיק לאינדוקס ומילים נוספות לבדיקת שלמות התוצאות',
          );
          final archive = Archive();
          final xml = utf8.encode(
            '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>${texts.map((line) => '<w:p><w:r><w:t>$line</w:t></w:r></w:p>').join()}</w:body></w:document>',
          );
          archive.addFile(
            ArchiveFile('word/document.xml', xml.length, xml)..lastModTime = 0,
          );
          final bytes = pdf
              ? createInstalledPdfFixture(pageCount: pdfPageCount)
              : kind == 'docx'
              ? ZipEncoder().encode(archive)
              : utf8.encode(texts.join('\n'));
          manifest[kind] = sha256.convert(bytes).toString();
          for (var i = 0; i < 8; i++) {
            final file = await File('${directory.path}/book$i.$extension')
                .writeAsBytes(bytes);
            books.add(
              pdf
                  ? PdfBook(
                      title: 'book$i',
                      path: file.path,
                      source: BookSource.user,
                    )
                  : kind == 'txt'
                  ? _FileTextBook(title: 'book$i', path: file.path)
                  : TextBook(
                      title: 'book$i',
                      filePath: file.path,
                      fileType: kind,
                      source: BookSource.user,
                    ),
            );
          }
          if (kind == 'pdf-recovery') {
            await File('${index.path}.in_flight.json').writeAsString(
              jsonEncode({
                books.first.filePath ?? (books.first as PdfBook).path: 1,
              }),
            );
          }
          final library = Library(categories: [])..books.addAll(books);
          final watch = Stopwatch()..start();
          if (!pdf) {
            for (final book in books) {
              final file = File(book.filePath!);
              await PreparedExternalBook.prepare(
                file.path,
                await file.stat(),
                kind == 'docx' ? DocumentFormat.docx : DocumentFormat.txt,
              );
            }
          }
          final result = await repository.runIndexing(
            library,
            books: books,
            onProgress: (_, _) {},
          );
          watch.stop();
          expect(result.isClean, true, reason: '${result.failures}');
          expect(result.indexedBooks, 8);
          final segmentCount = await engine.getSegmentCount();
          expect(segmentCount, greaterThan(0));
          final expected = pdf ? 8 * pdfPageCount : 8000;
          final hits = await engine.searchExact(
            query: pdf ? installedPdfQuery : 'benchmarktoken',
            facets: const [],
            limit: expected,
            offset: 0,
            order: ResultsOrder.catalogue,
            matchNikud: false,
            matchTaamim: false,
          );
          expect(hits, hasLength(expected));
          final keysToTitles = {
            for (final book in books)
              BookIdentity.indexedFilePath(book): book.title,
          };
          final fingerprints = await engine.getBookTextFingerprints();
          expect(fingerprints.keys.toSet(), keysToTitles.keys.toSet());
          final stamps = <List<String>>[];
          for (final entry in keysToTitles.entries) {
            final hash = fingerprints[entry.key]!;
            expect(hash, greaterThan(BigInt.zero), reason: entry.value);
            stamps.add([entry.value, hash.toString()]);
          }
          stamps.sort((a, b) => a.first.compareTo(b.first));
          final hitsPerBook = <String, int>{};
          final canonicalHits = <String>[];
          for (final hit in hits) {
            expect(keysToTitles[hit.filePath], hit.title);
            expect(hit.textStatus, TextStatus.ok);
            expect(hit.text, isNotEmpty);
            expect(hit.isPdf, pdf);
            hitsPerBook.update(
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
          expect(hitsPerBook.keys.toSet(), keysToTitles.values.toSet());
          expect(hitsPerBook.values, everyElement(expected ~/ 8));
          canonicalHits.sort();
          rows.add({
            'case': kind,
            'economy': economy,
            'elapsedUs': watch.elapsedMicroseconds,
            'documentsMatched': hits.length,
            'books': result.indexedBooks,
            'segmentCount': segmentCount,
            'textFingerprints': {
              for (final stamp in stamps) stamp.first: stamp.last,
            },
            'textFingerprintSha256': sha256
                .convert(utf8.encode(jsonEncode(stamps)))
                .toString(),
            'hitsPerBook': hitsPerBook,
            'hitContentSha256': sha256
                .convert(utf8.encode(jsonEncode(canonicalHits)))
                .toString(),
            'rssBytesAfter': ProcessInfo.currentRss,
            'peakRssBytesProcess': ProcessInfo.maxRss,
          });
          await engine.closeIndexWriter();
          engine.dispose();
          await CacheDatabaseHolder.instance.close();
        }
      }
      await File(output!).writeAsString(
        jsonEncode({
          'schemaVersion': 2,
          'pdfPageCount': pdfPageCount,
          'buildMode': 'flutter-test-debug/native-build-hook',
          'os': Platform.operatingSystem,
          'dartVersion': Platform.version,
          'processors': Platform.numberOfProcessors,
          'cacheState': 'fresh application index/cache; OS cache uncontrolled',
          'scope': 'metadata preparation and repository indexing, not folder scanning or UI responsiveness',
          'manifest': manifest,
          'loadedEnginePath': loadedEngine.absolute.path,
          'loadedEngineSha256': loadedEngineDigest,
          'pdfiumSha256': sha256
              .convert(await File(Pdfrx.pdfiumModulePath!).readAsBytes())
              .toString(),
          'rows': rows,
        }),
      );
    },
    skip: output == null
        ? 'Set OTZARIA_INDEXING_PROBE_OUT to measure indexing'
        : false,
    timeout: const Timeout(Duration(minutes: 15)),
  );
}

/// הקטלוג אינו חלק מהמדידה; הקובץ נקרא דרך מפענח הטקסט של האפליקציה.
class _FileTextBook extends TextBook {
  _FileTextBook({required super.title, required String path})
    : super(filePath: path, fileType: 'txt', source: BookSource.user);

  @override
  Future<String> get text async =>
      (await readFileBackedBookText(File(filePath!), fileType, title))!;
}
