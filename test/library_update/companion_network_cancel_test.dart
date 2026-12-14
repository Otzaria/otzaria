import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/external_catalog/repository/external_catalog_repository.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/search/magic_dictionary_downloader.dart';
import 'package:otzaria/tools/biographies/data/biographies_downloader.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart'
    show PatchDownloadCancelled;

import '../support/hanging_abortable_client.dart';

/// קטלוג מותקן; הבדיקה שלו פונה ללקוח שהוזרק.
class _Catalog extends ExternalCatalogRepository {
  _Catalog(this.path, {required super.httpClient});

  final String path;

  @override
  String get databasePath => path;

  @override
  Future<bool> databaseExists() async => true;

  @override
  Future<int?> getCurrentDatabaseVersion() async => 1;
}

void main() {
  late Directory work;
  late HangingAbortableClient client;
  var cancelled = false;
  // ביטול שנעצר תוך זמן קצר; בלי קטיעת הבקשה זה נמשך עד ה-timeout שלה.
  const limit = Duration(seconds: 3);

  void checkCancelled() {
    if (cancelled) throw const PatchDownloadCancelled();
  }

  setUp(() {
    work = Directory.systemTemp.createTempSync('companion_cancel_');
    client = HangingAbortableClient();
    cancelled = false;
  });

  tearDown(() => work.deleteSync(recursive: true));

  Future<void> cancelOnceStuck() async {
    await client.firstRequestStuck();
    cancelled = true;
  }

  test('מילון: ביטול קוטע בקשת release תקועה', () async {
    final downloader = MagicDictionaryDownloader(
      client: client,
      destinationProvider: () async => p.join(work.path, 'lexical.db'),
    );
    addTearDown(downloader.dispose);

    final run = downloader.ensureLatest(checkCancelled: checkCancelled);
    await cancelOnceStuck();
    await run.timeout(limit);

    expect(client.aborted, 1);
  });

  test('ביוגרפיות: ביטול קוטע בקשת release תקועה', () async {
    final downloader = BiographiesDownloader(
      client: client,
      destinationProvider: () async => p.join(work.path, 'bio.json.gz'),
    );
    addTearDown(downloader.dispose);

    final run = downloader.ensureLatest(checkCancelled: checkCancelled);
    await cancelOnceStuck();
    await run.timeout(limit);

    expect(client.aborted, 1);
  });

  test('קישורי מחברים: ביטול קוטע הורדה תקועה', () async {
    final downloader = BiographiesDownloader(
      client: client,
      destinationProvider: () async => p.join(work.path, 'bio.json.gz'),
    );
    addTearDown(downloader.dispose);

    final run = downloader
        .refreshAuthorLinks(checkCancelled: checkCancelled)
        .then<void>((_) {}, onError: (Object _) {});
    await cancelOnceStuck();
    await run.timeout(limit);

    expect(client.aborted, 1);
  });

  test('קטלוג: ביטול קוטע בדיקת גרסה תקועה', () async {
    final catalog = _Catalog(
      p.join(work.path, 'catalog.db'),
      httpClient: client,
    );

    final run = catalog
        .updateDatabaseIfNeeded(isCancelled: () => cancelled)
        .then<void>((_) {}, onError: (Object _) {});
    await cancelOnceStuck();
    await run.timeout(limit);

    expect(client.aborted, 1);
  });

  test('שירות הנלווים: ביטול באמצע בדיקת הקטלוג חוזר מיד', () async {
    final service = CompanionAssetsService(
      catalogRepository: () => _Catalog(
        p.join(work.path, 'catalog.db'),
        httpClient: client,
      ),
    );

    final run = service.verifyAndUpdate(isCancelled: () => cancelled);
    await cancelOnceStuck();
    final changed = await run.timeout(limit);

    expect(changed, isFalse);
    expect(client.started, 1);
  });
}
