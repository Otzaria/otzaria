import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/services/offline_report_script_builder.dart';
import 'package:otzaria/services/direct_error_report_service.dart';

import '../test_helpers/link_target_report_fixture.dart';

void main() {
  final report = buildLinkTargetReport();
  final service = DirectErrorReportService();

  test('PowerShell parses JSON and requires a boolean acknowledgement', () {
    final script = buildOfflineReportScript(
      target: OfflineSendScriptTarget.windows,
      batches: [
        service.offlineSendBatch([
          report,
        ]),
      ],
    ).content;
    expect(script, contains('ConvertFrom-Json'));
    expect(script, contains(r'($ack -is [bool]) -and $ack'));
    expect(script, isNot(contains('ConvertTo-Json')));
    expect(script, contains(jsonEncode(report.toApiPayload())));
    expect(script, contains(r'if ($failed -gt 0) { exit 1 }'));
  });

  for (final response in <(String, bool)>[
    ('{"link_target_supported":true}', true),
    ('{}', false),
    ('[{"link_target_supported":true}]', false),
    ('{"LINK_TARGET_SUPPORTED":true}', false),
    ('{"link_target_supported":false}', false),
    ('{"link_target_supported":"true"}', false),
    ('{"link_target_supported":1}', false),
    ('{"nested":{"link_target_supported":true}}', false),
    ('link_target_supported:true', false),
  ]) {
    test(
      'Bash requires JSON boolean acknowledgement: ${response.$1}',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final bodies = <String>[];
        server.listen((request) async {
          bodies.add(await utf8.decoder.bind(request).join());
          request.response
            ..statusCode = 200
            ..write(response.$1);
          await request.response.close();
        });
        final directory = await Directory.systemTemp.createTemp('link-script-');
        addTearDown(() => directory.delete(recursive: true));
        final script =
            buildOfflineReportScript(
                  target: OfflineSendScriptTarget.unix,
                  batches: [
                    service.offlineSendBatch([
                      report,
                    ]),
                  ],
                ).content
                .replaceFirst(
                  'https://otzaria.org/api/reportingerrors',
                  'http://127.0.0.1:${server.port}/',
                )
                .replaceFirst(
                  RegExp(r'if command -v zenity[\s\S]*?\nfi\n'),
                  r'cat "$tmp"'
                  '\n',
                );
        final file = File('${directory.path}/send.sh');
        await file.writeAsString(script);
        final result = await Process.run('/bin/bash', [file.path]);
        expect(
          result.exitCode,
          response.$2 ? 0 : 1,
          reason: '${result.stderr}',
        );
        expect(bodies, [jsonEncode(report.toApiPayload())]);
        expect(
          result.stdout,
          contains(response.$2 ? 'נשלח: ${report.id}' : 'נכשל: ${report.id}'),
        );
      },
      skip: Platform.isWindows ? 'Bash probe runs on macOS/Linux' : false,
    );
    test(
      'PowerShell generated body requires an exact root boolean: ${response.$1}',
      () async {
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
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final bodies = <String>[];
        server.listen((request) async {
          bodies.add(await utf8.decoder.bind(request).join());
          request.response
            ..statusCode = 200
            ..write(response.$1);
          await request.response.close();
        });
        final directory = await Directory.systemTemp.createTemp(
          'link-script-powershell-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final generated = buildOfflineReportScript(
          target: OfflineSendScriptTarget.windows,
          batches: [
            service.offlineSendBatch([
              report,
            ]),
          ],
        ).content;
        final script = generated
            .split('#OTZARIA_REPORTS_PS_BODY')
            .last
            .replaceFirst(
              'Add-Type -AssemblyName System.Windows.Forms | Out-Null',
              '',
            )
            .replaceFirst(
              'https://otzaria.org/api/reportingerrors',
              'http://127.0.0.1:${server.port}/',
            )
            .replaceFirst(
              RegExp(r'\[System\.Windows\.Forms\.MessageBox\]::Show[^\r\n]*'),
              r'Write-Output $summary',
            );
        final file = File('${directory.path}/send.ps1');
        // PowerShell 5.1 needs the BOM when it reads this UTF-8 test script.
        await file.writeAsBytes([0xef, 0xbb, 0xbf, ...utf8.encode(script)]);
        // The generated script sets Console.OutputEncoding to UTF-8.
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
        expect(
          result.exitCode,
          response.$2 ? 0 : 1,
          reason: '${result.stdout} ${result.stderr}',
        );
        expect(bodies, [jsonEncode(report.toApiPayload())]);
        expect(
          result.stdout,
          contains(response.$2 ? 'נשלח: ${report.id}' : 'נכשל: ${report.id}'),
        );
      },
    );
  }

  test('Bash without a JSON parser stops before any HTTP request', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    server.listen((request) async {
      requests++;
      await request.response.close();
    });
    final directory = await Directory.systemTemp.createTemp(
      'link-script-no-parser-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final script =
        buildOfflineReportScript(
          target: OfflineSendScriptTarget.unix,
          batches: [
            service.offlineSendBatch([report]),
          ],
        ).content.replaceFirst(
          'https://otzaria.org/api/reportingerrors',
          'http://127.0.0.1:${server.port}/',
        );
    final file = File('${directory.path}/send.sh');
    await file.writeAsString(script);
    final result = await Process.run(
      '/bin/bash',
      [file.path],
      environment: {'PATH': directory.path},
    );
    expect(result.exitCode, 1);
    expect(result.stdout, contains('Python 3'));
    expect(requests, 0);
  }, skip: Platform.isWindows ? 'Bash probe runs on macOS/Linux' : false);
  test('a truncated second HTTP 200 cannot reuse the first acknowledgement', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    server.listen((request) async {
      await request.drain<void>();
      requests++;
      if (requests == 1) {
        request.response.write('{"link_target_supported":true}');
        await request.response.close();
      } else {
        final socket = await request.response.detachSocket(writeHeaders: false);
        socket.write(
          'HTTP/1.1 200 OK\r\nContent-Length: 100\r\nConnection: close\r\n\r\n',
        );
        await socket.flush();
        await socket.close();
      }
    });
    final directory = await Directory.systemTemp.createTemp(
      'link-script-truncated-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final script =
        buildOfflineReportScript(
              target: OfflineSendScriptTarget.unix,
              batches: [
                service.offlineSendBatch([
                  report.withId('first'),
                  report.withId('second'),
                ]),
              ],
            ).content
            .replaceFirst(
              'https://otzaria.org/api/reportingerrors',
              'http://127.0.0.1:${server.port}/',
            )
            .replaceFirst(
              RegExp(r'if command -v zenity[\s\S]*?\nfi\n'),
              r'cat "$tmp"'
              '\n',
            );
    final file = File('${directory.path}/send.sh');
    await file.writeAsString(script);
    final result = await Process.run('/bin/bash', [file.path]);
    expect(requests, 2);
    expect(result.exitCode, 1);
    expect(result.stdout, contains('נשלח: first'));
    expect(result.stdout, contains('נכשל: second'));
    expect(result.stdout, contains('נשלחו בהצלחה: 1'));
  }, skip: Platform.isWindows ? 'Bash probe runs on macOS/Linux' : false);
}
