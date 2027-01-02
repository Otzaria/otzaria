// מעבר לתוכנה אחרת וחזרה (inactive ואז resumed, בלי מזעור) אינו משנה את
// נראות ה-PDF, ולכן אינו בונה מחדש את המסך. מזעור ושחזור (hidden) עדיין
// מסתירים ומציגים את התצוגה.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_bloc.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_state.dart';
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../helpers/memory_settings_cache.dart';
import '../helpers/pdf_viewer_mounted.dart';
import '../test_helpers/empty_tabs_repository.dart';
import '../test_helpers/pdf_document_dispose.dart';
import '../test_helpers/stub_settings_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  final originalModulePath = Pdfrx.pdfiumModulePath;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    directory = Directory.systemTemp.createTempSync(
      'otzaria-pdf-tab-switch-',
    );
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

  Future<void> settle(WidgetTester tester, {int rounds = 10}) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<(PdfBookBloc, PdfBookTab, TabsBloc)> pumpBook(
    WidgetTester tester, {
    required bool openLeftPane,
  }) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final file = File('${directory.path}/book.pdf');
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      final pdf = pw.Document();
      for (var i = 0; i < 30; i++) {
        pdf.addPage(pw.Page(build: (_) => pw.Text('page ${i + 1}')));
      }
      await file.writeAsBytes(await pdf.save());
    });
    final tab = PdfBookTab(
      book: PdfBook(title: 'ספר בדיקה', path: file.path),
      pageNumber: 1,
      openLeftPane: openLeftPane,
    );
    final tabsBloc = TabsBloc(repository: EmptyTabsRepository());
    // ignore: invalid_use_of_visible_for_testing_member
    final other = PdfBookTab(
      book: PdfBook(title: 'ספר אחר', path: file.path),
      pageNumber: 1,
    );
    // ignore: invalid_use_of_visible_for_testing_member
    tabsBloc.emit(TabsState(tabs: [tab, other], currentTabIndex: 0));
    final settings = StubSettingsBloc();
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
          child: _ShownLikeReadingScreen(child: PdfBookScreen(tab: tab)),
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
    return (bloc, tab, tabsBloc);
  }

  for (final shown in [true, false]) {
    testWidgets('מעבר לתוכנה אחרת וחזרה אינו בונה מחדש את מסך ה-PDF '
        '(כרטיסייה ${shown ? 'מוצגת' : 'ברקע'})', (tester) async {
      final (_, tab, tabsBloc) = await pumpBook(tester, openLeftPane: false);
      final document = tab.pdfViewerController.document;
      bool viewerVisible() =>
          tester.widget<PdfViewer>(find.byType(PdfViewer)).params.isVisible;
      if (!shown) {
        tabsBloc.add(const SetCurrentTab(1));
        await settle(tester, rounds: 4);
      }
      try {
        expect(viewerVisible(), shown);
        var screenBuilds = 0;
        var widgets = 0;
        debugOnRebuildDirtyWidget = (element, _) {
          widgets++;
          if (element.widget is PdfBookScreen) screenBuilds++;
        };
        addTearDown(() => debugOnRebuildDirtyWidget = null);
        for (var i = 0; i < 5; i++) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          await settle(tester, rounds: 2);
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await settle(tester, rounds: 2);
        }
        debugOnRebuildDirtyWidget = null;
        debugPrint(
          'pdf focus change x5 (shown=$shown): '
          'screen=$screenBuilds widgets=$widgets',
        );
        expect(screenBuilds, 0);
        expect(viewerVisible(), shown);
        await settle(tester);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await disposePdfDocument(tester, document);
      }
    });
  }

  testWidgets('מזעור ושחזור עדיין מסתירים ומציגים את תצוגת ה-PDF', (
    tester,
  ) async {
    final (_, tab, _) = await pumpBook(tester, openLeftPane: false);
    final document = tab.pdfViewerController.document;
    bool viewerVisible() =>
        tester.widget<PdfViewer>(find.byType(PdfViewer)).params.isVisible;
    try {
      expect(viewerVisible(), isTrue);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
        await settle(tester, rounds: 2);
      }
      // כשהחלון מוסתר אין פריימים (גם באפליקציה); פריים כפוי מראה מה נבנה.
      tester.binding.scheduleForcedFrame();
      await tester.pump();
      expect(viewerVisible(), isFalse);
      // מוצג שוב עוד לפני שהחלון מקבל פוקוס (inactive).
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await settle(tester, rounds: 2);
      expect(viewerVisible(), isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester, rounds: 2);
      expect(viewerVisible(), isTrue);
      await settle(tester);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await disposePdfDocument(tester, document);
    }
  });
}

/// כמו ReadingScreen: TickerMode ו-ExcludeFocus לפי הכרטיסייה הנוכחית.
class _ShownLikeReadingScreen extends StatelessWidget {
  const _ShownLikeReadingScreen({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return BlocSelector<TabsBloc, TabsState, bool>(
      selector: (state) => state.currentTabIndex == 0,
      builder: (context, shown) => ExcludeFocus(
        excluding: !shown,
        child: TickerMode(enabled: shown, child: child),
      ),
    );
  }
}
