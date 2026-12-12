import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/library_update/changes_notes/library_changes_fetcher.dart';
import 'package:otzaria/library_update/changes_notes/library_changes_notes.dart';
import 'package:otzaria/library_update/changes_notes/library_changes_store.dart';
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/library_update/mirror/library_mirror_http_client.dart';
import 'package:path/path.dart' as p;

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
