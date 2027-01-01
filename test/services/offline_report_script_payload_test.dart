import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/services/offline_report_script_builder.dart';
import 'package:otzaria/services/direct_error_report_service.dart';
import 'package:otzaria/utils/file/atomic_file_publication.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:path/path.dart' as p;

import '../models/direct_error_report_text_correction_test.dart'
    show buildCorrectionReport;
import '../test_helpers/offline_report_script_runner.dart';

const _endpoint = 'https://otzaria.org/api/reportingerrors';

List<DirectErrorReport> _reports() => [
  buildCorrectionReport(id: 'corr-1'),
  buildCorrectionReport(id: 'corr-del', proposed: ''),
  buildCorrectionReport(
    id: 'corr-none',
    proposed: null,
    errorDetails: "גרש ' מירכאות \" לוכסן \\ '@ %PATH% \$HOME `x` \u2028 \u2029 \u0085 ‘’“” !x! ^& %~f0 סוף",
  ),
  DirectErrorReport(
    id: 'legacy',
    senderEmail: 'a@b.c',
    subject: 's',
    bookTitle: 'ספר',
    currentRef: 'פרק',
    lineNumber: 1,
    errorDetails: 'ישן',
    createdAt: DateTime.utc(2026),
  ),
];

/// מה שהשרת צריך לקבל: ה-payload אחרי מעבר ב-JSON.
Object? _expected(DirectErrorReport report) =>
    jsonDecode(jsonEncode(report.toApiPayload()));

/// שרת מקומי שאוסף את גופי הבקשות כבייטים.
Future<(HttpServer, List<String>)> _startCollector() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final bodies = <String>[];
  server.listen((request) async {
    bodies.add(await utf8.decoder.bind(request).join());
    request.response
      ..statusCode = 200
      ..write('{"success":true}');
    await request.response.close();
  });
  return (server, bodies);
}

Future<void> _publish(File target, String content) => publishFileAtomically(
  target: DesktopSaveTarget(path: target.path, overwriteApproved: true),
  producer: (staging) => File(staging).writeAsString(content),
);

