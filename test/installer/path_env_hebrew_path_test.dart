import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _routine(String script, String signature) {
  final start = script.indexOf(signature);
  if (start < 0) return '';
  return script.substring(start, script.indexOf('\nend;', start) + 5);
}

// תרחישים שנמדדו גם ב-Inno 6.7.1 האמיתי על windows-2025 (lowpath0101).
const _scenarios = [
  // התקנה: תיקייה עברית אחרת באותו אורך כבר ב-PATH.
  (
    'contains',
    r'C:\Tools;D:\תוכנות\פייתון;C:\Other',
    r'D:\תוכנות\אוצריא',
    'False',
  ),
  // הסרה: רק הנתיב של אוצריא יוצא, התיקייה העברית האחרת נשארת.
  (
    'remove',
    r'C:\Tools;D:\תוכנות\פייתון;D:\תוכנות\אוצריא;C:\Other',
    r'D:\תוכנות\אוצריא',
    r'[C:\Tools;D:\תוכנות\פייתון;C:\Other]',
  ),
  (
    'remove',
    r'D:\תוכנות\פייתון\;D:\תוכנות\אוצריא\',
    r'D:\תוכנות\אוצריא',
    r'[D:\תוכנות\פייתון\]',
  ),
  // אותו נתיב עברי: נמצא ונמחק, עם \ סופי ובלעדיו.
  (
    'contains',
    r'C:\Tools;D:\תוכנות\אוצריא\;C:\Other',
    r'D:\תוכנות\אוצריא',
    'True',
  ),
  (
    'remove',
    r'C:\Tools;D:\תוכנות\אוצריא;D:\תוכנות\אוצריא\;C:\Other',
    r'D:\תוכנות\אוצריא',
    r'[C:\Tools;C:\Other]',
  ),
  (
    'remove',
    r'C:\Users\משה\AppData\Local\Programs\Otzaria;C:\Other',
    r'C:\Users\משה\AppData\Local\Programs\Otzaria',
    r'[C:\Other]',
  ),
  // ASCII נשאר לא תלוי רישיות.
  (
    'contains',
    r'C:\Tools;C:\PROGRAM FILES\OTZARIA\;C:\Other',
    r'C:\Program Files\Otzaria',
    'True',
  ),
  (
    'remove',
    r'C:\Tools;C:\PROGRAM FILES\OTZARIA\;c:\program files\otzaria;C:\Other',
    r'C:\Program Files\Otzaria',
    r'[C:\Tools;C:\Other]',
  ),
  (
    'remove',
    r'C:\Users\משה\AppData\Local\Programs\OTZARIA',
    r'C:\Users\משה\AppData\Local\Programs\Otzaria',
    '[]',
  ),
];

void main() {
  var hasCompiler = false;
  try {
    hasCompiler = Process.runSync('fpc', ['-iV']).exitCode == 0;
  } on ProcessException {
    // בלי Free Pascal אין איך להריץ את השגרות האמיתיות.
  }
  final probe = File(
    'test/installer/support/path_env_probe.pas',
  ).readAsStringSync();

  for (final script in [
    'installer/otzaria.iss',
    'installer/otzaria_full.iss',
  ]) {
    test(
      '$script: נתיב עברי ב-PATH מזוהה ונמחק לפי השם המלא בלבד',
      () async {
        final source = File(script).readAsStringSync();
        final routines = [
          _routine(source, 'function AsciiLowercase('),
          _routine(source, 'function PathValueContains('),
          _routine(source, 'procedure RemoveAppFromPathValue('),
        ].join('\n');
        expect(routines, contains('RemoveAppFromPathValue'));
        final work = await Directory.systemTemp.createTemp('path_env_');
        addTearDown(() => work.delete(recursive: true));
        final input = File('${work.path}/probe.pas');
        await input.writeAsString(probe.replaceFirst('{ROUTINES}', routines));
        final compiled = await Process.run('fpc', [
          '-Fu${work.path}',
          '-FE${work.path}',
          input.path,
        ]);
        expect(compiled.exitCode, 0, reason: '${compiled.stdout}');
        final result = await Process.run('${work.path}/probe', [
          for (final s in _scenarios) ...[s.$1, s.$2, s.$3],
        ]);
        expect(
          (result.stdout as String).trim().split('\n'),
          [for (final s in _scenarios) s.$4],
        );
      },
      skip: hasCompiler ? false : 'נדרש Free Pascal',
    );
  }
}
