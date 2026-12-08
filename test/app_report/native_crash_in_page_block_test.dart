import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/repository/error_log_blocks.dart';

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
}
