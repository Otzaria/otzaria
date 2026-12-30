import 'dart:async';
import 'dart:io';
import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../helpers/memory_settings_cache.dart';
import '../helpers/pdf_non_embedded_hebrew_fixture.dart';
import '../test_helpers/pdf_document_dispose.dart';
import '../test_helpers/stub_settings_bloc.dart';

/// העמוד שהקורא מחזיק (כותרת, ניווט, מיקום שמור) הוא העמוד שעל המסך.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  final originalModulePath = Pdfrx.pdfiumModulePath;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    directory = Directory.systemTemp.createTempSync('otzaria-pdf-position-');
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

  Future<void> settle(WidgetTester tester, int rounds) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> pumpUntil(
    WidgetTester tester,
    bool Function() condition, {
    String Function()? diagnostics,
  }) async {
    for (var i = 0; i < 200 && !condition(); i++) {
      await settle(tester, 1);
    }
    expect(condition(), isTrue, reason: diagnostics?.call());
  }

  Future<PdfBookTab> pumpReader(
    WidgetTester tester,
    List<PdfPageFormat> pages, {
    int initialPage = 1,
    bool openLeftPane = false,
    bool bookView = false,
    String fileName = 'book.pdf',
    List<int>? sourceBytes,
    void Function(PdfBookTab)? configureTab,
    Future<void>? perBookSettingsBlockedUntil,
  }) async {
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final file = File('${directory.path}/$fileName');
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      if (sourceBytes != null) {
        await file.writeAsBytes(sourceBytes);
      } else {
        final pdf = pw.Document();
        for (var i = 0; i < pages.length; i++) {
          pdf.addPage(
            pw.Page(pageFormat: pages[i], build: (_) => pw.Text('${i + 1}')),
          );
        }
        await file.writeAsBytes(await pdf.save());
      }
    });
    final tab = PdfBookTab(
      book: PdfBook(title: 'ספר בדיקה', path: file.path),
      pageNumber: initialPage,
      openLeftPane: openLeftPane,
    );
    configureTab?.call(tab);
    if (perBookSettingsBlockedUntil != null) {
      unawaited(
        PerBookSettings.runLockedForKey(
          PerBookSettings.bookKey(tab.book),
          () => perBookSettingsBlockedUntil,
        ),
      );
    }
    final tabsBloc = TabsBloc(repository: _TabsRepository());
    // ignore: invalid_use_of_visible_for_testing_member
    tabsBloc.emit(TabsState(tabs: [tab], currentTabIndex: 0));
    final settings = StubSettingsBloc(
      bookView
          ? SettingsState.initial().copyWith(
              pdfBookViewByDefault: true,
              enablePerBookSettings: false,
            )
          : null,
    );
    final tour = TourCubit();
    addTearDown(tabsBloc.close);
    addTearDown(settings.close);
    addTearDown(tour.close);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          mui.DefaultMaterialLocalizations.delegate,
        ],
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TabsBloc>.value(value: tabsBloc),
            BlocProvider<TourCubit>.value(value: tour),
          ],
          child: PdfBookScreen(tab: tab),
        ),
      ),
    );
    await pumpUntil(tester, () => tab.documentRef.value != null);
    return tab;
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// מספר הפיקסלים הכהים בפריים האחרון של הצפיין.
  Future<int> viewerInk(WidgetTester tester) async {
    final view = tester.binding.renderViews.first;
    // ignore: invalid_use_of_protected_member
    final layer = view.layer! as OffsetLayer;
    final dpr = tester.view.devicePixelRatio;
    final logical = tester.getRect(find.byType(PdfViewer));
    final bounds = logical.topLeft * dpr & logical.size * dpr;
    final pixels = await tester.runAsync(() async {
      final image = await layer.toImage(bounds, pixelRatio: 1 / dpr);
      final data = await image.toByteData();
      image.dispose();
      return data!;
    });
    var ink = 0;
    for (var i = 0; i < pixels!.lengthInBytes; i += 4) {
      if (pixels.getUint8(i) < 100 &&
          pixels.getUint8(i + 1) < 100 &&
          pixels.getUint8(i + 2) < 100) {
        ink++;
      }
    }
    return ink;
  }

  testWidgets('שחזור PDF מציג גופנים בלי הבהוב בשני מצבי התצוגה', (
    tester,
  ) async {
    for (final bookView in [false, true]) {
      await Settings.setValue(
        SettingsRepository.keyPdfBookViewByDefault,
        bookView,
      );
      await Settings.setValue(
        SettingsRepository.keyEnablePerBookSettings,
        false,
      );
      final published = <PdfDocument>[];
      final releases = <void Function()>[];
      final tab = await pumpReader(
        tester,
        const [],
        initialPage: 9,
        bookView: bookView,
        fileName: 'book-$bookView.pdf',
        sourceBytes: nonEmbeddedHebrewPdf(
          'Restored6568${bookView ? 'Book' : 'Regular'}',
          blankLeadingPages: 8,
          blankTrailingPages: 30,
          trailingFontName: 'Hidden6568${bookView ? 'Book' : 'Regular'}',
          fixedPitch: false,
          variedBlankPages: true,
        ),
        configureTab: (tab) {
          final observedRefs = <PdfDocumentRef>{};
          void observe() {
            final ref = tab.documentRef.value;
            if (ref == null || !observedRefs.add(ref)) return;
            final listenable = ref.resolveListenable();
            void observeDocument() {
              final document = listenable.document;
              if (document != null && !published.contains(document)) {
                published.add(document);
              }
            }

            observeDocument();
            final release = listenable.addListener(observeDocument);
            releases.add(release);
            addTearDown(release);
          }

          tab.documentRef.addListener(observe);
          releases.add(() => tab.documentRef.removeListener(observe));
          addTearDown(() => tab.documentRef.removeListener(observe));
        },
      );
      try {
        final controller = tab.pdfViewerController;
        await pumpUntil(
          tester,
          () =>
              controller.isReady &&
              controller.visibleRenderState.value ==
                  PdfVisibleRenderState.ready,
        );
        await settle(tester, 2);
        // רענון אחד לכל היותר, והעמוד המוצג נשאר מצויר בכל פריים שלו.
        final ink = [await viewerInk(tester)];
        for (var i = 0; i < 60; i++) {
          await settle(tester, 1);
          ink.add(await viewerInk(tester));
        }
        expect(ink.first, greaterThan(100));
        expect(
          ink.reduce(min),
          greaterThan(ink.first * 0.7),
          reason: 'documents=${published.length} ink=$ink',
        );
        expect(published.length, lessThanOrEqualTo(2));
        final text = await tester.runAsync(
          () => controller.document.pages[8].loadStructuredText(),
        );
        expect(text!.fullText, contains('שלום'));
        expect(
          controller.visibleRect.overlaps(controller.layout.pageLayouts[8]),
          isTrue,
        );
      } finally {
        final document = tab.pdfViewerController.document;
        for (final release in releases.reversed) {
          release();
        }
        await unmount(tester);
        await disposePdfDocument(tester, document);
      }
    }
  });
}

class _TabsRepository implements TabsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #loadTabs) return [];
    if (invocation.memberName == #loadCurrentTabIndex) return 0;
    return Future<void>.value();
  }
}
