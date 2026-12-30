import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:zstandard_native/zstandard_native_bindings.dart';

/// מוגדר ב-CI: libzstd או המילון האמיתי שחסרים מכשילים את הבדיקות במקום לדלג.
bool get codecTestsRequired =>
    Platform.environment['OTZARIA_REQUIRE_CODEC_TESTS'] == '1';

/// libzstd לבדיקות: `OTZARIA_ZSTD_LIB`, ה-DLL של בניית Windows, או libzstd
/// של המערכת (ה-API זהה ל-bindings). null — אין, והבדיקה מדלגת (ב-CI נכשלת).
DynamicLibrary? openZstdForTests() {
  final path = zstdLibraryPathForTests();
  return path == null ? null : DynamicLibrary.open(path);
}

/// הנתיב ש-[openZstdForTests] פותח, למי שטוען את libzstd ב-isolate אחר.
String? zstdLibraryPathForTests() {
  final candidates = [
    ?Platform.environment['OTZARIA_ZSTD_LIB'],
    'build/windows/x64/runner/Release/zstandard_windows.dll',
    'build/windows/x64/runner/Debug/zstandard_windows.dll',
    'libzstd.so.1',
    'libzstd.so',
    '/opt/homebrew/lib/libzstd.dylib',
    '/usr/local/lib/libzstd.dylib',
  ];
  final errors = <String>[];
  for (final candidate in candidates) {
    try {
      DynamicLibrary.open(candidate);
      return candidate;
    } catch (error) {
      errors.add('$candidate: $error');
    }
  }
  if (codecTestsRequired) {
    throw StateError(
      'OTZARIA_REQUIRE_CODEC_TESTS=1 אבל libzstd לא נטען:\n${errors.join('\n')}',
    );
  }
  return null;
}

/// מילון line_content האמיתי של SeforimLibrary (2MB, לא ברפו): מ-
/// `OTZARIA_LINE_CONTENT_DICT` או `build/test_fixtures/line_content.zdict`, שה-CI מוריד.
Uint8List? realLineContentDictionary() {
  final path =
      Platform.environment['OTZARIA_LINE_CONTENT_DICT'] ??
      'build/test_fixtures/line_content.zdict';
  final file = File(path);
  if (file.existsSync()) return file.readAsBytesSync();
  if (codecTestsRequired) {
    throw StateError(
      'OTZARIA_REQUIRE_CODEC_TESTS=1 אבל המילון חסר ב-$path',
    );
  }
  return null;
}

/// מסגרת zstd אחת של [text] עם [dictionary], כמו שלב הדחיסה ב-SeforimLibrary.
Uint8List compressWithDictionary(
  DynamicLibrary lib,
  Uint8List text,
  Uint8List dictionary,
) {
  final zstd = ZstandardNativeBindings(lib);
  final ctx = zstd.ZSTD_createCCtx();
  final bound = zstd.ZSTD_compressBound(text.length);
  final src = malloc<Uint8>(text.length + 1);
  final dict = malloc<Uint8>(dictionary.length);
  final dst = malloc<Uint8>(bound);
  try {
    src.asTypedList(text.length).setAll(0, text);
    dict.asTypedList(dictionary.length).setAll(0, dictionary);
    final written = zstd.ZSTD_compress_usingDict(
      ctx,
      dst.cast(),
      bound,
      src.cast(),
      text.length,
      dict.cast(),
      dictionary.length,
      3,
    );
    if (zstd.ZSTD_isError(written) != 0) throw StateError('compress failed');
    return Uint8List.fromList(dst.asTypedList(written));
  } finally {
    zstd.ZSTD_freeCCtx(ctx);
    malloc
      ..free(src)
      ..free(dict)
      ..free(dst);
  }
}
