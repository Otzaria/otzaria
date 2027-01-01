import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/pdf_book/utils/trackpad_pan_recognizer.dart';

/// בודק את חלוקת המחוות בין נעילת הציר, הזום ומעבר הכרטיסיות.
void main() {
  late List<Offset> panDeltas;
  late int panEnds;
  late List<Offset> panEndVelocities;
  late int scaleUpdates;
  late int tabSwipeUpdates;
  late List<PointerEvent> forwardedEvents;

  Widget buildHarness({
    bool canPanHorizontally = true,
    bool forwardScaling = false,
  }) {
    panDeltas = [];
    panEnds = 0;
    panEndVelocities = [];
    scaleUpdates = 0;
    tabSwipeUpdates = 0;
    forwardedEvents = [];
    return Directionality(
      textDirection: TextDirection.rtl,
      // מדמה את מזהה ההחלקה בין כרטיסיות שעוטף את כל הכרטיסיות.
      child: RawGestureDetector(
        gestures: {
          HorizontalDragGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<
                HorizontalDragGestureRecognizer
              >(
                () => HorizontalDragGestureRecognizer(
                  supportedDevices: const {PointerDeviceKind.trackpad},
                ),
                (recognizer) => recognizer.onUpdate = (_) => tabSwipeUpdates++,
              ),
        },
        child: Stack(
          children: [
            // מדמה את ה-InteractiveViewer של pdfrx שמתחת לשכבת ה-overlay.
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onScaleUpdate: (_) => scaleUpdates++,
              child: const SizedBox.expand(),
            ),
            Positioned.fill(
              child: RawGestureDetector(
                behavior: HitTestBehavior.translucent,
                gestures: {
                  TrackpadPanRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                        TrackpadPanRecognizer
                      >(
                        () => TrackpadPanRecognizer(
                          onPanDelta: (delta, position) => panDeltas.add(delta),
                          onPanEnd: (velocity) {
                            panEnds++;
                            panEndVelocities.add(velocity);
                          },
                          canPanHorizontally: () => canPanHorizontally,
                          onPanZoomEvent: forwardScaling
                              ? forwardedEvents.add
                              : null,
                        ),
                        (recognizer) {},
                      ),
                },
                child: const SizedBox.expand(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> horizontalSwipe(WidgetTester tester) async {
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    const center = Offset(400, 300);
    await gesture.panZoomStart(center);
    for (var dx = 8.0; dx <= 80; dx += 8) {
      await gesture.panZoomUpdate(center, pan: Offset(dx, 1));
    }
    await gesture.panZoomEnd();
    await tester.pump();
  }

  testWidgets('בלי גלילה לרוחב, מחווה אופקית עוברת למעבר בין כרטיסיות', (
    tester,
  ) async {
    await tester.pumpWidget(buildHarness(canPanHorizontally: false));
    await horizontalSwipe(tester);

    expect(panDeltas, isEmpty);
    expect(tabSwipeUpdates, greaterThan(0));
  });

  testWidgets('כשיש גלילה לרוחב, מחווה אופקית מזיזה את הדף', (tester) async {
    await tester.pumpWidget(buildHarness());
    await horizontalSwipe(tester);

    expect(panDeltas, isNotEmpty);
    expect(tabSwipeUpdates, 0);
  });

  testWidgets('גלילה אלכסונית קלה אינה נדחית למעבר כרטיסיות (#3048)', (
    tester,
  ) async {
    await tester.pumpWidget(buildHarness(canPanHorizontally: false));

    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    const center = Offset(400, 300);
    await gesture.panZoomStart(center);
    // יחס |dx|/|dy| = 1.25 (בעבר נדחה מעל 1.0, כעת נשאר ב-PDF מתחת ל-1.5).
    for (var i = 1; i <= 8; i++) {
      await gesture.panZoomUpdate(center, pan: Offset(5.0 * i, 4.0 * i));
    }
    await gesture.panZoomEnd();
    await tester.pump();

    expect(panDeltas, isNotEmpty);
    expect(tabSwipeUpdates, 0);
  });

  testWidgets('רעש אופקי התחלתי קצר שאחריו גלילה אנכית נשאר ב-PDF (#3048)', (
    tester,
  ) async {
    await tester.pumpWidget(buildHarness(canPanHorizontally: false));

    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    const center = Offset(400, 300);
    await gesture.panZoomStart(center);
    await gesture.panZoomUpdate(center, pan: const Offset(7, 1));
    await gesture.panZoomUpdate(center, pan: const Offset(7, 14));
    await gesture.panZoomUpdate(center, pan: const Offset(7, 30));
    await gesture.panZoomEnd();
    await tester.pump();

    expect(panDeltas, const [Offset(7, 14), Offset(0, 16)]);
    expect(tabSwipeUpdates, 0);
  });

  group('מהירות הרמה במחוות קצרות (#6985)', () {
    /// מחווה שבה [pans] הם סכומי ה-pan המצטברים בזמני [atMs], והסיום ב-[endMs].
    Future<void> flick(
      WidgetTester tester, {
      required List<double> pans,
      List<double>? horizontalPans,
      required List<int> atMs,
      required int endMs,
    }) async {
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      const center = Offset(400, 300);
      await gesture.panZoomStart(center, timeStamp: Duration.zero);
      for (var i = 0; i < pans.length; i++) {
        await gesture.panZoomUpdate(
          center,
          pan: Offset(horizontalPans?[i] ?? 0, pans[i]),
          timeStamp: Duration(milliseconds: atMs[i]),
        );
      }
      await gesture.panZoomEnd(timeStamp: Duration(milliseconds: endMs));
      await tester.pump();
    }

    // המחוות מדוח המדווח ב-#6985: 1 עד 3 עדכונים, 112 עד 196 מילישניות.
    testWidgets('שני עדכונים (-2,-126 ב-129ms) מדווחים מהירות הרמה', (
      tester,
    ) async {
      await tester.pumpWidget(buildHarness());
      await flick(tester, pans: [-2, -128], atMs: [40, 90], endMs: 129);

      expect(panEndVelocities, hasLength(1));
      expect(panEndVelocities.single.dy, lessThan(-500));
    });

    testWidgets('עדכון אחד מהיר מדווח מהירות הרמה', (tester) async {
      await tester.pumpWidget(buildHarness());
      await flick(tester, pans: [-68], atMs: [60], endMs: 121);

      expect(panEndVelocities.single.dy, lessThan(-400));
    });

    testWidgets('מחווה חדשה מבטלת מחווה קצרה בלי מהירות הרמה', (tester) async {
      await tester.pumpWidget(buildHarness());
      final first = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      final next = await tester.createGesture(kind: PointerDeviceKind.trackpad);
      const center = Offset(400, 300);
      await first.panZoomStart(
        center,
        timeStamp: const Duration(milliseconds: 1000),
      );
      await first.panZoomUpdate(
        center,
        pan: const Offset(0, -128),
        timeStamp: const Duration(milliseconds: 1080),
      );
      await next.panZoomStart(
        center,
        timeStamp: const Duration(milliseconds: 1120),
      );
      await first.panZoomEnd(timeStamp: const Duration(milliseconds: 1130));
      await next.panZoomEnd(timeStamp: const Duration(milliseconds: 1140));

      expect(panEndVelocities, [Offset.zero]);
      expect(tabSwipeUpdates, 0);
    });

    testWidgets('שלושה עדכונים בקצב איטי מדווחים מהירות הרמה', (tester) async {
      await tester.pumpWidget(buildHarness());
      await flick(
        tester,
        pans: [-4, -54, -104],
        atMs: [20, 70, 120],
        endMs: 139,
      );

      expect(panEndVelocities.single.dy, lessThan(-400));
    });

    testWidgets('תזוזה קטנה ואיטית אינה מדווחת כמהירה', (tester) async {
      await tester.pumpWidget(buildHarness());
      await flick(tester, pans: [-6], atMs: [90], endMs: 127);

      expect(panEndVelocities.single.distance, lessThan(kMinFlingVelocity));
    });

    testWidgets('עדכון ללא תזוזה לפני ההרמה אינו יוצר החלקה', (tester) async {
      await tester.pumpWidget(buildHarness());
      await flick(tester, pans: [-80, -80], atMs: [20, 90], endMs: 110);

      expect(panEndVelocities.single, Offset.zero);
    });

    testWidgets('דגימה ישנה במחווה קצרה אינה יוצרת החלקה', (tester) async {
      await tester.pumpWidget(buildHarness());
      await flick(tester, pans: [-80], atMs: [20], endMs: 250);

      expect(panEndVelocities.single, Offset.zero);
    });

    testWidgets('מחווה קצרה אינה מחליקה נגד הכיוון בעדכון האחרון', (
      tester,
    ) async {
      await tester.pumpWidget(buildHarness());
      await flick(tester, pans: [-120, -40], atMs: [30, 80], endMs: 129);

      expect(panEndVelocities.single, Offset.zero);
    });

    testWidgets('מחווה קצרה אינה מחליקה בציר שעצר בעדכון האחרון', (
      tester,
    ) async {
      await tester.pumpWidget(buildHarness());
      await flick(
        tester,
        pans: [-120, -120],
        horizontalPans: [0, 8],
        atMs: [30, 80],
        endMs: 129,
      );

      expect(panEndVelocities.single.dy, 0);
      expect(panEndVelocities.single.dx, closeTo(8000 / 129, 0.001));
    });

    // #8664: עדכון אחד של 40px ב-24ms נתן מהירות שזרקה את הדף 470px.
    for (final (pans, atMs, endMs) in [
      ([-40.0], [16], 24),
      ([-512.0], [120], 150),
      ([-2.0, -128.0], [40, 90], 129),
      ([-20.0, -40.0, -60.0], [16, 32, 48], 64),
    ]) {
      testWidgets(
        'החלקה אחרי מחווה קצרה עוברת לכל היותר את מרחק האצבעות: $pans',
        (tester) async {
          await tester.pumpWidget(buildHarness());
          await flick(tester, pans: pans, atMs: atMs, endMs: endMs);

          final velocity = panEndVelocities.single.dy;
          expect(velocity, lessThan(0));
          expect(
            ClampingScrollSimulation(
              position: 0,
              velocity: velocity,
            ).x(double.infinity).abs(),
            lessThanOrEqualTo(-pans.last + 0.01),
          );
        },
      );
    }

    testWidgets('מחווה רציפה שומרת על מהירות ההרמה המחושבת', (tester) async {
      await tester.pumpWidget(buildHarness());
      await flick(
        tester,
        pans: [-20, -40, -60, -80],
        atMs: [16, 32, 48, 64],
        endMs: 80,
      );

      expect(panEndVelocities.single.dy, closeTo(-1250, 0.01));
    });

    testWidgets('מחווה ארוכה עם עצירה לפני ההרמה אינה נחשבת החלקה', (
      tester,
    ) async {
      await tester.pumpWidget(buildHarness());
      await flick(tester, pans: [-40, -80], atMs: [100, 800], endMs: 1500);

      expect(panEndVelocities.single, Offset.zero);
    });
  });

  testWidgets('מחוות pan נתבעת אצלנו ולא מגיעה ל-onScaleUpdate שמתחת', (
    tester,
  ) async {
    await tester.pumpWidget(buildHarness());

    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    const center = Offset(400, 300);
    await gesture.panZoomStart(center);
    // pan מצטבר: התזוזה הראשונה קטנה מסף התביעה, השנייה חוצה אותו.
    await gesture.panZoomUpdate(center, pan: const Offset(0, 4));
    expect(panDeltas, isEmpty);
    await gesture.panZoomUpdate(center, pan: const Offset(1, 14));
    await gesture.panZoomUpdate(center, pan: const Offset(1, 30));
    await gesture.panZoomEnd();
    await tester.pump();

    // התזוזה שנצברה עד התביעה לא נבלעת - מדווחת במלואה.
    expect(panDeltas, const [Offset(1, 14), Offset(0, 16)]);
    expect(panEnds, 1);
    expect(scaleUpdates, 0);
  });

  testWidgets('pinch נדחה אצלנו ומגיע ל-ScaleGestureRecognizer שמתחת', (
    tester,
  ) async {
    await tester.pumpWidget(buildHarness());

    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    const center = Offset(400, 300);
    await gesture.panZoomStart(center);
    await gesture.panZoomUpdate(center, scale: 1.1);
    await gesture.panZoomUpdate(center, scale: 1.3);
    await gesture.panZoomEnd();
    await tester.pump();

    expect(panDeltas, isEmpty);
    expect(panEnds, 0);
    expect(scaleUpdates, greaterThan(0));
  });

  testWidgets('תזוזה זעירה מתחת לסף לא תובעת ולא מדווחת', (tester) async {
    await tester.pumpWidget(buildHarness());

    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    const center = Offset(400, 300);
    await gesture.panZoomStart(center);
    await gesture.panZoomUpdate(center, pan: const Offset(0, 3));
    await gesture.panZoomEnd();
    await tester.pump();

    expect(panDeltas, isEmpty);
    expect(panEnds, 0);
  });

  testWidgets('מחווה שנייה אחרי pinch מתחילה נקייה ונתבעת כ-pan', (
    tester,
  ) async {
    await tester.pumpWidget(buildHarness());

    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    const center = Offset(400, 300);
    await gesture.panZoomStart(center);
    await gesture.panZoomUpdate(center, scale: 1.2);
    await gesture.panZoomEnd();
    await tester.pump();

    final second = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    await second.panZoomStart(center);
    await second.panZoomUpdate(center, pan: const Offset(0, 20));
    await second.panZoomEnd();
    await tester.pump();

    expect(panDeltas, const [Offset(0, 20)]);
    expect(panEnds, 1);
  });

  testWidgets('pan שהופך ל-pinch מעביר זום ו-pan מצטברים ביחס לנקודת המעבר', (
    tester,
  ) async {
    await tester.pumpWidget(buildHarness(forwardScaling: true));
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    const center = Offset(400, 300);
    await gesture.panZoomStart(center);
    await gesture.panZoomUpdate(center, pan: const Offset(0, 8));
    await gesture.panZoomUpdate(center, pan: const Offset(2, 12), scale: 1.1);
    await gesture.panZoomUpdate(center, pan: const Offset(5, 20), scale: 1.3);
    await gesture.panZoomUpdate(center, pan: const Offset(9, 30), scale: 1);
    await gesture.panZoomUpdate(center, pan: const Offset(10, 40), scale: 0.8);
    await gesture.panZoomEnd();

    expect(panDeltas, const [Offset(0, 8)]);
    expect(panEnds, 1);
    expect(scaleUpdates, 0);
    expect(tabSwipeUpdates, 0);
    expect(forwardedEvents.first, isA<PointerPanZoomStartEvent>());
    expect(forwardedEvents.first.position, center);
    final updates = forwardedEvents
        .whereType<PointerPanZoomUpdateEvent>()
        .toList();
    expect(updates.map((event) => event.scale), [1.1, 1.3, 1, 0.8]);
    expect(updates.map((event) => event.pan), const [
      Offset(2, 4),
      Offset(5, 12),
      Offset(9, 22),
      Offset(10, 32),
    ]);
    expect(updates.map((event) => event.position), everyElement(center));
    expect(updates.first.panDelta, const Offset(2, 4));
    expect(forwardedEvents.last, isA<PointerPanZoomEndEvent>());
  });

  testWidgets('scale מרוצד בגלילה אינו הופך אותה לצביטה (#7887)', (
    tester,
  ) async {
    await tester.pumpWidget(buildHarness(forwardScaling: true));
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    const center = Offset(400, 300);
    await gesture.panZoomStart(center);
    await gesture.panZoomUpdate(center, pan: const Offset(0, 8), scale: 1.0001);
    await gesture.panZoomUpdate(center, pan: const Offset(0, 20), scale: 0.99);
    await gesture.panZoomUpdate(center, pan: const Offset(0, 30), scale: 1.01);
    await gesture.panZoomEnd();

    expect(panDeltas, const [Offset(0, 8), Offset(0, 12), Offset(0, 10)]);
    expect(forwardedEvents, isEmpty);
    expect(panEnds, 1);
  });

  testWidgets('צביטה איטית אחרי גלילה מעבירה את כל ה-scale של המחווה (#7887)', (
    tester,
  ) async {
    await tester.pumpWidget(buildHarness(forwardScaling: true));
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    const center = Offset(400, 300);
    await gesture.panZoomStart(center);
    await gesture.panZoomUpdate(center, pan: const Offset(0, 8));
    await gesture.panZoomUpdate(center, pan: const Offset(0, 8), scale: 1.01);
    await gesture.panZoomUpdate(center, pan: const Offset(0, 8), scale: 1.02);
    await gesture.panZoomUpdate(center, pan: const Offset(0, 8), scale: 1.3);
    await gesture.panZoomEnd();

    final updates = forwardedEvents
        .whereType<PointerPanZoomUpdateEvent>()
        .toList();
    expect(updates.map((event) => event.scale), [1.02, 1.3]);
  });

  testWidgets('פירוק בזמן pan מאפס את נעילת הציר פעם אחת', (tester) async {
    await tester.pumpWidget(buildHarness());
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    const center = Offset(400, 300);
    await gesture.panZoomStart(center);
    await gesture.panZoomUpdate(center, pan: const Offset(0, 8));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(panEnds, 1);
    await gesture.panZoomEnd();
    expect(panEnds, 1);
  });

  testWidgets('פירוק בזמן pinch שהתחיל כ-pan מבטל את המחווה המקורית', (
    tester,
  ) async {
    await tester.pumpWidget(buildHarness(forwardScaling: true));
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    const center = Offset(400, 300);
    await gesture.panZoomStart(center);
    await gesture.panZoomUpdate(center, pan: const Offset(0, 8));
    await gesture.panZoomUpdate(center, pan: const Offset(0, 8), scale: 1.2);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(forwardedEvents.last, isA<PointerPanZoomEndEvent>());
    expect(panEnds, 1);
    await gesture.panZoomEnd();
  });

  testWidgets('מחווה חדשה מסיימת pinch שנקטע ומתעלמת מהסיום המאוחר שלו', (
    tester,
  ) async {
    await tester.pumpWidget(buildHarness(forwardScaling: true));
    final interrupted = await tester.createGesture(
      pointer: 21,
      kind: PointerDeviceKind.trackpad,
    );
    final next = await tester.createGesture(
      pointer: 22,
      kind: PointerDeviceKind.trackpad,
    );
    const center = Offset(400, 300);
    await interrupted.panZoomStart(center);
    await interrupted.panZoomUpdate(center, pan: const Offset(0, 8));
    await interrupted.panZoomUpdate(
      center,
      pan: const Offset(0, 8),
      scale: 1.2,
    );
    await next.panZoomStart(center);
    expect(forwardedEvents.last, isA<PointerPanZoomEndEvent>());
    expect(panEnds, 1);
    await next.panZoomUpdate(center, pan: const Offset(10, 0));
    await interrupted.panZoomEnd();
    await next.panZoomUpdate(center, pan: const Offset(14, 0), scale: 1.1);
    await next.panZoomEnd();

    expect(panDeltas, const [Offset(0, 8), Offset(10, 0)]);
    expect(panEnds, 2);
    expect(
      forwardedEvents.whereType<PointerPanZoomUpdateEvent>().map(
        (event) => event.scale,
      ),
      [1.2, 1.1],
    );
    expect(scaleUpdates, 0);
    expect(tabSwipeUpdates, 0);
  });

  testWidgets('pinch מתחילת המחווה נשאר ב-pdfrx בלי העברה כפולה', (
    tester,
  ) async {
    await tester.pumpWidget(buildHarness(forwardScaling: true));
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    const center = Offset(400, 300);
    await gesture.panZoomStart(center);
    await gesture.panZoomUpdate(center, scale: 1.1);
    await gesture.panZoomUpdate(center, scale: 1.3);
    await gesture.panZoomEnd();
    expect(forwardedEvents, isEmpty);
    expect(panDeltas, isEmpty);
    expect(scaleUpdates, greaterThan(0));
  });
}
