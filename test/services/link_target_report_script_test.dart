import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/services/offline_report_script_builder.dart';
import 'package:otzaria/services/direct_error_report_service.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

import '../test_helpers/link_target_report_fixture.dart';
import '../test_helpers/offline_report_script_runner.dart';

void main() {
  final report = buildLinkTargetReport();
  final service = DirectErrorReportService();
  final problemReport = report.copyWith(
    linkTarget: LinkTargetReportData(
      context: report.linkTarget!.context,
      proposedTarget: null,
      linkProblem: LinkTargetReportData.notALink,
    ),
  );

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
  });

  for (final (sentReport, body, accepted) in [
    (report, '{"link_target_supported":true}', true),
    (report, '{}', false),
    (report, '[{"link_target_supported":true}]', false),
    (report, '{"LINK_TARGET_SUPPORTED":true}', false),
    (report, '{"link_target_supported":false}', false),
    (report, '{"link_target_supported":"true"}', false),
    (report, '{"link_target_supported":1}', false),
    (report, '{"nested":{"link_target_supported":true}}', false),
    (report, 'link_target_supported:true', false),
    (problemReport, '{"link_target_supported":true}', false),
    (
      problemReport,
      '{"link_target_supported":true,"link_problem_supported":true}',
      true,
    ),
    (
      problemReport,
      '{"link_target_supported":true,"link_problem_supported":"true"}',
      false,
    ),
    (problemReport, '{"link_problem_supported":true}', false),
  ]) {
    final problem = sentReport.linkTarget!.linkProblem;
    test(
      'Bash requires JSON boolean acknowledgement: $problem $body',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final bodies = <String>[];
        server.listen((request) async {
          bodies.add(await utf8.decoder.bind(request).join());
          request.response
            ..statusCode = 200
            ..write(body);
          await request.response.close();
        });
        final directory = await Directory.systemTemp.createTemp('link-script-');
        addTearDown(() => directory.delete(recursive: true));
        final script =
            buildOfflineReportScript(
                  target: OfflineSendScriptTarget.unix,
                  batches: [
                    service.offlineSendBatch([
                      sentReport,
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
          accepted ? 0 : 1,
          reason: '${result.stderr}',
        );
        expect(bodies, [jsonEncode(sentReport.toApiPayload())]);
        expect(
          result.stdout,
          contains(
            accepted ? 'נשלח: ${sentReport.id}' : 'נכשל: ${sentReport.id}',
          ),
        );
      },
      skip: Platform.isWindows ? 'Bash probe runs on macOS/Linux' : false,
    );
    test(
      'PowerShell generated body requires an exact root boolean: $problem $body',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final bodies = <String>[];
        server.listen((request) async {
          bodies.add(await utf8.decoder.bind(request).join());
          request.response
            ..statusCode = 200
            ..write(body);
          await request.response.close();
        });
        final directory = await Directory.systemTemp.createTemp(
          'link-script-powershell-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final script = buildOfflineReportScript(
          target: OfflineSendScriptTarget.windows,
          batches: [
            service.offlineSendBatch([
              sentReport,
            ]),
          ],
        ).content;
        final file = File('${directory.path}/send.bat');
        await file.writeAsString(
          script.replaceAll(
            'https://otzaria.org/api/reportingerrors',
            'http://127.0.0.1:${server.port}/',
          ),
        );
        final result = await runWindowsReportScript(file);
        if (result == null) return;
        expect(
          result.exitCode,
          accepted ? 0 : 1,
          reason: '${result.stdout} ${result.stderr}',
        );
        expect(bodies, [jsonEncode(sentReport.toApiPayload())]);
        expect(
          result.stdout,
          contains(
            accepted ? 'נשלח: ${sentReport.id}' : 'נכשל: ${sentReport.id}',
          ),
        );
      },
    );
  }

  test('PowerShell requires the link-problem acknowledgement only for non-target reports', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final payload = report.toApiPayload();
    server.listen((request) async {
      final received =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      request.response.write(
        jsonEncode({
          'link_target_supported': true,
          if (received['report_id'] == 'supported')
            'link_problem_supported': true,
        }),
      );
      await request.response.close();
    });
    final directory = await Directory.systemTemp.createTemp('link-problem-');
    addTearDown(() => directory.delete(recursive: true));
    final script = buildOfflineReportScript(
      target: OfflineSendScriptTarget.windows,
      batches: [
        OfflineReportBatch(
          endpoint: 'http://127.0.0.1:${server.port}/',
          payloads: [
            {...payload, 'report_id': 'legacy'},
            {...payload, 'report_id': 'target', 'link_problem': 'target'},
            {...payload, 'report_id': 'unsupported', 'link_problem': 'wrong'},
            {...payload, 'report_id': 'supported', 'link_problem': 'wrong'},
          ],
          ids: const ['legacy', 'target', 'unsupported', 'supported'],
          labels: List.filled(4, (title: 'ספר', detail: '')),
        ),
      ],
    );
    final file = File('${directory.path}/send.bat');
    await file.writeAsString(script.content);
    final result = await runWindowsReportScript(file);
    if (result == null) return;
    expect(result.exitCode, 1, reason: '${result.stdout} ${result.stderr}');
    expect(result.stdout, contains('נשלח: legacy'));
    expect(result.stdout, contains('נשלח: target'));
    expect(result.stdout, contains('נכשל: unsupported'));
    expect(result.stdout, contains('נשלח: supported'));
  });

  for (final withOtherReports in [false, true]) {
    test(
      'Bash without Python skips only link targets (other types: $withOtherReports)',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final requests = <(String, String)>[];
        server.listen((request) async {
          requests.add((
            request.uri.path,
            await utf8.decoder.bind(request).join(),
          ));
          await request.response.close();
        });
        final directory = await Directory.systemTemp.createTemp(
          'link-script-no-parser-',
        );
        addTearDown(() => directory.delete(recursive: true));
        for (final tool in ['cat', 'curl', 'mktemp', 'rm']) {
          final result = await Process.run('/bin/bash', [
            '-c',
            r'command -v "$1"',
            'bash',
            tool,
          ]);
          expect(result.exitCode, 0, reason: 'Missing test dependency $tool');
          await Link('${directory.path}/$tool').create(
            (result.stdout as String).trim(),
          );
        }
        const appBody = {'reportId': 'app-1'};
        const pluginBody = {'reportId': 'plugin-1'};
        final script =
            buildOfflineReportScript(
              target: OfflineSendScriptTarget.unix,
              batches: [
                service.offlineSendBatch([report]),
                if (withOtherReports) ...[
                  OfflineReportBatch(
                    endpoint: 'http://127.0.0.1:${server.port}/app-reports',
                    payloads: const [appBody],
                    ids: const ['app-1'],
                    labels: const [(title: 'תקלה', detail: '')],
                  ),
                  OfflineReportBatch(
                    endpoint: 'http://127.0.0.1:${server.port}/plugin-reports',
                    payloads: const [pluginBody],
                    ids: const ['plugin-1'],
                    labels: const [(title: 'תוסף', detail: '')],
                  ),
                ],
              ],
            ).content.replaceFirst(
              'https://otzaria.org/api/reportingerrors',
              'http://127.0.0.1:${server.port}/reportingerrors',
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
        expect(
          result.stdout,
          contains('נשלחו בהצלחה: ${withOtherReports ? 2 : 0}'),
        );
        expect(result.stdout, contains('נכשלו: 1'));
        expect(requests, [
          if (withOtherReports) ...[
            ('/app-reports', jsonEncode(appBody)),
            ('/plugin-reports', jsonEncode(pluginBody)),
          ],
        ]);
      },
      skip: Platform.isWindows ? 'Bash probe runs on macOS/Linux' : false,
    );
  }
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
