// מפעילים את הסשן ישירות, במקום דרך MouseTracker שמריץ אותו ב-FakeAsync.
// ignore_for_file: invalid_use_of_protected_member
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/misc/app_cursors.dart';

import '../../test_helpers/second_test_view.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.mouseCursor,
      (call) async {
        calls.add(call);
        return call.method == 'createCustomCursor/windows'
            ? (call.arguments as Map)['name']
            : null;
      },
    );
  });

  tearDown(() {
    binding.platformDispatcher.views.first.resetDevicePixelRatio();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.mouseCursor,
      null,
    );
  });

  List<MethodCall> named(String method) =>
      calls.where((c) => c.method == method).toList();

  // הסמנים המותאמים נבנים רק ב-Windows; כך הבדיקות רצות בכל מערכת.
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  test('falls back to the system hand before the cursor is created', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await AppCursors.grab.createSession(0).activate();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
    expect(calls.single.method, 'activateSystemCursor');
    expect((calls.single.arguments as Map)['kind'], 'click');
  });

  testWidgets(
    'creates the open and the closed hand at the view DPR (issue #7146)',
    (tester) async {
      tester.view.devicePixelRatio = 1.5;
      await tester.runAsync(AppCursors.ensureInitialized);

      final creates = [
        for (final c in named('createCustomCursor/windows')) c.arguments as Map,
      ];
      expect(creates, hasLength(2));
      for (final args in creates) {
        expect(args['width'], 27);
        expect(args['height'], 27);
        expect(args['hotX'], 13.5);
        expect((args['buffer'] as Uint8List).length, 27 * 27 * 4);
      }
      final [hand, fist] = creates;
      expect(fist['name'], isNot(hand['name']));
      expect(fist['buffer'], isNot(hand['buffer']));
      final fistPixels = fist['buffer'] as Uint8List;
      expect([
        for (var i = 3; i < fistPixels.length; i += 4) fistPixels[i],
      ], contains(255));

      // ב-Windows "יד סגורה" שונה מ"יד פתוחה", כדי ש-MouseTracker יחליף סשן.
      expect(AppCursors.grabbing, isNot(AppCursors.grab));
      calls.clear();
      await tester.runAsync(
        () => AppCursors.grabbing.createSession(0).activate(),
      );
      await tester.runAsync(() => AppCursors.grab.createSession(0).activate());
      expect(
        [
          for (final c in named('setCustomCursor/windows'))
            (c.arguments as Map)['name'],
        ],
        [fist['name'], hand['name']],
      );
      expect(named('createCustomCursor/windows'), isEmpty);
    },
    variant: windows,
  );

  testWidgets(
    'a closed hand that fails to build falls back to the system hand',
    (tester) async {
      tester.view.devicePixelRatio = 4;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.mouseCursor,
        (call) async {
          calls.add(call);
          if (call.method == 'createCustomCursor/windows') {
            throw PlatformException(code: 'error');
          }
          return null;
        },
      );
      await tester.runAsync(
        () => AppCursors.grabbing.createSession(0).activate(),
      );
      final activate = named('activateSystemCursor').single;
      expect((activate.arguments as Map)['kind'], 'click');
      expect(named('setCustomCursor/windows'), isEmpty);
    },
    variant: windows,
  );

  testWidgets('creates another cursor lazily after a DPR change', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2;
    await tester.runAsync(() => AppCursors.grab.createSession(0).activate());

    final args = named('createCustomCursor/windows').single.arguments as Map;
    expect(args['width'], 36);
    expect(
      (named('setCustomCursor/windows').single.arguments as Map)['name'],
      args['name'],
    );

    calls.clear();
    await tester.runAsync(() => AppCursors.grab.createSession(0).activate());
    expect(named('createCustomCursor/windows'), isEmpty);
  }, variant: windows);

  testWidgets('a session replaced before creation finishes stays silent', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 3;
    await tester.runAsync(() {
      final session = AppCursors.grab.createSession(0);
      final activation = session.activate();
      session.dispose();
      return activation;
    });
    expect(named('setCustomCursor/windows'), isEmpty);
  }, variant: windows);

  testWidgets('each view gets a hand built for its own DPR', (tester) async {
    await tester.runAsync(AppCursors.ensureInitialized);
    tester.view.devicePixelRatio = 1.25;
    final second = SecondTestView(tester.view)..devicePixelRatio = 2.5;
    late BuildContext first;
    late BuildContext other;
    await tester.pumpWidget(
      wrapWithView: false,
      ViewCollection(
        views: [
          View(
            view: tester.view,
            child: Builder(
              builder: (c) {
                first = c;
                return const SizedBox();
              },
            ),
          ),
          View(
            view: second,
            child: Builder(
              builder: (c) {
                other = c;
                return const SizedBox();
              },
            ),
          ),
        ],
      ),
    );
    expect(AppCursors.grabOf(first), isNot(AppCursors.grabbingOf(first)));
    expect(AppCursors.grabbingOf(first), AppCursors.grabbingOf(first));
    expect(AppCursors.grabOf(first), isNot(AppCursors.grabOf(other)));

    calls.clear();
    await tester.runAsync(
      () => AppCursors.grabOf(other).createSession(0).activate(),
    );
    final args = named('createCustomCursor/windows').single.arguments as Map;
    expect(args['width'], 45);

    calls.clear();
    await tester.runAsync(
      () => AppCursors.grabOf(first).createSession(0).activate(),
    );
    expect(
      (named('createCustomCursor/windows').single.arguments as Map)['width'],
      23,
    );

    // ה-DPR נקרא בהפעלה, כמו קודם: מעבר מסך בלי build חדש.
    final cursor = AppCursors.grabOf(other);
    second.devicePixelRatio = 2.75;
    calls.clear();
    await tester.runAsync(() => cursor.createSession(0).activate());
    expect(
      (named('createCustomCursor/windows').single.arguments as Map)['width'],
      50,
    );
  }, variant: windows);
}
