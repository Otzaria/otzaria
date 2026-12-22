// issue #7873: סקריפט אחד ששולח את כל הדיווחים השמורים — טעויות בספרים,
// התוכנה והתוספים — במקום שלושה סקריפטים נפרדים.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/plugins/services/plugin_report_service.dart';
import 'package:otzaria/services/direct_error_report_service.dart';
import 'package:otzaria/services/offline_report_script_builder.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

final _book = DirectErrorReport(
  id: 'book-1',
  senderEmail: 'a@b.c',
  subject: 's',
  bookTitle: 'ספר',
  currentRef: 'פרק',
  lineNumber: 1,
  errorDetails: 'טעות',
  createdAt: DateTime.utc(2026),
);

final _app = AppReport(
  reportId: 'app-1',
  type: AppReportType.bug,
  trigger: AppReportTrigger.manual,
  title: 'תקלה לבדיקה',
  appVersion: '1.0',
  platform: 'linux',
  createdAt: DateTime.utc(2026),
);

final _plugin = PluginReportRecord(
  reportId: 'plugin-1',
  pluginUid: 'plugin-test',
  pluginName: 'תוסף בדיקה',
  pluginVersion: '1.0',
  reportType: 'bug',
  details: 'תקלה לבדיקה',
  platform: 'linux',
  createdAt: DateTime.utc(2026),
);

List<OfflineReportBatch> _batches({bool withApp = true}) => [
  DirectErrorReportService().offlineSendBatch([_book]),
  AppReportService().offlineSendBatch(withApp ? [_app] : const []),
  PluginReportService().offlineSendBatch([_plugin]),
];

const _endpoints = {
  'https://otzaria.org/api/reportingerrors': '/reportingerrors',
  'https://otzaria.org/api/app-reports': '/app-reports',
  'https://otzaria.org/api/plugin-reports': '/plugin-reports',
};

