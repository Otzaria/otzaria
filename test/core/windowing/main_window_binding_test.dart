import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/main_window_binding.dart';
import 'package:window_manager/legacy.dart';

import '../../test_helpers/fake_native_window.dart';

/// בלי קישור, window_manager 0.7 מחפש "חלון נוכחי" בכל קריאה, ובעלייה המוסתרת
/// ב-Windows עלול להגיע לחלון אחר של התהליך. הקישור קובע את החלון של ה-runner.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(MainWindowBinding.debugReset);

  test('הידית של ה-runner נקשרת, וכל קריאה מגיעה לחלון שלה', () async {
    final window = FakeNativeWindow();
    final wrapped = <int>[];

    final handle = await MainWindowBinding.bind(
      handle: () async => 0x1234,
      wrap: (address) {
        wrapped.add(address);
        return window;
      },
    );
    await windowManager.show();

    expect(handle, 0x1234);
    expect(wrapped, [0x1234]);
    expect(MainWindowBinding.window, same(window));
    expect(MainWindowBinding.handle, 0x1234);
    expect(window.calls, contains('show'));
  });

  test('בלי ידית לא נקשר דבר ונשאר החיפוש של הספרייה', () async {
    var wrapped = false;

    final handle = await MainWindowBinding.bind(
      handle: () async => null,
      wrap: (_) {
        wrapped = true;
        return FakeNativeWindow();
      },
    );

    expect(handle, isNull);
    expect(wrapped, isFalse);
    expect(MainWindowBinding.window, isNull);
    expect(MainWindowBinding.handle, isNull);
  });

  test('כשהספרייה הנייטיבית אינה זמינה לא נקשר דבר', () async {
    final handle = await MainWindowBinding.bind(
      handle: () async => 0x1234,
      wrap: (_) => null,
    );

    expect(handle, isNull);
    expect(MainWindowBinding.window, isNull);
  });
}
