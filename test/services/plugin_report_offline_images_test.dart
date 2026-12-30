// סקריפט השליחה של דיווחי תוספים עם תמונות: אישור השרת, ו-payload שלם גם
// כשהוא מגה-בתים. הסקריפטים רצים כתהליך אמיתי מול שרת מקומי.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/plugins/services/plugin_report_service.dart';
import 'package:otzaria/services/direct_error_report_service.dart';
import 'package:otzaria/services/offline_report_script_builder.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:path/path.dart' as p;

/// תשובת השרת לדיווח עם שתי תמונות, והאם היא אישור.
const _acks = <String, (String, bool)>{
  'full': ('{"success":true,"images":2}', true),
  'more': ('{"success":true,"duplicate":true,"images":3}', true),
  'missing': ('{"success":true}', false),
  'partial': ('{"success":true,"images":1}', false),
  'no-success': ('{"images":2}', false),
  'success-false': ('{"success":false,"images":2}', false),
  'wrong-types': ('{"success":"true","images":"2"}', false),
  'not-json': ('<html>ok</html>', false),
};

PluginReportRecord _record(String id, {int images = 0, int imageBytes = 3}) =>
    PluginReportRecord(
      reportId: id,
      pluginUid: 'plugin-test',
      pluginName: 'תוסף בדיקה',
      pluginVersion: '1.0',
      reportType: 'bug',
      details: "שורה 1\nשורה 2 '@ #images=9 \$HOME %PATH%",
      platform: 'linux',
      createdAt: DateTime.utc(2026),
      images: [
        for (var i = 0; i < images; i++)
          AppReportImage(
            bytes: Uint8List.fromList(
              List.generate(imageBytes, (n) => (n * 31 + i) % 256),
            ),
            fileName: 'צילום $i.png',
            mimeType: 'image/png',
          ),
      ],
    );

Future<(HttpServer, List<String>)> _server(
  String Function(String reportId) reply,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final bodies = <String>[];
  server.listen((request) async {
    final body = await utf8.decoder.bind(request).join();
    bodies.add(body);
    request.response.write(reply((jsonDecode(body) as Map)['reportId']));
    await request.response.close();
  });
  addTearDown(() => server.close(force: true));
  return (server, bodies);
}

