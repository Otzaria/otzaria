// קיצור חלונית המפרשים (Ctrl+Shift+C) במסך ה-PDF: הפתיחה אינה בונה מחדש את
// כל המסך, והחלונית חוזרת ללשונית שהייתה פתוחה בה.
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
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/pdf_book/view/pdf_commentary_panel.dart';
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
      'otzaria-pdf-commentary-shortcut-',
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

  testWidgets('פתיחת חלונית המפרשים בקיצור אינה בונה מחדש את מסך ה-PDF', (
    tester,
  ) async {
    final (bloc, tab, _) = await pumpBook(tester, openLeftPane: false);
    final document = tab.pdfViewerController.document;
    bool paneOpen() => switch (bloc.state) {
      PdfBookLoaded(:final showRightPane) => showRightPane,
      _ => false,
    };
    int selectedTab() => tester
        .widget<TabBar>(
          find.ancestor(
            of: find.text('קישורים'),
            matching: find.byType(TabBar),
          ),
        )
        .controller!
        .index;
    try {
      expect(paneOpen(), isFalse);
      var screenBuilds = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if (element.widget is PdfBookScreen) screenBuilds++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);

      tab.toggleCommentatorsPaneNotifier.value++;
      await settle(tester, rounds: 8);
      expect(paneOpen(), isTrue);
      expect(find.byType(PdfCommentaryPanel), findsOneWidget);
      expect(selectedTab(), 0);

      // המשתמש עובר ללשונית הקישורים, סוגר, ופותח שוב בקיצור.
      await tester.tap(find.text('קישורים'));
      await settle(tester, rounds: 8);
      expect(selectedTab(), 1);
      tab.toggleCommentatorsPaneNotifier.value++;
      await settle(tester, rounds: 8);
      expect(paneOpen(), isFalse);
      tab.toggleCommentatorsPaneNotifier.value++;
      await settle(tester, rounds: 8);
      expect(paneOpen(), isTrue);
      expect(selectedTab(), 1);

      debugOnRebuildDirtyWidget = null;
      debugPrint('pdf commentary shortcut: screen=$screenBuilds');
      expect(screenBuilds, 0);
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
