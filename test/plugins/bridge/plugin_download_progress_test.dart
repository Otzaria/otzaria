import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_handler.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_file_download_service.dart';
import 'package:otzaria/plugins/services/plugin_network_access_resolver.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:path/path.dart' as p;

class _History extends Mock implements HistoryBloc {}

class _Tabs extends Mock implements TabsBloc {}

class _Navigation extends Mock implements NavigationBloc {}

class _Calendar extends Mock implements CalendarCubit {}

class _Workspace extends Mock implements WorkspaceBloc {}

class _Search extends Mock implements SearchRepository {}

class _Notes extends Mock implements PersonalNotesRepository {}

class _BookOpen extends Mock implements BookOpenCoordinator {}

class _Registry extends PluginRegistryRepository {
  final kv = <String, String>{};
  Completer<void>? permissionGate;
  Completer<void> permissionChecked = Completer<void>();
  bool allowed = true;

  @override
  Future<bool?> getPermission(String pluginId, String permission) async {
    if (!permissionChecked.isCompleted) permissionChecked.complete();
    await permissionGate?.future;
    return allowed;
  }

  @override
  Future<void> setKV(
    String pluginId,
    String namespace,
    String key,
    String valueJson,
  ) async {
    kv['$pluginId/$namespace/$key'] = valueJson;
  }

  @override
  Future<String?> getKV(String pluginId, String namespace, String key) async =>
      kv['$pluginId/$namespace/$key'];
}

class _RecordingClient extends http.BaseClient {
  final _client = MockClient(
    (_) async => http.Response.bytes([1, 2, 3], 200),
  );
  int requests = 0;
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    requests++;
    return _client.send(request);
  }

  @override
  void close() {
    closed = true;
    _client.close();
  }
}

class _BlockedRateLimiter extends RateLimiter {
  int calls = 0;

  @override
  bool consume() {
    calls++;
    return false;
  }
}

