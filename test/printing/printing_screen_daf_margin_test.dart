// במצב PDF מוכן עם שוליים, המחוון בונה את המסמך מחדש בשוליים שנבחרו.

import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/printing/view/printing_screen.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/printing/view/widgets/printing_widgets.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../helpers/memory_settings_cache.dart';
import '../helpers/printing_raster_idle.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _FakeSettingsRepository extends Fake implements SettingsRepository {
  @override
  bool hasProtectedModePassword() => false;
}

void main() {
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  final originalModulePath = Pdfrx.pdfiumModulePath;
  late Directory tempDir;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    final moduleName = Platform.isWindows
        ? 'pdfium.dll'
        : Platform.isMacOS
        ? 'libpdfium_dart.dylib'
        : 'libpdfium.so';
    Pdfrx.pdfiumModulePath = File(
      'build/native_assets/${Platform.operatingSystem}/$moduleName',
    ).absolute.path;
    tempDir = Directory.systemTemp.createTempSync('otzaria-print-margin-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          pathProviderChannel,
          (_) async => tempDir.path,
        );
  });

  tearDownAll(() {
    Pdfrx.pdfiumModulePath = originalModulePath;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    tempDir.deleteSync(recursive: true);
  });

  testWidgets('margin slider rebuilds the PDF override with the new margin', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(pdfrxFlutterInitialize);
    final settingsBloc = _MockSettingsBloc();
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial(),
    );
    final margins = <double>[];
    final cancelled = <bool Function()>[];
    Future<Uint8List> build(
      PdfPageFormat format,
      double margin,
      bool Function() isCancelled,
    ) async {
      margins.add(margin);
      cancelled.add(isCancelled);
      final doc = pw.Document()
        ..addPage(pw.Page(pageFormat: format, build: (_) => pw.SizedBox()));
      return doc.save();
    }

    await tester.pumpWidget(
      RepositoryProvider<SettingsRepository>.value(
        value: _FakeSettingsRepository(),
        child: BlocProvider<SettingsBloc>.value(
          value: settingsBloc,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(0.5)),
              child: child!,
            ),
            home: Scaffold(
              body: PrintingScreen(
                data: Future.value(''),
                bookId: 'test',
                createPdfOverrideWithMargin: build,
                pdfOverrideCache: PrintPdfOverrideCache.perRequest,
              ),
            ),
          ),
        ),
      ),
    );
    Future<void> settle(bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle(() => margins.isNotEmpty);
    expect(margins, hasLength(1));
    final initial = margins.single;
    final row = find.widgetWithText(PrintingSliderRow, 'שוליים');
    expect(row, findsOneWidget);
    await tester.ensureVisible(row);
    await tester.pump();
    final slider = find.descendant(of: row, matching: find.byType(Slider));
    await tester.drag(slider, const Offset(-400, 0));
    await tester.pump();
    await settle(() => margins.length > 1);
    expect(margins.last, isNot(initial));
    // התצוגה שהוחלפה מבטלת את בנייתה; סגירת המסך מבטלת גם את האחרונה.
    expect(cancelled.first(), isTrue);
    expect(cancelled.last(), isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(cancelled.last(), isTrue);
    await drainPrintingRasterQueue(tester);
  });
}
