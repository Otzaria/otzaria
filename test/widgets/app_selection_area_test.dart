import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';

const _copyLimit = BookProtection.copySegmentLimit;

String _lines(int count) =>
    [for (var i = 1; i <= count; i++) 'שורה $i'].join('\n');

void main() {
  Widget buildHarness({
    required Widget child,
    TargetPlatform? platform,
    AppSelectionActionsBuilder? additionalActionsBuilder,
  }) {
    return MaterialApp(
      locale: const Locale('he', 'IL'),
      theme: ThemeData(platform: platform ?? TargetPlatform.windows),
      home: Scaffold(
        body: Directionality(
          textDirection: TextDirection.rtl,
          child: AppSelectionArea(
            additionalActionsBuilder: additionalActionsBuilder,
            child: child,
          ),
        ),
      ),
    );
  }

  Future<void> rightClickAt(WidgetTester tester, Offset position) async {
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(position);
    await gesture.down(position);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
  }

  Future<void> selectAll(WidgetTester tester) async {
    tester
        .state<SelectableRegionState>(find.bySubtype<SelectableRegion>())
        .selectAll();
    await tester.pump();
  }

  testWidgets('לחיצה ימנית פותחת את תפריט אוצריא ולא את תפריט ברירת המחדל', (
    tester,
  ) async {
    await tester.pumpWidget(buildHarness(child: const Text('טקסט לדוגמה')));
    await tester.pumpAndSettle();

    await rightClickAt(tester, tester.getCenter(find.text('טקסט לדוגמה')));

    expect(
      find.text('העתק'),
      findsOneWidget,
      reason: 'תפריט ההקשר של אוצריא חייב להכיל "העתק"',
    );
    expect(
      find.byType(AdaptiveTextSelectionToolbar),
      findsNothing,
      reason: 'תפריט ברירת המחדל של Flutter חייב להיות מדוכא',
    );
  });

  testWidgets('"העתק" מנוטרל כשאין טקסט נבחר', (tester) async {
    await tester.pumpWidget(buildHarness(child: const Text('טקסט לדוגמה')));
    await tester.pumpAndSettle();

    await rightClickAt(tester, tester.getCenter(find.text('טקסט לדוגמה')));

    final copyItem = tester.widget<MenuItemButton>(
      find.ancestor(
        of: find.text('העתק'),
        matching: find.byType(MenuItemButton),
      ),
    );
    expect(
      copyItem.onPressed,
      isNull,
      reason: 'ללא בחירה פעילה "העתק" צריך להיות מנוטרל',
    );
  });

  testWidgets('בחירה נשמרת בלחיצה ימנית והעתקה מעבירה את הטקסט ללוח', (
    tester,
  ) async {
    String? clipboardText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    const text = 'טקסט שנבחר להעתקה';
    await tester.pumpWidget(buildHarness(child: const Text(text)));
    await tester.pumpAndSettle();
    await selectAll(tester);

    await rightClickAt(tester, tester.getCenter(find.text(text)));

    final copyItem = tester.widget<MenuItemButton>(
      find.ancestor(
        of: find.text('העתק'),
        matching: find.byType(MenuItemButton),
      ),
    );
    expect(copyItem.onPressed, isNotNull);

    await tester.tap(find.text('העתק'));
    await tester.pump();
    expect(clipboardText, text);
  });

  testWidgets('מקור בחירה מועתק כשהלחיצה עליו, גם כשיש בחירה חיצונית', (
    tester,
  ) async {
    String? clipboardText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpWidget(
      buildHarness(
        child: const Column(
          children: [Text('בחירה חיצונית'), Text('הערה פנימית')],
        ),
      ),
    );
    await tester.pumpAndSettle();

    const sourceText = 'בחירת Quill';
    String selectionSource() => sourceText;
    final sourceBounds = tester.getRect(find.text('הערה פנימית'));
    tester
        .state<AppSelectionAreaState>(find.byType(AppSelectionArea))
        .addSelectionSource(
          selectionSource,
          containsPosition: sourceBounds.contains,
        );
    await selectAll(tester);

    await rightClickAt(tester, sourceBounds.center);
    await tester.tap(find.text('העתק'));
    await tester.pump();

    expect(clipboardText, sourceText);
  });

  testWidgets('לחיצה מחוץ למקור נוסף מעתיקה את בחירת SelectionArea', (
    tester,
  ) async {
    String? clipboardText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    const text = 'טקסט לבחירה חיצונית';
    await tester.pumpWidget(buildHarness(child: const Text(text)));
    await tester.pumpAndSettle();

    String selectionSource() => 'בחירת Quill';
    tester
        .state<AppSelectionAreaState>(find.byType(AppSelectionArea))
        .addSelectionSource(selectionSource, containsPosition: (_) => false);
    await selectAll(tester);

    await rightClickAt(tester, tester.getCenter(find.text(text)));
    await tester.tap(find.text('העתק'));
    await tester.pump();

    expect(clipboardText, text);
  });

  testWidgets('מקור ריק בלחיצה לא מעתיק בחירה חיצונית ישנה', (tester) async {
    await tester.pumpWidget(
      buildHarness(
        child: const Column(
          children: [Text('בחירה חיצונית'), Text('עורך ריק')],
        ),
      ),
    );
    await tester.pumpAndSettle();

    String selectionSource() => '';
    final sourceBounds = tester.getRect(find.text('עורך ריק'));
    tester
        .state<AppSelectionAreaState>(find.byType(AppSelectionArea))
        .addSelectionSource(
          selectionSource,
          containsPosition: sourceBounds.contains,
        );
    await selectAll(tester);

    await rightClickAt(tester, sourceBounds.center);

    final copyItem = tester.widget<MenuItemButton>(
      find.ancestor(
        of: find.text('העתק'),
        matching: find.byType(MenuItemButton),
      ),
    );
    expect(copyItem.onPressed, isNull);
  });

  testWidgets('ב-Android לחיצה ארוכה משתמשת בבחירה ובתפריט המגע המקוריים', (
    tester,
  ) async {
    const text = 'טקסט למגע';
    await tester.pumpWidget(
      buildHarness(child: const Text(text), platform: TargetPlatform.android),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text(text));
    await tester.pumpAndSettle();

    expect(
      find.byType(AdaptiveTextSelectionToolbar),
      findsOneWidget,
      reason: 'תפריט המגע חייב להיפתח לאחר ש-SelectionArea יצר בחירה',
    );
    expect(
      find.descendant(
        of: find.byType(AppContextMenuRegion),
        matching: find.byType(MenuItemButton),
      ),
      findsNothing,
      reason: 'תפריט הלחיצה הימנית לא צריך להתחרות בבחירת המגע',
    );
  });

  testWidgets('פעולה נוספת מקבלת בחירה עדכנית, כולל ניקוי ובחירה ריקה', (
    tester,
  ) async {
    const text = 'טקסט שנבחר לפעולה';
    final received = <String?>[];
    await tester.pumpWidget(
      buildHarness(
        child: const Text(text),
        additionalActionsBuilder: (_, selected) => [
          (
            label: 'פעולת בדיקה',
            icon: null,
            onPressed: () => received.add(selected),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    Future<void> invoke() async {
      final position = tester.getCenter(find.text(text));
      await mouse.moveTo(position);
      await mouse.down(position);
      await tester.pump();
      await mouse.up();
      await tester.pumpAndSettle();
      expect(find.text('העתק'), findsOneWidget);
      await tester.tap(find.text('פעולת בדיקה'));
      await tester.pumpAndSettle();
    }

    await invoke();
    await selectAll(tester);
    await invoke();
    tester
        .state<SelectableRegionState>(find.bySubtype<SelectableRegion>())
        .clearSelection();
    await tester.pump();
    await invoke();
    expect(received, [null, text, null]);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets(
      'פעולה נוספת בסרגל המגע שומרת את הבחירה וסוגרת אותו: $platform',
      (
        tester,
      ) async {
        const text = 'בחירת טקסט לפעולה';
        String? received;
        await tester.pumpWidget(
          buildHarness(
            platform: platform,
            child: const Text(text),
            additionalActionsBuilder: (_, selected) => [
              (
                label: 'פעולת בדיקה',
                icon: null,
                onPressed: () => received = selected,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        await tester.longPress(find.text(text));
        await tester.pumpAndSettle();
        expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget);
        await tester.tap(find.text('פעולת בדיקה'));
        await tester.pumpAndSettle();
        expect(received, isNotNull);
        expect(received!.trim(), isNotEmpty);
        expect(text, contains(received!));
        expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
      },
    );
  }

  for (final appearance in ['light', 'dark', 'white']) {
    for (final width in [360.0, 1000.0]) {
      testWidgets(
        'Windows: first touch selects, next hold copies in $appearance/$width',
        (tester) async {
          await tester.binding.setSurfaceSize(Size(width, 700));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          String? clipboardText;
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async {
              if (call.method == 'Clipboard.setData') {
                clipboardText = (call.arguments as Map)['text'] as String?;
              }
              return null;
            },
          );
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(SystemChannels.platform, null),
          );
          addTearDown(() async {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(Duration.zero);
          });
          const text = 'ראשית התורה אמת לעולם';
          const word = 'התורה';
          final seed = appearance == 'white'
              ? AppSeedColors.white
              : AppSeedColors.defaultLight;
          final brightness = appearance == 'dark'
              ? Brightness.dark
              : Brightness.light;
          final theme = AppThemeData.light(
            AppThemeData.createColorScheme(seed, brightness),
            compactMenuMode: false,
            variant: AppThemeVariant.ofSeed(seed),
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: Directionality(
                  textDirection: TextDirection.rtl,
                  child: child!,
                ),
              ),
              home: const Scaffold(
                body: Padding(
                  padding: EdgeInsets.all(24),
                  child: AppSelectionArea(
                    child: Text(text, style: TextStyle(fontSize: 20)),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.text(text),
              matching: find.byType(RichText),
            ),
          );
          final start = text.indexOf(word);
          final box = paragraph
              .getBoxesForSelection(
                TextSelection(
                  baseOffset: start,
                  extentOffset: start + word.length,
                ),
              )
              .single;
          final position = paragraph.localToGlobal(box.toRect().center);
          Future<void> hold() async {
            final gesture = await tester.createGesture(
              kind: PointerDeviceKind.touch,
            );
            addTearDown(gesture.removePointer);
            await gesture.down(position);
            await tester.pump(
              kLongPressTimeout + const Duration(milliseconds: 20),
            );
            await gesture.up();
            await tester.pumpAndSettle();
          }

          await hold();
          expect(find.byType(MenuItemButton), findsNothing);
          await hold();
          expect(find.text('העתק'), findsOneWidget);
          await tester.tap(find.text('העתק'));
          await tester.pumpAndSettle();
          expect(
            clipboardText,
            word,
            reason: 'הבחירה היא המילה שנבחרה במגע, ולא הפסקה השלמה',
          );
        },
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );
    }
  }

  group('תוכן ספר מוגן', () {
    late List<String> clipboard;

    setUp(() {
      clipboard = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboard.add((call.arguments as Map)['text'] as String);
            }
            return null;
          });
    });

    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );

    Future<void> pumpProtected(WidgetTester tester, String text) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppSelectionArea(
              protection: () async => const BookProtection(level: 1),
              child: Text(text),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await selectAll(tester);
    }

    Future<void> invokeCopy(WidgetTester tester) async {
      Actions.invoke(
        tester.element(find.bySubtype<SelectableRegion>()),
        CopySelectionTextIntent.copy,
      );
      await tester.pumpAndSettle();
    }

    testWidgets('Ctrl+C על שורה מעל המגבלה נחסם', (tester) async {
      await pumpProtected(tester, _lines(_copyLimit + 1));
      await invokeCopy(tester);
      expect(clipboard, isEmpty);
    });

    testWidgets('תחום חסר או בלי מדידת בחירה שומר על ההגנה', (tester) async {
      await tester.pumpWidget(
        buildHarness(child: Text(_lines(_copyLimit + 1))),
      );
      final area = tester.state<AppSelectionAreaState>(
        find.byType(AppSelectionArea),
      );
      final scope = Object();
      area.addProtectionSource(
        () async => const BookProtection(level: 1),
        scope: scope,
      );
      await selectAll(tester);
      await invokeCopy(tester);
      expect(clipboard, isEmpty);

      area.addProtectionScope(scope, () => null);
      await invokeCopy(tester);
      expect(clipboard, isEmpty);
    });

    testWidgets('כפתור ההעתקה בסרגל המגע עובר דרך המגבלה', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1200);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: Scaffold(
            body: AppSelectionArea(
              protection: () async => const BookProtection(level: 1),
              child: Text(_lines(_copyLimit + 1)),
              additionalActionsBuilder: (_, _) => [
                (label: 'מידע', icon: null, onPressed: () {}),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(Text).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('Copy').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsNothing);
      expect(clipboard, isEmpty);
    });

    testWidgets('Ctrl+C על עד המגבלה מועתק', (tester) async {
      await pumpProtected(tester, _lines(_copyLimit));
      await invokeCopy(tester);
      expect(clipboard, [_lines(_copyLimit)]);
    });

    for (final count in [_copyLimit, _copyLimit + 1]) {
      testWidgets(
        'Windows: touch selection and second-hold copy honor $count segments',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(360, 900));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          addTearDown(() async {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(Duration.zero);
          });
          final text = _lines(count);
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(platform: TargetPlatform.windows),
              home: Scaffold(
                body: Directionality(
                  textDirection: TextDirection.rtl,
                  child: AppSelectionArea(
                    protection: () async => const BookProtection(level: 1),
                    child: Text(
                      text,
                      style: const TextStyle(fontSize: 14, height: 1),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.text(text),
              matching: find.byType(RichText),
            ),
          );
          Offset point(int start, int end) => paragraph.localToGlobal(
            paragraph
                .getBoxesForSelection(
                  TextSelection(baseOffset: start, extentOffset: end),
                )
                .single
                .toRect()
                .center,
          );
          final start = point(0, 4);
          final gesture = await tester.createGesture(
            kind: PointerDeviceKind.touch,
          );
          addTearDown(gesture.removePointer);
          await gesture.down(start);
          await tester.pump(
            kLongPressTimeout + const Duration(milliseconds: 20),
          );
          await gesture.moveTo(
            point(text.length - '$count'.length, text.length),
          );
          await tester.pump();
          await gesture.up();
          await tester.pumpAndSettle();
          expect(find.byType(MenuItemButton), findsNothing);

          await gesture.down(start);
          await tester.pump(
            kLongPressTimeout + const Duration(milliseconds: 20),
          );
          await gesture.up();
          await tester.pumpAndSettle();
          expect(find.text('העתק'), findsOneWidget);
          await tester.tap(find.text('העתק'));
          await tester.pumpAndSettle();
          expect(clipboard, count == _copyLimit ? [text] : isEmpty);
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );
    }
  });
}
