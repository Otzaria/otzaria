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

  group('הקובץ ל-Windows מתרוקן ככל שהדיווחים נשלחים', () {
    late Directory directory;
    late File file;
    late List<String> requests;

    /// כותב את הקובץ מול שרת מקומי שעונה לפי [status] ומספר הניסיון.
    Future<List<DirectErrorReport>> prepare(
      FutureOr<int> Function(String id, int attempt) status,
    ) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final body = await utf8.decoder.bind(request).join();
        final id = (jsonDecode(body) as Map)['report_id'] as String;
        requests.add(id);
        final code = await status(id, requests.where((r) => r == id).length);
        request.response
          ..statusCode = code
          ..write('{"success":true}');
        await request.response.close();
      });
      final reports = _reports();
      await file.writeAsString(
        buildOfflineReportScript(
              target: OfflineSendScriptTarget.windows,
              batches: [service.offlineSendBatch(reports)],
            ).content
            .replaceAll(_endpoint, 'http://127.0.0.1:${server.port}/')
            .replaceFirst('PauseSeconds = 65', 'PauseSeconds = 2'),
      );
      return reports;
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

    setUp(() async {
      requests = [];
      directory = await Directory.systemTemp.createTemp('otz_drain_');
      // תווים שמשמעותיים ל-cmd בשם התיקייה.
      final folder = Directory(p.join(directory.path, 'דיווחים & (1)'));
      await folder.create();
      file = File(p.join(folder.path, 'send.bat'));
    });
    tearDown(() => directory.delete(recursive: true));

    test(
      'דיווח שנכשל נשאר בקובץ, והרצה חוזרת שולחת רק אותו',
      () async {
        final reports = await prepare(
          (id, attempt) => id == 'corr-del' && attempt == 1 ? 500 : 200,
        );
        final before = await file.readAsString();

        final first = await runWindowsReportScript(file);
        if (first == null) return;
        expect(first.exitCode, 1, reason: '${first.stdout}${first.stderr}');
        expect(first.stdout, contains('נכשל: corr-del (השרת החזיר שגיאה 500)'));
        expect(first.stdout, contains('נותרו בקובץ: 1'));
        final after = await file.readAsString();
        expect(windowsReportPayloads(after), [
          jsonEncode(reports[1].toApiPayload()),
        ]);
        const marker = '#OTZARIA_REPORTS_DATA\r\n';
        expect(after.split(marker).first, before.split(marker).first);
        expect(after.split(marker).last, isNot(contains('corr-1')));
        expect(file.parent.listSync(), hasLength(1));

        final second = await runWindowsReportScript(file);
        expect(second!.exitCode, 0, reason: '${second.stdout}');
        expect(requests.skip(reports.length), ['corr-del']);
        expect(
          await file.readAsString(),
          '${before.split(marker).first}$marker',
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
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
        expect(windowsReportPayloads(await file.readAsString()), isEmpty);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'הפעלה רגילה פותחת חלון, שולחת ממנו ומרוקנת את הקובץ',
      () async {
        await prepare((_, _) => 200);
        // לא Process.run: החלון יורש את הפלט, והקריאה הייתה ממתינה לסגירתו.
        final launcher = await Process.start(file.path, const []);
        expect(await launcher.exitCode, 0);
        final deadline = DateTime.now().add(const Duration(seconds: 90));
        var left = 4;
        while (left > 0 && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          left = windowsReportPayloads(await file.readAsString()).length;
        }
        expect(left, 0);
        expect(requests, ['corr-1', 'corr-del', 'corr-none', 'legacy']);

        // מסוף חלופי היה שולח גם הוא; החלון מזוהה לפי הכותרת שלו.
        expect(await closeWindow(), 0);
      },
      timeout: const Timeout(Duration(minutes: 3)),
      skip: Platform.isWindows ? false : 'WPF — Windows בלבד',
    );

    test(
      'סגירה חוזרת באמצע שליחה ממתינה לתשובה ומוחקת את הדיווח שנשלח',
      () async {
        final answer = Completer<int>();
        final reports = await prepare((_, _) => answer.future);
        final launcher = await Process.start(file.path, const []);
        expect(await launcher.exitCode, 0);
        await waitForRequest();

        // 3: החלון עוד פתוח אחרי שלוש בקשות סגירה.
        expect(await closeWindow(times: 3, wait: 1, kill: false), 3);
        answer.complete(200);
        expect(await closeWindow(times: 0), 0);

        expect(requests, ['corr-1']);
        expect(windowsReportPayloads(await file.readAsString()), [
          for (final report in reports.skip(1))
            jsonEncode(report.toApiPayload()),
        ]);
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
          expect(result!.stdout, contains('נותרו בקובץ: 1'));
          expect(await file.readAsString(), 'ייצוא חדש');
          expect(file.parent.listSync(), hasLength(1));
        },
        timeout: const Timeout(Duration(minutes: 2)),
        skip: Platform.isWindows ? false : 'נעילת קבצים — Windows בלבד',
      );
    }
  });
}
