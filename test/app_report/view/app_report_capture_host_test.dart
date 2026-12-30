import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/services/app_report_capture_coordinator.dart';
import 'package:otzaria/app_report/services/app_report_capture_encoder.dart';
import 'package:otzaria/app_report/services/app_report_capture_frame.dart';
import 'package:otzaria/app_report/view/widgets/app_report_capture_host.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';

/// מקודד באותו isolate: הבדיקה עוסקת ברגע הלכידה, לא בקידוד.
class _InlineEncoder extends AppReportCaptureEncoder {
  @override
  Future<R> run<M, R>(R Function(M) encode, M message) async => encode(message);

  @override
  Future<void>? cancel() => null;
}

CapturedRgbaFrame _frame() {
  final rgba = Uint8List(8 * 6 * 4)..fillRange(0, 8 * 6 * 4, 255);
  return CapturedRgbaFrame(rgba: rgba, width: 8, height: 6);
}

/// issue #8453: לחיצה על "צלם מסך" בפס הצף סגרה רשימות פתוחות לפני הצילום.
///
/// [open] פותח רשימה, ו-[list] מוצא אותה. הבדיקה לוחצת על הכפתור האמיתי של
/// הפס ובודקת שהרשימה עדיין מוצגת ברגע שהמסגרת נלכדת.
Future<void> _expectListInScreenshot(
  WidgetTester tester, {
  required Widget body,
  required Future<void> Function() open,
  required Finder list,
}) async {
  final keys = AppWindowKeys(id: AppWindowId('shot-8453-${body.hashCode}'));
  AppWindowKeys.register(keys);
  addTearDown(() => AppWindowKeys.unregister(keys));

  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('he', 'IL')],
      locale: const Locale('he', 'IL'),
      builder: (context, child) =>
          AppReportCaptureHost(windowKeys: keys, child: child!),
      home: Scaffold(body: Center(child: body)),
    ),
  );
  await open();
  await tester.pumpAndSettle();
  expect(list, findsWidgets, reason: 'הרשימה לא נפתחה');

  bool? listAtCapture;
  final capture = runAppReportScreenCapture(
    windowKeys: keys,
    mode: AppReportCaptureMode.screenshot,
    maxBudgetBytes: 1024 * 1024,
    encoderOverride: _InlineEncoder(),
    captureFrameOverride: ({maxWidth, maxHeight}) async {
      listAtCapture = list.evaluate().isNotEmpty;
      return _frame();
    },
  );
  await tester.pump();
  final confirm = find.byKey(const ValueKey('app-report-capture-confirm'));
  expect(confirm.hitTestable(), findsOneWidget, reason: 'הכפתור לא נגיש');

  await tester.tap(confirm);
  await tester.pump();
  await tester.pump();
  final image = await capture;

  expect(image, isNotNull);
  expect(listAtCapture, isTrue, reason: 'הרשימה נסגרה לפני הצילום');
}

void main() {
  const desktop = TargetPlatformVariant(<TargetPlatform>{
    TargetPlatform.windows,
  });

  // התוכן נרשם במשטח משלו: לחיצה בתוכן מחוץ לתפריט עדיין סוגרת אותו.
  testWidgets('a tap in the content still closes an open menu and field', (
    tester,
  ) async {
    final keys = AppWindowKeys(id: const AppWindowId('shot-8453-content'));
    AppWindowKeys.register(keys);
    addTearDown(() => AppWindowKeys.unregister(keys));
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) =>
            AppReportCaptureHost(windowKeys: keys, child: child!),
        home: Scaffold(
          body: Column(
            children: [
              MenuAnchor(
                menuChildren: [
                  MenuItemButton(onPressed: () {}, child: const Text('פריט')),
                ],
                builder: (context, controller, _) => TextButton(
                  onPressed: controller.open,
                  child: const Text('פתח'),
                ),
              ),
              SizedBox(width: 200, child: TextField(focusNode: focus)),
              const Expanded(child: SizedBox.expand(key: ValueKey('empty'))),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.tap(find.text('פתח'));
    await tester.pumpAndSettle();
    expect(find.text('פריט'), findsOneWidget);
    expect(focus.hasFocus, isTrue);

    await tester.tapAt(tester.getCenter(find.byKey(const ValueKey('empty'))));
    await tester.pumpAndSettle();
    expect(find.text('פריט'), findsNothing);
    expect(focus.hasFocus, isFalse);
  }, variant: desktop);

  testWidgets('an open MenuAnchor menu is in the screenshot', (tester) async {
    await _expectListInScreenshot(
      tester,
      body: MenuAnchor(
        menuChildren: [
          MenuItemButton(onPressed: () {}, child: const Text('פריט בתפריט')),
        ],
        builder: (context, controller, _) => TextButton(
          onPressed: controller.open,
          child: const Text('פתח תפריט'),
        ),
      ),
      open: () => tester.tap(find.text('פתח תפריט')),
      list: find.text('פריט בתפריט'),
    );
  }, variant: desktop);

  testWidgets('autocomplete options are in the screenshot', (tester) async {
    await _expectListInScreenshot(
      tester,
      body: SizedBox(
        width: 300,
        child: Autocomplete<String>(
          optionsBuilder: (value) => value.text.isEmpty
              ? const <String>[]
              : const <String>['הצעה ראשונה', 'הצעה שנייה'],
        ),
      ),
      open: () async {
        await tester.tap(find.byType(TextField));
        await tester.enterText(find.byType(TextField), 'ה');
      },
      list: find.text('הצעה ראשונה'),
    );
  }, variant: desktop);

  testWidgets('a PopupMenuButton menu is in the screenshot', (tester) async {
    await _expectListInScreenshot(
      tester,
      body: PopupMenuButton<int>(
        itemBuilder: (_) => const [
          PopupMenuItem(value: 1, child: Text('פריט קופץ')),
        ],
        child: const Text('פתח קופץ'),
      ),
      open: () => tester.tap(find.text('פתח קופץ')),
      list: find.text('פריט קופץ'),
    );
  }, variant: desktop);

  testWidgets('a text context menu is in the screenshot', (tester) async {
    await _expectListInScreenshot(
      tester,
      body: SizedBox(
        width: 300,
        child: TextField(controller: TextEditingController(text: 'שלום')),
      ),
      open: () async {
        await tester.tap(find.byType(TextField), buttons: kSecondaryButton);
      },
      list: find.byType(AdaptiveTextSelectionToolbar),
    );
  }, variant: desktop);
}
