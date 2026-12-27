import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// מריץ במסוף את קובץ השליחה ל-Windows [file], כפי שהוא. ב-Linux וב-macOS רץ
/// אותו גוף ב-pwsh. מחזיר null, ומסמן דילוג, כשאין PowerShell.
Future<ProcessResult?> runWindowsReportScript(File file) async {
  final environment = {
    'OTZARIA_REPORTS_MODE': 'console',
    'OTZARIA_REPORTS_FILE': file.path,
  };
  final content = await file.readAsString();
  expect(content, isNot(contains('https://otzaria.org')));
  if (Platform.isWindows) {
    // בלי cmd /c מפורש, שמפרק נתיב שיש בו & או סוגריים.
    return Process.run(
      file.path,
      const [],
      environment: environment,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
  }
  try {
    await Process.run('pwsh', ['-NoProfile', '-Command', 'exit 0']);
  } on ProcessException {
    markTestSkipped('PowerShell is not installed on this test host');
    return null;
  }
  final body = File('${file.path}.body.ps1');
  await body.writeAsString(
    content
        .split('#OTZARIA_REPORTS_PS_BODY\r\n')
        .last
        .split('#OTZARIA_REPORTS_DATA\r\n')
        .first,
  );
  return Process.run(
    'pwsh',
    ['-NoProfile', '-NonInteractive', '-File', body.path],
    environment: environment,
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
}

/// שורות ה-JSON של הדיווחים שנמצאים כרגע בקובץ השליחה ל-Windows.
List<String> windowsReportPayloads(String content) => const LineSplitter()
    .convert(content.split('#OTZARIA_REPORTS_DATA\r\n').last)
    .where((line) => line.startsWith('{'))
    .toList();
