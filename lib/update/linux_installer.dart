import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:path/path.dart' as p;

import 'shell_quote.dart';

/// התקנת עדכון ב-Linux דרך מנהל החבילות של המערכת.
///
/// ההתקנה דורשת הרשאות root, ולכן הסקריפט רץ בטרמינל עם `pkexec` שמציג
/// למשתמש בקשת סיסמה (אין דרך לגיטימית לעקוף אותה). בסיום ההתקנה
/// הסקריפט מפעיל את אוצריא מחדש לפי אותה סמנטיקה כמו Windows ו-macOS:
/// עדכון יזום — כן; עדכון בעת סגירת התוכנה — לא.

/// פקודת ההתקנה למנהל חבילות נתון. הנתיב מצוטט לבטיחות.
///
/// עם [expectedSha256] (החבילה אומתה מול הרשימה החתומה) הפקודה רצה כ-root על **עותק** של
/// החבילה: root מעתיק אותה לתיקייה סודית משלו, בודק שוב את ה-SHA-256 ורק אז מתקין מהעותק.
/// כך שינוי של הקובץ שבתיקיית המשתמש בין האימות להתקנה (שיכולה להתעכב עד שהמשתמש יסגור
/// את התוכנה) אינו מגיע למנהל החבילות.
@visibleForTesting
String buildLinuxInstallCommand({
  required String packageManager,
  required String packagePath,
  String? expectedSha256,
}) {
  final quoted = shellQuote(packagePath);
  final install = switch (packageManager) {
    'apt' => 'apt install -y',
    'dnf' => 'dnf install -y',
    'yum' => 'yum install -y',
    'zypper' => 'zypper --non-interactive install',
    _ => throw ArgumentError('Unsupported package manager: $packageManager'),
  };
  if (expectedSha256 == null) return '$install $quoted';
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(expectedSha256)) {
    throw ArgumentError('Not a SHA-256: $expectedSha256');
  }
  final extension = packageManager == 'apt' ? 'deb' : 'rpm';
  final body =
      "set -e; d=\$(mktemp -d); trap 'rm -rf \"\$d\"' EXIT; "
      'cp -- "\$1" "\$d/otzaria-update.$extension"; '
      'echo "\$2  \$d/otzaria-update.$extension" | sha256sum -c - >/dev/null; '
      '$install "\$d/otzaria-update.$extension"';
  return 'sh -c ${shellQuote(body)} sh $quoted $expectedSha256';
}

/// בונה את תוכן סקריפט העדכון: ממתין ליציאת אוצריא, מתקין את החבילה עם
/// pkexec (בקשת סיסמה), מנקה את קובץ החבילה, ומפעיל מחדש את
/// [relaunchExecutable] אם ניתן (nohup — כדי שסגירת הטרמינל לא תסגור את
/// התוכנה).
@visibleForTesting
String buildLinuxUpdateScript({
  required String installCommand,
  required String packagePath,
  required int appPid,
  String? relaunchExecutable,
}) {
  final pkg = shellQuote(packagePath);
  final relaunch = relaunchExecutable == null
      ? ''
      : 'nohup ${shellQuote(relaunchExecutable)} >/dev/null 2>&1 &\n';
  return '''
#!/bin/bash
# סקריפט עדכון אוצריא — נוצר אוטומטית על ידי מנגנון העדכון ונמחק בסיומו.
set -e

echo "ממתין לסגירת אוצריא..."
while kill -0 $appPid 2>/dev/null; do sleep 0.2; done

echo "מתקין את אוצריא..."
pkexec $installCommand
echo "ההתקנה הושלמה בהצלחה!"
rm -f $pkg
${relaunch}rm -f "\$0" || true
''';
}

/// אין מנהל חבילות נתמך: הקורא רשאי לפתוח את הקובץ במתקין הגרפי. כל כשל אחר אינו רשאי.
class NoSupportedPackageManagerException implements Exception {
  const NoSupportedPackageManagerException();
  @override
  String toString() => 'No supported package manager found';
}

Future<bool> _commandExists(String command) async {
  final result = await Process.run('which', [command]);
  return result.exitCode == 0;
}

Future<String?> _firstAvailableCommand(
  List<String> commands,
  Future<bool> Function(String command) exists,
) async {
  for (final command in commands) {
    if (await exists(command)) return command;
  }
  return null;
}

/// מתקין את קובץ החבילה שהורד (deb/rpm) ומפעיל מחדש לפי [relaunchApp].
/// זורק חריגה אם לא נמצא מנהל חבילות נתמך — הקורא נופל לפתיחת הקובץ
/// במתקין הגרפי של המערכת.
Future<void> installLinuxUpdate({
  required File packageFile,
  required bool relaunchApp,
  String? expectedSha256,
  @visibleForTesting Future<bool> Function(String command)? commandExists,
}) async {
  final exists = commandExists ?? _commandExists;
  final isDeb = packageFile.path.toLowerCase().endsWith('.deb');
  final packageManager = await _firstAvailableCommand(
    isDeb ? const ['apt'] : const ['dnf', 'zypper', 'yum'],
    exists,
  );
  if (packageManager == null) {
    throw const NoSupportedPackageManagerException();
  }

  final scriptFile = File(
    p.join(p.dirname(packageFile.path), 'otzaria-update.sh'),
  );
  await scriptFile.writeAsString(
    buildLinuxUpdateScript(
      installCommand: buildLinuxInstallCommand(
        packageManager: packageManager,
        packagePath: packageFile.absolute.path,
        expectedSha256: expectedSha256,
      ),
      packagePath: packageFile.absolute.path,
      appPid: pid,
      relaunchExecutable: relaunchApp ? AppPaths.launchExecutable : null,
    ),
  );
  await Process.run('chmod', ['+x', scriptFile.path]);

  // הרצה בטרמינל כדי שהמשתמש יראה את בקשת הסיסמה ואת ההתקדמות.
  const terminals = [
    'x-terminal-emulator',
    'gnome-terminal',
    'konsole',
    'xterm',
  ];
  for (final terminal in terminals) {
    if (await exists(terminal)) {
      await Process.start(terminal, [
        '-e',
        scriptFile.path,
      ], mode: ProcessStartMode.detached);
      return;
    }
  }

  // ללא טרמינל: סוכן ה-polkit הגרפי עדיין יציג את בקשת הסיסמה.
  await Process.start('bash', [
    scriptFile.path,
  ], mode: ProcessStartMode.detached);
}