InstalledPlugin _plugin() => InstalledPlugin(
  pluginId: 'download-progress',
  name: 'download-progress',
  version: '1.0.0',
  installPath: '/',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: true,
  manifest: PluginManifest(
    schemaVersion: 1,
    id: 'download-progress',
    name: 'download-progress',
    version: '1.0.0',
    description: '',
    author: '',
    homepage: '',
    entrypoint: 'index.html',
    minAppVersion: '0.9.99',
    sdkVersion: '1.x',
    permissions: const ['ui.feedback', 'network.access', 'network.localhost'],
    networkEnabled: true,
    networkAllowlist: const [
      'https://example.org/books',
      '127.0.0.1',
    ],
    toolTabTitle: 'download-progress',
    toolTabOrder: 1,
    defaultPinned: true,
    publishedDataTypes: const [],
  ),
  installedAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

void main() {
  const url = 'https://example.org/books/data.db';
  late Directory temp;
  late _Registry registry;
  late PluginNetworkAccessResolver originalResolver;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('plugin_download_progress_');
    registry = _Registry();
    originalResolver = PluginNetworkAccessResolver.instance;
    PluginNetworkAccessResolver.instance = PluginNetworkAccessResolver(
      client: MockClient(
        (_) async => http.Response(
          'https://example.org/books',
          200,
          headers: {'content-type': 'text/plain'},
        ),
      ),
    );
  });

  tearDown(() async {
    PluginNetworkAccessResolver.instance = originalResolver;
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  PluginBridgeAdapter adapterFor(
    http.Client client, {
    String instanceId = 'window-one',
  }) {
    final adapter = PluginBridgeAdapter(
      _plugin(),
      instanceId: instanceId,
      dependencies: PluginBridgeDependencies(
        historyBloc: _History(),
        tabsBloc: _Tabs(),
        navigationBloc: _Navigation(),
        calendarCubit: _Calendar(),
        workspaceBloc: _Workspace(),
        searchRepository: _Search(),
        personalNotesRepository: _Notes(),
        bookOpenCoordinator: _BookOpen(),
        themePayloadBuilder: () => {},
        showConfirmDialog: ({required title, required content}) async => true,
        showWarningDialog: ({
          required title,
          required content,
          required subtitle,
        }) async => true,
        pickFolder: ({title}) async => temp.path,
      ),
      pluginRepository: registry,
      fileDownloadService: PluginFileDownloadService(client: client),
    );
    addTearDown(adapter.dispose);
    return adapter;
  }

  Future<dynamic> download(
    PluginBridgeAdapter adapter, {
    String? id = 'book',
    String filename = 'book.db',
    String downloadUrl = url,
    PluginRpcEventSink? eventSink,
  }) => adapter.execute('network', 'download', {
    'url': downloadUrl,
    'destPath': p.join(temp.path, filename),
    'downloadId': ?id,
  }, eventSink: eventSink);

  Future<dynamic> cancel(PluginBridgeAdapter adapter, [String id = 'book']) =>
      adapter.execute('network', 'cancelDownload', {'downloadId': id});

  final cancelled = throwsA(
    isA<Exception>().having(
      (error) => error.toString(),
      'code',
      contains('error.cancelled'),
    ),
  );

  test('מזהה לא פעיל אינו מבטל פעולה או יוצר הורדה חדשה', () async {
    var requests = 0;
    final adapter = adapterFor(
      MockClient((_) async {
        requests++;
        return http.Response('unexpected', 200);
      }),
    );
    expect(
      await adapter.execute('network', 'cancelDownload', {
        'downloadId': 'missing',
      }),
      {'cancelled': false},
    );
    expect(requests, 0);
  });

  test(
    'download שומר את התשובה הקיימת ומדווח התקדמות רק למופע הקורא',
    () async {
      final adapter = adapterFor(
        MockClient((_) async => http.Response.bytes([1, 2, 3], 200)),
      );
      await adapter.execute('ui', 'pickFolder', {});
      final progress = <Map<String, dynamic>>[];
      final result = await adapter.execute(
        'network',
        'download',
        {
          'url': url,
          'destPath': p.join(temp.path, 'book.db'),
          'downloadId': 'book',
        },
        eventSink: (topic, payload) async {
          expect(topic, 'network.downloadProgress');
          progress.add(Map.of(payload));
        },
      );
      expect(result, {
        'path': p.join(temp.path, 'book.db'),
        'filename': 'book.db',
      });
      expect(progress, isNotEmpty);
      expect(progress.first['receivedBytes'], 0);
      expect(progress.last, {
        'downloadId': 'book',
        'receivedBytes': 3,
        'totalBytes': 3,
        'state': 'completed',
      });
      expect(await File(p.join(temp.path, 'book.db')).readAsBytes(), [1, 2, 3]);
      expect(
        await adapter.execute('network', 'cancelDownload', {
          'downloadId': 'book',
        }),
        {'cancelled': false},
      );
    },
  );

  test('ה־API הישן ללא downloadId אינו משדר אירועים', () async {
    final adapter = adapterFor(_RecordingClient());
    await adapter.execute('ui', 'pickFolder', {});
    final result = await download(
      adapter,
      id: null,
      eventSink: (_, _) async => fail('legacy call must not emit progress'),
    );
    expect(result, {
      'path': p.join(temp.path, 'book.db'),
      'filename': 'book.db',
    });
  });

  test('ביטול מופע אחד אינו מבטל מזהה זהה בחלון אחר', () async {
    final firstClient = _RecordingClient();
    final secondClient = _RecordingClient();
    final first = adapterFor(firstClient);
    final second = adapterFor(secondClient, instanceId: 'window-two');
    await first.execute('ui', 'pickFolder', {});
    await second.execute('ui', 'pickFolder', {});
    final gates = [Completer<void>(), Completer<void>()];
    final started = [Completer<void>(), Completer<void>()];
    final states = [<String>[], <String>[]];
    Future<void> sink(int index, Map<String, dynamic> payload) async {
      states[index].add(payload['state'] as String);
      if (payload['receivedBytes'] == 0) {
        started[index].complete();
        await gates[index].future;
      }
    }

    final firstDownload = download(
      first,
      filename: 'first.db',
      eventSink: (_, payload) => sink(0, payload),
    );
    final firstCancelled = expectLater(firstDownload, cancelled);
    final secondDownload = download(
      second,
      filename: 'second.db',
      eventSink: (_, payload) => sink(1, payload),
    );
    await Future.wait(started.map((value) => value.future));
    expect(await cancel(first), {'cancelled': true});
    await firstCancelled;
    expect(await cancel(first), {'cancelled': false});
    expect(firstClient.closed, isFalse);
    expect(secondClient.closed, isFalse);
    expect(await File(p.join(temp.path, 'first.db')).exists(), isFalse);
    gates[1].complete();
    await secondDownload;
    expect(await File(p.join(temp.path, 'second.db')).readAsBytes(), [1, 2, 3]);
    expect(states[0], ['downloading']);
    expect(states[1].last, 'completed');
    // שגיאה מאוחרת מה-WebView הישן נצפית, אך אינה משנה את הפעולה האחרת.
    gates[0].completeError(StateError('late delivery failure'));
    await Future<void>.delayed(Duration.zero);
  });

  test('מזהה פעיל כפול נדחה לפני בקשת HTTP נוספת', () async {
    final client = _RecordingClient();
    final adapter = adapterFor(client);
    await adapter.execute('ui', 'pickFolder', {});
    final gate = Completer<void>();
    final started = Completer<void>();
    final pending = download(
      adapter,
      eventSink: (_, payload) async {
        if (payload['receivedBytes'] == 0) {
          started.complete();
          await gate.future;
        }
      },
    );
    final stopped = expectLater(pending, cancelled);
    await started.future;
    await expectLater(
      download(adapter, filename: 'duplicate.db'),
      throwsA(
        isA<Exception>().having(
          (error) => error.toString(),
          'code',
          contains('duplicate active downloadId'),
        ),
      ),
    );
    expect(client.requests, 1);
    expect(await cancel(adapter), {'cancelled': true});
    await stopped;
    gate.complete();
  });

  test('ביטול בזמן המתנת הרשאה מונע הורדה גם כשההרשאה מגיעה מאוחר', () async {
    final client = _RecordingClient();
    final adapter = adapterFor(client);
    await adapter.execute('ui', 'pickFolder', {});
    registry.permissionGate = Completer<void>();
    registry.permissionChecked = Completer<void>();
    final pending = download(adapter);
    final stopped = expectLater(pending, cancelled);
    await registry.permissionChecked.future;
    expect(await cancel(adapter), {'cancelled': true});
    await stopped;
    expect(client.requests, 0);
    registry.permissionGate!.complete();
    await Future<void>.delayed(Duration.zero);
    expect(client.requests, 0);
    expect(await temp.list().isEmpty, isTrue);
  });

  test('שלילת גישה עוצרת הורדה שממתינה להרשאה', () async {
    final client = _RecordingClient();
    final adapter = adapterFor(client);
    await adapter.execute('ui', 'pickFolder', {});
    final gate = registry.permissionGate = Completer<void>();
    registry.permissionChecked = Completer<void>();
    final pending = download(adapter);
    final stopped = expectLater(
      pending.timeout(const Duration(seconds: 2)),
      throwsA(predicate((error) => '$error'.contains('error.unavailable'))),
    );
    await registry.permissionChecked.future;
    PluginRegistryRepository.revokePendingFileAccess(_plugin().pluginId);
    try {
      await stopped;
      expect(client.requests, 0);
    } finally {
      gate.complete();
    }
  });

  for (final sendHeaders in [false, true]) {
    test(
      'שלילת גישה מבטלת בקשת HTTP שממתינה ל-${sendHeaders ? 'גוף' : 'כותרות'}',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final requested = Completer<void>();
        server.listen((request) async {
          if (sendHeaders) {
            request.response
              ..contentLength = 10
              ..bufferOutput = false
              ..add([1]);
            await request.response.flush();
          }
          requested.complete();
        });
        final adapter = adapterFor(http.Client());
        await adapter.execute('ui', 'pickFolder', {});
        final started = Completer<void>();
        final pending = download(
          adapter,
          downloadUrl: 'http://127.0.0.1:${server.port}/books/data.db',
          eventSink: (_, _) async {
            if (!started.isCompleted) started.complete();
          },
        );
        final stopped = expectLater(
          pending.timeout(const Duration(seconds: 3)),
          throwsA(predicate((error) => '$error'.contains('error.unavailable'))),
        );
        await requested.future.timeout(const Duration(seconds: 2));
        if (sendHeaders) {
          await started.future.timeout(const Duration(seconds: 2));
        }
        PluginRegistryRepository.revokePendingFileAccess(_plugin().pluginId);
        await stopped;
        expect(await temp.list().isEmpty, isTrue);
      },
    );
  }

  test('גשר ה-RPC דוחה ביטול ישן אחרי טעינה מחדש', () async {
    final adapter = adapterFor(_RecordingClient());
    final handler = PluginBridgeHandler(_plugin(), adapter: adapter);
    final oldPage = adapter.downloadPageGeneration;
    adapter.releaseBookContentPage();
    final response = await handler.handleRpcForTesting([
      {
        'method': 'network.cancelDownload',
        'payload': {'downloadId': 'book'},
        'downloadPage': oldPage,
      },
    ]) as Map;
    expect((response['error'] as Map)['code'], 'error.unavailable');
  });

  test('reload ומזהה ממוחזר אינם נדרסים ב-finally של הדף הקודם', () async {
    final adapter = adapterFor(_RecordingClient());
    await adapter.execute('ui', 'pickFolder', {});
    final oldGate = Completer<void>();
    final oldStarted = Completer<void>();
    final old = download(
      adapter,
      filename: 'old.db',
      eventSink: (_, _) async {
        oldStarted.complete();
        await oldGate.future;
      },
    );
    final oldStopped = expectLater(
      old,
      throwsA(
        isA<Exception>().having(
          (error) => error.toString(),
          'code',
          contains('error.unavailable'),
        ),
      ),
    );
    await oldStarted.future;
    adapter.releaseBookContentPage();
    final nextGate = Completer<void>();
    final nextStarted = Completer<void>();
    final next = download(
      adapter,
      filename: 'new.db',
      eventSink: (_, _) async {
        nextStarted.complete();
        await nextGate.future;
      },
    );
    final nextStopped = expectLater(next, cancelled);
    await oldStopped;
    await nextStarted.future;
    // אילו ה-finally הישן היה מסיר את המזהה, הביטול היה מחזיר false.
    expect(await cancel(adapter), {'cancelled': true});
    await nextStopped;
    oldGate.complete();
    nextGate.complete();
    await Future<void>.delayed(Duration.zero);
    expect(await temp.list().isEmpty, isTrue);
  });

  test('סיום מאומת גובר על ביטול בזמן מסירת האירוע האחרון', () async {
    final adapter = adapterFor(_RecordingClient());
    await adapter.execute('ui', 'pickFolder', {});
    final completed = Completer<void>();
    final gate = Completer<void>();
    final pending = download(
      adapter,
      eventSink: (_, payload) async {
        if (payload['state'] == 'completed') {
          completed.complete();
          await gate.future;
        }
      },
    );
    await completed.future;
    expect(await cancel(adapter), {'cancelled': false});
    expect(await File(p.join(temp.path, 'book.db')).readAsBytes(), [1, 2, 3]);
    gate.complete();
    expect(await pending, {
      'path': p.join(temp.path, 'book.db'),
      'filename': 'book.db',
    });
  });

  test('כשל באירוע completed אינו הופך קובץ שלם לכשל הורדה', () async {
    final adapter = adapterFor(_RecordingClient());
    await adapter.execute('ui', 'pickFolder', {});
    final result = await download(
      adapter,
      eventSink: (_, payload) async {
        if (payload['state'] == 'completed') {
          throw StateError('page delivery failed');
        }
      },
    );
    expect((result as Map)['filename'], 'book.db');
    expect(await File(p.join(temp.path, 'book.db')).readAsBytes(), [1, 2, 3]);
    expect(await cancel(adapter), {'cancelled': false});
  });

  test('מזהים לא תקינים נדחים לפני גישת רשת', () async {
    final client = _RecordingClient();
    final adapter = adapterFor(client);
    for (final id in <Object?>['', 'א', 'a/b', 'a' * 65, 1, null]) {
      for (final action in ['download', 'cancelDownload']) {
        if (id == null && action == 'download') continue;
        await expectLater(
          adapter.execute('network', action, {'url': url, 'downloadId': id}),
          throwsA(
            isA<Exception>().having(
              (error) => error.toString(),
              'code',
              contains('error.invalid_params'),
            ),
          ),
        );
      }
    }
    expect(client.requests, 0);
  });

  test('downloadId אינו עוקף allowlist או תיקייה מאושרת', () async {
    final client = _RecordingClient();
    final adapter = adapterFor(client);
    for (final request in [
      {'url': url, 'destPath': p.join(temp.path, 'not-granted.db')},
      {'url': 'https://not-allowed.example/book.db'},
    ]) {
      await expectLater(
        adapter.execute('network', 'download', {
          ...request,
          'downloadId': 'book',
        }),
        throwsA(
          isA<Exception>().having(
            (error) => error.toString(),
            'code',
            contains('error.forbidden'),
          ),
        ),
      );
    }
    expect(client.requests, 0);
  });

  test('ביטול עובר throttle לאחר שלילת הרשאה, אך עדיין דורש nonce', () async {
    final adapter = adapterFor(_RecordingClient());
    await adapter.execute('ui', 'pickFolder', {});
    final gate = Completer<void>();
    final started = Completer<void>();
    final pending = download(
      adapter,
      eventSink: (_, _) async {
        started.complete();
        await gate.future;
      },
    );
    final stopped = expectLater(pending, cancelled);
    await started.future;
    registry.allowed = false;
    final limiter = _BlockedRateLimiter();
    final handler = PluginBridgeHandler(
      _plugin(),
      adapter: adapter,
      registry: registry,
      rateLimiter: limiter,
    );
    final request = <dynamic>[
      {
        'method': 'network.cancelDownload',
        'payload': {'downloadId': 'book'},
      },
    ];
    final blocked =
        await handler.handleRpcForTesting(request, nonce: 'wrong') as Map;
    expect((blocked['error'] as Map)['code'], 'error.rate_limited');
    expect(limiter.calls, 1);
    final response = await handler.handleRpcForTesting(request) as Map;
    expect(response['success'], isTrue);
    expect(response['data'], {'cancelled': true});
    expect(limiter.calls, 1);
    await stopped;
    gate.complete();
    final malformed = await handler.handleRpcForTesting([
      {
        'method': 'network.cancelDownload',
        'payload': {'downloadId': 'book', 'url': url},
      },
    ]) as Map;
    expect((malformed['error'] as Map)['code'], 'error.rate_limited');
    expect(limiter.calls, 2);
  });
}
