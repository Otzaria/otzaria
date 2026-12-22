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
Future<(HttpServer, List<(String, String)>)> _collector() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final requests = <(String, String)>[];
  server.listen((request) async {
    requests.add((request.uri.path, await utf8.decoder.bind(request).join()));
    request.response
      ..statusCode = 200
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

  test(
    'Bash שולח כל דיווח ליעד של הסוג שלו',
    () async {
      final (server, requests) = await _collector();
      addTearDown(() => server.close(force: true));
      final directory = await Directory.systemTemp.createTemp('send-all-');
      addTearDown(() => directory.delete(recursive: true));
      final script =
          _local(
            buildOfflineReportScript(
              target: OfflineSendScriptTarget.unix,
              batches: _batches(),
            ).content,
            server,
          ).replaceFirst(
            RegExp(r'if command -v zenity[\s\S]*?\nfi\n'),
            'cat "\$tmp"\n',
          );
      final file = File('${directory.path}/send.sh');
      await file.writeAsString(script);
      final result = await Process.run('/bin/bash', [file.path]);
      expect(result.exitCode, 0, reason: '${result.stdout} ${result.stderr}');
      _expectAllThree(requests);
      expect(result.stdout, contains('שולח דיווח 3 מתוך 3'));
      expect(result.stdout, contains('נשלחו בהצלחה: 3'));
      for (final id in ['book-1', 'app-1', 'plugin-1']) {
        expect(result.stdout, contains('נשלח: $id'));
      }
    },
    skip: Platform.isWindows ? 'Bash probe runs on macOS/Linux' : false,
  );

  test('PowerShell שולח כל דיווח ליעד של הסוג שלו', () async {
    final command = Platform.isWindows ? 'powershell.exe' : 'pwsh';
    try {
      final available = await Process.run(command, [
        '-NoProfile',
        '-Command',
        'exit 0',
      ]);
      if (available.exitCode != 0) throw const ProcessException('pwsh', []);
    } on ProcessException {
      markTestSkipped('PowerShell is not installed on this test host');
      return;
    }
    final (server, requests) = await _collector();
    addTearDown(() => server.close(force: true));
    final directory = await Directory.systemTemp.createTemp('send-all-ps-');
    addTearDown(() => directory.delete(recursive: true));
    final script =
        _local(
              buildOfflineReportScript(
                target: OfflineSendScriptTarget.windows,
                batches: _batches(),
              ).content.split('#OTZARIA_REPORTS_PS_BODY').last,
              server,
            )
            .replaceFirst(
              'Add-Type -AssemblyName System.Windows.Forms | Out-Null',
              '',
            )
            .replaceFirst(
              RegExp(r'\[System\.Windows\.Forms\.MessageBox\]::Show[^\r\n]*'),
              r'Write-Output $summary',
            );
    final file = File('${directory.path}/send.ps1');
    await file.writeAsBytes([0xef, 0xbb, 0xbf, ...utf8.encode(script)]);
    final result = await Process.run(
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
    expect(result.exitCode, 0, reason: '${result.stdout} ${result.stderr}');
    _expectAllThree(requests);
    expect(result.stdout, contains('נשלחו בהצלחה: 3'));
    for (final id in ['book-1', 'app-1', 'plugin-1']) {
      expect(result.stdout, contains('נשלח: $id'));
    }
  });
}
