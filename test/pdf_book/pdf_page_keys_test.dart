// PageDown/PageUp מדפדפים בקורא ה-PDF כמו ←/→ (issue #3272).
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/book_common/view/reader_book_title.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/models/pdf_headings.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_bloc.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_event.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_state.dart';
import 'package:otzaria/pdf_book/models/pdf_reading_location.dart';
import 'package:otzaria/pdf_book/view/book_view_turn_button.dart';
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart'
    show PdfLayoutMode;
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/view/pane_drag_handle.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../helpers/memory_settings_cache.dart';
import '../helpers/pdf_viewer_mounted.dart';
import '../support/golden_fonts.dart';
import '../test_helpers/empty_tabs_repository.dart';
import '../test_helpers/fake_commentary_library_provider.dart';
import '../test_helpers/pdf_document_dispose.dart';
import '../test_helpers/stub_settings_bloc.dart';

class _PageCommentaryProvider extends FakeCommentaryLibraryProvider {
  @override
  Future<String> getLinkContent(Link link) async =>
      link.index2 == 1 ? 'פירוש עמוד ח לבדיקה' : 'פירוש עמוד ט לבדיקה';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  final originalModulePath = Pdfrx.pdfiumModulePath;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    directory = Directory.systemTemp.createTempSync('otzaria-pdf-page-keys-');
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
    ShortcutHelper.isMacForTesting = null;
    Pdfrx.pdfiumModulePath = originalModulePath;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    directory.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester tester, {int rounds = 10}) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<(PdfBookBloc, PdfBookTab)> pumpBook(
    WidgetTester tester, {
    bool mixedWidths = false,
    ThemeData? theme,
    TextDirection? direction,
    Size size = const Size(1600, 1000),
    double? paneWidth,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final file = File('${directory.path}/book.pdf');
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      final pdf = pw.Document();
      for (var i = 0; i < 12; i++) {
        pdf.addPage(
          pw.Page(
            pageFormat: mixedWidths && i == 9
                ? const PdfPageFormat(1200, 842)
                : PdfPageFormat.a4,
            build: (_) => pw.Text('page ${i + 1}'),
          ),
        );
      }
      await file.writeAsBytes(await pdf.save());
    });
    final tab = PdfBookTab(
      book: PdfBook(title: 'ספר בדיקה', path: file.path),
      pageNumber: 1,
    );
    final tabsBloc = TabsBloc(repository: EmptyTabsRepository());
    // ignore: invalid_use_of_visible_for_testing_member
    tabsBloc.emit(TabsState(tabs: [tab], currentTabIndex: 0));
    final settings = StubSettingsBloc();
    final tour = TourCubit();
    addTearDown(tabsBloc.close);
    addTearDown(settings.close);
    addTearDown(tour.close);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        builder: direction == null
            ? null
            : (_, child) => Directionality(
                textDirection: direction,
                child: child!,
              ),
        localizationsDelegates: const [
          mui.DefaultMaterialLocalizations.delegate,
        ],
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<TourCubit>.value(value: tour),
          ],
          child: paneWidth == null
              ? PdfBookScreen(tab: tab)
              // חלונית בטאב מפוצל: ידית הגרירה בפריטי ההתחלה, והתפריטים
              // נפתחים מחוץ לחלונית.
              : Align(
                  alignment: Alignment.topCenter,
                  child: SizedBox(
                    width: paneWidth,
                    child: PaneDragHandleScope(
                      pane: tab,
                      enabled: true,
                      child: PdfBookScreen(tab: tab),
                    ),
                  ),
                ),
        ),
      ),
    );
    final bloc = await pumpUntilPdfViewer(tester);
    for (var i = 0; i < 100 && bloc.state is! PdfBookLoaded; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(bloc.state, isA<PdfBookLoaded>());
    await settle(tester, rounds: 30);
    return (bloc, tab);
  }

  Future<void> dragIntoViewer(WidgetTester tester) async {
    await tester.dragFrom(
      tester.getCenter(find.byType(PdfViewer)),
      const Offset(0, -60),
    );
    await settle(tester, rounds: 5);
    final readerFocus = Focus.of(tester.element(find.byType(PdfViewer)));
    expect(readerFocus.hasFocus, isTrue);
    expect(readerFocus.hasPrimaryFocus, isFalse);
  }

  final artifacts = Platform.environment['ISSUE4859_SCREENSHOTS'];
  for (final size in [const Size(360, 900), const Size(1600, 1000)]) {
    for (final palette
        in artifacts == null ? ['light'] : ['light', 'dark', 'white']) {
      testWidgets('הכותרת והמפרשים עוברים רק כשנשאר פס צר בגלילה (#4859) '
          '${size.width.toInt()} $palette', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final platform = debugDefaultTargetPlatformOverride;
        ThemeData? theme;
        if (artifacts != null) {
          debugDefaultTargetPlatformOverride = TargetPlatform.windows;
          addTearDown(() => debugDefaultTargetPlatformOverride = platform);
          await tester.runAsync(() async {
            await loadGoldenFonts();
            await (FontLoader(
                  'FrankRuhlCLM',
                )..addFont(rootBundle.load('fonts/FrankRuehlCLM-Medium.ttf')))
                .load();
            await (FontLoader('NotoRashiHebrew')..addFont(
                  rootBundle.load(
                    'fonts/NotoRashiHebrew-VariableFont_wght.ttf',
                  ),
                ))
                .load();
          });
          final seed = palette == 'white'
              ? AppSeedColors.white
              : AppSeedColors.defaultLight;
          final colors = AppThemeData.createColorScheme(
            seed,
            palette == 'dark' ? Brightness.dark : Brightness.light,
          );
          theme = AppThemeData.light(
            colors,
            compactMenuMode: false,
            variant: AppThemeVariant.ofSeed(seed),
          );
        }
        final repository = DataRepository.instance;
        final previousLibrary = repository.cachedLibraryFutureForTesting;
        repository.library = Future.value(Library(categories: []));
        addTearDown(() {
          if (previousLibrary == null) {
            repository.invalidateLibraryCache();
          } else {
            repository.library = previousLibrary;
          }
        });
        final (bloc, tab) = await pumpBook(
          tester,
          theme: theme,
          direction: TextDirection.rtl,
          size: size,
        );
        final controller = tab.pdfViewerController;
        final document = controller.document;
        final manager = LibraryProviderManager.instance;
        final provider = _PageCommentaryProvider();
        manager.seedMappingsForTesting(
          mapping: {
            BookCompositeKey.create(
              title: 'מפרש בדיקה',
              categoryId: 1,
              fileType: 'txt',
            ): provider,
          },
          providers: [provider],
        );
        Link.clearContentCache();
        try {
          tab.outline.value = [
            for (final (page, title) in [
              (1, 'דף ח:'),
              (2, 'דף ט.'),
              (3, 'דף ט:'),
            ])
              PdfOutlineNode(
                title: title,
                dest: PdfDest(page, PdfDestCommand.fit, null),
                children: const [],
              ),
          ];
          tab.pdfHeadings = PdfHeadings(
            bookTitle: tab.book.title,
            headingsMap: {
              'דף ח:': 1,
              'דף ט.': 201,
              'דף ט:': 401,
            },
          );
          tab.links = [
            for (final (line, target, title) in [(1, 1, 'ח:'), (201, 2, 'ט.')])
              Link(
                heRef: 'מפרש בדיקה, דף $title',
                index1: line,
                path2: 'מפרש בדיקה.txt',
                index2: target,
                targetCategoryId: 1,
                targetFileType: 'txt',
                connectionType: 'COMMENTARY',
              ),
          ];
          tab.linksAreComplete = true;
          tab.activeCommentators = {'מפרש בדיקה'};
          bloc.add(const ToggleRightPane(show: true));
          await settle(tester);
          await controller.goToPage(pageNumber: 3, duration: Duration.zero);
          await settle(tester);

          Future<void> showFrom(double top) async {
            final first = controller.layout.pageLayouts.first;
            await controller.goTo(
              controller.calcMatrixFor(
                Offset(first.center.dx, top + 300),
                zoom: controller.viewSize.height / 600,
              ),
              duration: Duration.zero,
            );
            await settle(tester, rounds: 20);
          }

          final first = controller.layout.pageLayouts.first;
          await showFrom(first.top);
          expect(tab.currentTextLineNumber, 1);
          expect(find.text('פירוש עמוד ח לבדיקה'), findsOneWidget);

          await showFrom(first.bottom - 200);
          if (artifacts != null) {
            await expectLater(
              find.byType(PdfBookScreen),
              matchesGoldenFile(
                '$artifacts/$palette-${size.width.toInt()}.png',
              ),
            );
          }
          expect(controller.pageNumber, 1);
          expect(tab.pageNumber, 1);
          expect(tab.currentTitle.value, 'דף ח:');
          expect(tab.currentTextLineNumber, 1);
          expect(find.text('פירוש עמוד ח לבדיקה'), findsOneWidget);

          await showFrom(first.bottom - 40);
          expect(controller.pageNumber, 2);
          expect(tab.pageNumber, 2);
          expect(tab.currentTitle.value, 'דף ט.');
          expect(tab.currentTextLineNumber, 201);
          expect(find.text('פירוש עמוד ט לבדיקה'), findsOneWidget);
          expect(find.text('פירוש עמוד ח לבדיקה'), findsNothing);

          await showFrom(first.bottom - 200);
          expect(controller.pageNumber, 1);
          expect(tab.currentTitle.value, 'דף ח:');
          expect(tab.currentTextLineNumber, 1);
          expect(find.text('פירוש עמוד ח לבדיקה'), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await disposePdfDocument(tester, document);
          manager.resetForTesting();
          Link.clearContentCache();
          debugDefaultTargetPlatformOverride = platform;
        }
      });
    }
  }

  testWidgets('חץ אנכי קוטע ניווט פעיל וגולל צעד אחד', (tester) async {
    final (_, tab) = await pumpBook(tester);
    final controller = tab.pdfViewerController;
    final document = controller.document;
    try {
      await controller.goToPage(pageNumber: 4, duration: Duration.zero);
      Focus.of(tester.element(find.byType(PdfViewer))).requestFocus();
      await tester.pump();

      final destination = controller.value.clone();
      final start = destination.getTranslation();
      destination.setTranslationRaw(start.x, start.y - 450, start.z);
      unawaited(
        controller.goTo(destination, duration: const Duration(seconds: 1)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      final beforeArrow = controller.value.getTranslation().y;

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      for (var frame = 0; frame < 70; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(
        controller.value.getTranslation().y,
        closeTo(beforeArrow - 100, 1),
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await disposePdfDocument(tester, document);
    }
  });

  for (final isMac in [false, true]) {
    testWidgets(
      'חיפוש PDF מכבד פריסה עברית וקיצור מותאם: mac=$isMac (issue #3498)',
      (tester) async {
        ShortcutHelper.isMacForTesting = isMac;
        final (bloc, tab) = await pumpBook(tester);
        final document = tab.pdfViewerController.document;
        final modifier = isMac
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        final physicalModifier = isMac
            ? PhysicalKeyboardKey.metaLeft
            : PhysicalKeyboardKey.controlLeft;
        Future<void> hideSearch() async {
          bloc.add(const ToggleLeftPane(false));
          await settle(tester, rounds: 3);
          await dragIntoViewer(tester);
          expect((bloc.state as PdfBookLoaded).showLeftPane, isFalse);
        }

        Future<void> pressHebrewSearch() async {
          // The raw Android/Windows test key-code tables do not contain Hebrew
          // letters. KeyData also reaches FocusManager, unlike calling
          // HardwareKeyboard.handleKeyEvent directly.
          final received =
              <(PhysicalKeyboardKey, LogicalKeyboardKey, bool, bool)>[];
          KeyEventResult observe(KeyEvent event) {
            if (event is KeyDownEvent &&
                event.physicalKey == PhysicalKeyboardKey.keyF) {
              final keyboard = HardwareKeyboard.instance;
              received.add((
                event.physicalKey,
                event.logicalKey,
                keyboard.isControlPressed,
                keyboard.isMetaPressed,
              ));
            }
            return KeyEventResult.ignored;
          }

          void send(
            ui.KeyEventType type,
            PhysicalKeyboardKey physical,
            LogicalKeyboardKey logical,
          ) {
            // Match PluginHostShortcuts' embedder path. Synthesized events are
            // dispatched immediately without waiting for a raw-key message.
            // ignore: deprecated_member_use
            ServicesBinding.instance.keyEventManager.handleKeyData(
              ui.KeyData(
                timeStamp: Duration(
                  microseconds: DateTime.now().microsecondsSinceEpoch,
                ),
                type: type,
                physical: physical.usbHidUsage,
                logical: logical.keyId,
                character: null,
                synthesized: true,
              ),
            );
          }

          FocusManager.instance.addEarlyKeyEventHandler(observe);
          try {
            send(ui.KeyEventType.down, physicalModifier, modifier);
            send(
              ui.KeyEventType.down,
              PhysicalKeyboardKey.keyF,
              const LogicalKeyboardKey(0x05db),
            );
            send(
              ui.KeyEventType.up,
              PhysicalKeyboardKey.keyF,
              const LogicalKeyboardKey(0x05db),
            );
            send(ui.KeyEventType.up, physicalModifier, modifier);
          } finally {
            FocusManager.instance.removeEarlyKeyEventHandler(observe);
          }
          expect(
            received,
            [
              (
                PhysicalKeyboardKey.keyF,
                const LogicalKeyboardKey(0x05db),
                !isMac,
                isMac,
              ),
            ],
            reason: 'The Hebrew key and its modifier must reach FocusManager.',
          );
          expect(HardwareKeyboard.instance.physicalKeysPressed, isEmpty);
          await settle(tester, rounds: 3);
        }

        try {
          await hideSearch();
          await pressHebrewSearch();
          expect((bloc.state as PdfBookLoaded).showLeftPane, isTrue);
          expect(
            tester
                .widget<TabBarView>(find.byType(TabBarView))
                .controller!
                .index,
            1,
          );
          expect(
            tester
                .widget<EditableText>(
                  find.byWidgetPredicate(
                    (widget) =>
                        widget is EditableText &&
                        widget.controller == tab.searchController,
                  ),
                )
                .focusNode
                .hasFocus,
            isTrue,
          );

          await Settings.setValue(
            ShortcutValidator.currentWindowSearchKey,
            'f6',
          );
          await hideSearch();
          await pressHebrewSearch();
          expect((bloc.state as PdfBookLoaded).showLeftPane, isFalse);
          await tester.sendKeyEvent(LogicalKeyboardKey.f6);
          await settle(tester, rounds: 3);
          expect((bloc.state as PdfBookLoaded).showLeftPane, isTrue);

          await Settings.setValue(ShortcutValidator.currentWindowSearchKey, '');
          await hideSearch();
          await pressHebrewSearch();
          await tester.sendKeyEvent(LogicalKeyboardKey.f6);
          await settle(tester, rounds: 3);
          expect((bloc.state as PdfBookLoaded).showLeftPane, isFalse);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await disposePdfDocument(tester, document);
        }
      },
    );
  }

  for (final shifted in [false, true]) {
    final shortcut = shifted ? 'shift+f' : 'f';
    testWidgets('קיצור חיפוש PDF "$shortcut" נשמר להקלדה בשדה', (
      tester,
    ) async {
      ShortcutHelper.isMacForTesting = false;
      await Settings.setValue(
        ShortcutValidator.currentWindowSearchKey,
        shortcut,
      );
      final (bloc, tab) = await pumpBook(tester);
      final document = tab.pdfViewerController.document;

      Future<bool> pressF({bool shift = false, bool control = false}) async {
        if (control) {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        }
        if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        final handled = await tester.sendKeyDownEvent(
          LogicalKeyboardKey.keyF,
          character: shift ? 'F' : 'f',
        );
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
        if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        if (control) {
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        }
        return handled;
      }

      try {
        bloc.add(const ToggleLeftPane(false));
        await settle(tester, rounds: 3);
        await dragIntoViewer(tester);
        expect((bloc.state as PdfBookLoaded).showLeftPane, isFalse);
        expect(ShortcutHelper.isEditingText, isFalse);
        expect(await pressF(shift: shifted), isTrue);
        await settle(tester, rounds: 3);
        expect((bloc.state as PdfBookLoaded).showLeftPane, isTrue);

        final searchField = find.byWidgetPredicate(
          (widget) =>
              widget is EditableText &&
              widget.controller == tab.searchController,
        );
        await tester.enterText(searchField, 'ערך ');
        await tester.pump();
        expect(ShortcutHelper.isEditingText, isTrue);
        expect(
          await pressF(shift: shifted),
          isFalse,
          reason:
              'Printable search shortcuts must reach text input while editing.',
        );
        // Widget tests deliver platform text input separately from key events.
        final typed = 'ערך ${shifted ? 'F' : 'f'}';
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: typed,
            selection: TextSelection.collapsed(offset: typed.length),
          ),
        );
        await tester.pump();
        expect(tab.searchController.text, typed);

        await Settings.setValue(ShortcutValidator.currentWindowSearchKey, 'f6');
        final functionKeyHandled = await tester.sendKeyDownEvent(
          LogicalKeyboardKey.f6,
        );
        await tester.sendKeyUpEvent(LogicalKeyboardKey.f6);
        expect(functionKeyHandled, isTrue);
        await Settings.setValue(
          ShortcutValidator.currentWindowSearchKey,
          'ctrl+f',
        );
        expect(await pressF(control: true), isTrue);
        expect(tab.searchController.text, typed);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await disposePdfDocument(tester, document);
      }
    });
  }

  testWidgets('קדימה ב־PDF מתעדכן מהמתאר ומדלג פעם אחת כשהחץ מוחזק', (
    tester,
  ) async {
    await Settings.setValue(
      ShortcutValidator.fitPdfViewKey,
      'alt+arrowright',
    );
    final (_, tab) = await pumpBook(tester);
    final controller = tab.pdfViewerController;
    final document = controller.document;
    try {
      await dragIntoViewer(tester);
      final zoomBefore = controller.currentZoom;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await settle(tester, rounds: 10);
      expect(controller.currentZoom, isNot(closeTo(zoomBefore, 0.01)));

      await Settings.setValue(ShortcutValidator.fitPdfViewKey, '');
      await Settings.setValue(
        ShortcutValidator.nextPdfLocationKey,
        'alt+arrowright',
      );
      final start = PdfReadingLocation.capture(controller)!;
      final ahead = PdfReadingLocation(
        pageNumber: 6,
        pageOffset: start.pageOffset,
        zoom: start.zoom,
      );
      tab.navigationHistory.remember(start);
      expect(tab.navigationHistory.takePrevious(ahead), start);
      tab.outline.value = null;
      await tester.pump();
      final forward = find.byKey(const ValueKey('pdf-forward-location'));
      String tooltip() => tester.widget<BarButton>(forward).tooltip;
      expect(tooltip(), 'מעבר קדימה אל עמוד 6');
      // #7665: "קדימה" צמוד ל"חזרה", ולא בין פעולות הסיום.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('pdf_actions')),
          matching: forward,
        ),
        findsNothing,
      );
      final backRect = tester.getRect(
        find.byKey(const ValueKey('pdf-back-location')),
      );
      final forwardRect = tester.getRect(forward);
      expect(forwardRect.left - backRect.right, inInclusiveRange(0, 12));

      tab.outline.value = [
        PdfOutlineNode(
          title: 'כותרת חדשה',
          dest: PdfDest(6, PdfDestCommand.fit, null),
          children: const [],
        ),
      ];
      await tester.pump();
      expect(tooltip(), 'מעבר קדימה אל כותרת חדשה');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await settle(tester, rounds: 5);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await settle(tester, rounds: 15);
      expect(controller.pageNumber, 6);
      expect(tab.navigationHistory.last?.pageNumber, start.pageNumber);
      expect(forward, findsNothing);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await settle(tester, rounds: 5);
      expect(controller.pageNumber, start.pageNumber);
      expect(tab.navigationHistory.next?.pageNumber, 6);

      final beforeLink = Matrix4.copy(controller.value);
      final direct = controller.goToPage(pageNumber: 8);
      await settle(tester, rounds: 15);
      await direct;
      final directView = controller.visibleRect;
      await controller.goTo(beforeLink, duration: Duration.zero);
      await settle(tester, rounds: 3);
      final previousLocation = PdfReadingLocation.capture(controller);

      final tabs = tester.element(find.byType(PdfViewer)).read<TabsBloc>();
      tabs.add(
        OpenOrFocusTab(
          PdfBookTab(book: tab.book, pageNumber: 8),
          navigateToPositionIfReused: true,
        ),
      );
      await settle(tester, rounds: 15);
      expect(
        (controller.visibleRect.center - directView.center).distance,
        lessThan(0.01),
      );
      expect(tab.navigationHistory.next, isNull);
      expect(tab.navigationHistory.last, previousLocation);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await disposePdfDocument(tester, document);
    }
  });

  // חלונית PDF צרה בטאב מפוצל (210 חיצוני = 208 לתוכן אחרי מסגרת PaneCard),
  // RTL וטקסט ×1.3, עם היסטוריית קדימה: אין גלישה, ו"קדימה" נגיש ומנווט —
  // ליד "חזרה" כשיש מקום, אחרת מ"עוד" כמו קודם (issue #7665).
  for (final width in [208.0, 320.0, 360.0]) {
    testWidgets('קדימה ב־PDF בחלונית מפוצלת ${width.toInt()} בלי גלישה '
        '(issue #7665)', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      // מחשב (כפתורי סרגל של 40), כמו בבדיקה של המתחזק.
      final platform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = platform);
      final (_, tab) = await pumpBook(
        tester,
        direction: TextDirection.rtl,
        size: const Size(900, 800),
        paneWidth: width,
      );
      final controller = tab.pdfViewerController;
      final document = controller.document;
      try {
        final backButton = find.byKey(const ValueKey('pdf-back-location'));
        final backRect = tester.getRect(backButton);
        final navIcon = find
            .descendant(
              of: find.byType(NavPanelToggleButton),
              matching: find.byType(Icon),
            )
            .first;
        final navFocus = Focus.of(tester.element(navIcon));
        final navRect = tester.getRect(navIcon);
        navFocus.requestFocus();
        await tester.pump();
        expect(navFocus.hasPrimaryFocus, isTrue);
        final start = PdfReadingLocation.capture(controller)!;
        tab.navigationHistory.remember(start);
        expect(
          tab.navigationHistory.takePrevious(
            PdfReadingLocation(
              pageNumber: 6,
              pageOffset: start.pageOffset,
              zoom: start.zoom,
            ),
          ),
          start,
        );
        await settle(tester, rounds: 5);
        expect(tester.takeException(), isNull);
        expect(navFocus.hasPrimaryFocus, isTrue);
        expect(tester.getRect(navIcon), navRect);
        expect(tester.getRect(backButton), backRect);

        final forward = find
            .byKey(const ValueKey('pdf-forward-location'))
            .hitTestable();
        if (width > 208) {
          expect(forward, findsOneWidget);
          expect(
            backRect.left - tester.getRect(forward).right,
            inInclusiveRange(0, 12),
          );
          await tester.tap(forward);
        } else {
          expect(forward, findsNothing);
          await tester.tap(
            find
                .descendant(
                  of: find.byType(AppTopBar),
                  matching: find.byTooltip('עוד פעולות'),
                )
                .hitTestable()
                .first,
          );
          await settle(tester, rounds: 5);
          await tester.tap(find.text('מעבר קדימה אל עמוד 6'));
        }
        await settle(tester, rounds: 15);
        expect(controller.pageNumber, 6);
        expect(tab.navigationHistory.next, isNull);
        expect(tester.getRect(navIcon), navRect);
        expect(tester.getRect(backButton), backRect);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await disposePdfDocument(tester, document);
      }
    });
  }

  // חלונית PDF צרה עם ידית גרירה, RTL: ברוחבים 248–264 "קדימה" ליד "חזרה"
  // דחק את שדה מספר הדף ("הזן מספר דף") עד שלא היה אפשר ללחוץ עליו. "קדימה"
  // נשאר בסרגל רק כשהשדה עדיין נלחץ; אחרת הוא עובר ל"עוד" (issue #7665).
  for (final scale in [1.0, 1.3]) {
    testWidgets('שדה מספר הדף נשאר נלחץ כש"קדימה" מופיע, טקסט ×$scale '
        '(issue #7665)', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final platform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = platform);
      for (var width = 248.0; width <= 264; width += 4) {
        final (_, tab) = await pumpBook(
          tester,
          direction: TextDirection.rtl,
          size: const Size(900, 800),
          paneWidth: width,
        );
        final controller = tab.pdfViewerController;
        final document = controller.document;
        try {
          final field = find.byTooltip('הזן מספר דף').hitTestable();
          expect(field, findsOneWidget, reason: 'בלי היסטוריה, רוחב $width');
          final before = tester.getRect(field).width;

          final start = PdfReadingLocation.capture(controller)!;
          tab.navigationHistory.remember(start);
          tab.navigationHistory.takePrevious(
            PdfReadingLocation(
              pageNumber: 6,
              pageOffset: start.pageOffset,
              zoom: start.zoom,
            ),
          );
          await settle(tester, rounds: 5);
          expect(tester.takeException(), isNull);

          expect(field, findsOneWidget, reason: 'עם "קדימה", רוחב $width');
          expect(
            tester.getRect(field).width,
            greaterThanOrEqualTo(math.min(before, kMinInteractiveDimension)),
            reason: 'רוחב $width',
          );
          final inline = find
              .byKey(const ValueKey('pdf-forward-location'))
              .hitTestable();
          if (inline.evaluate().isEmpty) {
            await tester.tap(
              find
                  .descendant(
                    of: find.byType(AppTopBar),
                    matching: find.byTooltip('עוד פעולות'),
                  )
                  .hitTestable()
                  .first,
            );
            await settle(tester, rounds: 5);
            await tester.tap(find.text('מעבר קדימה אל עמוד 6'));
          } else {
            await tester.tap(inline);
          }
          await settle(tester, rounds: 15);
          expect(controller.pageNumber, 6, reason: 'רוחב $width');
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await disposePdfDocument(tester, document);
        }
      }
    });
  }

  // אותה חלונית ברוחבים רגילים יותר: "קדימה" ליד "חזרה" בכל רוחב שבו לשדה
  // מספר הדף נשארים לידו לפחות 48 פיקסלים, כמו בסבב 2 (d03495da6). ההחלטה
  // לפי המרכז בפועל, אחרי שפעולות הסיום תפסו את מקומן, ולא לפי הערכה שמניחה
  // אותן בגודלן המזערי: אחרת ב-424–472 "קדימה" קפץ ל"עוד" וחזר (issue #7665).
  for (final scale in [1.0, 1.3]) {
    testWidgets('"קדימה" ליד "חזרה" בכל רוחב שבו השדה נשאר נלחץ, 296–520, '
        'טקסט ×$scale (issue #7665)', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final platform = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = platform);
      final folded = <double>[];
      for (var width = 296.0; width <= 520; width += 8) {
        final (_, tab) = await pumpBook(
          tester,
          direction: TextDirection.rtl,
          size: const Size(900, 800),
          paneWidth: width,
        );
        final controller = tab.pdfViewerController;
        final document = controller.document;
        try {
          final start = PdfReadingLocation.capture(controller)!;
          tab.navigationHistory.remember(start);
          tab.navigationHistory.takePrevious(
            PdfReadingLocation(
              pageNumber: 6,
              pageOffset: start.pageOffset,
              zoom: start.zoom,
            ),
          );
          await settle(tester, rounds: 5);
          expect(tester.takeException(), isNull);
          final field = find.byTooltip('הזן מספר דף').hitTestable();
          final inline = find
              .byKey(const ValueKey('pdf-forward-location'))
              .hitTestable();
          if (inline.evaluate().isEmpty) {
            folded.add(width);
          } else {
            expect(field, findsOneWidget, reason: 'רוחב $width');
            expect(
              tester.getRect(field).width,
              greaterThanOrEqualTo(kMinInteractiveDimension),
              reason: 'רוחב $width',
            );
          }
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await disposePdfDocument(tester, document);
        }
      }
      expect(folded, everyElement(lessThan(312)));
    });
  }

  testWidgets('דפדוף בתצוגת ספר מעדכן את הכותרת לפי המתאר הנוכחי', (
    tester,
  ) async {
    final (bloc, tab) = await pumpBook(tester);
    final document = tab.pdfViewerController.document;

    PdfOutlineNode heading(String title, int page) => PdfOutlineNode(
      title: title,
      dest: PdfDest(page, PdfDestCommand.fit, null),
      children: const [],
    );

    Future<void> turnTo(LogicalKeyboardKey key, int page, String title) async {
      await tester.sendKeyEvent(key);
      await settle(tester, rounds: 20);
      expect(tab.pageNumber, page);
      // כותרת ארוכה עשויה להציג את שם הספר ואת המיקום בנפרד (#891).
      expect(
        find.descendant(
          of: find.byType(AppTopBar),
          matching: find.byWidgetPredicate(
            (widget) => widget is ReaderBookTitle && widget.title == title,
          ),
        ),
        findsOneWidget,
      );
    }

    try {
      bloc.add(const SetLayoutMode(PdfLayoutMode.bookView));
      await settle(tester, rounds: 30);
      await tester.tapAt(tester.getCenter(find.byType(PdfViewer)));
      await settle(tester, rounds: 3);
      tab.outline.value = [heading('פרק ראשון', 2), heading('פרק שני', 3)];
      await turnTo(
        LogicalKeyboardKey.pageDown,
        2,
        'ספר בדיקה, פרק ראשון — פרק שני',
      );

      tab.outline.value = null;
      await turnTo(LogicalKeyboardKey.pageDown, 4, 'ספר בדיקה');

      tab.outline.value = [heading('פרק חלופי', 3)];
      await turnTo(LogicalKeyboardKey.pageUp, 2, 'ספר בדיקה, פרק חלופי');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await disposePdfDocument(tester, document);
    }
  });

  for (final bookView in [false, true]) {
    testWidgets(
      'PageDown לעמוד הבא ו-PageUp לקודם, Alt+PageDown אינו מדפדף: '
      'bookView=$bookView (issue #3272)',
      (tester) async {
        final (bloc, tab) = await pumpBook(tester);
        final controller = tab.pdfViewerController;
        final document = controller.document;
        try {
          if (bookView) {
            bloc.add(const SetLayoutMode(PdfLayoutMode.bookView));
            await settle(tester, rounds: 30);
          }
          // לחיצה באזור הקריאה, כמו המשתמש.
          await tester.tapAt(tester.getCenter(find.byType(PdfViewer)));
          await settle(tester, rounds: 3);
          expect(controller.pageNumber, 1);

          await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
          await settle(tester, rounds: 20);
          expect(controller.pageNumber, 2);

          await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
          await settle(tester, rounds: 20);
          expect(controller.pageNumber, 1);

          await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
          await settle(tester, rounds: 20);
          expect(controller.pageNumber, 1, reason: 'Alt+PageDown שייך לקיצור');
          // גרירה מעבירה את הפוקוס ל-pdfrx; גם שם מדפדפים כמו בחץ (זוג עמודים).
          await dragIntoViewer(tester);
          for (final modifier in [
            LogicalKeyboardKey.shiftLeft,
            LogicalKeyboardKey.controlLeft,
            LogicalKeyboardKey.altLeft,
            LogicalKeyboardKey.metaLeft,
          ]) {
            await tester.sendKeyDownEvent(modifier);
            await tester.sendKeyDownEvent(LogicalKeyboardKey.pageDown);
            await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageDown);
            await tester.sendKeyUpEvent(LogicalKeyboardKey.pageDown);
            await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
            await tester.sendKeyUpEvent(modifier);
            await settle(tester, rounds: 3);
            expect(controller.pageNumber, 1, reason: '$modifier שייך לקיצורים');
          }
          for (var i = 0; i < 2; i++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
            await settle(tester, rounds: 20);
          }
          expect(controller.pageNumber, bookView ? 4 : 3);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await disposePdfDocument(tester, document);
        }
      },
    );
    for (final (next, previous) in [
      (LogicalKeyboardKey.pageDown, LogicalKeyboardKey.pageUp),
      (LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowRight),
    ]) {
      testWidgets(
        'החזקת ${next.keyLabel}/${previous.keyLabel} אחרי גרירה ממשיכה '
        'לדפדף: bookView=$bookView',
        (tester) async {
          final (bloc, tab) = await pumpBook(tester);
          final controller = tab.pdfViewerController;
          final document = controller.document;
          try {
            if (bookView) {
              bloc.add(const SetLayoutMode(PdfLayoutMode.bookView));
              await settle(tester, rounds: 30);
            }
            await dragIntoViewer(tester);
            await tester.sendKeyDownEvent(next);
            await settle(tester, rounds: 20);
            for (var i = 0; i < 3; i++) {
              await tester.sendKeyRepeatEvent(next);
              await settle(tester, rounds: 20);
            }
            await tester.sendKeyUpEvent(next);
            expect(controller.pageNumber, bookView ? 8 : 5);

            await tester.sendKeyDownEvent(previous);
            await settle(tester, rounds: 20);
            for (var i = 0; i < 3; i++) {
              await tester.sendKeyRepeatEvent(previous);
              await settle(tester, rounds: 20);
            }
            await tester.sendKeyUpEvent(previous);
            expect(controller.pageNumber, 1);
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await disposePdfDocument(tester, document);
          }
        },
      );
    }
  }

  testWidgets('שחרור חץ בספרון שומר על הדפדוף של החץ הייעודי', (tester) async {
    final (bloc, tab) = await pumpBook(tester);
    final controller = tab.pdfViewerController;
    final document = controller.document;
    const arrowLeft = LogicalKeyboardKey.arrowLeft;
    const numpad = PhysicalKeyboardKey.numpad4;
    try {
      bloc.add(const SetLayoutMode(PdfLayoutMode.bookView));
      await settle(tester, rounds: 30);
      await dragIntoViewer(tester);
      await tester.sendKeyDownEvent(arrowLeft, platform: 'windows');
      await settle(tester, rounds: 20);
      await tester.sendKeyDownEvent(
        arrowLeft,
        platform: 'windows',
        physicalKey: numpad,
      );
      await settle(tester, rounds: 20);
      expect(controller.pageNumber, 4);

      await tester.sendKeyUpEvent(
        arrowLeft,
        platform: 'windows',
        physicalKey: numpad,
      );
      await tester.sendKeyRepeatEvent(arrowLeft, platform: 'windows');
      await settle(tester, rounds: 20);
      expect(controller.pageNumber, 6);
      await tester.sendKeyUpEvent(arrowLeft, platform: 'windows');
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await disposePdfDocument(tester, document);
    }
  });

  testWidgets('צירופי חצים שומרים דפדוף וקיצור מותאם אחרי גרירה', (
    tester,
  ) async {
    ShortcutHelper.isMacForTesting = false;
    await Settings.setValue(
      ShortcutValidator.zoomInKey,
      'ctrl+shift+arrowleft',
    );
    final (_, tab) = await pumpBook(tester);
    final controller = tab.pdfViewerController;
    final document = controller.document;
    try {
      await dragIntoViewer(tester);
      for (final modifier in [
        LogicalKeyboardKey.shiftLeft,
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.metaLeft,
      ]) {
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
        await tester.sendKeyUpEvent(modifier);
        await settle(tester, rounds: 10);
      }
      expect(controller.pageNumber, 7);
      final zoom = controller.currentZoom;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester, rounds: 10);
      expect(controller.pageNumber, 7);
      expect(controller.currentZoom, isNot(closeTo(zoom, .01)));
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpWidget(const SizedBox.shrink());
      await disposePdfDocument(tester, document);
    }
  });

  for (final (key, start, target) in [
    (LogicalKeyboardKey.arrowLeft, 1, 5),
    (LogicalKeyboardKey.arrowRight, 10, 6),
  ]) {
    for (final pressAgain in [false, true]) {
      testWidgets(
        'שחרור ${key.keyLabel} שומר יעד פעיל ב-PDF רגיל: tapAgain=$pressAgain',
        (tester) async {
          final (_, tab) = await pumpBook(tester);
          final controller = tab.pdfViewerController;
          final document = controller.document;
          try {
            if (start != 1) {
              await controller.goToPage(
                pageNumber: start,
                duration: Duration.zero,
              );
              await settle(tester, rounds: 5);
            }
            await dragIntoViewer(tester);
            expect(controller.pageNumber, start);
            await tester.sendKeyDownEvent(key);
            await settle(tester, rounds: 8);
            for (var i = 0; i < 3; i++) {
              await tester.sendKeyRepeatEvent(key);
              await tester.pump(const Duration(milliseconds: 30));
            }
            await tester.sendKeyUpEvent(key);
            await tester.pump(const Duration(milliseconds: 40));
            if (pressAgain) await tester.sendKeyEvent(key);
            await settle(tester, rounds: 30);
            final step = key == LogicalKeyboardKey.arrowLeft ? 1 : -1;
            expect(controller.pageNumber, target + (pressAgain ? step : 0));

            for (var i = 0; i < 15; i++) {
              await tester.sendKeyEvent(key);
            }
            await settle(tester, rounds: 20);
            expect(controller.pageNumber, step == 1 ? 12 : 1);
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pump(const Duration(seconds: 4));
            await tester.pumpWidget(const SizedBox.shrink());
            await disposePdfDocument(tester, document);
          }
        },
      );
    }
  }

  for (final mode in [PdfLayoutMode.bookView, PdfLayoutMode.bookViewNoCover]) {
    for (final key in [
      LogicalKeyboardKey.pageDown,
      LogicalKeyboardKey.arrowLeft,
    ]) {
      testWidgets(
        'שחרור ${key.keyLabel} מבטל תור ולחיצות קצרות נשמרות: $mode',
        (tester) async {
          final (bloc, tab) = await pumpBook(tester);
          final controller = tab.pdfViewerController;
          final document = controller.document;
          final firstTarget = mode == PdfLayoutMode.bookView ? 2 : 3;
          try {
            bloc.add(SetLayoutMode(mode));
            await settle(tester, rounds: 30);
            await dragIntoViewer(tester);
            await tester.sendKeyDownEvent(key);
            for (var i = 0; i < 3; i++) {
              await tester.sendKeyRepeatEvent(key);
            }
            await tester.sendKeyUpEvent(key);
            await settle(tester, rounds: 30);
            expect(controller.pageNumber, firstTarget);

            await tester.sendKeyEvent(key);
            await settle(tester, rounds: 20);
            expect(controller.pageNumber, firstTarget + 2);
            await tester.sendKeyEvent(key);
            await tester.sendKeyEvent(key);
            await settle(tester, rounds: 30);
            expect(
              controller.pageNumber,
              firstTarget + 6,
              reason: 'לחיצות קצרות נשמרות בתור בלי דפדוף כפול',
            );

            final previous = key == LogicalKeyboardKey.pageDown
                ? LogicalKeyboardKey.pageUp
                : LogicalKeyboardKey.arrowRight;
            await tester.sendKeyEvent(previous);
            await tester.sendKeyEvent(previous);
            await tester.sendKeyEvent(previous);
            await tester.sendKeyEvent(previous);
            await tester.sendKeyEvent(previous);
            await settle(tester, rounds: 40);
            expect(controller.pageNumber, 1);
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pump(const Duration(seconds: 4));
            await tester.pumpWidget(const SizedBox.shrink());
            await disposePdfDocument(tester, document);
          }
        },
      );
    }
  }

  // ב-PDF מוגדל מעבר לרוחב המסך ←/→ גוללים בתוך העמוד, ומדפדפים רק בקצה.
  for (final key in [
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
  ]) {
    testWidgets(
      'PDF מוגדל: ${key.keyLabel} גולל עד קצה העמוד ורק אז מדפדף (issue #5790)',
      (tester) async {
        final (_, tab) = await pumpBook(tester, mixedWidths: true);
        final controller = tab.pdfViewerController;
        final document = controller.document;
        final towardLeft = key == LogicalKeyboardKey.arrowLeft;
        try {
          await controller.goToPage(pageNumber: 6, duration: Duration.zero);
          await settle(tester, rounds: 5);
          await dragIntoViewer(tester);
          final pageRect = controller.layout.pageLayouts[5];
          final widthZoom = controller.viewSize.width / pageRect.width;
          await controller.setZoom(
            pageRect.center,
            widthZoom * 0.9,
            duration: Duration.zero,
          );
          await settle(tester, rounds: 5);
          expect(controller.pageNumber, 6);
          expect(controller.visibleRect.left, lessThan(pageRect.left));
          expect(controller.visibleRect.right, greaterThan(pageRect.right));
          expect(
            controller.visibleRect.width,
            lessThan(controller.layout.documentSize.width),
          );
          await tester.sendKeyEvent(key);
          await settle(tester, rounds: 10);
          expect(controller.pageNumber, towardLeft ? 7 : 5);

          await controller.goToPage(pageNumber: 6, duration: Duration.zero);
          await controller.setZoom(
            pageRect.center,
            widthZoom * 2,
            duration: Duration.zero,
          );
          await settle(tester, rounds: 5);
          final page = controller.pageNumber!;
          final opposite = towardLeft
              ? LogicalKeyboardKey.arrowRight
              : LogicalKeyboardKey.arrowLeft;
          final beforeReversal = controller.visibleRect.left;
          await tester.sendKeyDownEvent(key);
          await tester.sendKeyUpEvent(key);
          await tester.sendKeyDownEvent(opposite);
          await tester.sendKeyUpEvent(opposite);
          await settle(tester, rounds: 5);
          expect(controller.visibleRect.left, closeTo(beforeReversal, 0.5));

          final startLeft = controller.visibleRect.left;
          await tester.sendKeyEvent(key);
          await settle(tester, rounds: 10);
          expect(controller.pageNumber, page, reason: 'החץ גולל ולא מדפדף');
          // צעד של 100 פיקסלים במסך; visibleRect נמדד ביחידות המסמך.
          final moved =
              (controller.visibleRect.left - startLeft) *
              controller.currentZoom;
          expect(towardLeft ? -moved : moved, closeTo(100, 1));

          // החזקה עם חזרות מקש גוללת בלי לצבור דפדופים.
          await tester.sendKeyDownEvent(key);
          for (var i = 0; i < 3; i++) {
            await tester.sendKeyRepeatEvent(key);
            await tester.pump(const Duration(milliseconds: 30));
          }
          await tester.sendKeyUpEvent(key);
          await settle(tester, rounds: 10);
          expect(controller.pageNumber, page);

          // לחיצות נוספות מגיעות לקצה העמוד בלי לדפדף.
          bool atEdge() => towardLeft
              ? (controller.visibleRect.left - pageRect.left).abs() < 0.5
              : (controller.visibleRect.right - pageRect.right).abs() < 0.5;
          for (var i = 0; i < 40 && !atEdge(); i++) {
            await tester.sendKeyEvent(key);
            await settle(tester, rounds: 6);
            expect(controller.pageNumber, page);
          }
          expect(atEdge(), isTrue);

          await tester.sendKeyDownEvent(key);
          await settle(tester, rounds: 10);
          expect(controller.pageNumber, towardLeft ? page + 1 : page - 1);
          await tester.sendKeyRepeatEvent(key);
          await tester.sendKeyUpEvent(key);
          await settle(tester, rounds: 10);
          expect(controller.pageNumber, towardLeft ? page + 2 : page - 2);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pump(const Duration(seconds: 4));
          await tester.pumpWidget(const SizedBox.shrink());
          await disposePdfDocument(tester, document);
        }
      },
    );
  }

  testWidgets('PDF מוגדל: חץ הפוך מיד אחרי שחרור החץ הקודם אינו נבלע', (
    tester,
  ) async {
    final (_, tab) = await pumpBook(tester);
    final controller = tab.pdfViewerController;
    final document = controller.document;
    try {
      await controller.goToPage(pageNumber: 6, duration: Duration.zero);
      await settle(tester, rounds: 5);
      await dragIntoViewer(tester);
      await controller.setZoom(
        controller.centerPosition,
        controller.currentZoom * 2,
        duration: Duration.zero,
      );
      await settle(tester, rounds: 5);
      final page = controller.pageNumber!;
      final startLeft = controller.visibleRect.left;

      // לחיצה, שחרור ולחיצה הפוכה לפני פעימת הטיימר הבאה.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await settle(tester, rounds: 10);

      expect(controller.pageNumber, page);
      expect(
        (controller.visibleRect.left - startLeft) * controller.currentZoom,
        closeTo(0, 1),
        reason: 'הלחיצה על → מחזירה את הגלילה של ←',
      );
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpWidget(const SizedBox.shrink());
      await disposePdfDocument(tester, document);
    }
  });

  group('חץ אנכי מוחזק נעצר כשהפוקוס עוזב', () {
    /// מחזיק חץ למטה עד שהגלילה רצה, מבצע [interrupt] ובודק שהגלילה נעצרה
    /// ושהפוקוס לא נלקח בחזרה.
    Future<void> checkInterrupted(
      WidgetTester tester,
      Future<void> Function(PdfBookBloc bloc, PdfBookTab tab) interrupt, {
      Future<void> Function()? restore,
    }) async {
      final (bloc, tab) = await pumpBook(tester);
      final controller = tab.pdfViewerController;
      final document = controller.document;
      try {
        final viewer = Focus.of(tester.element(find.byType(PdfViewer)));
        viewer.requestFocus();
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
        final start = controller.value.getTranslation().y;
        await settle(tester, rounds: 5);
        expect(controller.value.getTranslation().y, lessThan(start));

        await interrupt(bloc, tab);
        await settle(tester, rounds: 3);
        final stopped = controller.value.getTranslation().y;
        final focus = FocusManager.instance.primaryFocus;
        expect(viewer.hasFocus, isFalse);
        await settle(tester, rounds: 8);
        // הצופה מאט עוד כמה פיקסלים; גלילה נמשכת הייתה עוברת כ-200.
        expect(controller.value.getTranslation().y, closeTo(stopped, 15));
        expect(FocusManager.instance.primaryFocus, same(focus));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
        await restore?.call();
        await settle(tester, rounds: 5);
        expect(controller.value.getTranslation().y, closeTo(stopped, 15));
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpWidget(const SizedBox.shrink());
        await disposePdfDocument(tester, document);
      }
    }

    testWidgets('דיאלוג שנפתח באמצע ההחזקה', (tester) async {
      await checkInterrupted(tester, (_, _) async {
        unawaited(
          showDialog<void>(
            context: tester.element(find.byType(PdfBookScreen)),
            builder: (_) => const AlertDialog(
              content: TextField(autofocus: true),
            ),
          ),
        );
        await tester.pump();
      });
    });

    testWidgets('לחיצה על שדה החיפוש באמצע ההחזקה', (tester) async {
      ShortcutHelper.isMacForTesting = false;
      await checkInterrupted(tester, (bloc, tab) async {
        bloc.add(const ToggleLeftPane(true));
        await settle(tester, rounds: 10);
        await tester.tap(
          find.descendant(
            of: find.byType(NavPanelTabHeader),
            matching: find.text('חיפוש'),
          ),
        );
      });
    });

    testWidgets('מעבר כרטיסייה באמצע ההחזקה', (tester) async {
      await checkInterrupted(tester, (_, tab) async {
        final tabs = tester
            .element(find.byType(PdfBookScreen))
            .read<TabsBloc>();
        final other = PdfBookTab(
          book: PdfBook(title: 'ספר אחר', path: '/other.pdf'),
          pageNumber: 1,
        );
        // ignore: invalid_use_of_visible_for_testing_member
        tabs.emit(TabsState(tabs: [tab, other], currentTabIndex: 1));
      });
    });

    testWidgets(
      'מעבר לחלון אחר באמצע ההחזקה',
      (tester) async {
        await checkInterrupted(
          tester,
          (_, _) async => tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          ),
          restore: () async => tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          ),
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  });

  for (final insideViewer in [false, true]) {
    final where = insideViewer ? 'אחרי גרירה בדף' : 'אחרי פתיחת הספר';

    testWidgets('חץ אנכי עם מקש צירוף אינו גולל ועובר לקיצורים, $where', (
      tester,
    ) async {
      ShortcutHelper.isMacForTesting = false;
      final (_, tab) = await pumpBook(tester);
      final controller = tab.pdfViewerController;
      final document = controller.document;
      final passed = <LogicalKeyboardKey>[];
      KeyEventResult late(KeyEvent event) {
        if (event is! KeyUpEvent &&
            (event.logicalKey == LogicalKeyboardKey.arrowDown ||
                event.logicalKey == LogicalKeyboardKey.arrowUp)) {
          passed.add(event.logicalKey);
        }
        return KeyEventResult.ignored;
      }

      FocusManager.instance.addLateKeyEventHandler(late);
      try {
        await controller.goToPage(pageNumber: 4, duration: Duration.zero);
        if (insideViewer) {
          await dragIntoViewer(tester);
        } else {
          Focus.of(tester.element(find.byType(PdfViewer))).requestFocus();
        }
        await settle(tester, rounds: 10);
        final start = controller.value.getTranslation().y;
        for (final modifier in [
          LogicalKeyboardKey.shiftLeft,
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.altLeft,
          LogicalKeyboardKey.metaLeft,
        ]) {
          for (final key in [
            LogicalKeyboardKey.arrowDown,
            LogicalKeyboardKey.arrowUp,
          ]) {
            passed.clear();
            await tester.sendKeyDownEvent(modifier);
            await tester.sendKeyDownEvent(key);
            await tester.sendKeyRepeatEvent(key);
            await tester.sendKeyUpEvent(key);
            await tester.sendKeyUpEvent(modifier);
            await settle(tester, rounds: 2);
            expect(
              controller.value.getTranslation().y,
              closeTo(start, 0.5),
              reason: '${modifier.keyLabel}+${key.keyLabel}',
            );
            expect(passed, [key, key]);
          }
        }

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await settle(tester, rounds: 5);
        expect(controller.value.getTranslation().y, lessThan(start - 50));
        expect(tester.takeException(), isNull);
      } finally {
        FocusManager.instance.removeLateKeyEventHandler(late);
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpWidget(const SizedBox.shrink());
        await disposePdfDocument(tester, document);
      }
    });

    for (final isMac in [false, true]) {
      testWidgets(
        'Home/End ו-${isMac ? 'Cmd' : 'Ctrl'}+Home/End לקצות הספר, $where',
        (tester) async {
          ShortcutHelper.isMacForTesting = isMac;
          final (_, tab) = await pumpBook(tester);
          final controller = tab.pdfViewerController;
          final document = controller.document;
          Future<void> press(
            LogicalKeyboardKey key, [
            LogicalKeyboardKey? modifier,
          ]) async {
            if (modifier != null) await tester.sendKeyDownEvent(modifier);
            await tester.sendKeyEvent(key);
            if (modifier != null) await tester.sendKeyUpEvent(modifier);
            await settle(tester, rounds: 10);
          }

          try {
            if (insideViewer) {
              await dragIntoViewer(tester);
            } else {
              Focus.of(tester.element(find.byType(PdfViewer))).requestFocus();
              await tester.pump();
            }
            final command = isMac
                ? LogicalKeyboardKey.metaLeft
                : LogicalKeyboardKey.controlLeft;
            for (final modifier in [command, null]) {
              await press(LogicalKeyboardKey.end, modifier);
              expect(controller.pageNumber, 12);
              // תחתית העמוד האחרון, לא רק ראשו.
              expect(
                controller.visibleRect.bottom,
                closeTo(controller.layout.pageLayouts.last.bottom, 40),
              );
              await press(LogicalKeyboardKey.home, modifier);
              expect(controller.pageNumber, 1);
            }
            // כמו לחצני הסרגל, הקפיצה נשמרת ב"חזרה למיקום הקודם".
            expect(tab.navigationHistory.last?.pageNumber, 12);

            await press(LogicalKeyboardKey.end, LogicalKeyboardKey.altLeft);
            expect(controller.pageNumber, 1);
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pump(const Duration(seconds: 4));
            await tester.pumpWidget(const SizedBox.shrink());
            await disposePdfDocument(tester, document);
          }
        },
      );
    }
  }

  testWidgets('קיצור שהוקצה ל-Ctrl+Home קודם לקפיצה לתחילת הספר', (
    tester,
  ) async {
    ShortcutHelper.isMacForTesting = false;
    await Settings.setValue(ShortcutValidator.zoomInKey, 'ctrl+home');
    final (_, tab) = await pumpBook(tester);
    final controller = tab.pdfViewerController;
    final document = controller.document;
    try {
      await controller.goToPage(pageNumber: 4, duration: Duration.zero);
      Focus.of(tester.element(find.byType(PdfViewer))).requestFocus();
      await settle(tester, rounds: 5);
      final zoom = controller.currentZoom;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester, rounds: 10);
      expect(controller.pageNumber, 4);
      expect(controller.currentZoom, greaterThan(zoom));
    } finally {
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpWidget(const SizedBox.shrink());
      await disposePdfDocument(tester, document);
    }
  });

  testWidgets('Ctrl+F מלשונית הניווט הפתוחה ממקד את שדה החיפוש', (
    tester,
  ) async {
    ShortcutHelper.isMacForTesting = false;
    final (bloc, tab) = await pumpBook(tester);
    final document = tab.pdfViewerController.document;
    FocusNode searchField() => tester
        .widget<EditableText>(
          find.byWidgetPredicate(
            (widget) =>
                widget is EditableText &&
                widget.controller == tab.searchController,
            skipOffstage: false,
          ),
        )
        .focusNode;
    Future<void> pressCtrlF() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester, rounds: 10);
    }

    try {
      // ביקור בשתי הלשוניות, כדי ששתיהן יישארו חיות.
      bloc.add(const ToggleLeftPane(false));
      await settle(tester, rounds: 5);
      await dragIntoViewer(tester);
      await pressCtrlF();
      expect(searchField().hasPrimaryFocus, isTrue);
      await tester.tap(find.text('ניווט'));
      await settle(tester, rounds: 10);
      expect(searchField().hasFocus, isFalse);

      for (var i = 0; i < 25; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(searchField().hasFocus, isFalse, reason: 'Tab מספר $i');
      }

      await dragIntoViewer(tester);
      await pressCtrlF();
      expect(searchField().hasPrimaryFocus, isTrue);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await disposePdfDocument(tester, document);
    }
  });

  testWidgets('לחצן דפדוף שקוף בתצוגת ספר אינו תחנת Tab', (tester) async {
    // חלון צר: הכפולה ממלאת את הרוחב, והלחצנים מופיעים רק בריחוף.
    final (bloc, tab) = await pumpBook(tester, size: const Size(900, 1000));
    final document = tab.pdfViewerController.document;
    try {
      bloc
        ..add(const ToggleLeftPane(false))
        ..add(const SetLayoutMode(PdfLayoutMode.bookView));
      await tab.pdfViewerController.goToPage(
        pageNumber: 4,
        duration: Duration.zero,
      );
      await settle(tester, rounds: 30);
      expect(find.byType(BookViewTurnButton), findsWidgets);
      bool turnButtonHasFocus() =>
          FocusManager.instance.primaryFocus!.context
              ?.findAncestorWidgetOfExactType<BookViewTurnButton>() !=
          null;
      final page = tab.pdfViewerController.pageNumber;
      for (var i = 0; i < 40; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(turnButtonHasFocus(), isFalse, reason: 'Tab מספר $i');
      }
      expect(tab.pdfViewerController.pageNumber, page);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpWidget(const SizedBox.shrink());
      await disposePdfDocument(tester, document);
    }
  });
}