void main() {
  final service = DirectErrorReportService();

  group('[T5] ייצוא סקריפט שליחה — ה-payload החדש עובר כלשונו', () {
    test('[T5] bat: שורת JSON לכל דיווח, זהה ל-payload', () {
      final reports = _reports();
      final script = buildOfflineReportScript(
        target: OfflineSendScriptTarget.windows,
        batches: [service.offlineSendBatch(reports)],
      );
      final payloadLines = windowsReportPayloads(script.content);

      expect(payloadLines, hasLength(reports.length));
      for (var i = 0; i < reports.length; i++) {
        expect(payloadLines[i], jsonEncode(reports[i].toApiPayload()));
      }
      expect(script.content, isNot(contains('ConvertTo-Json')));
    });

    test('[T5] sh: heredoc לכל דיווח, זהה ל-payload', () {
      final reports = _reports();
      final script = buildOfflineReportScript(
        target: OfflineSendScriptTarget.unix,
        batches: [service.offlineSendBatch(reports)],
      );
      final lines = script.content.split('\n');
      for (var i = 0; i < reports.length; i++) {
        final header = lines.indexWhere(
          (l) => l.endsWith("<<'OTZARIA_PAYLOAD_$i'"),
        );
        expect(header, greaterThan(0));
        expect(lines[header + 2], 'OTZARIA_PAYLOAD_$i');
        expect(jsonDecode(lines[header + 1]), _expected(reports[i]));
      }
    });

    test(
      '[T5] sh מופעל ב-bash מול שרת מקומי — השרת מקבל בדיוק את ה-payload',
      () async {
        final bash = Platform.isWindows
            ? r'C:\Program Files\Git\bin\bash.exe'
            : 'bash';
        if (Platform.isWindows && !File(bash).existsSync()) {
          markTestSkipped('Git Bash לא מותקן');
          return;
        }
        final (server, bodies) = await _startCollector();
        addTearDown(() => server.close(force: true));
        final dir = await Directory.systemTemp.createTemp('otz_sh_');
        addTearDown(() => dir.delete(recursive: true));

        final reports = _reports();
        final script =
            buildOfflineReportScript(
                  target: OfflineSendScriptTarget.unix,
                  batches: [service.offlineSendBatch(reports)],
                ).content
                .replaceFirst(_endpoint, 'http://127.0.0.1:${server.port}/')
                // הסקריפט למשתמש מסיים בחלון סיכום; בבדיקה חלון כזה חוסם את
                // Process.run ב-macOS (osascript), ולכן מחליפים אותו בפלט למסוף.
                .replaceFirst(
                  RegExp(r'if command -v zenity[\s\S]*?\nfi\n'),
                  r'cat "$tmp"'
                  '\n',
                );
        final file = File('${dir.path}/send.sh');
        await file.writeAsString(script);

        final result = await Process.run(bash, [file.path]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(bodies, hasLength(reports.length));
        for (var i = 0; i < reports.length; i++) {
          expect(bodies[i], jsonEncode(reports[i].toApiPayload()));
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      '[T5] ה-bat מופעל ב-cmd מול שרת מקומי — השרת מקבל בדיוק את ה-payload',
      () async {
        if (!Platform.isWindows) {
          markTestSkipped('PowerShell 5.1 — Windows בלבד');
          return;
        }
        final (server, bodies) = await _startCollector();
        addTearDown(() => server.close(force: true));
        final dir = await Directory.systemTemp.createTemp('otz_ps_');
        addTearDown(() => dir.delete(recursive: true));

        final reports = _reports();
        final bat = buildOfflineReportScript(
          target: OfflineSendScriptTarget.windows,
          batches: [service.offlineSendBatch(reports)],
        ).content;
        final file = File(p.join(dir.path, 'send.bat'));
        await file.writeAsString(
          bat.replaceAll(_endpoint, 'http://127.0.0.1:${server.port}/'),
        );

        final result = await runWindowsReportScript(file);
        if (result == null) return;
        expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
        expect(bodies, hasLength(reports.length));
        for (var i = 0; i < reports.length; i++) {
          expect(bodies[i], jsonEncode(reports[i].toApiPayload()));
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  group('שליחה מהקובץ ל-Windows', () {
    late Directory directory;
    late File file;
    late List<String> requests;

    /// כותב את הקובץ מול שרת מקומי שעונה לפי [status] ומספר הניסיון.
    Future<void> prepare(
      FutureOr<int> Function(String id, int attempt) status, {
      String Function(String id, int attempt)? responseBody,
    }) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final body = await utf8.decoder.bind(request).join();
        final id = (jsonDecode(body) as Map)['report_id'] as String;
        requests.add(id);
        final attempt = requests.where((r) => r == id).length;
        final code = await status(id, attempt);
        request.response
          ..statusCode = code
          ..write(responseBody?.call(id, attempt) ?? '{"success":true}');
        await request.response.close();
      });
      await file.writeAsString(
        buildOfflineReportScript(
              target: OfflineSendScriptTarget.windows,
              batches: [service.offlineSendBatch(_reports())],
            ).content
            .replaceAll(_endpoint, 'http://127.0.0.1:${server.port}/')
            .replaceFirst('PauseSeconds = 65', 'PauseSeconds = 2'),
      );
    }

    Future<void> waitForRequest() async {
      final deadline = DateTime.now().add(const Duration(seconds: 60));
      while (requests.isEmpty) {
        expect(DateTime.now().isBefore(deadline), isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }

    /// מבקש מחלון השליחה להיסגר [times] פעמים, וממתין עד [wait] שניות.
    /// 0: נסגר (או כבר סגור כש-[times] אפס), 2: אין חלון, 3: נשאר פתוח.
    Future<int> closeWindow({
      int times = 1,
      int wait = 20,
      bool kill = true,
    }) async {
      final result = await Process.run('powershell', [
        '-NoProfile',
        '-Command',
        "\$w = @(Get-Process powershell | Where-Object { \$_.MainWindowTitle -eq '${ReportMessages.offlineScriptWindowTitle}' }); "
            'if (\$w.Count -ne 1) { exit ${times == 0 ? 0 : 2} }; '
            'for (\$i = 0; \$i -lt $times; \$i++) { [void]\$w[0].CloseMainWindow(); Start-Sleep -Milliseconds 500 }; '
            'if (\$w[0].WaitForExit(${wait * 1000})) { exit 0 }; '
            '${kill ? r'$w[0].Kill(); ' : ''}exit 3',
      ]);
      return result.exitCode;
    }

    /// [content] כשהדיווחים [ids] מסומנים בו כנשלחו.
    String marked(String content, List<String> ids) => ids.fold(
      content,
      (text, id) => text.replaceFirst('#{"id":"$id"', '+{"id":"$id"'),
    );

    setUp(() async {
      requests = [];
      directory = await Directory.systemTemp.createTemp('otz_drain_');
      // תווים שמשמעותיים ל-cmd בשם התיקייה.
      final folder = Directory(p.join(directory.path, 'דיווחים & (1) !דיווח!'));
      await folder.create();
      file = File(p.join(folder.path, 'send.bat'));
    });
    tearDown(() => directory.delete(recursive: true));

    test(
      'הפעלה חוזרת שולחת רק את מה שלא נשלח',
      () async {
        await prepare(
          (id, attempt) => id == 'corr-del' && attempt == 1 ? 500 : 200,
        );
        final before = await file.readAsString();

        final first = await runWindowsReportScript(file);
        if (first == null) return;
        expect(first.exitCode, 1, reason: '${first.stdout}${first.stderr}');
        expect(first.stdout, contains('נכשל: corr-del (השרת החזיר שגיאה 500)'));
        expect(first.stdout, contains('נותרו: 1'));
        const sent = ['corr-1', 'corr-none', 'legacy'];
        expect(await file.readAsString(), marked(before, sent));

        final second = await runWindowsReportScript(file);
        expect(second!.exitCode, 0, reason: '${second.stdout}');
        expect(second.stdout, contains('נשלחו בהפעלה קודמת: 3'));
        expect(second.stdout, contains('נשלחו בהצלחה: 1'));
        expect(requests.skip(4), ['corr-del']);
        expect(
          await file.readAsString(),
          marked(before, [...sent, 'corr-del']),
        );

        final third = await runWindowsReportScript(file);
        expect(third!.exitCode, 0, reason: '${third.stdout}');
        expect(requests, hasLength(5));
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'HTTP 200 בלי אישור קליטה משאיר את הדיווח לניסיון חוזר',
      () async {
        await prepare(
          (_, _) => 200,
          responseBody: (id, attempt) => switch ((id, attempt)) {
            ('corr-del', 1) => '<html>Sign in</html>',
            ('corr-none', 1) => '{"success":false}',
            ('corr-del' || 'corr-none', 2) =>
              '{"success":true,"duplicate":true}',
            _ => '{"success":true}',
          },
        );
        final before = await file.readAsString();

        final first = await runWindowsReportScript(file);
        if (first == null) return;
        expect(first.exitCode, 1, reason: '${first.stdout}${first.stderr}');
        expect(first.stdout, contains('נותרו: 2'));
        expect(await file.readAsString(), marked(before, ['corr-1', 'legacy']));

        final second = await runWindowsReportScript(file);
        expect(second!.exitCode, 0, reason: '${second.stdout}${second.stderr}');
        expect(requests.skip(4), ['corr-del', 'corr-none']);
        expect(
          await file.readAsString(),
          marked(before, requests.take(4).toList()),
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'קובץ מוגן מפני כתיבה: הכול נשלח, בלי סימון',
      () async {
        await prepare((_, _) => 200);
        final before = await file.readAsString();
        await Process.run('attrib', ['+R', file.path]);
        final ProcessResult? result;
        try {
          result = await runWindowsReportScript(file);
        } finally {
          await Process.run('attrib', ['-R', file.path]);
        }
        expect(result!.exitCode, 0, reason: '${result.stdout}');
        expect(requests, ['corr-1', 'corr-del', 'corr-none', 'legacy']);
        expect(await file.readAsString(), before);
      },
      timeout: const Timeout(Duration(minutes: 2)),
      skip: Platform.isWindows ? false : 'attrib — Windows בלבד',
    );

    test(
      'מכסת השרת שנוצלה (429): ממתינים ושולחים שוב את אותו דיווח',
      () async {
        await prepare(
          (id, attempt) => id == 'corr-1' && attempt == 1 ? 429 : 200,
        );
        final result = await runWindowsReportScript(file);
        if (result == null) return;
        expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
        expect(requests, [
          'corr-1',
          'corr-1',
          'corr-del',
          'corr-none',
          'legacy',
        ]);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'הפעלה רגילה פותחת חלון ושולחת ממנו, והפעלה נוספת אינה שולחת שוב',
      () async {
        await prepare((_, _) => 200);
        final before = await file.readAsString();
        const all = ['corr-1', 'corr-del', 'corr-none', 'legacy'];
        // לא Process.run: החלון יורש את הפלט, והקריאה הייתה ממתינה לסגירתו.
        final launcher = await Process.start(file.path, const []);
        expect(await launcher.exitCode, 0);
        final deadline = DateTime.now().add(const Duration(seconds: 90));
        while (requests.length < 4 && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        expect(requests, all);

        // מסוף חלופי היה שולח גם הוא; החלון מזוהה לפי הכותרת שלו.
        expect(await closeWindow(), 0);
        expect(await file.readAsString(), marked(before, all));

        final again = await Process.start(file.path, const []);
        expect(await again.exitCode, 0);
        final reopened = DateTime.now().add(const Duration(seconds: 60));
        var closed = 2;
        while (closed == 2 && DateTime.now().isBefore(reopened)) {
          closed = await closeWindow();
        }
        expect(closed, 0);
        expect(requests, all);
      },
      timeout: const Timeout(Duration(minutes: 3)),
      skip: Platform.isWindows ? false : 'WPF — Windows בלבד',
    );

    test(
      'סגירה באמצע שליחה ממתינה לתשובה, וההפעלה הבאה ממשיכה מהדיווח הבא',
      () async {
        final answer = Completer<int>();
        await prepare((_, _) => answer.future);
        final before = await file.readAsString();
        final launcher = await Process.start(file.path, const []);
        expect(await launcher.exitCode, 0);
        await waitForRequest();

        // 3: החלון עוד פתוח אחרי שלוש בקשות סגירה.
        expect(await closeWindow(times: 3, wait: 1, kill: false), 3);
        answer.complete(200);
        expect(await closeWindow(times: 0), 0);

        expect(requests, ['corr-1']);
        expect(await file.readAsString(), marked(before, ['corr-1']));

        final next = await runWindowsReportScript(file);
        expect(next!.exitCode, 0, reason: '${next.stdout}');
        expect(requests, ['corr-1', 'corr-del', 'corr-none', 'legacy']);
      },
      timeout: const Timeout(Duration(minutes: 3)),
      skip: Platform.isWindows ? false : 'WPF — Windows בלבד',
    );

    for (final (name, save) in <(String, Future<void> Function(File, String))>[
      ('בהחלפה אטומית', _publish),
      ('בכתיבה ישירה', (target, content) => target.writeAsString(content)),
    ]) {
      test(
        'ייצוא חדש לאותו קובץ $name נחסם בזמן השליחה, ואחריה אינו נדרס',
        () async {
          final answer = Completer<int>();
          await prepare(
            (id, _) => switch (id) {
              'corr-1' => answer.future,
              'corr-del' => 500,
              _ => 200,
            },
          );
          final running = runWindowsReportScript(file);
          await waitForRequest();
          final sending = await file.readAsString();
          await expectLater(
            save(file, 'ייצוא חדש'),
            throwsA(isA<PathAccessException>()),
          );
          expect(await file.readAsString(), sending);
          answer.complete(200);

          // ניסיונות רצופים, כדי לתפוס כל רגע שבו הסקריפט משחרר את הקובץ.
          final deadline = DateTime.now().add(const Duration(seconds: 60));
          for (var saved = false; !saved;) {
            try {
              await save(file, 'ייצוא חדש');
              saved = true;
            } on PathAccessException {
              if (DateTime.now().isAfter(deadline)) rethrow;
            }
          }
          final result = await running;
          expect(result!.stdout, contains('נותרו: 1'));
          expect(await file.readAsString(), 'ייצוא חדש');
          expect(file.parent.listSync(), hasLength(1));
        },
        timeout: const Timeout(Duration(minutes: 2)),
        skip: Platform.isWindows ? false : 'נעילת קבצים — Windows בלבד',
      );
    }
  });
}
