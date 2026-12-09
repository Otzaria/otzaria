import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

String _routine(String script, String signature) {
  final start = script.indexOf(signature);
  expect(start, isNonNegative, reason: signature);
  final end = script.indexOf('\nend;', start);
  expect(end, greaterThan(start), reason: signature);
  return script.substring(start, end + 5);
}

void main() {
  String? compiler;
  try {
    if (Process.runSync('fpc', ['-iV']).exitCode == 0) compiler = 'fpc';
  } on ProcessException {
    // הרצת שגרות Pascal האמיתיות זמינה כשמותקן Free Pascal.
  }
  final skip = compiler == null ? 'נדרש Free Pascal לבדיקת המטמון' : false;
  late Directory work;
  late String executable;

  setUpAll(() async {
    if (compiler == null) return;
    work = await Directory.systemTemp.createTemp('assistant-cache-');
    executable = p.join(work.path, 'probe${Platform.isWindows ? '.exe' : ''}');
    final script = File(
      'installer/download_assistant.iss',
    ).readAsStringSync().replaceAll('\r\n', '\n');
    final template = File(
      'test/installer/support/download_assistant_cache_probe.pas',
    ).readAsStringSync().replaceAll('\r\n', '\n');
    final extracted =
        [
              _routine(script, 'function EndsWithText('),
              _routine(script, 'function ListIndex('),
              _routine(script, 'procedure ListAdd('),
              _routine(script, 'function PromoteToCache('),
              _routine(script, 'function OtherAssistantActive('),
              _routine(script, 'function PathInsideCacheDir('),
              _routine(script, 'function CacheMatchesEntry('),
              _routine(script, 'function CacheEntryIsCurrent('),
              _routine(script, 'procedure PruneManagedCache('),
              _routine(script, 'procedure RemoveCachedAsset('),
              _routine(script, 'procedure CleanupManagedCache('),
              _routine(script, 'function LegacyCacheIsSameAsManaged('),
              _routine(script, 'procedure AdoptLegacyCacheFile('),
              _routine(script, 'procedure CurlAdoptLegacyPartials('),
            ]
            .join('\n\n')
            .replaceAll('GetArrayLength(', 'Length(')
            .replaceAll('SetArrayLength(', 'SetLength(');
    final source = template.replaceFirst('{EXTRACTED_ROUTINES}', extracted);
    final input = File(p.join(work.path, 'probe.pas'));
    await input.writeAsString(source);
    final result = await Process.run(compiler!, [
      '-o$executable',
      input.path,
    ], workingDirectory: work.path);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  });

  tearDownAll(() async {
    if (compiler != null) await work.delete(recursive: true);
  });

  for (final scenario in {
    'legacy-untouched':
        'המטמון ההיסטורי לעולם אינו נמחק בעוד המטמון שבבעלותנו מתנקה',
    'adopt-legacy-file':
        'קובץ שלם מהמטמון ההיסטורי מאומץ לאזור החדש בלי לפגוע במקור',
    'resume-legacy-partials':
        'הורדה חלקית מהמטמון ההיסטורי מועתקת להמשך הורדה כשהמקור אינו נעול',
    'prune-managed':
        'ניקוי שאריות מוחק גרסאות קודמות ושאריות קריסה מהאזור שבבעלותנו בלבד',
    'cleanup-managed':
        'ניקוי אחרי הצלחה מסיר קבצים שהוכנו ושומר על הורדה אחרת שטרם הושלמה',
    'parallel-mutex-and-lease':
        'סנכרון mutex וחכירה מונע מחיקה כשמסייע אחר פעיל או בהיעדר נעילה',
    'subdir-in-cache':
        'יעד בתיקיית המטמון או בתת-תיקייה שלה מוגן בעוד זמננו החיצוני מתנקה',
    'hardlink-preserved':
        'מחיקת עותק המטמון אינה פוגעת בקישור הקשיח שבתיקיית היעד',
  }.entries) {
    test(scenario.value, () async {
      final result = await Process.run(executable, [
        scenario.key,
        work.path,
      ], workingDirectory: work.path);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    }, skip: skip);
  }
}
