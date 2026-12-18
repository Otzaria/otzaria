import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/core/local_source_client.dart';
import 'package:otzaria/library_update/changes_notes/library_changes_fetcher.dart';
import 'package:otzaria/library_update/changes_notes/library_changes_notes.dart';
import 'package:otzaria/library_update/changes_notes/library_changes_store.dart';
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/mirror/mirror_read_monitor.dart';
import 'package:otzaria/library_update/mirror/library_mirror_http_client.dart';
import 'package:otzaria/library_update/mirror/library_mirror_source.dart';
import 'package:otzaria/library_update/repository/library_update_repository.dart';
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart'
    show LocalDbVersion;

const _onDrive = 'v33-20261020000000';
const _missing = 'v34-20261101000000';

void main() {
  late Directory root;
  late LibraryChangesStore store;
  late LibraryMirrorHttpClient mirrorClient;
  late int networkClients;

  setUp(() {
    root = Directory.systemTemp.createTempSync('mirror_changes_notes');
    store = LibraryChangesStore(
      dataRootProvider: () async => p.join(root.path, 'data'),
    );
    final bytes = utf8.encode('# גרסת ספרייה 33\n');
    File(p.join(root.path, 'note.md')).writeAsBytesSync(bytes);
    File(p.join(root.path, 'releases.json')).writeAsStringSync('[]');
    mirrorClient = LibraryMirrorHttpClient(
      LibraryMirror.parse(root.path, {
        'formatVersion': 1,
        'repositories': {
          'Otzaria/SeforimLibrary': {'releases': 'releases.json'},
        },
        'files': {
          LibraryChangesFetcher.assetUrl(_onDrive).toString(): {
            'path': 'note.md',
            'size': bytes.length,
          },
        },
      }),
    );
    networkClients = 0;
  });

  tearDown(() => root.deleteSync(recursive: true));

  LibraryChangesFetcher fetcher() => LibraryChangesFetcher(
    store: store,
    clientFactory: () {
      networkClients++;
      throw StateError('הרשת אסורה בעדכון מהכונן');
    },
  );

  test('ההערה נקראת מהכונן; מה שאינו בו נשאר בתור, בלי שגיאה', () async {
    final f = fetcher();
    await f.enqueue([_onDrive, _missing]);

    final saved = await f.fetchQueuedThrough(() => mirrorClient);

    expect(saved, 1);
    expect(networkClients, 0);
    final pending = await store.readPending();
    expect(pending.single.releaseTag, _onDrive);
    expect(pending.single.markdown, '# גרסת ספרייה 33\n');
    expect((await store.readFetchQueue()).keys, [_missing]);
  });

  test('קובץ שנחתך בכונן נשאר בתור ואינו זורק', () async {
    File(p.join(root.path, 'note.md')).writeAsStringSync('#');
    final f = fetcher();
    await f.enqueue([_onDrive]);

    expect(await f.fetchQueuedThrough(() => mirrorClient), 0);
    expect((await store.readFetchQueue()).keys, [_onDrive]);
  });

  test('fetchThrough: מוריד מהכונן בלי להציג ובלי לפנות לרשת', () async {
    final notes = LibraryChangesNotes(
      store: store,
      fetcher: fetcher(),
      showDialog: (_, _) async => fail('אסור להציג לפני השחרור'),
      contextProvider: () => null,
      isOffline: () => false,
    );

    await notes.fetchThrough([_onDrive, _missing], () => mirrorClient);

    expect(networkClients, 0);
    expect((await store.readPending()).single.releaseTag, _onDrive);
    expect((await store.readFetchQueue()).keys, [_missing]);
  });

  test('הורדה מהרשת שתקועה אינה מעכבת את הקריאה מהכונן', () async {
    final networkStuck = Completer<http.StreamedResponse>();
    final f = LibraryChangesFetcher(
      store: store,
      clientFactory: () => _StuckClient(networkStuck.future),
    );
    await f.enqueue([_onDrive]);
    final network = f.fetchQueued();
    await pumpEventQueue();

    final saved = await f
        .fetchQueuedThrough(() => mirrorClient)
        .timeout(const Duration(seconds: 10));

    expect(saved, 1);
    expect((await store.readPending()).single.releaseTag, _onDrive);
    networkStuck.completeError(const SocketException('offline'));
    expect(await network, 0);
    expect(await store.readFetchQueue(), isEmpty);
  });

  test('ריצת רשת: fetchQueued ממשיך להשתמש בלקוח הרגיל', () async {
    final requests = <Uri>[];
    final f = LibraryChangesFetcher(
      store: store,
      clientFactory: () => _Recording(requests),
    );
    await f.enqueue([_onDrive]);

    expect(await f.fetchQueued(), 0);
    expect(requests.single, LibraryChangesFetcher.assetUrl(_onDrive));
  });

  test('כונן איטי מה-timeout של המוריד: ההערה נקראת, ורק הכונן חותך', () async {
    final slow = _SlowDrive(mirrorClient, const Duration(milliseconds: 150));
    final monitor = MirrorReadMonitor();
    final f = LibraryChangesFetcher(
      store: store,
      clientFactory: () => throw StateError('הרשת אסורה'),
      timeout: const Duration(milliseconds: 30),
    );
    await f.enqueue([_onDrive]);

    final saved = await f.fetchQueuedThrough(
      () => MirrorReadClient(
        slow,
        monitor,
        readTimeout: const Duration(seconds: 2),
      ),
    );

    expect(saved, 1);
    expect(monitor.take(), isNull);
  });

  test('כונן תקוע: התקיעה הראשונה עוצרת את המעבר, ולא קריאה לכל תג', () async {
    final stuck = _StuckDrive();
    final f = LibraryChangesFetcher(
      store: store,
      clientFactory: () => throw StateError('הרשת אסורה'),
    );
    await f.enqueue(['v31-20261001000000', 'v32-20261010000000', _onDrive]);

    final saved = await f.fetchQueuedThrough(
      () => MirrorReadClient(
        stuck,
        MirrorReadMonitor(),
        readTimeout: const Duration(milliseconds: 300),
      ),
    );

    expect(saved, 0);
    expect(stuck.requests, 1);
    expect((await store.readFetchQueue()).keys, hasLength(3));
  });

  test('מקור המראה: כונן שנכשל בהערות מדווח כמקור שלא נקרא', () async {
    File(p.join(root.path, 'note.md')).deleteSync();
    final source = libraryMirrorUpdateSource(
      LibraryMirror.parse(root.path, {
        'formatVersion': 1,
        'repositories': {
          'Otzaria/SeforimLibrary': {'releases': 'releases.json'},
        },
        'files': {
          LibraryChangesFetcher.assetUrl(_onDrive).toString(): {
            'path': 'note.md',
            'size': 1,
          },
        },
      }),
      notes: LibraryChangesNotes(
        store: store,
        fetcher: fetcher(),
        showDialog: (_, _) async {},
        contextProvider: () => null,
        isOffline: () => false,
      ),
    );

    await expectLater(
      source.fetchChangesNotes!([_onDrive]),
      throwsA(isA<CompanionSourceUnreadable>()),
    );
    expect((await store.readFetchQueue()).keys, [_onDrive]);
  });

  test('מקור המראה: קריאת התכנון מהכונן עוברת במוניטור', () async {
    File(p.join(root.path, 'releases.json')).deleteSync();
    final monitor = MirrorReadMonitor();
    final source = libraryMirrorUpdateSource(
      LibraryMirror.parse(root.path, {
        'formatVersion': 1,
        'repositories': {
          'Otzaria/SeforimLibrary': {'releases': 'releases.json'},
        },
        'files': <String, Object?>{},
      }),
      readMonitor: monitor,
    );

    await expectLater(
      (source.library as LibraryUpdateRepository).plans.plan(
        local: const LocalDbVersion(
          dbVersion: 1,
          schemaVersion: null,
          hasVersionMeta: true,
        ),
        localDbSizeBytes: null,
        allowPrerelease: false,
      ),
      throwsA(isA<LibraryMirrorException>()),
    );
    expect(monitor.take(), isA<LibraryMirrorException>());
  });
}

/// כונן שאינו עונה לעולם.
class _StuckDrive extends http.BaseClient implements LocalSourceClient {
  int requests = 0;

  @override
  bool get isLocalSource => true;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    requests++;
    return Completer<http.StreamedResponse>().future;
  }
}

/// כונן שעונה אחרי [delay], כמו דיסק שמתעורר משינה.
class _SlowDrive extends http.BaseClient implements LocalSourceClient {
  _SlowDrive(this._inner, this.delay);

  final http.Client _inner;
  final Duration delay;

  @override
  bool get isLocalSource => true;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    await Future<void>.delayed(delay);
    return _inner.send(request);
  }
}

class _Recording extends http.BaseClient {
  _Recording(this.requests);

  final List<Uri> requests;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request.url);
    return http.StreamedResponse(const Stream.empty(), 404);
  }
}

/// לקוח רשת שכל בקשה שלו ממתינה ל-[response].
class _StuckClient extends http.BaseClient {
  _StuckClient(this.response);

  final Future<http.StreamedResponse> response;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => response;
}
