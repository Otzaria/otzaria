import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_state.dart';
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';
import 'package:otzaria/pdf_book/view/pdf_book_toc_dialog.dart';
import 'package:otzaria/navigation/view/reading_tabs_layout.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../helpers/memory_settings_cache.dart';
import '../helpers/pdf_viewer_mounted.dart';
import '../support/golden_fonts.dart';
import '../test_helpers/pdf_document_dispose.dart';
import '../test_helpers/stub_settings_bloc.dart';

const _bookTitle = 'ספר בדיקת מיקום';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadGoldenFonts();
    for (final family in ['Roboto', 'Rubik']) {
      await (FontLoader(
        family,
      )..addFont(rootBundle.load('fonts/Rubik-VariableFont_wght.ttf'))).load();
    }
  });
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  final originalModulePath = Pdfrx.pdfiumModulePath;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    directory = Directory.systemTemp.createTempSync('otzaria-pdf-location-');
    final moduleName = Platform.isWindows
        ? 'pdfium.dll'
        : Platform.isMacOS
        ? 'libpdfium_dart.dylib'
        : 'libpdfium.so';
    Pdfrx.pdfiumModulePath = File(
      'build/native_assets/${Platform.operatingSystem}/$moduleName',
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

  testWidgets('PDF location heading opens its outline picker (#2858)', (
    tester,
  ) async {
    final fixture = await _mountReader(tester, directory, withOutline: true);
    try {
      await tester.tap(_heading());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(AppDialogFrame), findsOneWidget);
      expect(find.text('דף ב.'), findsOneWidget);
      expect(find.text('דף ב:'), findsOneWidget);
    } finally {
      await fixture.dispose(tester);
    }
  });

  testWidgets('PDF without an outline leaves its heading selectable (#2858)', (
    tester,
  ) async {
    final fixture = await _mountReader(tester, directory, withOutline: false);
    try {
      await tester.tap(_heading());
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(AppDialogFrame), findsNothing);
      expect(fixture.tab.pdfViewerController.pageNumber, 1);
    } finally {
      await fixture.dispose(tester);
    }
  });

  for (final bookView in [false, true]) {
    testWidgets(
      'daf and amud use the destination page and retain zoom, bookView=$bookView (#2858)',
      (
        tester,
      ) async {
        final fixture = await _mountReader(
          tester,
          directory,
          withOutline: true,
          bookView: bookView,
        );
        try {
          final controller = fixture.tab.pdfViewerController;
          await controller.setZoom(
            controller.visibleRect.center,
            controller.currentZoom * 1.2,
            duration: Duration.zero,
          );
          await tester.pump();
          final zoom = controller.currentZoom;
          await tester.tap(_heading());
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.byType(AppDialogFrame), findsOneWidget);
          // It is the third outline row but maps to actual PDF page four.
          await tester.tap(find.text('דף ב:'));
          await _pumpNavigation(tester);
          expect(find.byType(AppDialogFrame), findsNothing);
          expect(controller.pageNumber, 4);
          expect(controller.currentZoom, closeTo(zoom, 0.0001));
          expect(fixture.tab.showLeftPane.value, isFalse);
          expect(fixture.tab.currentTitle.value, contains('דף ב:'));
        } finally {
          await fixture.dispose(tester);
        }
      },
    );
  }

  testWidgets(
    'cancel, Escape and barrier dismissal keep the PDF location (#2858)',
    (
      tester,
    ) async {
      final fixture = await _mountReader(tester, directory, withOutline: true);
      try {
        for (final method in ['cancel', 'escape', 'barrier']) {
          await tester.tap(_heading());
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.byType(AppDialogFrame), findsOneWidget);
          switch (method) {
            case 'cancel':
              await tester.tap(find.text('ביטול'));
            case 'escape':
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            case 'barrier':
              await tester.tapAt(const Offset(5, 100));
          }
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.byType(AppDialogFrame), findsNothing, reason: method);
          expect(fixture.tab.pdfViewerController.pageNumber, 1, reason: method);
        }
      } finally {
        await fixture.dispose(tester);
      }
    },
  );

  testWidgets(
    'dragging and copying the location title does not open the picker (#2858)',
    (
      tester,
    ) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final fixture = await _mountReader(tester, directory, withOutline: true);
      try {
        final heading = _heading();
        final fullTitle = tester.widget<Text>(heading).data!;
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: heading, matching: find.byType(RichText)),
        );
        final prefix = paragraph
            .getBoxesForSelection(
              const TextSelection(baseOffset: 0, extentOffset: 3),
            )
            .single
            .toRect();
        final gesture = await tester.startGesture(
          paragraph.localToGlobal(prefix.centerRight - const Offset(1, 0)),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveTo(
          paragraph.localToGlobal(prefix.centerLeft + const Offset(1, 0)),
        );
        await gesture.up();
        await tester.pump();
        final selection = paragraph.selections.single;
        expect(selection.isCollapsed, isFalse);
        expect(selection.start, 0);
        expect(selection.end, lessThan(fullTitle.length));
        final region = tester.state<SelectableRegionState>(
          find.descendant(
            of: find
                .ancestor(of: heading, matching: find.byType(AppSelectionArea))
                .first,
            matching: find.byType(SelectableRegion),
          ),
        );
        region.contextMenuButtonItems
            .firstWhere((item) => item.type == ContextMenuButtonType.copy)
            .onPressed!();
        await tester.pump();
        expect(copied, [selection.textInside(fullTitle)]);
        expect(find.byType(AppDialogFrame), findsNothing);
        region.selectAll(SelectionChangedCause.keyboard);
        await tester.pump();
        region.contextMenuButtonItems
            .firstWhere((item) => item.type == ContextMenuButtonType.copy)
            .onPressed!();
        await tester.pump();
        expect(copied.last, fullTitle);
      } finally {
        await fixture.dispose(tester);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'keyboard activation opens the picker and restores title focus (#2858)',
    (
      tester,
    ) async {
      final fixture = await _mountReader(tester, directory, withOutline: true);
      try {
        final title = find.byKey(const ValueKey('pdf-book-location-picker'));
        final focus = Focus.of(
          tester.element(
            find
                .descendant(of: title, matching: find.byType(LayoutBuilder))
                .first,
          ),
        );
        focus.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(AppDialogFrame), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(AppDialogFrame), findsNothing);
        expect(focus.hasFocus, isTrue);
      } finally {
        await fixture.dispose(tester);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'the PDF heading in a combined view opens the same picker (#2858)',
    (
      tester,
    ) async {
      final fixture = await _mountReader(
        tester,
        directory,
        withOutline: true,
        combined: true,
      );
      try {
        await tester.tap(_heading());
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(AppDialogFrame), findsOneWidget);
        await tester.tap(find.text('דף ב.'));
        await _pumpNavigation(tester);
        expect(fixture.tab.pdfViewerController.pageNumber, 2);
      } finally {
        await fixture.dispose(tester);
      }
    },
  );
  testWidgets(
    'relocating tabs preserves the mounted PDF, reading center and selection (#2858)',
    (
      tester,
    ) async {
      final placement = ValueNotifier('top');
      final fixture = await _mountReader(
        tester,
        directory,
        withOutline: true,
        tabsPlacement: placement,
      );
      try {
        final originalState = tester.state(find.byType(PdfBookScreen));
        final originalViewer = tester.state(find.byType(PdfViewer));
        final controller = fixture.tab.pdfViewerController;
        final document = controller.document;
        await tester.tap(_heading());
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('דף ב:'));
        await _pumpNavigation(tester);
        expect(controller.pageNumber, 4, reason: 'initial navigation');
        final text = (await tester.runAsync(
          document.pages[3].loadStructuredText,
        ))!;
        final range = PdfTextSelectionRange.fromPoints(
          PdfTextSelectionPoint(text, 0),
          PdfTextSelectionPoint(text, text.charRects.length - 1),
        );
        await controller.textSelectionDelegate.setTextSelectionPointRange(
          range,
        );
        final selected = await tester.runAsync(
          controller.textSelectionDelegate.getSelectedText,
        );
        expect(selected, contains('page 4'));
        await _pumpNavigation(tester);
        expect(controller.pageNumber, 4, reason: 'initial selection');
        final readingCenter = controller.centerPosition;
        for (final value in ['side', 'bottom', 'top']) {
          placement.value = value;
          await _pumpNavigation(tester);
          expect(
            tester.state(find.byType(PdfBookScreen)),
            same(originalState),
            reason: value,
          );
          expect(
            tester.state(find.byType(PdfViewer)),
            same(originalViewer),
            reason: value,
          );
          expect(fixture.tab.pdfViewerController, same(controller));
          expect(controller.document, same(document));
          // Smart resize fits the new width around the same document center.
          // The topmost-page label can change when a page edge enters view.
          expect(
            (controller.centerPosition - readingCenter).distance,
            lessThan(0.01),
            reason: value,
          );
          expect(
            await tester.runAsync(
              controller.textSelectionDelegate.getSelectedText,
            ),
            selected,
            reason: value,
          );
        }
      } finally {
        await fixture.dispose(tester);
        placement.dispose();
      }
    },
  );

  for (final cancelFirst in [false, true]) {
    testWidgets(
      'late outline navigation closes only its own route, cancel=$cancelFirst (#2858)',
      (
        tester,
      ) async {
        final fixture = await _mountReader(
          tester,
          directory,
          withOutline: true,
        );
        final completion = Completer<void>();
        final targets = <int>[];
        try {
          final context = tester.element(find.byType(PdfBookScreen));
          unawaited(
            showPdfBookTocDialog(
              context: context,
              bookTitle: _bookTitle,
              outline: fixture.tab.outline.value!,
              controller: fixture.tab.pdfViewerController,
              onNavigateToPage: (page) {
                targets.add(page);
                return completion.future;
              },
            ),
          );
          await tester.pump(const Duration(milliseconds: 400));
          await tester.tap(find.text('דף ב:'));
          await tester.tap(find.text('דף ב:'));
          await tester.pump();
          expect(targets, [
            4,
          ], reason: 'a pending navigation is not started twice');
          if (cancelFirst) {
            await tester.tap(find.text('ביטול'));
            await tester.pump(const Duration(milliseconds: 400));
          }
          unawaited(
            showDialog<void>(
              context: context,
              builder: (_) => const AlertDialog(content: Text('דיאלוג אחר')),
            ),
          );
          await tester.pump(const Duration(milliseconds: 400));
          completion.complete();
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.text('דיאלוג אחר'), findsOneWidget);
          expect(
            find.byType(AppDialogFrame, skipOffstage: false),
            findsNothing,
          );
        } finally {
          if (!completion.isCompleted) completion.complete();
          await fixture.dispose(tester);
        }
      },
    );
  }

  for (final scenario in [
    (
      name: 'desktop-light',
      width: 1200.0,
      mobile: false,
      brightness: Brightness.light,
      seed: AppSeedColors.defaultLight,
    ),
    (
      name: 'mobile-dark',
      width: 360.0,
      mobile: true,
      brightness: Brightness.dark,
      seed: AppSeedColors.defaultDark,
    ),
    (
      name: 'mobile-white',
      width: 360.0,
      mobile: true,
      brightness: Brightness.light,
      seed: AppSeedColors.white,
    ),
  ]) {
    testWidgets(
      'visual PDF location picker ${scenario.name} (#2858)',
      (tester) async {
        final fixture = await _mountReader(
          tester,
          directory,
          withOutline: true,
          size: Size(scenario.width, 800),
          mobile: scenario.mobile,
          textScale: 1.3,
          brightness: scenario.brightness,
          seed: scenario.seed,
        );
        try {
          await tester.tap(_heading());
          await _pumpNavigation(tester);
          final before = Platform.environment['OTZARIA_2858_PHASE'] == 'before';
          expect(
            find.byType(AppDialogFrame),
            before ? findsNothing : findsOneWidget,
          );
          if (!before) {
            expect(find.text('דף ב:').hitTestable(), findsOneWidget);
            expect(find.text('ביטול').hitTestable(), findsOneWidget);
          }
          expect(tester.takeException(), isNull);
          await _capturePdf(tester, 'pdf-${scenario.name}');
        } finally {
          await fixture.dispose(tester);
        }
      },
      variant: TargetPlatformVariant.only(
        scenario.mobile ? TargetPlatform.android : TargetPlatform.windows,
      ),
    );
  }
}

