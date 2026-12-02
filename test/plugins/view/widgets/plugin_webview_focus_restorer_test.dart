import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/windowing/app_window_id.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/windowing/window_manager_app_window_controller.dart';
import 'package:otzaria/plugins/view/widgets/plugin_webview_focus_restorer.dart';

/// בחזרה לחלון (Alt-Tab) המערכת מוסרת את המקלדת לחלון Flutter ולא ל-WebView
/// של התוסף. העוטף מבקש שחזור — ורק כשהפוקוס של Flutter יושב בתוך ה-WebView.
void main() {
  late TestWidgetsFlutterBinding binding;

  setUp(() {
    binding = TestWidgetsFlutterBinding.ensureInitialized();
  });

  tearDown(() {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    AppWindowKeys.resetForTest();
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

  group('החזרת המקלדת למארח', () {
    Future<void> pumpDialogHost(
      WidgetTester tester,
      VoidCallback onReclaim,
    ) async {
      final pluginFocus = FocusNode();
      addTearDown(pluginFocus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              void openDialog() => showDialog<void>(
                context: context,
                builder: (_) => const Dialog(child: TextField(autofocus: true)),
              );

              return Material(
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(
                      LogicalKeyboardKey.keyG,
                      control: true,
                    ): openDialog,
                  },
                  child: Column(
                    children: [
                      ElevatedButton(
                        onPressed: openDialog,
                        child: const Text('איתור'),
                      ),
                      PluginWebViewFocusRestorer(
                        onRestore: () {},
                        onReclaim: onReclaim,
                        child: Focus(
                          focusNode: pluginFocus,
                          child: const SizedBox(height: 40),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      );
      pluginFocus.requestFocus();
      await tester.pump();
    }

    for (final keyboard in [false, true]) {
      testWidgets(
        'דיאלוג שנפתח ${keyboard ? 'בקיצור' : 'בכפתור'} מקבל מקלדת גם אחרי המתנה',
        (tester) async {
          var reclaims = 0;
          await pumpDialogHost(tester, () => reclaims++);
          await tester.pump(const Duration(seconds: 3));
          expect(reclaims, 0);

          if (keyboard) {
            await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
            await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
            await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          } else {
            await tester.tap(find.text('איתור'));
          }
          await tester.pumpAndSettle();

          expect(reclaims, greaterThan(0));
          expect(
            tester
                .widget<EditableText>(find.byType(EditableText))
                .focusNode
                .hasFocus,
            isTrue,
          );
          tester.testTextInput.enterText('ברכות ב');
          await tester.pump();
          expect(find.text('ברכות ב'), findsOneWidget);

          final whileOpen = reclaims;
          Navigator.of(tester.element(find.byType(TextField))).pop();
          await tester.pumpAndSettle();
          expect(reclaims, whileOpen);
        },
      );
    }

    testWidgets('שדה Flutter מקבל מקלדת רק בחלון שלו וכשהוא פעיל', (
      tester,
    ) async {
      final firstKeys = AppWindowKeys(id: const AppWindowId('first'));
      final secondKeys = AppWindowKeys(id: const AppWindowId('second'));
      final firstInput = FocusNode();
      final secondInput = FocusNode();
      final pluginFocus = FocusNode();
      addTearDown(firstInput.dispose);
      addTearDown(secondInput.dispose);
      addTearDown(pluginFocus.dispose);
      var firstReclaims = 0;
      var secondReclaims = 0;
      AppWindowKeys.activate(firstKeys);

      Widget window(
        AppWindowKeys keys,
        FocusNode input,
        VoidCallback reclaim,
      ) => Expanded(
        child: AppWindowScope(
          keys: keys,
          controller: const WindowManagerAppWindowController(),
          geometry: const WindowManagerAppWindowController(),
          child: Column(
            children: [
              TextField(focusNode: input),
              PluginWebViewFocusRestorer(
                onRestore: () {},
                onReclaim: reclaim,
                child: const SizedBox(height: 40),
              ),
            ],
          ),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: Focus(
              focusNode: pluginFocus,
              child: Row(
                children: [
                  window(firstKeys, firstInput, () => firstReclaims++),
                  window(secondKeys, secondInput, () => secondReclaims++),
                ],
              ),
            ),
          ),
        ),
      );
      firstInput.requestFocus();
      await tester.pump();
      expect(firstReclaims, 1);
      expect(secondReclaims, 0);

      secondInput.requestFocus();
      await tester.pump();
      expect(firstReclaims, 1, reason: 'אין להעביר מקלדת בגלל חלון אחר');
      expect(secondReclaims, 0, reason: 'החלון השני אינו פעיל');

      AppWindowKeys.activate(secondKeys);
      pluginFocus.requestFocus();
      await tester.pump();
      secondInput.requestFocus();
      await tester.pump();
      expect(firstReclaims, 1);
      expect(secondReclaims, 1);
    });

    testWidgets('בחלון אחד רק בקשה אחת לכל מעבר פוקוס', (tester) async {
      final input = FocusNode();
      final plugin = FocusNode();
      addTearDown(input.dispose);
      addTearDown(plugin.dispose);
      var reclaims = 0;

      Widget window(int first) => MaterialApp(
        home: Material(
          child: Column(
            children: [
              TextField(focusNode: input),
              Focus(focusNode: plugin, child: const SizedBox(height: 40)),
              for (var index = first; index < 3; index++)
                PluginWebViewFocusRestorer(
                  key: ValueKey(index),
                  onRestore: () {},
                  onReclaim: () => reclaims++,
                  child: const SizedBox(height: 40),
                ),
            ],
          ),
        ),
      );

      await tester.pumpWidget(window(0));
      input.requestFocus();
      await tester.pump();
      expect(reclaims, 1);

      await tester.pumpWidget(window(1));
      plugin.requestFocus();
      await tester.pump();
      input.requestFocus();
      await tester.pump();
      expect(reclaims, 2);

      await tester.pumpWidget(window(3));
      plugin.requestFocus();
      await tester.pump();
      input.requestFocus();
      await tester.pump();
      expect(reclaims, 2);
    });

    testWidgets('פתיחה כשהאפליקציה אינה פעילה אינה מעבירה מקלדת', (
      tester,
    ) async {
      var reclaims = 0;
      await pumpDialogHost(tester, () => reclaims++);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.tap(find.text('איתור'));
      await tester.pumpAndSettle();
      expect(reclaims, 0);
    });

    testWidgets('סגירת התוסף מסירה את המאזין לשינוי פוקוס', (tester) async {
      var reclaims = 0;
      await pumpDialogHost(tester, () => reclaims++);
      await tester.pumpWidget(
        const MaterialApp(home: Material(child: TextField(autofocus: true))),
      );
      await tester.pumpAndSettle();
      expect(reclaims, 0);
      expect(tester.takeException(), isNull);
    });
  });
}