Future<bool> _runs(String command, List<String> arguments) async {
  try {
    return (await Process.run(command, arguments)).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

/// null כשאין במחשב את מה שדרוש כדי להריץ את הסקריפט של [target].
Future<ProcessResult?> _run(
  OfflineSendScriptTarget target,
  String content,
  HttpServer server,
) async {
  final directory = await Directory.systemTemp.createTemp('plugin-images-');
  addTearDown(() => directory.delete(recursive: true));
  final script = content
      .replaceAll(
        PluginReportService.endpoint.toString(),
        'http://127.0.0.1:${server.port}/',
      )
      .replaceFirst(
        RegExp(r'\[System\.Windows\.Forms\.MessageBox\]::Show[^\r\n]*'),
        r'Write-Output $summary',
      )
      .replaceFirst(
        RegExp(r'if command -v zenity[\s\S]*?\nfi\n'),
        'cat "\$tmp"\n',
      );
  expect(script, isNot(contains('https://otzaria.org')));

  if (target == OfflineSendScriptTarget.unix) {
    if (Platform.isWindows ||
        !await _runs('python3', ['--version']) ||
        !await _runs('curl', ['--version'])) {
      markTestSkipped('Needs bash, curl and Python 3 on macOS/Linux');
      return null;
    }
    final file = File(p.join(directory.path, 'send.sh'));
    await file.writeAsString(script);
    return Process.run('/bin/bash', [file.path]);
  }
  if (Platform.isWindows) {
    final file = File(p.join(directory.path, 'send.bat'));
    await file.writeAsString(script);
    return Process.run(
      'cmd',
      ['/c', file.path],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
  }
  if (!await _runs('pwsh', ['-NoProfile', '-Command', 'exit 0'])) {
    markTestSkipped('PowerShell is not installed on this test host');
    return null;
  }
  final body = script
      .split('#OTZARIA_REPORTS_PS_BODY')
      .last
      .replaceFirst(
        'Add-Type -AssemblyName System.Windows.Forms | Out-Null',
        '',
      );
  final file = File(p.join(directory.path, 'send.ps1'));
  await file.writeAsString(body);
  return Process.run(
    'pwsh',
    ['-NoProfile', '-NonInteractive', '-File', file.path],
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
}

void main() {
  final service = PluginReportService();

  for (final target in OfflineSendScriptTarget.values) {
    test('${target.name}: דיווח עם תמונות נחשב שנשלח רק באישור מלא', () async {
      final (server, bodies) = await _server((id) => _acks[id]!.$1);
      final records = [for (final id in _acks.keys) _record(id, images: 2)];
      final result = await _run(
        target,
        buildOfflineReportScript(
          target: target,
          batches: [service.offlineSendBatch(records)],
        ).content,
        server,
      );
      if (result == null) return;

      final output = '${result.stdout}\n${result.stderr}';
      for (final MapEntry(key: id, value: (_, isConfirmed)) in _acks.entries) {
        expect(
          output,
          contains('${isConfirmed ? 'נשלח' : 'נכשל'}: $id'),
          reason: output,
        );
      }
      expect(result.exitCode, 1, reason: output);
      expect(output, contains('נשלחו בהצלחה: 2'));
      expect(output, contains('הדיווח עדיין שמור באוצריא'));
      expect(bodies, [for (final r in records) jsonEncode(r.toApiPayload())]);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('${target.name}: תמונה של מגה-בתים מגיעה כלשונה, ודיווח בלי תמונות '
        'אינו דורש אישור', () async {
      final (server, bodies) = await _server(
        (id) => id == 'text' ? '{}' : '{"success":true,"images":1}',
      );
      final records = [
        _record('big', images: 1, imageBytes: 4 * 1024 * 1024),
        _record('text'),
      ];
      final result = await _run(
        target,
        buildOfflineReportScript(
          target: target,
          batches: [service.offlineSendBatch(records)],
        ).content,
        server,
      );
      if (result == null) return;

      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(bodies, hasLength(2));
      for (var i = 0; i < 2; i++) {
        // בלי matcher של מחרוזות: כשל היה מדפיס מגה-בתים.
        expect(
          bodies[i] == jsonEncode(records[i].toApiPayload()),
          isTrue,
          reason: 'payload $i',
        );
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  }

  test('windows: מערך בן איבר אחד אינו אישור מסירה', () async {
    final (server, _) = await _server(
      (id) => switch (id) {
        'array-success' => '{"success":[true],"images":2}',
        'array-count' => '{"success":true,"images":[2]}',
        _ => '{"success":true,"images":2}',
      },
    );
    final records = [
      for (final id in ['array-success', 'array-count', 'scalar'])
        _record(id, images: 2),
    ];
    final result = await _run(
      OfflineSendScriptTarget.windows,
      buildOfflineReportScript(
        target: OfflineSendScriptTarget.windows,
        batches: [service.offlineSendBatch(records)],
      ).content,
      server,
    );
    if (result == null) return;

    final output = '${result.stdout}\n${result.stderr}';
    expect(result.exitCode, 1, reason: output);
    expect(output, contains('נכשל: array-success'));
    expect(output, contains('נכשל: array-count'));
    expect(output, contains('נשלח: scalar'));
  });

  group('ייצוא ישירות מהתורים', () {
    late Directory directory;
    late UserStateDatabase database;
    late PendingReportStore store;

    setUp(() {
      directory = Directory.systemTemp.createTempSync('offline-queues-');
      database = UserStateDatabase.openAt(p.join(directory.path, 'state.db'));
      store = PendingReportStore(database: database);
    });
    tearDown(() {
      database.close();
      directory.deleteSync(recursive: true);
    });

    final book = DirectErrorReport(
      id: 'book-1',
      senderEmail: 'a@b.c',
      subject: 's',
      bookTitle: 'ספר',
      currentRef: 'פרק',
      lineNumber: 1,
      errorDetails: 'טעות',
      createdAt: DateTime.utc(2026),
    );
    final app = AppReport(
      reportId: 'app-1',
      type: AppReportType.bug,
      trigger: AppReportTrigger.manual,
      title: 'תקלה',
      appVersion: '1.0',
      platform: 'linux',
      createdAt: DateTime.utc(2026),
    );

    Future<List<({OfflineReportQueue queue, List<int> rowIds})>> scan() async =>
        [
          for (final queue in [
            DirectErrorReportService(reportStore: store).offlineSendQueue,
            AppReportService(reportStore: store).offlineSendQueue,
            PluginReportService(reportStore: store).offlineSendQueue,
          ])
            (queue: queue, rowIds: (await queue.readableRows()).rowIds),
        ];

    for (final target in OfflineSendScriptTarget.values) {
      test('${target.name}: זהה לסקריפט שנבנה בזיכרון', () async {
        final withImages = _record('p-2', images: 2);
        await store.add(DirectErrorReportService.pendingKind, book.toJson());
        await store.add(AppReportService.pendingKind, app.toJson());
        await store.add(
          PluginReportService.pendingKind,
          _record('p-1').toJson(),
        );
        await store.add(PluginReportService.pendingKindV2, withImages.toJson());

        final file = File(p.join(directory.path, 'script'));
        await writeOfflineReportScript(
          target: target,
          queues: await scan(),
          file: file,
        );
        expect(
          await file.readAsString(),
          buildOfflineReportScript(
            target: target,
            batches: [
              DirectErrorReportService().offlineSendBatch([book]),
              AppReportService().offlineSendBatch([app]),
              service.offlineSendBatch([_record('p-1'), withImages]),
            ],
          ).content,
        );
      });
    }

    test('שורה פגומה מסומנת כחלקית ואינה חוסמת את האחרות', () async {
      await store.add(PluginReportService.pendingKindV2, {
        ..._record('bad', images: 1).toJson(),
        'pluginName': 7,
      });
      final good = await store.add(
        PluginReportService.pendingKind,
        _record('good').toJson(),
      );
      final rows = await PluginReportService(
        reportStore: store,
      ).offlineSendQueue.readableRows();
      expect(rows.rowIds, [good]);
      expect(rows.isPartial, isTrue);
    });

    test('סריקת השורות אינה בונה בקשת רשת לפני בחירת יעד', () async {
      final row = await store.add(
        PluginReportService.pendingKindV2,
        _record('scan-only', images: 1).toJson(),
      );
      final source = PluginReportService(reportStore: store).offlineSendQueue;
      final queue = OfflineReportQueue(
        store: store,
        kind: source.kind,
        additionalKind: source.additionalKind,
        header: source.header,
        batchOf: _unexpectedPayload,
        isReadable: _withoutImages,
        scanWithout: source.scanWithout,
      );

      final rows = await queue.readableRows();

      expect(rows.rowIds, [row]);
      expect(rows.isPartial, isFalse);
    });

    test('שורה שנפגמה אחרי הסריקה אינה מבטלת את הייצוא', () async {
      final bad = await store.add(
        PluginReportService.pendingKindV2,
        _record('bad', images: 1).toJson(),
      );
      await store.add(
        PluginReportService.pendingKind,
        _record('good').toJson(),
      );
      final queues = await scan();
      await store.updatePayload(bad, {
        ..._record('bad', images: 1).toJson(),
        'pluginName': 7,
      });

      final file = File(p.join(directory.path, 'script'));
      final written = await writeOfflineReportScript(
        target: OfflineSendScriptTarget.unix,
        queues: queues,
        file: file,
      );

      final content = await file.readAsString();
      expect(written, (written: 1, isPartial: true));
      expect(content, contains('"reportId":"good"'));
      expect(content, isNot(contains('"reportId":"bad"')));
    });

    test('דיווח שנשלח בין הסריקה לכתיבה מדולג', () async {
      final gone = await store.add(
        PluginReportService.pendingKind,
        _record('gone').toJson(),
      );
      await store.add(
        PluginReportService.pendingKind,
        _record('kept').toJson(),
      );
      final queues = await scan();
      await store.deleteIds([gone]);

      final file = File(p.join(directory.path, 'script'));
      await writeOfflineReportScript(
        target: OfflineSendScriptTarget.unix,
        queues: queues,
        file: file,
      );
      final content = await file.readAsString();
      expect(content, contains('"reportId":"kept"'));
      expect(content, isNot(contains('"reportId":"gone"')));
    });
  });
}

OfflineReportBatch _unexpectedPayload(PendingReport _) =>
    throw StateError('An export scan must not build the API payload.');

bool _withoutImages(PendingReport row) => !row.payload.containsKey('images');
