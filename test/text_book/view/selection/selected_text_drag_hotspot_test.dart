import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:irondash_message_channel/irondash_message_channel.dart';
import 'package:super_native_extensions/src/native/context.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';

/// issue #7771: גרירה אמיתית דרך הווידג'ט, ובדיקת הבקשה שנשלחת למערכת
/// (startDrag בערוץ מדומה). Windows ממקם את הסמן בתמונה לפי
/// (position - rect.topLeft) * devicePixelRatio (win32/drag.rs), לכן זה
/// מה שנמדד כאן.
void main() {
  final mock = MockMessageChannelContext();
  setContextOverride(mock);
  Map<Object?, Object?>? request;

  setUp(() {
    request = null;
    mock.registerMockMethodCallHandler('DataProviderManager', (call) {
      if (call.method == 'registerDataProvider') return 1;
      return null;
    });
    mock.registerMockMethodCallHandler('DragManager', (call) {
      // כמו ב-Windows: התמונה המשולבת היא זו שמועברת ל-IDragSourceHelper.
      if (call.method == 'needsCombinedDragImage') return true;
      if (call.method == 'startDrag') {
        request = call.arguments as Map<Object?, Object?>;
        return 1;
      }
      return null;
    });
  });

  Future<void> dragOut(
    WidgetTester tester, {
    required String text,
    required TextDirection ambient,
    required double devicePixelRatio,
  }) async {
    tester.view.devicePixelRatio = devicePixelRatio;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.irondash.engine_context'),
      (_) async => 1,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.windows),
        home: Directionality(
          textDirection: ambient,
          child: Scaffold(
            body: SelectedTextDragRegion(
              selectedText: () => text,
              captureContent: (_) =>
                  () async => (
                    plainText: text,
                    htmlText: text,
                    fontFamily: '',
                    fontSize: 16.0,
                  ),
              child: DragPreservingSelectionArea(child: Text(text)),
            ),
          ),
        ),
      ),
    );
    tester
        .state<SelectionAreaState>(find.bySubtype<SelectionArea>())
        .selectableRegion
        .selectAll();
    await tester.pump();
    final at = tester.getCenter(find.text(text));
    final gesture = await tester.startGesture(
      at,
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    // המרת התמונה רצה מחוץ לשעון המדומה של הבדיקה.
    await tester.runAsync(() async {
      for (var i = 0; i < 20 && request == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await tester.pump();
    expect(request, isNotNull, reason: 'startDrag was not sent');
    await mock.invokeMethod('DragManager', 'dragSessionDidEnd', {
      'sessionId': 1,
      'dropOperation': 'userCancelled',
    });
    await mock.invokeMethod('DragManager', 'releaseDataProvider', 1);
    await gesture.up();
    await tester.pump();
  }

  ({Offset hotspot, Size size, double pixelRatio, int pixelWidth})
  sentToSystem() {
    final position = request!['position']! as Map<Object?, Object?>;
    final image = request!['combinedDragImage']! as Map<Object?, Object?>;
    final rect = image['rect']! as Map<Object?, Object?>;
    final data = image['imageData']! as Map<Object?, Object?>;
    return (
      hotspot: Offset(
        (position['x']! as double) - (rect['x']! as double),
        (position['y']! as double) - (rect['y']! as double),
      ),
      size: Size(rect['width']! as double, rect['height']! as double),
      pixelRatio: (data['devicePixelRatio']! as num).toDouble(),
      pixelWidth: data['width']! as int,
    );
  }

  const ratios = [1.0, 1.25, 1.5, 2.0];
  final cases = [
    // הבדיקה של המתחזק: "drag text", בדף עברי ובדף אנגלי.
    (text: 'drag text', ambient: TextDirection.rtl, ltrText: true),
    (text: 'drag text', ambient: TextDirection.ltr, ltrText: true),
    (text: 'בראשית ברא', ambient: TextDirection.rtl, ltrText: false),
    (text: 'בראשית ברא', ambient: TextDirection.ltr, ltrText: false),
  ];

  for (final c in cases) {
    for (final ratio in ratios) {
      testWidgets(
        'cursor at the start of the first glyph: "${c.text}" '
        '(${c.ambient.name} page) at ${ratio}x',
        (tester) async {
          await dragOut(
            tester,
            text: c.text,
            ambient: c.ambient,
            devicePixelRatio: ratio,
          );
          final sent = sentToSystem();
          // תחילת הגליף הראשון: בקצה השמאלי בטקסט LTR (ב-dev: x=12),
          // בקצה הימני בטקסט עברי. לא יותר מ-12 נקודות מהקצה.
          final fromStartEdge = c.ltrText
              ? sent.hotspot.dx
              : sent.size.width - sent.hotspot.dx;
          expect(fromStartEdge, inInclusiveRange(0, 12), reason: '$sent');
          expect(
            sent.hotspot.dy,
            inInclusiveRange(0, sent.size.height / 2 + 1),
          );
          // התמונה בפיקסלים של המסך, והסמן נשאר בתוכה גם אחרי ההכפלה ב-DPR.
          expect(sent.pixelRatio, ratio);
          expect(sent.pixelWidth, (sent.size.width * ratio).ceil());
          expect(sent.hotspot.dx * ratio, lessThanOrEqualTo(sent.pixelWidth));
        },
      );
    }
  }

  test('direction comes from the first strong character', () {
    TextDirection of(String text, TextDirection page) =>
        selectedTextDragDirection(text, fallback: page);
    expect(of('drag text', TextDirection.rtl), TextDirection.ltr);
    expect(of('(א) אחרונים', TextDirection.ltr), TextDirection.rtl);
    expect(of('12. Genesis בראשית', TextDirection.rtl), TextDirection.ltr);
    expect(of('🙂 בראשית', TextDirection.ltr), TextDirection.rtl);
    expect(of('١٢ English', TextDirection.rtl), TextDirection.ltr);
    expect(of('🙂 ١٢', TextDirection.rtl), TextDirection.rtl);
    expect(of('12, 13', TextDirection.rtl), TextDirection.rtl);
    expect(of('12, 13', TextDirection.ltr), TextDirection.ltr);
  });

  test('the recorded picture is disposed after rasterization', () async {
    final created = <ui.Picture>[];
    final disposed = <ui.Picture>[];
    ui.Picture.onCreate = created.add;
    ui.Picture.onDispose = disposed.add;
    addTearDown(() {
      ui.Picture.onCreate = null;
      ui.Picture.onDispose = null;
    });
    final preview = await buildSelectedTextDragPreview(
      text: 'בראשית ברא',
      style: const TextStyle(fontSize: 16),
      selectionColor: const Color(0x663F51B5),
      backgroundColor: const Color(0xD9FFFFFF),
      devicePixelRatio: 1.25,
      textDirection: TextDirection.rtl,
    );
    addTearDown(preview.image.dispose);
    expect(created, hasLength(1));
    expect(disposed, created);
  });
}
