import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/book_source.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/link.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:otzaria/pdf_book/bloc/pdf_book_state.dart';
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../helpers/memory_settings_cache.dart';
import '../helpers/pdf_viewer_mounted.dart';
import '../test_helpers/pdf_document_dispose.dart';
import '../test_helpers/stub_settings_bloc.dart';

const _bookTitle = 'ספר אישי';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  final originalModulePath = Pdfrx.pdfiumModulePath;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    directory = Directory.systemTemp.createTempSync('otzaria-pdf-title-');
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

  // headings[i] = כותרת תוכן העניינים שמצביעה לעמוד i+1 (null = אין).
  final cases =
      <
        ({
          String name,
          List<String?> headings,
          bool combined,
          String title,
          bool personal,
        })
      >[
        (
          name: 'PDF בלי תוכן עניינים',
          headings: [null, null],
          combined: false,
          title: _bookTitle,
          personal: false,
        ),
        (
          name: 'PDF בלי תוכן עניינים, בתצוגה משולבת',
          headings: [null, null],
          combined: true,
          title: _bookTitle,
          personal: false,
        ),
        (
          name: 'עמוד שקודם לכותרת הראשונה',
          headings: [null, 'פרק א'],
          combined: false,
          title: _bookTitle,
          personal: false,
        ),
        (
          name: 'כותרת יחידה הזהה לשם הספר',
          headings: [_bookTitle, null],
          combined: false,
          title: _bookTitle,
          personal: false,
        ),
        (
          name: 'כותרת מיקום רגילה',
          headings: ['פרק א', null],
          combined: false,
          title: '$_bookTitle, פרק א',
          personal: false,
        ),
        (
          name: 'פתיחת מקור אישי מהקורא (issue #3826)',
          headings: [null, null],
          combined: false,
          title: _bookTitle,
          personal: true,
        ),
      ];

  for (final c in cases) {
    testWidgets('סרגל PDF אישי מציג את שם הספר: ${c.name} (issue #3499)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final file = File('${directory.path}/book.pdf');
      await tester.runAsync(() async {
        await pdfrxFlutterInitialize();
        final pdf = pw.Document();
        for (var i = 0; i < c.headings.length; i++) {
          final text = pw.Text('page ${i + 1}');
          final heading = c.headings[i];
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
      final originalLauncher = UrlLauncherPlatform.instance;
      final launcher = _SourceLauncher();
      UrlLauncherPlatform.instance = launcher;
      addTearDown(() => UrlLauncherPlatform.instance = originalLauncher);
      final tab = PdfBookTab(
        book: PdfBook(
          title: _bookTitle,
          path: file.path,
          source: c.personal ? BookSource.user : BookSource.official,
        ),
        pageNumber: 1,
      );
      final tabsBloc = TabsBloc(repository: _TabsRepository());
      // ignore: invalid_use_of_visible_for_testing_member
      tabsBloc.emit(TabsState(tabs: [tab], currentTabIndex: 0));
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
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: MultiBlocProvider(
              providers: [
                BlocProvider<SettingsBloc>.value(value: settings),
                BlocProvider<TabsBloc>.value(value: tabsBloc),
                BlocProvider<TourCubit>.value(value: tour),
              ],
              child: PdfBookScreen(tab: tab, isInCombinedView: c.combined),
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
      final document = tab.pdfViewerController.document;
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }

      final page = tab.pageNumber;
      final outlineLoaded = tab.outline.value != null;
      final title = tester.widget<Text>(
        find.descendant(
          of: find.descendant(
            of: find.byType(AppTopBar),
            matching: find.byType(AppSelectionArea),
          ),
          matching: find.byType(Text),
        ),
      );
      final counters = find
          .descendant(
            of: find.byType(AppTopBar),
            matching: find.text('1/${c.headings.length}'),
          )
          .evaluate()
          .length;
      await tester.tap(find.byTooltip('עוד פעולות'));
      await tester.pumpAndSettle();
      final openSource = find.text('פתח ביישום ברירת המחדל');
      expect(openSource, c.personal ? findsOneWidget : findsNothing);
      if (c.personal) {
        await tester.tap(openSource);
        await tester.pumpAndSettle();
        for (var i = 0; i < 50 && launcher.launched.isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(launcher.launched, hasLength(1));
        expect(Uri.parse(launcher.launched.single).toFilePath(), file.path);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await disposePdfDocument(tester, document);

      expect(page, 1);
      expect(outlineLoaded, isTrue, reason: 'הכותרת חושבה מתוכן העניינים');
      expect(title.data, c.title);
      if (!c.combined) {
        expect(counters, 1, reason: 'מונה העמודים נשאר לצד הכותרת');
      }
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

class _SourceLauncher extends UrlLauncherPlatform {
  final launched = <String>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add(url);
    return true;
  }
}
