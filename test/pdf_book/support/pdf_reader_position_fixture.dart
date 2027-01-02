import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../../helpers/memory_settings_cache.dart';
import '../../test_helpers/pdf_document_dispose.dart';
import '../../test_helpers/stub_settings_bloc.dart';

class PdfReaderPositionFixture {
  late Directory _directory;

  PdfReaderPositionFixture({Future<void> Function(Directory)? prepare}) {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    late Directory suiteDirectory;
    final originalModulePath = Pdfrx.pdfiumModulePath;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    setUpAll(() async {
      suiteDirectory = Directory.systemTemp.createTempSync(
        'otzaria-pdf-position-',
      );
      final moduleName = Platform.isWindows
          ? 'pdfium.dll'
          : Platform.isMacOS
          ? 'libpdfium_dart.dylib'
          : 'libpdfium.so';
      Pdfrx.pdfiumModulePath = File(
        'build/native_assets/${Platform.operatingSystem}/$moduleName',
      ).absolute.path;
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => suiteDirectory.path,
      );
      await pdfrxFlutterInitialize();
      await prepare?.call(suiteDirectory);
    });

    setUp(() async {
      await Settings.init(cacheProvider: MemorySettingsCache());
      _directory = suiteDirectory.createTempSync('reader-');
      messenger.setMockMethodCallHandler(channel, (_) async => _directory.path);
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      _directory.deleteSync(recursive: true);
    });

    tearDownAll(() {
      Pdfrx.pdfiumModulePath = originalModulePath;
      messenger.setMockMethodCallHandler(channel, null);
      suiteDirectory.deleteSync(recursive: true);
    });
  }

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
    List<int>? pdfBytes,
    void Function(PdfBookTab)? configureTab,
    Future<void>? perBookSettingsBlockedUntil,
    bool isCompact = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final file = File('${_directory.path}/book.pdf');
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      if (pdfBytes != null) {
        await file.writeAsBytes(pdfBytes);
        return;
      }
      final pdf = pw.Document();
      for (var i = 0; i < pages.length; i++) {
        pdf.addPage(
          pw.Page(pageFormat: pages[i], build: (_) => pw.Text('${i + 1}')),
        );
      }
      await file.writeAsBytes(await pdf.save());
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
        theme: isCompact ? ThemeData(extensions: [AppDensity.compact]) : null,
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
    final controller = tester
        .widget<PdfViewer>(find.byType(PdfViewer))
        .controller!;
    final document = controller.document;
    await tester.pumpWidget(const SizedBox.shrink(), duration: Duration.zero);
    await disposePdfDocument(tester, document);
    await tester.pump(const Duration(milliseconds: 200));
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
