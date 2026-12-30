import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/windows_touch_keyboard.dart';

// #6563: מקלדת המגע של Windows צריכה לעלות בנגיעה מפורשת בשדה כתיבה —
// לא בפוקוס אוטומטי, וכן בנגיעה חוזרת בשדה שכבר בפוקוס.
void main() {
  const channel = MethodChannel('otzaria/touch_keyboard');
  late List<String> calls;
  late WindowsTouchKeyboard keyboard;

  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          return true;
        });
    keyboard = WindowsTouchKeyboard(channel: channel, isSupported: true)
      ..install();
  });

  tearDown(() {
    keyboard.uninstall();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> pumpFields(
    WidgetTester tester, {
    bool autofocus = false,
    bool readOnly = false,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              TextField(
                key: const Key('field'),
                autofocus: autofocus,
                readOnly: readOnly,
              ),
              const SizedBox(height: 200, key: Key('blank')),
              ElevatedButton(
                key: const Key('button'),
                onPressed: () {},
                child: const Text('x'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('נגיעת אצבע בשדה פותחת את מקלדת המגע', (tester) async {
    await pumpFields(tester);
    await tester.tap(
      find.byKey(const Key('field')),
      kind: PointerDeviceKind.touch,
    );
    await settle(tester);
    expect(calls, ['show']);
  });

  testWidgets('נגיעת עט בשדה פותחת את מקלדת המגע', (tester) async {
    await pumpFields(tester);
    await tester.tap(
      find.byKey(const Key('field')),
      kind: PointerDeviceKind.stylus,
    );
    await settle(tester);
    expect(calls, ['show']);
  });

  testWidgets('לחיצת עכבר לא פותחת את מקלדת המגע', (tester) async {
    await pumpFields(tester);
    await tester.tap(
      find.byKey(const Key('field')),
      kind: PointerDeviceKind.mouse,
    );
    await settle(tester);
    expect(calls, isEmpty);
  });

  testWidgets('פוקוס אוטומטי לא פותח את מקלדת המגע', (tester) async {
    await pumpFields(tester, autofocus: true);
    await settle(tester);
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorStateOfType<EditableTextState>(),
      isNotNull,
    );
    expect(calls, isEmpty);
  });

  testWidgets('נגיעה חוזרת בשדה שכבר בפוקוס פותחת שוב', (tester) async {
    await pumpFields(tester, autofocus: true);
    await settle(tester);
    await tester.tap(
      find.byKey(const Key('field')),
      kind: PointerDeviceKind.touch,
    );
    await settle(tester);
    await tester.tap(
      find.byKey(const Key('field')),
      kind: PointerDeviceKind.touch,
    );
    await settle(tester);
    expect(calls, ['show', 'show']);
  });

  testWidgets('שדה לקריאה בלבד לא פותח את מקלדת המגע', (tester) async {
    await pumpFields(tester, readOnly: true);
    await tester.tap(
      find.byKey(const Key('field')),
      kind: PointerDeviceKind.touch,
    );
    await settle(tester);
    expect(calls, isEmpty);
  });

  testWidgets('גרירה שמתחילה בשדה לא פותחת את מקלדת המגע', (tester) async {
    await pumpFields(tester);
    await tester.drag(
      find.byKey(const Key('field')),
      const Offset(0, 60),
      kind: PointerDeviceKind.touch,
    );
    await settle(tester);
    expect(calls, isEmpty);
  });

  testWidgets('גרירה שחוזרת לנקודת ההתחלה לא פותחת', (tester) async {
    await pumpFields(tester, autofocus: true);
    await settle(tester);
    final field = tester.getCenter(find.byKey(const Key('field')));
    final gesture = await tester.startGesture(field);
    await gesture.moveBy(const Offset(0, 60));
    await gesture.moveTo(field);
    await gesture.up();
    await settle(tester);
    expect(calls, isEmpty);
  });

  testWidgets('נגיעה מחוץ לשדות לא פותחת', (tester) async {
    await pumpFields(tester);
    await tester.tap(
      find.byKey(const Key('button')),
      kind: PointerDeviceKind.touch,
    );
    await settle(tester);
    expect(calls, isEmpty);
  });

  testWidgets('כשהפוקוס עוזב את השדה המקלדת נסגרת', (tester) async {
    await pumpFields(tester);
    await tester.tap(
      find.byKey(const Key('field')),
      kind: PointerDeviceKind.touch,
    );
    await settle(tester);
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(tester);
    expect(calls, ['show', 'hide']);
  });

  testWidgets('בלי Windows השירות לא מאזין', (tester) async {
    keyboard.uninstall();
    keyboard = WindowsTouchKeyboard(channel: channel, isSupported: false)
      ..install();
    await pumpFields(tester);
    await tester.tap(
      find.byKey(const Key('field')),
      kind: PointerDeviceKind.touch,
    );
    await settle(tester);
    expect(calls, isEmpty);
  });
}
