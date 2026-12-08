import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/repository/error_log_blocks.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

void main() {
  // windows/runner/in_page_error.h מוסיף שורות; החתימה חייבת להישאר זהה
  // לדוחות הקיימים, כדי שאותה קריסה תקובץ יחד.
  test('שורות in-page אינן משנות את חתימת הקריסה הנייטיבית', () {
    final block = parseErrorLogBlocks(
      '\n=== Native crash 2026-12-01T15:12:33.275Z ===\n'
      'Version: 0.9.99\n'
      'Pid: 4242\n'
      'Exception code: 0xc0000006\n'
      'Fault: search_engine.dll+0x7e2733\n'
      'In-page error: read 0x1f2a0000, status 0xc000009d\n'
      r'Mapped file: \Device\HarddiskVolume5\HebrewBooks\books\index\a.idx'
      '\n'
      'Thread: other\n'
      'Stack (module+RVA):\n'
      '  search_engine.dll+0x7e2733\n',
    ).single;

    expect(block.isNativeCrash, isTrue);
    expect(
      block.signature.exceptionType,
      '0xc0000006 search_engine.dll+0x7e2733',
    );
    expect(block.signature.frames, ['search_engine.dll+0x7e2733']);
  });

  test('נתיב התקן מסתיר תיקיית פרופיל ושם משתמש קצר', () {
    final redactor = AppReportRedactor(
      environment: const {
        'USERNAME': 'JD',
        'USERPROFILE': r'D:\Profile Folders\Work.JD',
      },
    );
    const input =
        'In-page error: read 0x1f2a0000, status 0xc000009d\n'
        r'Mapped file: \Device\HarddiskVolume5\Users\JD\index\ספר.idx'
        '\n'
        r'Mapped file: \Device\HarddiskVolume11\Profile Folders\Work.JD\book.db'
        '\n'
        r'Mapped file: \Device\Mup\server\share\Users\DifferentName\book.db'
        '\n'
        r'Mapped file: \Device\HarddiskVolume11\HebrewBooks\book.db';
    const expected =
        'In-page error: read 0x1f2a0000, status 0xc000009d\n'
        r'Mapped file: \Device\HarddiskVolume5\%USERPROFILE%\index\ספר.idx'
        '\n'
        r'Mapped file: \Device\HarddiskVolume11\%USERPROFILE%\book.db'
        '\n'
        r'Mapped file: \Device\Mup\server\share\%USERPROFILE%\book.db'
        '\n'
        r'Mapped file: \Device\HarddiskVolume11\HebrewBooks\book.db';
    expect(redactor.redactText(input), expected);
    expect(redactor.redactText(expected), expected);
  });
}