Future<void> _capturePdf(WidgetTester tester, String name) async {
  final output = Platform.environment['OTZARIA_2858_CAPTURE_DIR'];
  if (output == null || output.isEmpty) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('pdf-2858-capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$output/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> _pumpNavigation(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 60));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
}

Finder _heading() => find.descendant(
  of: find.byType(AppTopBar),
  matching: find.textContaining(_bookTitle),
);

Future<_ReaderFixture> _mountReader(
  WidgetTester tester,
  Directory directory, {
  required bool withOutline,
  bool bookView = false,
  bool combined = false,
  Size size = const Size(1200, 800),
  bool mobile = false,
  double textScale = 1,
  Brightness brightness = Brightness.light,
  Color seed = AppSeedColors.defaultLight,
  ValueNotifier<String>? tabsPlacement,
}) async {
  DeviceChrome.debugMobileOverride = mobile;
  addTearDown(() => DeviceChrome.debugMobileOverride = null);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final file = File('${directory.path}/book.pdf');
  await tester.runAsync(() async {
    await pdfrxFlutterInitialize();
    final pdf = pw.Document();
    for (var i = 0; i < 5; i++) {
      final text = pw.Text('page ${i + 1}');
      final heading = withOutline
          ? {0: 'שער', 1: 'דף ב.', 3: 'דף ב:'}[i]
          : null;
      pdf.addPage(
        pw.Page(
          build: (_) => heading == null
              ? text
              : pw.Outline(name: 'h$i', title: heading, child: text),
        ),
      );
    }
    await file.writeAsBytes(await pdf.save());
  });
  final tab = PdfBookTab(
    book: PdfBook(title: _bookTitle, path: file.path),
    pageNumber: 1,
  );
  final tabs = TabsBloc(repository: _TabsRepository());
  // ignore: invalid_use_of_visible_for_testing_member
  tabs.emit(TabsState(tabs: [tab], currentTabIndex: 0));
  final settings = StubSettingsBloc(
    SettingsState.initial().copyWith(
      pdfBookViewByDefault: bookView,
    ),
  );
  final tour = TourCubit();
  final fixture = _ReaderFixture(tab, tabs, settings, tour);
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('pdf-2858-capture'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppThemeData.light(
          AppThemeData.createColorScheme(
            seed,
            brightness,
          ),
          compactMenuMode: size.width < 600 || size.height < 480,
          variant: AppThemeVariant.ofSeed(seed),
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        localizationsDelegates: const [
          mui.DefaultMaterialLocalizations.delegate,
        ],
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: MultiBlocProvider(
            providers: [
              BlocProvider<SettingsBloc>.value(value: settings),
              BlocProvider<TabsBloc>.value(value: tabs),
              BlocProvider<TourCubit>.value(value: tour),
            ],
            child: tabsPlacement == null
                ? PdfBookScreen(tab: tab, isInCombinedView: combined)
                : ValueListenableBuilder<String>(
                    valueListenable: tabsPlacement,
                    child: PdfBookScreen(tab: tab, isInCombinedView: combined),
                    builder: (_, placement, child) => ReadingTabsLayout(
                      showSideTabs: placement == 'side',
                      bottomBar: placement == 'bottom'
                          ? const SizedBox(height: 40)
                          : null,
                      child: child!,
                    ),
                  ),
          ),
        ),
      ),
    ),
  );
  final bloc = await pumpUntilPdfViewer(tester);
  for (var i = 0; i < 100; i++) {
    if (bloc.state is PdfBookLoaded && tab.outline.value != null) break;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(bloc.state, isA<PdfBookLoaded>());
  expect(tab.outline.value, isNotNull);
  await tester.pump(const Duration(milliseconds: 100));
  return fixture;
}

class _ReaderFixture {
  _ReaderFixture(this.tab, this.tabs, this.settings, this.tour);

  final PdfBookTab tab;
  final TabsBloc tabs;
  final StubSettingsBloc settings;
  final TourCubit tour;

  Future<void> dispose(WidgetTester tester) async {
    final document = tab.pdfViewerController.document;
    await tester.pumpWidget(const SizedBox.shrink());
    await disposePdfDocument(tester, document);
    await tester.runAsync(() async {
      await tabs.close();
      await settings.close();
      await tour.close();
    });
  }
}

class _TabsRepository implements TabsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #loadTabs) return [];
    if (invocation.memberName == #loadCurrentTabIndex) return 0;
    return Future<void>.value();
  }
}
