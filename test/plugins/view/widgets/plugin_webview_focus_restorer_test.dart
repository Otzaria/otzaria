import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/view/widgets/plugin_webview_focus_restorer.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';

/// בחזרה לחלון (Alt-Tab) המערכת מוסרת את המקלדת לחלון Flutter ולא ל-WebView
/// של התוסף. העוטף מבקש שחזור — ורק כשהפוקוס של Flutter יושב בתוך ה-WebView.
void main() {
  late TestWidgetsFlutterBinding binding;

  setUp(() {
    binding = TestWidgetsFlutterBinding.ensureInitialized();
  });

  tearDown(() {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  Future<void> leaveAndReturn(WidgetTester tester) async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
  }

  Widget host({
    required FocusNode inside,
    required FocusNode outside,
    required VoidCallback onRestore,
  }) {
    return MaterialApp(
      home: Column(
        children: [
          Focus(focusNode: outside, child: const SizedBox(height: 10)),
          PluginWebViewFocusRestorer(
            onRestore: onRestore,
            child: Focus(focusNode: inside, child: const SizedBox(height: 10)),
          ),
        ],
      ),
    );
  }

  testWidgets('הפוקוס בתוך ה-WebView — חזרה לחלון מבקשת שחזור', (tester) async {
    final inside = FocusNode();
    final outside = FocusNode();
    addTearDown(inside.dispose);
    addTearDown(outside.dispose);
    var restores = 0;

    await tester.pumpWidget(
      host(inside: inside, outside: outside, onRestore: () => restores++),
    );
    inside.requestFocus();
    await tester.pump();

    await leaveAndReturn(tester);

    expect(restores, 1);
  });

  testWidgets('הפוקוס מחוץ ל-WebView — אין גזילת מקלדת', (tester) async {
    final inside = FocusNode();
    final outside = FocusNode();
    addTearDown(inside.dispose);
    addTearDown(outside.dispose);
    var restores = 0;

    await tester.pumpWidget(
      host(inside: inside, outside: outside, onRestore: () => restores++),
    );
    outside.requestFocus();
    await tester.pump();

    await leaveAndReturn(tester);

    expect(restores, 0);
  });

  testWidgets('עזיבת החלון לבדה אינה מבקשת שחזור', (tester) async {
    final inside = FocusNode();
    final outside = FocusNode();
    addTearDown(inside.dispose);
    addTearDown(outside.dispose);
    var restores = 0;

    await tester.pumpWidget(
      host(inside: inside, outside: outside, onRestore: () => restores++),
    );
    inside.requestFocus();
    await tester.pump();

    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();

    expect(restores, 0);
  });

  for (final requestFocus in [true, false]) {
    testWidgets(
      'חזרה לחלון כשדיאלוג מעל התוסף: requestFocus=$requestFocus',
      (tester) async {
        final inside = FocusNode();
        final outside = FocusNode();
        addTearDown(inside.dispose);
        addTearDown(outside.dispose);
        var restores = 0;

        await tester.pumpWidget(
          host(inside: inside, outside: outside, onRestore: () => restores++),
        );
        inside.requestFocus();
        await tester.pump();

        final restorerContext = tester.element(
          find.byType(PluginWebViewFocusRestorer),
        );
        final navigator = Navigator.of(restorerContext);
        final restorer = tester.state<PluginWebViewFocusRestorerState>(
          find.byType(PluginWebViewFocusRestorer),
        );
        const dialog = Dialog(child: SizedBox(height: 40));
        if (requestFocus) {
          showDialogUntilTornDown<void>(
            context: restorerContext,
            builder: (_) => dialog,
          );
        } else {
          navigator.push(
            DialogRoute<void>(
              context: restorerContext,
              requestFocus: false,
              builder: (_) => dialog,
            ),
          );
        }
        await tester.pumpAndSettle();

        // resumed יכול להגיע לפני שהפוקוס הישן בתוסף הוחלף.
        inside.requestFocus();
        await tester.pump();
        expect(inside.hasPrimaryFocus, isTrue);
        restorer.didChangeAppLifecycleState(AppLifecycleState.resumed);
        expect(restores, requestFocus ? 0 : 1);

        navigator.pop();
        await tester.pumpAndSettle();
        inside.requestFocus();
        await tester.pump();
        restorer.didChangeAppLifecycleState(AppLifecycleState.resumed);
        expect(restores, requestFocus ? 1 : 2);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  testWidgets(
    'סגירת דיאלוג מקונן משאירה את המקלדת בדיאלוג שמתחתיו',
    (tester) async {
      final inside = FocusNode();
      final outside = FocusNode();
      addTearDown(inside.dispose);
      addTearDown(outside.dispose);
      var restores = 0;

      await tester.pumpWidget(
        host(inside: inside, outside: outside, onRestore: () => restores++),
      );
      final restorer = tester.state<PluginWebViewFocusRestorerState>(
        find.byType(PluginWebViewFocusRestorer),
      );
      late BuildContext outerContext;
      showDialogUntilTornDown<void>(
        context: restorer.context,
        builder: (context) {
          outerContext = context;
          return const Dialog(child: SizedBox(height: 40));
        },
      );
      await tester.pumpAndSettle();
      showDialogUntilTornDown<void>(
        context: outerContext,
        builder: (_) => const Dialog(child: SizedBox(height: 40)),
      );
      await tester.pumpAndSettle();
      Navigator.of(outerContext).pop();
      await tester.pumpAndSettle();

      inside.requestFocus();
      await tester.pump();
      expect(inside.hasPrimaryFocus, isTrue);
      restorer.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(restores, 0);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('חזרה נוספת לחלון מבקשת שחזור נוסף', (tester) async {
    final inside = FocusNode();
    final outside = FocusNode();
    addTearDown(inside.dispose);
    addTearDown(outside.dispose);
    var restores = 0;

    await tester.pumpWidget(
      host(inside: inside, outside: outside, onRestore: () => restores++),
    );
    inside.requestFocus();
    await tester.pump();

    await leaveAndReturn(tester);
    await leaveAndReturn(tester);

    expect(restores, 2);
  });
}