/// שרת מקומי שאוסף את גופי הבקשות לפי הנתיב.
Future<(HttpServer, List<(String, String)>)> _collector({
  String? failId,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final requests = <(String, String)>[];
  server.listen((request) async {
    final body = await utf8.decoder.bind(request).join();
    requests.add((request.uri.path, body));
    final payload = jsonDecode(body) as Map<String, dynamic>;
    final failed =
        failId != null &&
        (payload['reportId'] ?? payload['report_id']) == failId;
    request.response
      ..statusCode = failed ? 500 : 200
      ..write('{"success":true}');
    await request.response.close();
  });
  return (server, requests);
}

String _local(String script, HttpServer server) {
  for (final entry in _endpoints.entries) {
    script = script.replaceAll(
      entry.key,
      'http://127.0.0.1:${server.port}${entry.value}',
    );
  }
  expect(script, isNot(contains('https://otzaria.org')));
  return script;
}

void _expectAllThree(List<(String, String)> requests) {
  expect(requests.map((r) => r.$1), [
    '/reportingerrors',
    '/app-reports',
    '/plugin-reports',
  ]);
  expect(requests[0].$2, jsonEncode(_book.toApiPayload()));
  expect(
    requests[1].$2,
    jsonEncode(_app.forCompatibleTransport().toApiPayload()),
  );
  expect(requests[2].$2, jsonEncode(_plugin.toApiPayload()));
}

Future<ProcessResult?> _runScript(
  OfflineSendScriptTarget target,
  String script,
) async {
  final directory = await Directory.systemTemp.createTemp('send-all-');
  addTearDown(() => directory.delete(recursive: true));
  if (target == OfflineSendScriptTarget.unix) {
    final file = File('${directory.path}/send.sh');
    await file.writeAsString(
      script
          .replaceFirst(
            RegExp(r'if command -v zenity[\s\S]*?\nfi\n'),
            'cat "\$tmp"\n',
          )
          .replaceAll('sleep 65', r'echo "QA_PAUSE:$index"'),
    );
    return Process.run('/bin/bash', [file.path]);
  }

  final command = Platform.isWindows ? 'powershell.exe' : 'pwsh';
  try {
    final available = await Process.run(command, [
      '-NoProfile',
      '-Command',
      'exit 0',
    ]);
    if (available.exitCode != 0) throw ProcessException(command, []);
  } on ProcessException {
    markTestSkipped('PowerShell is not installed on this test host');
    return null;
  }
  final body = script
      .split('#OTZARIA_REPORTS_PS_BODY')
      .last
      .replaceFirst(
        'Add-Type -AssemblyName System.Windows.Forms | Out-Null',
        '',
      )
      .replaceFirst(
        RegExp(r'\[System\.Windows\.Forms\.MessageBox\]::Show[^\r\n]*'),
        r'Write-Output $summary',
      )
      .replaceAll(
        'Start-Sleep -Seconds 65',
        r'Write-Host ("QA_PAUSE:" + $index)',
      );
  final file = File('${directory.path}/send.ps1');
  await file.writeAsBytes([0xef, 0xbb, 0xbf, ...utf8.encode(body)]);
  return Process.run(
    command,
    [
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      file.path,
    ],
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
}

void main() {
  test('קובץ אחד לכל הסוגים, בשם אחד לכל יעד', () {
    final windows = buildOfflineReportScript(
      target: OfflineSendScriptTarget.windows,
      batches: _batches(),
    );
    final unix = buildOfflineReportScript(
      target: OfflineSendScriptTarget.unix,
      batches: _batches(),
    );
    expect(windows.fileName, 'otzaria_send_reports.bat');
    expect(unix.fileName, 'otzaria_send_reports.sh');
    for (final script in [windows.content, unix.content]) {
      for (final endpoint in _endpoints.keys) {
        expect(script, contains(endpoint));
      }
      expect(script, contains(jsonEncode(_book.toApiPayload())));
      expect(script, contains(jsonEncode(_plugin.toApiPayload())));
    }
  });

  test('סוג בלי דיווחים לא נכנס לסקריפט', () {
    for (final target in OfflineSendScriptTarget.values) {
      final script = buildOfflineReportScript(
        target: target,
        batches: _batches(withApp: false),
      ).content;
      expect(script, isNot(contains('https://otzaria.org/api/app-reports')));
      expect(script, contains('https://otzaria.org/api/reportingerrors'));
      expect(script, contains('https://otzaria.org/api/plugin-reports'));
    }
  });

  for (final target in OfflineSendScriptTarget.values) {
    final skip = target == OfflineSendScriptTarget.unix && Platform.isWindows;
    test('${target.name}: שולח כל דיווח ליעד של הסוג שלו', () async {
      final (server, requests) = await _collector();
      addTearDown(() => server.close(force: true));
      final script = buildOfflineReportScript(
        target: target,
        batches: _batches(),
      );
      final result = await _runScript(target, _local(script.content, server));
      if (result == null) return;
      expect(result.exitCode, 0, reason: '${result.stdout} ${result.stderr}');
      _expectAllThree(requests);
      expect(result.stdout, contains('שולח דיווח 3 מתוך 3'));
      expect(result.stdout, contains('נשלחו בהצלחה: 3'));
      for (final id in ['book-1', 'app-1', 'plugin-1']) {
        expect(result.stdout, contains('נשלח: $id'));
      }
    }, skip: skip);

    for (final (workload, pauses) in <(List<(int, int)>, List<String>)>[
      ([(0, 4), (1, 4), (2, 1)], []),
      ([(0, 8), (1, 1)], []),
      ([(0, 9)], ['9']),
      ([(0, 4), (1, 1), (0, 5)], ['10']),
    ]) {
      test('${target.name}: מונה ניסיונות לפי יעד $workload', () async {
        final (server, requests) = await _collector(failId: 'report-1');
        addTearDown(() => server.close(force: true));
        var count = 0;
        final batches = <OfflineReportBatch>[];
        final expected = <(String, String)>[];
        for (final (kind, size) in workload) {
          final endpoint = _endpoints.entries.elementAt(kind);
          final idField = kind == 0 ? 'report_id' : 'reportId';
          final ids = [for (var i = 0; i < size; i++) 'report-${++count}'];
          final payloads = [
            for (final id in ids) {idField: id},
          ];
          batches.add(
            OfflineReportBatch(
              endpoint: endpoint.key,
              payloads: payloads,
              ids: ids,
              idField: idField,
            ),
          );
          expected.addAll(
            payloads.map((body) => (endpoint.value, jsonEncode(body))),
          );
        }
        final script = buildOfflineReportScript(
          target: target,
          batches: batches,
        );
        final result = await _runScript(target, _local(script.content, server));
        if (result == null) return;
        expect(result.exitCode, 1, reason: '${result.stdout} ${result.stderr}');
        expect(requests, expected);
        expect(result.stdout, contains('נשלחו בהצלחה: ${count - 1}'));
        expect(result.stdout, contains('נכשלו: 1'));
        expect(result.stdout, contains('נכשל: report-1'));
        expect(
          RegExp(r'QA_PAUSE:(\d+)')
              .allMatches(result.stdout as String)
              .map((match) => match.group(1)),
          pauses,
        );
      }, skip: skip);
    }
  }
}
