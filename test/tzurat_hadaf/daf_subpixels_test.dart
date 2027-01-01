// הקריאה האמיתית של הגדרת ClearType, וכשל בטעינת ה-shader.
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tzurat_hadaf/view/daf_subpixels.dart';

/// הערכים ישירות מ-user32, לפי המספרים בתיעוד של SystemParametersInfo.
int _system(int action) => using((arena) {
  final value = arena<Uint32>();
  final read = DynamicLibrary.open('user32.dll')
      .lookupFunction<
        Int32 Function(Uint32, Uint32, Pointer<Uint32>, Uint32),
        int Function(int, int, Pointer<Uint32>, int)
      >('SystemParametersInfoW');
  expect(read(action, 0, value, 0), isNot(0));
  return value.value;
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'ClearType is read from Windows, and gray is used without a shader',
    () async {
      DafSubpixels.debugRead = null;
      final isOn = _system(0x4A) == 1 && _system(0x200A) == 2;
      final isBgr = isOn && _system(0x2012) == 0;
      // ignore: avoid_print
      print('ClearType: ${isOn ? (isBgr ? 'BGR' : 'RGB') : 'off'}');

      final first = await DafSubpixels.read();
      expect(first != null, isOn);
      expect(first?.bgr, isOn ? isBgr : null);
      // אחרי הטעינה הראשונה התשובה מיידית.
      final second = DafSubpixels.read();
      expect(second, isNot(isA<Future<DafSubpixels?>>()));
      expect(second, first);

      await DafSubpixels.debugLoad('shaders/missing.frag');
      expect(DafSubpixels.read(), isNull);
    },
    skip: !Platform.isWindows,
  );
}
