import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/models/books.dart';
import 'package:flutter/gestures.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_bloc.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_state.dart';
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/pdf_book/view/pdf_zoom_bar.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../helpers/memory_settings_cache.dart';
import '../helpers/pdf_viewer_mounted.dart';
import '../test_helpers/empty_tabs_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  final originalModulePath = Pdfrx.pdfiumModulePath;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    directory = Directory.systemTemp.createTempSync('otzaria-pdf-zoom-bar-');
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
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<(PdfBookBloc, PdfBookTab)> pumpBook(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final file = File('${directory.path}/book.pdf');
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      final pdf = pw.Document();
      for (var i = 0; i < 10; i++) {
        pdf.addPage(pw.Page(build: (_) => pw.Text('page $i')));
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
    final settings = _SettingsBloc();
    final tour = TourCubit();
    addTearDown(tabsBloc.close);
    addTearDown(settings.close);
    addTearDown(tour.close);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          mui.DefaultMaterialLocalizations.delegate,
        ],
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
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
    final bloc = await pumpUntilPdfViewer(tester);
    await settle(tester, 50);
    expect(bloc.state, isA<PdfBookLoaded>());
    expect(tab.pdfViewerController.isReady, isTrue);
    return (bloc, tab);
  }

  Future<void> wheel(WidgetTester tester, double dy) async {
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    final center = tester.getCenter(find.byType(PdfViewer));
    await tester.sendEventToBinding(pointer.hover(center));
    await tester.sendEventToBinding(pointer.scroll(Offset(0, dy)));
    await settle(tester, 6);
  }

  testWidgets('גלילה ראשונה בגלגלת אחרי פתיחת PDF לא מציגה את סרגל הזום '
      'כשהזום לא השתנה', (tester) async {
    final (bloc, tab) = await pumpBook(tester);
    final shown = <bool>[];
    final sub = bloc.stream.listen((s) {
      if (s is PdfBookLoaded && s.showZoomBar) shown.add(true);
    });
    addTearDown(sub.cancel);
    final zoomBeforeScroll = tab.pdfViewerController.currentZoom;

    await wheel(tester, 120);
    await wheel(tester, 120);

    expect(tab.pdfViewerController.currentZoom, zoomBeforeScroll);
    expect(shown, isEmpty);
    expect(find.byType(PdfZoomBar), findsNothing);
    // המצב מתיישר עם הזום של הצפיין בשקט, כך שהסרגל יציג אחר כך את האחוז הנכון.
    expect(
      (bloc.state as PdfBookLoaded).zoom,
      closeTo(tab.pdfViewerController.currentZoom, 0.001),
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('זום אמיתי של הצפיין (גלגלת עם Ctrl או צביטה) עדיין מציג את '
      'סרגל הזום ומעדכן את האחוז', (tester) async {
    final (bloc, tab) = await pumpBook(tester);
    await wheel(tester, 120);
    final controller = tab.pdfViewerController;
    final target = controller.currentZoom * 1.5;

    controller.setZoom(
      controller.centerPosition,
      target,
      duration: Duration.zero,
    );
    await settle(tester, 4);

    final state = bloc.state as PdfBookLoaded;
    expect(state.showZoomBar, isTrue);
    expect(state.zoom, closeTo(target, 0.001));
    expect(find.byType(PdfZoomBar), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  });
  testWidgets('זום ראשון מיד אחרי הפתיחה, בלי גלילה לפניו, מציג את הסרגל', (
    tester,
  ) async {
    final (bloc, tab) = await pumpBook(tester);
    final controller = tab.pdfViewerController;
    final target = controller.currentZoom * 1.5;
    controller.setZoom(
      controller.centerPosition,
      target,
      duration: Duration.zero,
    );
    await settle(tester, 4);
    final state = bloc.state as PdfBookLoaded;
    expect(state.showZoomBar, isTrue);
    expect(state.zoom, closeTo(target, 0.001));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  });
}

class _SettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _SettingsBloc() : super(SettingsState.initial()) {
    on<SettingsEvent>((event, _) => events.add(event));
  }

  final events = <SettingsEvent>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
