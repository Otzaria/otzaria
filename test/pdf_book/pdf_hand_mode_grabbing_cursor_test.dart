// מצב יד בצפיין ה-PDF: בזמן לחיצה וגרירה הסמן הוא יד סגורה (issue #7146).

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_ui/material_ui.dart' as mui;
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/pdf_book/view/pdf_book_screen.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/personal_notes/storage/personal_notes_database.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/tour/bloc/tour_cubit.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../test_helpers/memory_cache_provider.dart';
import '../test_helpers/stub_settings_bloc.dart';

class _TabsRepository implements TabsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #loadTabs) return [];
    if (invocation.memberName == #loadCurrentTabIndex) return 0;
    return Future<void>.value();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final originalModulePath = Pdfrx.pdfiumModulePath;
  late Directory directory;

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await PersonalNotesDatabase.instance.close();
    directory = Directory.systemTemp.createTempSync('otzaria-pdf-hand-');
    AppPaths.debugOverrideDataRootPath(directory.path);
    await Settings.setValue(
      SettingsRepository.keyDatabasesPath,
      '${directory.path}/databases',
    );
    await Settings.setValue<bool>(SettingsRepository.keyPdfHandMode, true);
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

  tearDown(() async {
    await PersonalNotesDatabase.instance.close();
    AppPaths.debugOverrideDataRootPath(null);
    await Settings.setValue(SettingsRepository.keyDatabasesPath, '');
    await Settings.setValue<bool>(SettingsRepository.keyPdfHandMode, false);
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

  testWidgets('מצב יד: יד פתוחה בריחוף, יד סגורה בזמן לחיצה', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final file = File('${directory.path}/book.pdf');
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      final pdf = pw.Document();
      for (var i = 0; i < 3; i++) {
        pdf.addPage(
          pw.Page(
            pageFormat: const PdfPageFormat(400, 500),
            build: (_) => pw.Text('${i + 1}'),
          ),
        );
      }
      await file.writeAsBytes(await pdf.save());
    });
    final tab = PdfBookTab(
      book: PdfBook(
        id: 12,
        title: 'ספר בדיקה',
        path: file.path,
        source: BookSource.user,
      ),
      pageNumber: 1,
    );
    final tabs = TabsBloc(repository: _TabsRepository());
    // ignore: invalid_use_of_visible_for_testing_member
    tabs.emit(TabsState(tabs: [tab], currentTabIndex: 0));
    final settings = StubSettingsBloc();
    final notes = PersonalNotesBloc(repository: PersonalNotesRepository());
    final tour = TourCubit();
    addTearDown(tabs.close);
    addTearDown(settings.close);
    addTearDown(notes.close);
    addTearDown(tour.close);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          mui.DefaultMaterialLocalizations.delegate,
        ],
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
            BlocProvider<TourCubit>.value(value: tour),
          ],
          child: PdfBookScreen(tab: tab),
        ),
      ),
    );
    for (var i = 0; i < 200 && !tab.pdfViewerController.isReady; i++) {
      await settle(tester, 1);
    }
    expect(tab.pdfViewerController.isReady, isTrue);
    await settle(tester, 10);

    const mouseDevice = 1;
    MouseCursor? activeCursor() =>
        RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(
          mouseDevice,
        );
    final center = tester.getCenter(find.byType(PdfViewer));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: center);
    await mouse.moveTo(center);
    await settle(tester, 2);
    expect(activeCursor(), SystemMouseCursors.grab);

    await mouse.down(center);
    await settle(tester, 2);
    expect(
      activeCursor(),
      SystemMouseCursors.grabbing,
      reason: 'בזמן שהעכבר לחוץ היד "תופסת" את הדף',
    );
    await mouse.moveTo(center + const Offset(0, -40));
    await settle(tester, 2);
    expect(activeCursor(), SystemMouseCursors.grabbing);

    await mouse.up();
    await settle(tester, 2);
    expect(activeCursor(), SystemMouseCursors.grab);

    final touchOverlap = await tester.startGesture(
      center,
      kind: PointerDeviceKind.mouse,
    );
    final touch = await tester.startGesture(center);
    await touch.cancel();
    await settle(tester, 2);
    final cursorAfterTouchCancel = activeCursor();
    await touchOverlap.up();

    // ב-Windows שחרור ראשי כשהלחצן המשני נשאר לחוץ מגיע כאירוע תזוזה.
    const multiButtonPointer = 4;
    final multiButton = await tester.startGesture(
      center,
      pointer: multiButtonPointer,
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryButton | kSecondaryButton,
    );
    await tester.sendEventToBinding(
      PointerMoveEvent(
        pointer: multiButtonPointer,
        device: mouseDevice,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
        position: center,
      ),
    );
    await settle(tester, 2);
    final cursorAfterPrimaryUp = activeCursor();
    await multiButton.up();

    final canceled = await tester.startGesture(
      center,
      pointer: 5,
      kind: PointerDeviceKind.mouse,
    );
    await settle(tester, 2);
    await canceled.cancel();
    await settle(tester, 2);
    expect(activeCursor(), SystemMouseCursors.grab);

    final modeChange = await tester.startGesture(
      center,
      pointer: 6,
      kind: PointerDeviceKind.mouse,
    );
    await tester.tap(
      find.byTooltip('מצב יד פעיל — לחץ לחזרה לסימון טקסט'),
      pointer: 7,
    );
    await settle(tester, 2);
    expect(activeCursor(), isNot(SystemMouseCursors.grabbing));
    await tester.tap(
      find.byTooltip('מצב יד — גלילה בגרירת העכבר'),
      pointer: 8,
    );
    await settle(tester, 2);
    expect(activeCursor(), SystemMouseCursors.grab);
    await modeChange.up();

    final closed = await tester.startGesture(
      center,
      pointer: 9,
      kind: PointerDeviceKind.mouse,
    );
    await settle(tester, 2);
    await tester.pumpWidget(const SizedBox.shrink());
    await closed.up();
    final errorAfterClose = tester.takeException();
    await settle(tester, 10);
    expect(
      [cursorAfterTouchCancel, cursorAfterPrimaryUp, errorAfterClose],
      [SystemMouseCursors.grabbing, SystemMouseCursors.grab, null],
    );
  });
}
