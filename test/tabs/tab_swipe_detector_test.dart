import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tabs/view/tab_swipe_detector.dart';
import 'package:otzaria/tabs/utils/tab_swipe_log.dart';
import 'package:otzaria/widgets/misc/touch_pinch_scale_recognizer.dart';

import '../helpers/memory_settings_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemorySettingsCache()));
  for (final rtl in [false, true]) {
    for (final layout in [
      (offset: Offset.zero, scale: 1.0),
      (offset: const Offset(80, 120), scale: 1.0),
      (offset: const Offset(80, 120), scale: 0.5),
    ]) {
      testWidgets(
        '${rtl ? 'RTL' : 'LTR'}: התנועה אינה תלויה במיקום הגלאי $layout',
        (tester) async {
          final tabs = [
            for (var i = 0; i < 3; i++)
              PdfBookTab(
                book: PdfBook(title: '$i', path: '/tmp/$i.pdf'),
                pageNumber: 1,
              ),
          ];
          final bloc = TabsBloc(repository: _FakeTabsRepository());
          addTearDown(bloc.close);
          bloc.emit(TabsState(tabs: tabs, currentTabIndex: 1));
          final controller = PageController(initialPage: 1);
          addTearDown(controller.dispose);
          await tester.pumpWidget(
            MaterialApp(
              home: BlocProvider.value(
                value: bloc,
                child: Directionality(
                  textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
                  child: Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: layout.offset.dx,
                      top: layout.offset.dy,
                    ),
                    child: Transform.scale(
                      scale: layout.scale,
                      alignment: Alignment.topCenter,
                      child: TabSwipeDetector(
                        controller: controller,
                        onActiveChanged: (_) {},
                        child: PageView(
                          controller: controller,
                          physics: const NeverScrollableScrollPhysics(),
                          children: const [
                            SizedBox.expand(),
                            SizedBox.expand(),
                            SizedBox.expand(),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          final center = tester.getCenter(find.byType(PageView));
          Future<void> pan(List<Offset> offsets) async {
            final gesture = await tester.createGesture(
              kind: PointerDeviceKind.trackpad,
            );
            await gesture.panZoomStart(center, timeStamp: Duration.zero);
            for (var i = 0; i < offsets.length; i++) {
              await gesture.panZoomUpdate(
                center,
                pan: offsets[i],
                timeStamp: Duration(milliseconds: (i + 1) * 10),
              );
              await tester.pump(const Duration(milliseconds: 10));
            }
            await gesture.panZoomEnd(
              timeStamp: Duration(milliseconds: (offsets.length + 1) * 10),
            );
            await tester.pumpAndSettle();
          }

          final forward = rtl ? 1.0 : -1.0;
          for (final sign in [forward, -forward]) {
            await pan([
              for (var i = 1; i <= 5; i++) Offset(sign * 12 * i, 0),
            ]);
            final expected = sign == forward ? 2 : 1;
            expect(bloc.state.currentTabIndex, expected);
            expect(controller.page, expected);
            expect(TabSwipeLog.of(bloc).last['dy'], 0);
          }
          for (final sign in [forward, -forward]) {
            await pan([
              Offset(sign * 30, -2),
              Offset(sign * 50, -80),
              Offset(sign * 65, -180),
              Offset(sign * 80, -300),
            ]);
            expect(bloc.state.currentTabIndex, 1);
            expect(controller.page, 1);
            expect(TabSwipeLog.of(bloc).last['dy'], 300 / layout.scale);
          }
        },
      );
    }
  }

  testWidgets('הסרת הגלאי באמצע גרירה משחררת את דיכוי הסנכרון', (
    tester,
  ) async {
    final bloc = TabsBloc(repository: _FakeTabsRepository());
    addTearDown(bloc.close);
    final controller = PageController();
    addTearDown(controller.dispose);
    final active = <bool>[];

    await tester.pumpWidget(
      BlocProvider<TabsBloc>.value(
        value: bloc,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: TabSwipeDetector(
            controller: controller,
            onActiveChanged: active.add,
            child: PageView(
              controller: controller,
              physics: const NeverScrollableScrollPhysics(),
              children: const [SizedBox.expand(), SizedBox.expand()],
            ),
          ),
        ),
      ),
    );

    const center = Offset(400, 300);
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    await gesture.panZoomStart(center, timeStamp: Duration.zero);
    for (var i = 1; i <= 3; i++) {
      await gesture.panZoomUpdate(
        center,
        pan: Offset(-30.0 * i, 0),
        timeStamp: Duration(milliseconds: 10 * i),
      );
      await tester.pump();
    }
    expect(active, [true]);

    await tester.pumpWidget(const SizedBox.shrink());
    await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 50));

    expect(active, [true, false]);
  });

  testWidgets('הסרת הגלאי בזמן התיישבות משחררת פעם אחת בלי callback מאוחר', (
    tester,
  ) async {
    final tabs = [
      for (var i = 0; i < 2; i++)
        PdfBookTab(
          book: PdfBook(title: '$i', path: '/tmp/$i.pdf'),
          pageNumber: 1,
        ),
    ];
    final bloc = TabsBloc(repository: _FakeTabsRepository());
    addTearDown(bloc.close);
    bloc.emit(TabsState(tabs: tabs, currentTabIndex: 0));
    final controller = PageController();
    addTearDown(controller.dispose);
    final active = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider.value(
          value: bloc,
          child: TabSwipeDetector(
            controller: controller,
            onActiveChanged: active.add,
            child: PageView(
              controller: controller,
              physics: const NeverScrollableScrollPhysics(),
              children: const [SizedBox.expand(), SizedBox.expand()],
            ),
          ),
        ),
      ),
    );
    const center = Offset(400, 300);
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    await gesture.panZoomStart(center, timeStamp: Duration.zero);
    for (var i = 1; i <= 5; i++) {
      await gesture.panZoomUpdate(
        center,
        pan: Offset(-30.0 * i, 0),
        timeStamp: Duration(milliseconds: i * 10),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 60));
    await tester.pump(const Duration(milliseconds: 16));
    expect(active, [true]);
    expect(bloc.state.currentTabIndex, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 400));
    expect(active, [true, false]);
    expect(tester.takeException(), isNull);
  });

  group(
    'לוח מגע בטקסט: זירת מחוות, carriedMomentum, צביטה ואלכסון (#3975, #3048)',
    () {
      Future<
        ({
          TabsBloc bloc,
          PageController pageController,
          ScrollController scrollController,
          ValueNotifier<int> pinchUpdates,
        })
      >
      pumpTextReaderHarness(
        WidgetTester tester, {
        ScrollPhysics physics = const BouncingScrollPhysics(),
      }) async {
        final tabs = [
          for (var i = 0; i < 3; i++)
            PdfBookTab(
              book: PdfBook(title: '$i', path: '/tmp/$i.pdf'),
              pageNumber: 1,
            ),
        ];
        final bloc = TabsBloc(repository: _FakeTabsRepository());
        addTearDown(bloc.close);
        bloc.emit(TabsState(tabs: tabs, currentTabIndex: 1));
        final pageController = PageController(initialPage: 1);
        addTearDown(pageController.dispose);
        final scrollController = ScrollController();
        addTearDown(scrollController.dispose);
        final pinchUpdates = ValueNotifier<int>(0);
        addTearDown(pinchUpdates.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: BlocProvider.value(
              value: bloc,
              child: TabSwipeDetector(
                controller: pageController,
                onActiveChanged: (_) {},
                child: PageView(
                  controller: pageController,
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    const SizedBox.expand(),
                    TrackpadPinchListener(
                      onStart: () {},
                      onUpdate: (_) => pinchUpdates.value++,
                      onEnd: () {},
                      child: RawGestureDetector(
                        gestures: {
                          TouchPinchScaleRecognizer:
                              GestureRecognizerFactoryWithHandlers<
                                TouchPinchScaleRecognizer
                              >(
                                TouchPinchScaleRecognizer.new,
                                (r) => r.onUpdate = (_) => pinchUpdates.value++,
                              ),
                        },
                        child: ListView.builder(
                          controller: scrollController,
                          physics: physics,
                          itemCount: 300,
                          itemBuilder: (_, i) => SizedBox(
                            height: 40,
                            child: Text('שורה $i'),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox.expand(),
                  ],
                ),
              ),
            ),
          ),
        );
        return (
          bloc: bloc,
          pageController: pageController,
          scrollController: scrollController,
          pinchUpdates: pinchUpdates,
        );
      }

      testWidgets(
        'גלילות חוזרות שומרות carriedMomentum ב-BouncingScrollPhysics',
        (
          tester,
        ) async {
          Future<double> runFling(
            WidgetTester tester,
            Offset center, {
            required Duration startAt,
          }) async {
            final gesture = await tester.createGesture(
              kind: PointerDeviceKind.trackpad,
            );
            await gesture.panZoomStart(center, timeStamp: startAt);
            for (var i = 1; i <= 4; i++) {
              await gesture.panZoomUpdate(
                center,
                pan: Offset(0, -25.0 * i),
                timeStamp: startAt + Duration(milliseconds: i * 10),
              );
              await tester.pump(const Duration(milliseconds: 10));
            }
            await gesture.panZoomEnd(
              timeStamp: startAt + const Duration(milliseconds: 50),
            );
            return 50;
          }

          // גלילה בודדת למדד בסיס
          final single = await pumpTextReaderHarness(tester);
          final singleCenter = tester.getCenter(find.byType(ListView));
          await runFling(tester, singleCenter, startAt: Duration.zero);
          await tester.pumpAndSettle();
          final singleDistance = single.scrollController.offset;
          expect(singleDistance, greaterThan(100));

          // שתי גלילות מהירות ברצף — השנייה תופסת את המומנטום מהראשונה.
          final chained = await pumpTextReaderHarness(tester);
          final chainedCenter = tester.getCenter(find.byType(ListView));
          await runFling(tester, chainedCenter, startAt: Duration.zero);
          await tester.pump(const Duration(milliseconds: 50));
          final offsetBeforeSecond = chained.scrollController.offset;
          await runFling(
            tester,
            chainedCenter,
            startAt: const Duration(milliseconds: 100),
          );
          await tester.pumpAndSettle();
          final secondLegDistance =
              chained.scrollController.offset - offsetBeforeSecond;

          expect(secondLegDistance, greaterThan(singleDistance));
        },
      );

      testWidgets('התיישבות קודמת אינה מבטלת גרירה חדשה', (tester) async {
        final (:bloc, :pageController, scrollController: _, pinchUpdates: _) =
            await pumpTextReaderHarness(tester);
        final center = tester.getCenter(find.byType(PageView));
        final first = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await first.panZoomStart(center);
        await first.panZoomUpdate(center, pan: const Offset(-500, 0));
        await first.panZoomEnd();
        await tester.pump(const Duration(milliseconds: 16));
        expect(bloc.state.currentTabIndex, 2);
        final settlingPage = pageController.page!;
        expect(settlingPage, inExclusiveRange(1.5, 2));

        final second = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await second.panZoomStart(center);
        await second.panZoomUpdate(center, pan: const Offset(300, 0));
        final draggedPage =
            settlingPage - 300 / pageController.position.viewportDimension;
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 80));
        expect(pageController.page, closeTo(draggedPage, 0.001));

        await second.panZoomEnd();
        await tester.pumpAndSettle();
        expect(bloc.state.currentTabIndex, 1);
        expect(pageController.page, 1);
      });

      testWidgets('גלילה אנכית בלוח מגע זזה מתחילת המחווה (#3975)', (
        tester,
      ) async {
        // בלי סף התנועה של Bouncing, כדי למדוד רק את הכרעת הזירה.
        final h = await pumpTextReaderHarness(
          tester,
          physics: const ClampingScrollPhysics(),
        );
        final center = tester.getCenter(find.byType(ListView));
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await gesture.panZoomStart(center, timeStamp: Duration.zero);
        final offsets = <double>[];
        for (var i = 1; i <= 8; i++) {
          await gesture.panZoomUpdate(
            center,
            pan: Offset(0, -4.0 * i),
            timeStamp: Duration(milliseconds: i * 16),
          );
          await tester.pump(const Duration(milliseconds: 16));
          offsets.add(h.scrollController.offset);
        }
        await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 144));
        await tester.pumpAndSettle();

        // נבלעים רק העדכונים עד ההכרעה שהמחווה אנכית (6px).
        expect(offsets[2], greaterThan(0.0), reason: '$offsets');
        expect(offsets.last, greaterThanOrEqualTo(24.0), reason: '$offsets');
        expect(h.bloc.state.currentTabIndex, 1);
      });

      testWidgets('צביטה מאוחרת אחרי שהגלילה זכתה עדיין משנה גודל', (
        tester,
      ) async {
        final h = await pumpTextReaderHarness(tester);
        final center = tester.getCenter(find.byType(ListView));
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await gesture.panZoomStart(center, timeStamp: Duration.zero);
        for (var i = 1; i <= 8; i++) {
          await gesture.panZoomUpdate(
            center,
            pan: Offset(0, -6.0 * i),
            timeStamp: Duration(milliseconds: i * 16),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(h.scrollController.offset, greaterThan(30.0));
        for (var i = 1; i <= 3; i++) {
          await gesture.panZoomUpdate(
            center,
            pan: const Offset(0, -48),
            scale: 1 + 0.05 * i,
            timeStamp: Duration(milliseconds: 128 + i * 16),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 200));
        await tester.pumpAndSettle();

        expect(h.pinchUpdates.value, greaterThan(0));
        expect(h.bloc.state.currentTabIndex, 1);
      });

      testWidgets('גלילה בלוח מגע אינה מבטלת צביטה שמתחילה במסך', (
        tester,
      ) async {
        final h = await pumpTextReaderHarness(tester);
        final center = tester.getCenter(find.byType(ListView));
        final first = await tester.startGesture(center);
        final second = await tester.startGesture(center + const Offset(0, 100));
        final pad = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );

        await pad.panZoomStart(center);
        await pad.panZoomUpdate(center, pan: const Offset(0, -8));
        await pad.panZoomEnd();
        expect(h.pinchUpdates.value, 0);
        for (var i = 0; i < 5; i++) {
          await second.moveBy(const Offset(0, 5));
          await tester.pump();
        }

        expect(h.pinchUpdates.value, greaterThan(0));
        await second.up();
        await first.up();
      });

      for (final (scale, pan) in [(1.005, -10.0), (1.1, -30.0)]) {
        testWidgets('צביטה מוקדמת עם scale=$scale ו־pan=$pan אינה גוללת', (
          tester,
        ) async {
          final h = await pumpTextReaderHarness(
            tester,
            physics: const ClampingScrollPhysics(),
          );
          final center = tester.getCenter(find.byType(ListView));
          final pad = await tester.createGesture(
            kind: PointerDeviceKind.trackpad,
          );
          await pad.panZoomStart(center);
          await pad.panZoomUpdate(center, pan: Offset(0, pan), scale: scale);
          await tester.pump();
          await pad.panZoomUpdate(
            center,
            pan: Offset(0, pan * 2),
            scale: scale,
          );
          await tester.pump();

          expect(h.pinchUpdates.value, 2);
          expect(h.scrollController.offset, 0);
          await pad.panZoomEnd();
          await tester.pumpAndSettle();
          expect(h.bloc.state.currentTabIndex, 1);
        });
      }

      testWidgets('צביטה מוקדמת עם סחיפה אנכית אינה גוללת', (tester) async {
        final h = await pumpTextReaderHarness(tester);
        final center = tester.getCenter(find.byType(ListView));
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await gesture.panZoomStart(center, timeStamp: Duration.zero);
        for (var i = 1; i <= 8; i++) {
          await gesture.panZoomUpdate(
            center,
            pan: Offset(0, -10.0 * i),
            scale: 1 + 0.03 * i,
            timeStamp: Duration(milliseconds: i * 16),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 144));
        await tester.pumpAndSettle();

        expect(h.pinchUpdates.value, greaterThan(0));
        expect(h.scrollController.offset, 0.0);
      });

      testWidgets('החלקה אופקית שמתחילה ברעד אנכי עדיין מעבירה טאב', (
        tester,
      ) async {
        final h = await pumpTextReaderHarness(tester);
        final center = tester.getCenter(find.byType(ListView));
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await gesture.panZoomStart(center, timeStamp: Duration.zero);
        const pans = [
          Offset(-1, -2),
          Offset(-3, -5.5),
          Offset(-20, -5.5),
          Offset(-60, -5.5),
          Offset(-120, -5.5),
          Offset(-150, -5.5),
        ];
        for (var i = 0; i < pans.length; i++) {
          await gesture.panZoomUpdate(
            center,
            pan: pans[i],
            timeStamp: Duration(milliseconds: (i + 1) * 16),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 112));
        await tester.pumpAndSettle();

        expect(h.bloc.state.currentTabIndex, 2);
      });

      testWidgets('צביטה מוקדמת בלוח מגע מנצחת מיד', (tester) async {
        final h = await pumpTextReaderHarness(tester);
        final center = tester.getCenter(find.byType(ListView));
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await gesture.panZoomStart(center, timeStamp: Duration.zero);
        await gesture.panZoomUpdate(
          center,
          pan: const Offset(0, -4),
          scale: 1.05,
          timeStamp: const Duration(milliseconds: 16),
        );
        await tester.pump(const Duration(milliseconds: 16));
        await gesture.panZoomUpdate(
          center,
          pan: const Offset(0, -8),
          scale: 1.15,
          timeStamp: const Duration(milliseconds: 32),
        );
        await tester.pump(const Duration(milliseconds: 16));
        await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 48));
        await tester.pumpAndSettle();

        expect(h.pinchUpdates.value, greaterThan(0));
        expect(h.scrollController.offset, 0.0);
        expect(h.bloc.state.currentTabIndex, 1);
      });

      testWidgets('צביטה שמתחילה אחרי תנועה אנכית קצרה עדיין מזוהה', (
        tester,
      ) async {
        final h = await pumpTextReaderHarness(tester);
        final center = tester.getCenter(find.byType(ListView));
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await gesture.panZoomStart(center);
        await gesture.panZoomUpdate(center, pan: const Offset(0, -4));
        await gesture.panZoomUpdate(center, pan: const Offset(0, -8));
        await gesture.panZoomUpdate(
          center,
          pan: const Offset(0, -10),
          scale: 1.05,
        );
        await gesture.panZoomUpdate(
          center,
          pan: const Offset(0, -12),
          scale: 1.15,
        );
        await gesture.panZoomEnd();
        await tester.pumpAndSettle();

        expect(h.pinchUpdates.value, greaterThan(0));
        expect(h.bloc.state.currentTabIndex, 1);
      });

      testWidgets('גלילה אלכסונית בלוח מגע אינה גוררת טאב (#3048)', (
        tester,
      ) async {
        final h = await pumpTextReaderHarness(tester);
        final center = tester.getCenter(find.byType(ListView));
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await gesture.panZoomStart(center, timeStamp: Duration.zero);
        for (var i = 1; i <= 5; i++) {
          await gesture.panZoomUpdate(
            center,
            pan: Offset(-20.0 * i, -16.0 * i),
            timeStamp: Duration(milliseconds: i * 16),
          );
          await tester.pump(const Duration(milliseconds: 16));
          expect(h.pageController.page, 1);
        }
        await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 96));
        await tester.pumpAndSettle();

        expect(h.bloc.state.currentTabIndex, 1);
        expect(h.scrollController.offset, greaterThan(50.0));
      });

      testWidgets('החלקה אופקית בלוח מגע עדיין מעבירה טאב', (tester) async {
        final h = await pumpTextReaderHarness(tester);
        var scrolled = false;
        h.scrollController.addListener(() {
          if (h.scrollController.hasClients && h.scrollController.offset != 0) {
            scrolled = true;
          }
        });
        final center = tester.getCenter(find.byType(ListView));
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await gesture.panZoomStart(center, timeStamp: Duration.zero);
        for (var i = 1; i <= 5; i++) {
          await gesture.panZoomUpdate(
            center,
            pan: Offset(-25.0 * i, -2.0 * i),
            timeStamp: Duration(milliseconds: i * 16),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 96));
        await tester.pumpAndSettle();

        expect(h.bloc.state.currentTabIndex, 2);
        expect(scrolled, isFalse);
      });
    },
  );

  testWidgets('PanZoom: נשמרות עשר מחוות עם סוג הטאב שבתחילתן', (
    tester,
  ) async {
    final tabs = [
      PdfBookTab(
        book: PdfBook(title: 'PDF', path: '/tmp/book.pdf'),
        pageNumber: 1,
      ),
      TextBookTab(book: TextBook(title: 'ספר טקסט'), index: 0),
    ];
    final bloc = TabsBloc(repository: _FakeTabsRepository());
    addTearDown(bloc.close);
    bloc.emit(TabsState(tabs: tabs, currentTabIndex: 0));
    final controller = PageController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider.value(
          value: bloc,
          child: TabSwipeDetector(
            controller: controller,
            onActiveChanged: (_) {},
            child: PageView(
              controller: controller,
              physics: const NeverScrollableScrollPhysics(),
              children: const [SizedBox.expand(), SizedBox.expand()],
            ),
          ),
        ),
      ),
    );
    final center = tester.getCenter(find.byType(PageView));
    for (var n = 1; n <= 12; n++) {
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      await gesture.panZoomStart(center, timeStamp: Duration.zero);
      await gesture.panZoomUpdate(
        center,
        pan: Offset(0, -10.0 * n),
        scale: n == 12 ? 1.125 : 1.0,
        timeStamp: const Duration(milliseconds: 25),
      );
      await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 40));
      await tester.pump();
    }

    final log = TabSwipeLog.panZoomOf(bloc);
    expect(log.length, 10);
    expect(log.first['dy'], -30);
    expect(log.last['dy'], -120);
    expect(log.last['maxScale'], 1.125);
    expect(log.last['ms'], 40);
    expect(log.last['events'], 1);
    expect(log.last['tab'], 'PdfBookTab');

    final swipe = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await swipe.panZoomStart(center);
    await swipe.panZoomUpdate(center, pan: const Offset(-120, 0));
    bloc.emit(TabsState(tabs: tabs, currentTabIndex: 1));
    await tester.pump();
    expect(bloc.state.currentTab, isA<TextBookTab>());

    await swipe.panZoomEnd();
    final entry = TabSwipeLog.panZoomOf(bloc).last;
    expect(entry['swiped'], isTrue);
    expect(entry['tab'], 'PdfBookTab');
  });

  testWidgets('גלילה אנכית בלוח מגע מעל תוכן בלי גלילת Flutter לא מזיזה טאב', (
    tester,
  ) async {
    final tabs = [
      for (var i = 0; i < 3; i++)
        PdfBookTab(
          book: PdfBook(title: '$i', path: '/tmp/$i.pdf'),
          pageNumber: 1,
        ),
    ];
    final bloc = TabsBloc(repository: _FakeTabsRepository());
    addTearDown(bloc.close);
    bloc.emit(TabsState(tabs: tabs, currentTabIndex: 1));
    final controller = PageController(initialPage: 1);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider.value(
          value: bloc,
          child: TabSwipeDetector(
            controller: controller,
            onActiveChanged: (_) {},
            tabContentIsWebView: () => true,
            child: PageView(
              controller: controller,
              physics: const NeverScrollableScrollPhysics(),
              children: const [
                SizedBox.expand(),
                SizedBox.expand(),
                SizedBox.expand(),
              ],
            ),
          ),
        ),
      ),
    );
    final center = tester.getCenter(find.byType(PageView));
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    await gesture.panZoomStart(center, timeStamp: Duration.zero);
    for (var i = 1; i <= 6; i++) {
      await gesture.panZoomUpdate(
        center,
        pan: Offset(i.isEven ? 2 : -2, -10.0 * i),
        timeStamp: Duration(milliseconds: i * 16),
      );
      await tester.pump(const Duration(milliseconds: 16));
      expect(controller.page, 1);
    }
    await gesture.panZoomEnd(timeStamp: const Duration(milliseconds: 112));
    await tester.pumpAndSettle();

    expect(bloc.state.currentTabIndex, 1);
    expect(TabSwipeLog.of(bloc), isEmpty);
  });

  // #7385: כל עדכון של ההחלקה הזיז את ה-PageView ב-jumpTo, שמסיים ב-goBallistic:
  // קפיץ של PageScrollPhysics משך את העמוד חזרה בכל פריים שעבר בין שתי דגימות,
  // ואחרי הדגימה האחרונה עד סוף המחווה. העמוד זז פחות מהאצבעות וחזר לטאב.
  testWidgets(
    'פריימים בין דגימות לוח המגע לא מושכים את העמוד חזרה באמצע החלקה (#7385)',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final tabs = [
        for (var i = 0; i < 2; i++)
          PdfBookTab(
            book: PdfBook(title: '$i', path: '/tmp/$i.pdf'),
            pageNumber: 1,
          ),
      ];
      final bloc = TabsBloc(repository: _FakeTabsRepository());
      addTearDown(bloc.close);
      bloc.emit(TabsState(tabs: tabs, currentTabIndex: 0));
      final controller = PageController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider.value(
            value: bloc,
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: TabSwipeDetector(
                controller: controller,
                onActiveChanged: (_) {},
                child: PageView(
                  controller: controller,
                  physics: const NeverScrollableScrollPhysics(),
                  children: const [SizedBox.expand(), SizedBox.expand()],
                ),
              ),
            ),
          ),
        ),
      );
      final center = tester.getCenter(find.byType(PageView));
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      await gesture.panZoomStart(center, timeStamp: Duration.zero);
      // כמו בדיווח (#4): 723px לרוחב ו-39px לגובה במסך ברוחב 1280.
      const events = 25;
      var time = Duration.zero;
      for (var i = 1; i <= events; i++) {
        time += const Duration(milliseconds: 16);
        await gesture.panZoomUpdate(
          center,
          pan: Offset(723.0 * i / events, 39.0 * i / events),
          timeStamp: time,
        );
        // שני פריימים בלי דגימה ביניהם (פריים עמוס / דגימות לא סדירות).
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(controller.page, moreOrLessEquals(723 / 1280, epsilon: 0.005));
      // הפסקה קצרה לפני שהאצבעות מורמות.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(controller.page, moreOrLessEquals(723 / 1280, epsilon: 0.005));
      await gesture.panZoomEnd(
        timeStamp: time + const Duration(milliseconds: 70),
      );
      await tester.pumpAndSettle();
      expect(TabSwipeLog.of(bloc).last['page'], 0.56);
      expect(bloc.state.currentTabIndex, 1);
    },
  );

  // #7385: ב-macOS הפיזיקה של ה-PageView היא Bouncing. גרירה שמקבלת זמן דגימה
  // בולעת את תחילת התנועה (dragStartDistanceMotionThreshold), והעמוד מפגר.
  testWidgets(
    'macOS: העמוד צמוד לאצבעות גם בצעדים קטנים של לוח המגע (#7385)',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final tabs = [
        for (var i = 0; i < 2; i++)
          PdfBookTab(
            book: PdfBook(title: '$i', path: '/tmp/$i.pdf'),
            pageNumber: 1,
          ),
      ];
      final bloc = TabsBloc(repository: _FakeTabsRepository());
      addTearDown(bloc.close);
      bloc.emit(TabsState(tabs: tabs, currentTabIndex: 0));
      final controller = PageController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider.value(
            value: bloc,
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: TabSwipeDetector(
                controller: controller,
                onActiveChanged: (_) {},
                child: PageView(
                  controller: controller,
                  physics: const NeverScrollableScrollPhysics(),
                  children: const [SizedBox.expand(), SizedBox.expand()],
                ),
              ),
            ),
          ),
        ),
      );
      final center = tester.getCenter(find.byType(PageView));
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      await gesture.panZoomStart(center, timeStamp: Duration.zero);
      var time = Duration.zero;
      for (var i = 1; i <= 20; i++) {
        time += const Duration(milliseconds: 16);
        await gesture.panZoomUpdate(
          center,
          pan: Offset(10.0 * i, 0),
          timeStamp: time,
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(controller.page! * 1280, moreOrLessEquals(200, epsilon: 0.5));
      await gesture.panZoomEnd(timeStamp: time);
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}

class _FakeTabsRepository implements TabsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #loadTabs) return [];
    if (invocation.memberName == #loadCurrentTabIndex) return 0;
    return Future<void>.value();
  }
}
