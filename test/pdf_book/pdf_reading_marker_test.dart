import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_bloc.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_state.dart';
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/stub_settings_bloc.dart';

const _markerKey = ValueKey('pdf-reading-marker-handle');
const _line = 'Reading this line still allows selecting its text.';

class _TabsRepository implements TabsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #loadTabs) return [];
    if (invocation.memberName == #loadCurrentTabIndex) return 0;
    return Future<void>.value();
  }
}

Future<void> _frames(WidgetTester tester, [int count = 10]) async {
  for (var i = 0; i < count; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 150 && !ready(); i++) {
    await _frames(tester, 1);
  }
  expect(ready(), isTrue);
}

Future<void> _menuAction(WidgetTester tester, String label) async {
  await tester.tap(find.byTooltip('עוד פעולות').first);
  await tester.pumpAndSettle();
  expect(find.text(label), findsOneWidget);
  await tester.tap(find.text(label));
  await _frames(tester);
}

PdfPageHitTestResult _hitAt(PdfViewerController controller, Offset global) =>
    controller.getPdfPageHitTestResult(
      controller.globalToDocument(global)!,
      useDocumentLayoutCoordinates: true,
    )!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final originalModulePath = Pdfrx.pdfiumModulePath;
  late Directory directory;
  var bookSerial = 0;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    directory = Directory.systemTemp.createTempSync('otzaria-reading-marker-');
    bookSerial = 0;
    final module = Platform.isWindows
        ? 'pdfium.dll'
        : Platform.isMacOS
        ? 'libpdfium_dart.dylib'
        : 'libpdfium.so';
    Pdfrx.pdfiumModulePath = File(
      'build/native_assets/${Platform.operatingSystem}/$module',
    ).absolute.path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => directory.path);
  });

  tearDown(() {
    Pdfrx.pdfiumModulePath = originalModulePath;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    directory.deleteSync(recursive: true);
  });

  Future<PdfBookTab> mount(
    WidgetTester tester, {
    bool bookView = false,
    bool handMode = false,
    int pageCount = 4,
    bool rotateSecondPage = false,
  }) async {
    await Settings.setValue(
      SettingsRepository.keyPdfBookViewByDefault,
      bookView,
    );
    await Settings.setValue(SettingsRepository.keyPdfHandMode, handMode);
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final file = File('${directory.path}/book-${++bookSerial}.pdf');
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      final source = pw.Document();
      for (var page = 1; page <= pageCount; page++) {
        source.addPage(
          pw.Page(
            pageFormat: const pdf.PdfPageFormat(400, 500),
            margin: const pw.EdgeInsets.all(30),
            build: (_) => pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text('Page $page'),
                pw.SizedBox(height: 35),
                pw.Text(_line, style: const pw.TextStyle(fontSize: 12)),
                pw.SizedBox(height: 100),
                pw.Text('Temporary reading position'),
              ],
            ),
          ),
        );
      }
      if (rotateSecondPage) {
        source.document.page(1)!.rotate = pdf.PdfPageRotation.rotate90;
      }
      await file.writeAsBytes(await source.save());
    });
    final tab = PdfBookTab(
      book: PdfBook(title: 'סמן קריאה', path: file.path),
      pageNumber: pageCount > 1 ? 2 : 1,
      requiresStableLayout: true,
    );
    final tabs = TabsBloc(repository: _TabsRepository());
    // ignore: invalid_use_of_visible_for_testing_member
    tabs.emit(TabsState(tabs: [tab], currentTabIndex: 0));
    final settings = StubSettingsBloc(
      SettingsState.initial().copyWith(
        enablePerBookSettings: false,
        pdfBookViewByDefault: bookView,
      ),
    );
    final tour = TourCubit();
    addTearDown(tabs.close);
    addTearDown(settings.close);
    addTearDown(tour.close);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        localizationsDelegates: const [
          mui.DefaultMaterialLocalizations.delegate,
        ],
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<TourCubit>.value(value: tour),
          ],
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: PdfBookScreen(key: ObjectKey(tab), tab: tab),
          ),
        ),
      ),
    );
    await _until(tester, () {
      final viewer = find.byType(PdfViewer);
      return viewer.evaluate().isNotEmpty &&
          tab.pdfViewerController.isReady &&
          tester.element(viewer).read<PdfBookBloc>().state is PdfBookLoaded;
    });
    await _frames(tester, 20);
    expect(
      (tester.element(find.byType(PdfViewer)).read<PdfBookBloc>().state
              as PdfBookLoaded)
          .layoutMode
          .isBookView,
      bookView,
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await _frames(tester);
      var settled = false;
      final pending = PerBookSettings.settle().whenComplete(
        () => settled = true,
      );
      await _until(tester, () => settled);
      await pending;
    });
    return tab;
  }

  testWidgets('reading marker starts hidden', (tester) async {
    await mount(tester);
    expect(find.byKey(_markerKey), findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  for (final bookView in [false, true]) {
    testWidgets('reading marker drags on its page, bookView=$bookView', (
      tester,
    ) async {
      final tab = await mount(tester, bookView: bookView);
      final controller = tab.pdfViewerController;
      await _menuAction(tester, 'הצג סמן קריאה');
      final marker = find.byKey(_markerKey);
      expect(marker, findsOneWidget);
      final before = tester.getCenter(marker);
      final beforeHit = _hitAt(controller, before);
      final matrix = controller.value.clone();
      const delta = Offset(45, 35);
      final mouse = await tester.startGesture(
        before,
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(delta);
      await tester.pump();
      await mouse.up();
      await _frames(tester);
      final after = tester.getCenter(marker);
      expect((after - before - delta).distance, lessThan(1));
      expect(
        controller.value,
        matrix,
        reason: 'dragging the marker must not pan',
      );
      final anchored = _hitAt(controller, after);
      expect(anchored.page.pageNumber, beforeHit.page.pageNumber);

      final documentPoint = controller.globalToDocument(after)!;
      await controller.goTo(
        controller.calcMatrixFor(
          documentPoint,
          zoom: controller.currentZoom * 1.4,
        ),
        duration: Duration.zero,
      );
      await _frames(tester);
      final zoomed = _hitAt(controller, tester.getCenter(marker));
      expect(zoomed.page.pageNumber, anchored.page.pageNumber);
      expect(zoomed.offset.x, closeTo(anchored.offset.x, .01));
      expect(zoomed.offset.y, closeTo(anchored.offset.y, .01));
      await controller.goTo(
        controller.calcMatrixFor(documentPoint + const Offset(0, 35)),
        duration: Duration.zero,
      );
      await _frames(tester);
      final scrolled = _hitAt(controller, tester.getCenter(marker));
      expect(scrolled.page.pageNumber, anchored.page.pageNumber);
      expect(scrolled.offset.x, closeTo(anchored.offset.x, .01));
      expect(scrolled.offset.y, closeTo(anchored.offset.y, .01));
      await _menuAction(tester, 'הסר סמן קריאה');
      expect(marker, findsNothing);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('text remains selectable outside marker, bookView=$bookView', (
      tester,
    ) async {
      final tab = await mount(tester, bookView: bookView);
      final controller = tab.pdfViewerController;
      await _menuAction(tester, 'הצג סמן קריאה');
      final marker = find.byKey(_markerKey);
      final page = _hitAt(controller, tester.getCenter(marker)).page;
      final text = (await tester.runAsync(page.loadStructuredText))!;
      final first = text.fullText.indexOf(_line);
      expect(first, greaterThanOrEqualTo(0));
      Offset character(int index) {
        final rect = text.charRects[index];
        return controller.documentToGlobal(
          PdfPoint(
            (rect.left + rect.right) / 2,
            (rect.top + rect.bottom) / 2,
          ).toOffsetInDocument(
            page: page,
            pageRect: controller.layout.pageLayouts[page.pageNumber - 1],
          ),
        )!;
      }

      final start = character(first);
      final end = character(first + _line.length - 1);
      final markerRect = tester.getRect(marker);
      expect(markerRect.contains(start), isFalse);
      expect(markerRect.contains(end), isFalse);
      final before = tester.getCenter(marker);
      final mouse = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      for (var step = 1; step <= 5; step++) {
        await mouse.moveTo(Offset.lerp(start, end, step / 5)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await mouse.up();
      await _frames(tester);
      final selection = controller.textSelectionDelegate;
      expect(
        await tester.runAsync(selection.getSelectedText),
        contains('Reading this line'),
      );
      expect(
        selection.textSelectionPointRange!.start.text.pageNumber,
        page.pageNumber,
      );
      expect(
        selection.textSelectionPointRange!.end.text.pageNumber,
        page.pageNumber,
      );
      expect(tester.getCenter(marker), before);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets('rotated page keeps its source point through zoom and layout', (
    tester,
  ) async {
    final tab = await mount(tester, rotateSecondPage: true);
    final controller = tab.pdfViewerController;
    await _menuAction(tester, 'הצג סמן קריאה');
    final marker = find.byKey(_markerKey);
    final before = tester.getCenter(marker);
    expect(_hitAt(controller, before).page.rotation.index, 1);
    final mouse = await tester.startGesture(
      before,
      kind: PointerDeviceKind.mouse,
    );
    const delta = Offset(40, 25);
    await mouse.moveBy(delta);
    await tester.pump();
    await mouse.up();
    await _frames(tester);
    expect((tester.getCenter(marker) - before - delta).distance, lessThan(1));
    final anchored = _hitAt(controller, tester.getCenter(marker));
    await controller.goTo(
      controller.calcMatrixFor(
        controller.globalToDocument(tester.getCenter(marker))!,
        zoom: controller.currentZoom * 1.3,
      ),
      duration: Duration.zero,
    );
    await _frames(tester);
    var current = _hitAt(controller, tester.getCenter(marker));
    expect(current.offset.x, closeTo(anchored.offset.x, .01));
    expect(current.offset.y, closeTo(anchored.offset.y, .01));
    await tester.tap(find.byTooltip('בחר מצב תצוגה'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('תצוגת ספר'));
    await _frames(tester, 20);
    expect(
      (tester.element(find.byType(PdfViewer)).read<PdfBookBloc>().state
              as PdfBookLoaded)
          .layoutMode
          .isBookView,
      isTrue,
    );
    current = _hitAt(controller, tester.getCenter(marker));
    expect(current.page.pageNumber, anchored.page.pageNumber);
    expect(current.page.rotation.index, 1);
    expect(current.offset.x, closeTo(anchored.offset.x, .01));
    expect(current.offset.y, closeTo(anchored.offset.y, .01));
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('marker responds to keyboard and is cleared with its document', (
    tester,
  ) async {
    final tab = await mount(tester);
    final controller = tab.pdfViewerController;
    await _menuAction(tester, 'הצג סמן קריאה');
    final marker = find.byKey(_markerKey);
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('סמן קריאה ב־PDF'), findsOneWidget);
    } finally {
      semantics.dispose();
    }
    final before = tester.getCenter(marker);
    final focus = find.descendant(of: marker, matching: find.byType(Focus));
    expect(focus, findsWidgets);
    await tester.tap(marker);
    await tester.pump();
    expect(tester.widget<Focus>(focus.first).focusNode!.hasFocus, isTrue);
    final matrix = controller.value.clone();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(tester.getCenter(marker), before);
    expect(controller.value, matrix);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(tester.getCenter(marker).dy, greaterThan(before.dy));
    expect(controller.value, matrix);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _frames(tester);
    expect(marker, findsNothing);
    await _menuAction(tester, 'הצג סמן קריאה');
    expect(marker, findsOneWidget);
    final params = tester.widget<PdfViewer>(find.byType(PdfViewer)).params;
    params.onDocumentChanged!(null);
    await _frames(tester);
    expect(marker, findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'scroll preserves its page; one action places it on the new page',
    (
      tester,
    ) async {
      final tab = await mount(tester);
      final file = File(tab.book.path);
      final originalPdf = await tester.runAsync(file.readAsBytes);
      final controller = tab.pdfViewerController;
      await _menuAction(tester, 'הצג סמן קריאה');
      final marker = find.byKey(_markerKey);
      final original = _hitAt(controller, tester.getCenter(marker));
      expect(original.page.pageNumber, 2);
      await controller.goToPage(pageNumber: 4, duration: Duration.zero);
      await _frames(tester);
      expect(marker.hitTestable(), findsNothing);
      await controller.goToPage(pageNumber: 2, duration: Duration.zero);
      await _frames(tester);
      final returned = _hitAt(controller, tester.getCenter(marker));
      expect(returned.page.pageNumber, original.page.pageNumber);
      expect(returned.offset.x, closeTo(original.offset.x, .01));
      expect(returned.offset.y, closeTo(original.offset.y, .01));
      await controller.goToPage(pageNumber: 4, duration: Duration.zero);
      await _frames(tester);
      await _menuAction(tester, 'העבר סמן קריאה לכאן');
      expect(marker.hitTestable(), findsOneWidget);
      expect(_hitAt(controller, tester.getCenter(marker)).page.pageNumber, 4);
      expect(await tester.runAsync(file.readAsBytes), originalPdf);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('a drag from a hidden tab cannot move its restored marker', (
    tester,
  ) async {
    final tab = await mount(tester);
    await _menuAction(tester, 'הצג סמן קריאה');
    final marker = find.byKey(_markerKey);
    final mouse = await tester.startGesture(
      tester.getCenter(marker),
      pointer: 17,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(20, 10));
    await tester.pump();
    final position = tester.getCenter(marker);
    final tabs = tester.element(find.byType(PdfViewer)).read<TabsBloc>();
    final other = PdfBookTab(
      book: PdfBook(title: 'ספר אחר', path: '${directory.path}/other.pdf'),
      pageNumber: 1,
    );
    // ignore: invalid_use_of_visible_for_testing_member
    tabs.emit(TabsState(tabs: [tab, other], currentTabIndex: 1));
    await _frames(tester);
    expect(marker, findsNothing);
    // ignore: invalid_use_of_visible_for_testing_member
    tabs.emit(TabsState(tabs: [tab, other], currentTabIndex: 0));
    await _frames(tester);
    expect(marker, findsOneWidget);
    expect(tester.getCenter(marker), position);
    await mouse.moveBy(const Offset(40, 35));
    await mouse.up();
    await _frames(tester);
    expect(tester.getCenter(marker), position);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('page edges keep the complete marker reachable', (tester) async {
    final tab = await mount(tester);
    await _menuAction(tester, 'הצג סמן קריאה');
    final marker = find.byKey(_markerKey);
    final controller = tab.pdfViewerController;
    final hit = _hitAt(controller, tester.getCenter(marker));
    final page = controller.layout.pageLayouts[hit.page.pageNumber - 1];
    final pageTopLeft = controller.documentToGlobal(page.topLeft)!;
    final pageBottomRight = controller.documentToGlobal(page.bottomRight)!;
    final mouse = await tester.startGesture(
      tester.getCenter(marker),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveTo(pageTopLeft - const Offset(100, 100));
    await tester.pump();
    expect(
      tester.getTopLeft(marker).dx,
      greaterThanOrEqualTo(pageTopLeft.dx - .01),
    );
    expect(
      tester.getTopLeft(marker).dy,
      greaterThanOrEqualTo(pageTopLeft.dy - .01),
    );
    await mouse.moveTo(pageBottomRight + const Offset(100, 100));
    await tester.pump();
    expect(
      tester.getBottomRight(marker).dx,
      lessThanOrEqualTo(pageBottomRight.dx + .01),
    );
    expect(
      tester.getBottomRight(marker).dy,
      lessThanOrEqualTo(pageBottomRight.dy + .01),
    );
    await mouse.up();
    await _frames(tester);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('touch moves the marker even in hand mode', (tester) async {
    final tab = await mount(tester, handMode: true);
    await _menuAction(tester, 'הצג סמן קריאה');
    final marker = find.byKey(_markerKey);
    final start = tester.getCenter(marker);
    final matrix = tab.pdfViewerController.value.clone();
    final touch = await tester.startGesture(start);
    await touch.moveBy(const Offset(60, 45));
    await tester.pump();
    await touch.up();
    await _frames(tester);
    expect(
      (tester.getCenter(marker) - start - const Offset(60, 45)).distance,
      lessThan(1),
    );
    expect(tab.pdfViewerController.value, matrix);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'trackpad over the handle scrolls without relocating the anchor',
    (
      tester,
    ) async {
      final tab = await mount(tester);
      final controller = tab.pdfViewerController;
      await _menuAction(tester, 'הצג סמן קריאה');
      final marker = find.byKey(_markerKey);
      final start = tester.getCenter(marker);
      final anchored = _hitAt(controller, start);
      final top = controller.visibleRect.top;
      final trackpad = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      await trackpad.panZoomStart(start);
      for (var step = 1; step <= 8; step++) {
        await trackpad.panZoomUpdate(start, pan: Offset(0, -10.0 * step));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await trackpad.panZoomEnd();
      await _frames(tester);
      expect(controller.visibleRect.top, greaterThan(top));
      final after = _hitAt(controller, tester.getCenter(marker));
      expect(after.page.pageNumber, anchored.page.pageNumber);
      expect(after.offset.x, closeTo(anchored.offset.x, .01));
      expect(after.offset.y, closeTo(anchored.offset.y, .01));
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('closing a drag on page four cannot affect a new one-page PDF', (
    tester,
  ) async {
    final original = await mount(tester);
    await original.pdfViewerController.goToPage(
      pageNumber: 4,
      duration: Duration.zero,
    );
    await _frames(tester);
    await _menuAction(tester, 'הצג סמן קריאה');
    final marker = find.byKey(_markerKey);
    expect(
      _hitAt(
        original.pdfViewerController,
        tester.getCenter(marker),
      ).page.pageNumber,
      4,
    );
    final mouse = await tester.startGesture(
      tester.getCenter(marker),
      pointer: 37,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(20, 10));
    await tester.pump();
    final replacement = await mount(tester, pageCount: 1);
    expect(replacement.pdfViewerController.pageCount, 1);
    expect(marker, findsNothing);
    await mouse.moveBy(const Offset(40, 35));
    await mouse.up();
    await _frames(tester);
    expect(marker, findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
