import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/bloc/app_report_bloc.dart';
import 'package:otzaria/app_report/services/app_report_screen_recorder.dart';
import 'package:otzaria/app_report/services/app_report_capture_frame.dart';
import 'package:otzaria/app_report/view/app_report_dialog.dart';
import 'package:otzaria/core/windowing/app_window_controller.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

import '../../test_helpers/memory_cache_provider.dart';
import '../app_report_test_fakes.dart';

class _Window extends Fake implements AppWindowController, AppWindowGeometry {}

Future<void> _waitForDialogReady(WidgetTester tester) async {
  for (var i = 0; i < 60; i++) {
    if (find.byKey(const ValueKey('app-report-title')).evaluate().isNotEmpty) {
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
}

CapturedRgbaFrame _fakeFrame() {
  final rgba = Uint8List(32 * 24 * 4);
  for (var i = 0; i < rgba.length; i += 4) {
    rgba[i] = 120;
    rgba[i + 1] = 180;
    rgba[i + 2] = 240;
    rgba[i + 3] = 255;
  }
  return CapturedRgbaFrame(rgba: rgba, width: 32, height: 24);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  setUp(() async {
    await Settings.setValue<String>(
      SettingsRepository.keySettingsLanguage,
      'he',
    );
    await Settings.setValue<String>(
      SettingsRepository.keyErrorReportSenderEmail,
      '',
    );
  });

  testWidgets(
    'capture screenshot closes dialog for navigation, captures PNG, and reopens with draft + image',
    (tester) async {
      final service = FakeAppReportService();
      final collector = FakeAppReportCollector();
      final windowKeys = AppWindowKeys();
      addTearDown(() {
        windowKeys.capturePointerTracker.dispose();
        windowKeys.captureOverlay.dispose();
      });

      late BuildContext hostContext;
      await tester.pumpWidget(
        AppWindowScope(
          keys: windowKeys,
          controller: _Window(),
          geometry: _Window(),
          child: MaterialApp(
            navigatorKey: windowKeys.navigator,
            locale: const Locale('he', 'IL'),
            supportedLocales: const [Locale('he', 'IL')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Builder(
              builder: (context) {
                hostContext = context;
                return Stack(
                  children: [
                    const Scaffold(body: Center(child: Text('מסך הבית'))),
                    ValueListenableBuilder<Widget?>(
                      valueListenable: windowKeys.captureOverlay,
                      builder: (_, overlay, _) =>
                          overlay ?? const SizedBox.shrink(),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );

      final dialogFuture = showAppReportDialog(
        hostContext,
        createBloc: () => AppReportBloc(
          trigger: AppReportTrigger.manual,
          service: service,
          collector: collector,
        ),
        captureFrameOverride: ({maxWidth, maxHeight}) async {
          expectSync(
            find.byType(AppReportDialog, skipOffstage: false),
            findsNothing,
          );
          return _fakeFrame();
        },
      );

      await _waitForDialogReady(tester);

      // ממלאים כותרת כדי לוודא שטיוטה נשמרת וחוזרת אחרי הצילום.
      await tester.enterText(
        find.byKey(const ValueKey('app-report-title')),
        'תקלת בדיקה',
      );
      await tester.pump();

      final captureBtn = find.byKey(
        const ValueKey('app-report-capture-screenshot'),
      );
      await tester.ensureVisible(captureBtn);
      await tester.tap(captureBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // הדיאלוג נסגר והסרגל הצף מוצג.
      expect(find.byType(AppReportDialog), findsNothing);
      expect(
        find.byKey(const ValueKey('app-report-capture-overlay')),
        findsOneWidget,
      );

      await tester.runAsync(() async {
        await tester.tap(
          find.byKey(const ValueKey('app-report-capture-confirm')),
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await _waitForDialogReady(tester);

      // הדיאלוג נפתח מחדש עם הכותרת והתמונה שצולמה.
      expect(find.byType(AppReportDialog), findsOneWidget);
      expect(find.text('תקלת בדיקה'), findsOneWidget);
      expect(find.byKey(const ValueKey('app-report-image-0')), findsOneWidget);

      // סגירה נקייה של הדיאלוג.
      await tester.tap(find.byKey(const ValueKey('app-report-discard')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await dialogFuture;
    },
  );

  testWidgets(
    'record GIF flow records frames and reopens dialog with GIF attachment',
    (tester) async {
      final service = FakeAppReportService();
      final collector = FakeAppReportCollector();
      final windowKeys = AppWindowKeys();
      addTearDown(() {
        windowKeys.capturePointerTracker.dispose();
        windowKeys.captureOverlay.dispose();
      });

      late BuildContext hostContext;
      await tester.pumpWidget(
        AppWindowScope(
          keys: windowKeys,
          controller: _Window(),
          geometry: _Window(),
          child: MaterialApp(
            navigatorKey: windowKeys.navigator,
            locale: const Locale('he', 'IL'),
            supportedLocales: const [Locale('he', 'IL')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Builder(
              builder: (context) {
                hostContext = context;
                return Stack(
                  children: [
                    const Scaffold(body: Center(child: Text('מסך הבית'))),
                    ValueListenableBuilder<Widget?>(
                      valueListenable: windowKeys.captureOverlay,
                      builder: (_, overlay, _) =>
                          overlay ?? const SizedBox.shrink(),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );

      final dialogFuture = showAppReportDialog(
        hostContext,
        createBloc: () => AppReportBloc(
          trigger: AppReportTrigger.manual,
          service: service,
          collector: collector,
        ),
        captureRecorder: AppReportScreenRecorder(fps: 10),
        captureFrameOverride: ({maxWidth, maxHeight}) async {
          expectSync(
            find.byType(AppReportDialog, skipOffstage: false),
            findsNothing,
          );
          return _fakeFrame();
        },
      );

      await _waitForDialogReady(tester);

      final recordBtn = find.byKey(const ValueKey('app-report-record-gif'));
      await tester.ensureVisible(recordBtn);
      await tester.tap(recordBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.byKey(const ValueKey('app-report-capture-overlay')),
        findsOneWidget,
      );

      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 120));
        await tester.tap(
          find.byKey(const ValueKey('app-report-capture-confirm')),
        );
      });
      await _waitForDialogReady(tester);

      expect(find.byType(AppReportDialog), findsOneWidget);
      expect(find.byKey(const ValueKey('app-report-image-0')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('app-report-save-draft')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await dialogFuture;
    },
  );

  _testCaptureCancellation(
    'cancel capture closes overlay and returns to dialog without adding image',
    reopen: false,
  );
  _testCaptureCancellation(
    'reopening a report during capture restores the original draft',
    reopen: true,
  );
}

void _testCaptureCancellation(String description, {required bool reopen}) {
  testWidgets(
    description,
    (tester) async {
      final service = FakeAppReportService();
      final collector = FakeAppReportCollector();
      final windowKeys = AppWindowKeys();
      addTearDown(() {
        if (!windowKeys.isDisposed) {
          windowKeys.capturePointerTracker.dispose();
          windowKeys.captureOverlay.dispose();
        }
      });

      late BuildContext hostContext;
      await tester.pumpWidget(
        AppWindowScope(
          keys: windowKeys,
          controller: _Window(),
          geometry: _Window(),
          child: MaterialApp(
            navigatorKey: windowKeys.navigator,
            locale: const Locale('he', 'IL'),
            supportedLocales: const [Locale('he', 'IL')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Builder(
              builder: (context) {
                hostContext = context;
                return Stack(
                  children: [
                    const Scaffold(body: Center(child: Text('מסך הבית'))),
                    ValueListenableBuilder<Widget?>(
                      valueListenable: windowKeys.captureOverlay,
                      builder: (_, overlay, _) =>
                          overlay ?? const SizedBox.shrink(),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );

      final dialogFuture = showAppReportDialog(
        hostContext,
        createBloc: () => AppReportBloc(
          trigger: AppReportTrigger.manual,
          service: service,
          collector: collector,
        ),
        captureFrameOverride: ({maxWidth, maxHeight}) async {
          expectSync(
            find.byType(AppReportDialog, skipOffstage: false),
            findsNothing,
          );
          return _fakeFrame();
        },
      );

      await _waitForDialogReady(tester);
      await tester.enterText(
        find.byKey(const ValueKey('app-report-title')),
        'תקלת בדיקה',
      );
      await tester.pump();
      final captureBtn = find.byKey(
        const ValueKey('app-report-capture-screenshot'),
      );
      await tester.ensureVisible(captureBtn);
      await tester.tap(captureBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.byKey(const ValueKey('app-report-capture-overlay')),
        findsOneWidget,
      );

      if (reopen) {
        var createdSecond = false;
        final second = showAppReportDialog(
          hostContext,
          createBloc: () {
            createdSecond = true;
            return AppReportBloc(
              trigger: AppReportTrigger.manual,
              service: service,
              collector: collector,
            );
          },
        );
        expect(createdSecond, isFalse);
        expect(await second, isNull);
      } else {
        await tester.tap(
          find.byKey(const ValueKey('app-report-capture-cancel')),
        );
      }
      await _waitForDialogReady(tester);

      expect(
        find.byType(AppReportDialog, skipOffstage: false),
        findsOneWidget,
      );
      expect(find.text('תקלת בדיקה'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('app-report-capture-overlay')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('app-report-image-0')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('app-report-discard')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await dialogFuture;
    },
  );
}
