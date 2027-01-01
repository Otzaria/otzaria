import 'dart:async';
import 'dart:ui' show ViewFocusDirection, ViewFocusEvent, ViewFocusState;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/windows_system_caret.dart';

// סמן המערכת של Windows צריך ללכת אחרי הסמן של שדה הכתיבה שבפוקוס, כדי
// שהזכוכית המגדלת ("עקוב אחרי סמן הטקסט") תדע איפה המשתמש כותב. המנוע
// מזיז אותו רק בזמן IME, ולכן ה-Dart מוסר את המקום ל-runner.
void main() {
  const channel = MethodChannel('otzaria/system_caret');
  late List<MethodCall> calls;
  late WindowsSystemCaret caret;

  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return true;
        });
    caret = WindowsSystemCaret(channel: channel, isSupported: true)..install();
  });

  tearDown(() {
    caret.uninstall();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> pumpFields(
    WidgetTester tester, {
    bool readOnly = false,
    TextDirection direction = TextDirection.ltr,
    TextEditingController? controller,
    ScrollController? scroll,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: direction,
          child: Scaffold(
            body: ListView(
              controller: scroll,
              children: [
                const SizedBox(height: 120),
                TextField(
                  key: const Key('field'),
                  controller: controller,
                  readOnly: readOnly,
                  maxLines: null,
                ),
                ElevatedButton(
                  key: const Key('button'),
                  onPressed: () {},
                  child: const Text('x'),
                ),
                const SizedBox(height: 2000),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// המקום שהמשתמש רואה, בפיקסלים פיזיים ביחס ל-view.
  Map<String, int> expectedCaret(WidgetTester tester) {
    final state = tester.state<EditableTextState>(find.byType(EditableText));
    final RenderEditable editable = state.renderEditable;
    final rect = editable.getLocalRectForCaret(
      state.textEditingValue.selection.extent,
    );
    final topLeft = editable.localToGlobal(rect.topLeft);
    final bottom = editable.localToGlobal(rect.bottomLeft).dy;
    final ratio = tester.view.devicePixelRatio;
    return {
      'x': (topLeft.dx * ratio).round(),
      'y': (topLeft.dy * ratio).round(),
      'height': ((bottom - topLeft.dy) * ratio).round(),
    };
  }

  List<MethodCall> sets() => calls.where((c) => c.method == 'set').toList();

  testWidgets('focusing a field moves the system caret to the Dart caret', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.5;
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpFields(tester);
    expect(calls, isEmpty);

    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    await tester.pump();

    expect(sets(), isNotEmpty);
    expect(sets().last.arguments, expectedCaret(tester));
    final args = sets().last.arguments as Map;
    expect(args['y'], greaterThanOrEqualTo((120 * 1.5).round()));
    expect(args['height'], greaterThan(1));
  });

  testWidgets('typing moves it, idle frames send nothing', (tester) async {
    await pumpFields(tester);
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    final before = sets().last.arguments as Map;

    await tester.enterText(find.byKey(const Key('field')), 'abc def');
    await tester.pump();
    final after = sets().last.arguments as Map;
    expect(after['x'], greaterThan(before['x'] as int));
    expect(after, expectedCaret(tester));

    final count = calls.length;
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 600)); // הבהוב הסמן
    }
    expect(calls.length, count, reason: 'only changes are sent');
  });

  testWidgets('a new line moves it down', (tester) async {
    final controller = TextEditingController(text: 'first');
    addTearDown(controller.dispose);
    await pumpFields(tester, controller: controller);
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    final before = sets().last.arguments as Map;

    controller.value = const TextEditingValue(
      text: 'first\nsecond',
      selection: TextSelection.collapsed(offset: 12),
    );
    await tester.pump();
    final after = sets().last.arguments as Map;
    expect(after['y'], greaterThan(before['y'] as int));
    expect(after, expectedCaret(tester));
  });

  testWidgets('RTL: the caret moves to the left while typing', (tester) async {
    await pumpFields(tester, direction: TextDirection.rtl);
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    final before = sets().last.arguments as Map;

    await tester.enterText(find.byKey(const Key('field')), 'שלום עולם');
    await tester.pump();
    final after = sets().last.arguments as Map;
    expect(after['x'], lessThan(before['x'] as int));
    expect(after, expectedCaret(tester));
  });

  testWidgets('scrolling the page moves it with the field', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await pumpFields(tester, scroll: scroll);
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    final before = sets().last.arguments as Map;

    scroll.jumpTo(50);
    await tester.pump();
    final after = sets().last.arguments as Map;
    expect(after['y'], lessThan(before['y'] as int));
    expect(after, expectedCaret(tester));
  });

  testWidgets('leaving the field parks the caret once', (tester) async {
    await pumpFields(tester);
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    expect(sets(), isNotEmpty);

    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(calls.where((c) => c.method == 'park'), hasLength(1));
    expect(calls.last.method, 'park');
    expect(caret.lastSent, isNull);
  });

  testWidgets('coming back to the window sends the same place again', (
    tester,
  ) async {
    await pumpFields(tester);
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    final count = sets().length;
    final last = sets().last.arguments;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(sets(), hasLength(count));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(sets(), hasLength(count + 1));
    expect(sets().last.arguments, last);
  });

  testWidgets('a rejected set is only retried on view focus', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return sets().length > 1;
        });
    await pumpFields(tester);
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    expect(sets(), hasLength(1));
    expect(caret.lastSent, isNull);

    await tester.pump(const Duration(milliseconds: 600));
    expect(sets(), hasLength(1));

    caret.didChangeViewFocus(
      ViewFocusEvent(
        viewId: tester.view.viewId + 1,
        state: ViewFocusState.focused,
        direction: ViewFocusDirection.undefined,
      ),
    );
    await tester.pump();
    expect(sets(), hasLength(1));

    caret.didChangeViewFocus(
      ViewFocusEvent(
        viewId: tester.view.viewId,
        state: ViewFocusState.focused,
        direction: ViewFocusDirection.undefined,
      ),
    );
    await tester.pump();
    expect(sets(), hasLength(2));
    expect(sets().last.arguments, sets().first.arguments);
    expect(caret.lastSent, isNotNull);
  });

  testWidgets('an old reply cannot replace a newer acknowledgement', (
    tester,
  ) async {
    final firstReply = Completer<bool>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (sets().length == 1) return firstReply.future;
          return true;
        });
    await pumpFields(tester);
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    expect(sets(), hasLength(1));

    await tester.enterText(find.byKey(const Key('field')), 'abc');
    await tester.pump();
    expect(sets(), hasLength(2));
    final latest = caret.lastSent;
    expect(latest, isNotNull);

    firstReply.complete(false);
    await tester.pump();
    expect(caret.lastSent, latest);
    expect(sets(), hasLength(2));
  });

  testWidgets('the place is sent after the composing rect of the same frame', (
    tester,
  ) async {
    // המנוע מזיז את סמן המערכת לפי TextInput.setMarkedTextRect כשה-IME context
    // פעיל. אם ההודעה שלנו נשלחת לפניה באותו פריים, המנוע דורס אותה.
    final order = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      order.add(call.method);
      return true;
    });
    messenger.setMockMethodCallHandler(SystemChannels.textInput, (call) async {
      if (call.method == 'TextInput.setMarkedTextRect') order.add('marked');
      return null;
    });
    addTearDown(() => tester.testTextInput.register());

    await pumpFields(tester);
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    order.clear();
    // עברית בשדה LTR: המלבן של היסט 0 זז, ולכן setMarkedTextRect נשלח שוב.
    final state = tester.state<EditableTextState>(find.byType(EditableText));
    state.updateEditingValue(
      const TextEditingValue(
        text: 'שלום',
        selection: TextSelection.collapsed(offset: 4),
      ),
    );
    await tester.pump();
    expect(order, contains('marked'));
    expect(order, contains('set'));
    expect(order.lastIndexOf('set'), greaterThan(order.lastIndexOf('marked')));
  });

  testWidgets('resizing a field restores an unchanged caret after the engine', (
    tester,
  ) async {
    final order = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      order.add(call.method);
      return true;
    });
    messenger.setMockMethodCallHandler(SystemChannels.textInput, (call) async {
      if (call.method == 'TextInput.setEditableSizeAndTransform') {
        order.add('geometry');
      }
      return null;
    });
    addTearDown(() => tester.testTextInput.register());
    addTearDown(tester.view.resetPhysicalSize);

    await pumpFields(tester);
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    final position = sets().last.arguments;
    order.clear();

    final size = tester.view.physicalSize;
    tester.view.physicalSize = Size(size.width + 100, size.height);
    await tester.pump();
    expect(expectedCaret(tester), position);
    expect(order, ['geometry', 'set']);
  });

  testWidgets('IME composition: wait for the commit, then send', (
    tester,
  ) async {
    // בזמן הרכבה ה-runner לא מזיז את הסמן (המנוע ממקם אותו לחלון המועמדים),
    // ובסיומה המנוע הורס אותו. לכן המקום נשלח רק אחרי ה-commit, גם כשהסמן
    // של Dart לא זז בין הטקסט המורכב לטקסט הסופי.
    await pumpFields(tester);
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    final count = sets().length;
    final state = tester.state<EditableTextState>(find.byType(EditableText));

    state.updateEditingValue(
      const TextEditingValue(
        text: 'ni',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2),
      ),
    );
    await tester.pump();
    state.updateEditingValue(
      const TextEditingValue(
        text: '你好',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2),
      ),
    );
    await tester.pump();
    expect(sets(), hasLength(count), reason: 'nothing while composing');

    state.updateEditingValue(
      const TextEditingValue(
        text: '你好',
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    await tester.pump();
    expect(sets(), hasLength(count + 1), reason: 'sent after the commit');
    expect(sets().last.arguments, expectedCaret(tester));

    final committedCaret = sets().last.arguments;
    state.updateEditingValue(
      const TextEditingValue(
        text: '你好shi',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 2, end: 5),
      ),
    );
    await tester.pump();
    expect(sets(), hasLength(count + 1), reason: 'nothing while composing');

    // Cancelling the second composition restores the previous Dart caret.
    // Windows has still destroyed its own caret and needs the same position.
    state.updateEditingValue(
      const TextEditingValue(
        text: '你好',
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    await tester.pump();
    expect(expectedCaret(tester), committedCaret);
    expect(
      sets(),
      hasLength(count + 2),
      reason: 'resent after cancellation',
    );
    expect(sets().last.arguments, committedCaret);
    await tester.pump(const Duration(milliseconds: 600));
    expect(sets(), hasLength(count + 2), reason: 'resent only once');
  });

  testWidgets('a read-only field sends nothing', (tester) async {
    await pumpFields(tester, readOnly: true);
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(calls, isEmpty);
  });

  testWidgets('a field in a dialog is followed too', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) =>
                  const AlertDialog(content: TextField(autofocus: true)),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(sets(), isNotEmpty);
    expect(sets().last.arguments, expectedCaret(tester));
  });

  testWidgets('not on Windows: nothing is sent', (tester) async {
    caret.uninstall();
    final other = WindowsSystemCaret(channel: channel, isSupported: false)
      ..install();
    addTearDown(other.uninstall);
    await pumpFields(tester);
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('field')), 'abc');
    await tester.pump();
    expect(calls, isEmpty);
  });
}
