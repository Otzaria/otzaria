import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/search_engine_library.dart';

bool _isModuleLoaded(String path) {
  final getModuleHandle = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<
        IntPtr Function(Pointer<Utf16>),
        int Function(Pointer<Utf16>)
      >('GetModuleHandleW');
  final native = path.toNativeUtf16();
  try {
    return getModuleHandle(native) != 0;
  } finally {
    malloc.free(native);
  }
}

void main() {
  // בסביבת הבדיקות ה-DLL אינו ליד התוכנית: כשל בטעינה אינו עוצר את העלייה.
  test('ההמתנה לטעינה המוקדמת מסתיימת גם בלי ספרייה', () async {
    await SearchEngineLibrary.ensureLoaded();
  });

  test(
    'ה-DLL שנטען ב-isolate עזר נשאר טעון בתהליך אחרי שה-isolate יצא',
    () async {
      final temp = Directory.systemTemp.createTempSync('otzaria_preload_');
      addTearDown(() {
        try {
          temp.deleteSync(recursive: true);
        } on FileSystemException {
          // ה-DLL טעון עד סוף התהליך.
        }
      });
      final source =
          '${Platform.environment['SystemRoot']}'
          r'\System32\version.dll';
      final copy = File(source).copySync('${temp.path}\\preload_probe.dll');
      expect(_isModuleLoaded(copy.path), isFalse);

      await SearchEngineLibrary.preloadOnHelperIsolate(copy.path);

      expect(_isModuleLoaded(copy.path), isTrue);
    },
    skip: Platform.isWindows ? false : 'GetModuleHandleW קיים רק ב-Windows',
  );
}
