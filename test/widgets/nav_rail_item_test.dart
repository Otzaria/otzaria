import 'package:fluentui_system_icons/fluentui_system_icons.dart';

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: implementation_imports
import 'package:flutter_inappwebview_windows/src/in_app_webview/_static_channel.dart';
// ignore: implementation_imports
import 'package:flutter_inappwebview_windows/src/in_app_webview/custom_platform_view.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';
import 'package:otzaria/widgets/navigation/nav_rail_item.dart';

void main() {
  testWidgets('NavRailItem מצמיד tourTargetKey לכפתור עצמו', (tester) async {
    final buttonKey = GlobalKey();
    final itemKey = GlobalKey();

    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: NavRailItem(
            icon: OtzariaIcons.search_24_regular,
            label: 'איתור',
            isSelected: true,
            onTap: () {},
            tourTargetKey: buttonKey,
            tourItemKey: itemKey,
          ),
        ),
      ),
    );

    expect(buttonKey.currentWidget, isA<IconButton>());
    expect(itemKey.currentWidget, isA<SizedBox>());
  });

  group('NavRailItem — אזור לחיצה אחד לפריט כולו', () {
    Future<List<int>> pumpItem(WidgetTester tester) async {
      final taps = <int>[0];
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Center(
              child: NavRailItem(
                icon: OtzariaIcons.search_24_regular,
                label: 'חיפוש',
                isSelected: false,
                onTap: () => taps[0]++,
                tooltip: 'Ctrl+Q',
              ),
            ),
          ),
        ),
      );
      return taps;
    }

    testWidgets('לחיצה על התווית שמתחת לסמל קוראת ל-onTap', (tester) async {
      final taps = await pumpItem(tester);

      await tester.tap(find.text('חיפוש'));
      await tester.pump();

      expect(taps[0], 1);
    });

    testWidgets('לחיצה על הרווח שבין הסמל לתווית קוראת ל-onTap', (
      tester,
    ) async {
      final taps = await pumpItem(tester);

      final iconBottom = tester.getRect(find.byType(IconButton)).bottom;
      final labelTop = tester.getRect(find.text('חיפוש')).top;
      await tester.tapAt(
        Offset(
          tester.getCenter(find.text('חיפוש')).dx,
          (iconBottom + labelTop) / 2,
        ),
      );
      await tester.pump();

      expect(taps[0], 1);
    });

    testWidgets('לחיצה על הסמל קוראת ל-onTap פעם אחת בלבד', (tester) async {
      final taps = await pumpItem(tester);

      await tester.tap(find.byType(IconButton));
      await tester.pump();

      expect(taps[0], 1);
    });

    testWidgets('לפריט פעולת לחיצה נגישה אחת, בשם התווית', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpItem(tester);

      final node = tester.getSemantics(find.text('חיפוש'));
      expect(node.label, contains('חיפוש'));
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      semantics.dispose();
    });
  });

  group('NavRailItem — רוחב לפי מצב קומפקטי', () {
    Future<double> railWidth(
      WidgetTester tester, {
      required bool compact,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: NavRailItem(
              icon: OtzariaIcons.bookshelf_24_regular,
              label: 'ספרייה',
              isSelected: false,
              onTap: () {},
              compact: compact,
            ),
          ),
        ),
      );
      return tester.widget<SizedBox>(find.byType(SizedBox).first).width!;
    }

    testWidgets('רגיל משתמש ברוחב המלא', (tester) async {
      expect(await railWidth(tester, compact: false), NavRailItem.width);
    });

    testWidgets('קומפקטי מצר את הפריט', (tester) async {
      expect(await railWidth(tester, compact: true), NavRailItem.compactWidth);
      expect(NavRailItem.compactWidth, lessThan(NavRailItem.width));
      expect(NavRailItem.compactWidth, 52);
    });

    Future<double> indicatorWidth(
      WidgetTester tester, {
      required bool compact,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: NavRailItem(
              icon: OtzariaIcons.bookshelf_24_regular,
              label: 'ספרייה',
              isSelected: true,
              onTap: () {},
              compact: compact,
            ),
          ),
        ),
      );
      final button = tester.widget<IconButton>(find.byType(IconButton));
      return button.style!.minimumSize!.resolve({})!.width;
    }

    testWidgets('אינדיקטור הבחירה מצטמצם במצב קומפקטי', (tester) async {
      final normal = await indicatorWidth(tester, compact: false);
      final compact = await indicatorWidth(tester, compact: true);
      expect(compact, lessThan(normal));
    });
  });

  group('NavRailItem imageAsset support', () {
    testWidgets(
      'renders ImageIcon when imageAsset is provided (instead of IconData)',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: NavRailItem(
                imageAsset: 'assets/icon/icon_256.png',
                label: 'שמור וזכור',
                isSelected: false,
                onTap: () {},
              ),
            ),
          ),
        );

        // ה-tree צריך להכיל ImageIcon, לא Icon רגיל עם IconData fallback.
        expect(find.byType(ImageIcon), findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (w) => w is Icon && w.icon == FluentIcons.wrench_24_regular,
          ),
          findsNothing,
          reason:
              'P3 regression: image-based built-in tools must NOT fall back '
              'to a generic wrench icon in the nav rail',
        );
      },
    );

    testWidgets(
      'ImageIcon color reflects selection state (selected vs unselected)',
      (tester) async {
        Widget itemWith(bool selected) => MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: NavRailItem(
              imageAsset: 'assets/icon/icon_256.png',
              label: 'שמור וזכור',
              isSelected: selected,
              onTap: () {},
            ),
          ),
        );

        await tester.pumpWidget(itemWith(false));
        final unselected = tester.widget<ImageIcon>(find.byType(ImageIcon));
        final unselectedColor = unselected.color;

        await tester.pumpWidget(itemWith(true));
        final selected = tester.widget<ImageIcon>(find.byType(ImageIcon));
        final selectedColor = selected.color;

        expect(unselectedColor, isNotNull);
        expect(selectedColor, isNotNull);
        expect(
          selectedColor,
          isNot(equals(unselectedColor)),
          reason:
              'selected and unselected states must use different colors '
              'so the user sees which item is active',
        );
      },
    );

    testWidgets(
      'when both icon and imageAsset are given, imageAsset wins',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: NavRailItem(
                icon: FluentIcons.wrench_24_regular,
                imageAsset: 'assets/icon/icon_256.png',
                label: 'שמור וזכור',
                isSelected: false,
                onTap: () {},
              ),
            ),
          ),
        );

        expect(find.byType(ImageIcon), findsOneWidget);
        // ה-Icon לא צריך להתרנדר — ImageIcon מחליף אותו לחלוטין
        expect(
          find.byWidgetPredicate(
            (w) => w is Icon && w.icon == FluentIcons.wrench_24_regular,
          ),
          findsNothing,
        );
      },
    );

    test(
      'asserts when both icon and imageAsset are null',
      () {
        expect(
          () => NavRailItem(
            label: 'broken',
            isSelected: false,
            onTap: () {},
          ),
          throwsAssertionError,
          reason:
              'a NavRailItem with no visual must fail loudly at '
              'construction, not silently render an empty space',
        );
      },
    );
  });

  group('NavRailItem — RTL icon rendering (regression: no mirrorIcon)', () {
    testWidgets('אייקון Otzaria מוצג ישירות ללא RtlIcon', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: NavRailItem(
              icon: OtzariaIcons.book_open_large_24_regular,
              label: 'עיון',
              isSelected: false,
              onTap: () {},
            ),
          ),
        ),
      );

      expect(find.byType(RtlIcon), findsNothing);
      expect(
        find.byIcon(OtzariaIcons.book_open_large_24_regular),
        findsOneWidget,
      );
    });

    testWidgets('arrow_left משתקף ב-RTL (matchTextDirection)', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: NavRailItem(
              icon: FluentIcons.arrow_left_24_regular,
              label: 'חזרה',
              isSelected: false,
              onTap: () {},
            ),
          ),
        ),
      );

      final icon = tester.widget<Icon>(
        find.descendant(
          of: find.byType(RtlIcon),
          matching: find.byType(Icon),
        ),
      );
      expect(icon.icon, FluentIcons.arrow_left_24_regular);
      expect(
        find.descendant(
          of: find.byType(Icon),
          matching: find.byType(Transform),
        ),
        findsOneWidget,
        reason: 'Icon משקף את החץ בעצמו; החלפה נוספת הייתה מבטלת את השיקוף',
      );
    });
  });

  group('NavRailItem — טולטיפ בסרגל הניווט ליד תוסף (#6737)', () {
    ThemeData appTheme(TargetPlatform platform, {required bool compact}) =>
        AppThemeData.light(
          ColorScheme.fromSeed(seedColor: Colors.blue),
          compactMenuMode: compact,
        ).copyWith(platform: platform);

    // WebView של תוסף במצב HWND (חלון נייטיב מעל Flutter), כמו בבדיקות
    // flutter_inappwebview_windows: הערוצים מדומים והחלון נחתך סביב תוכן
    // Flutter שמכסה אותו (setHostWindowClip).
    const viewId = 7;
    const viewChannel = MethodChannel(
      'com.pichillilorenzo/custom_platform_view_$viewId',
    );
    const viewEvents = EventChannel(
      'com.pichillilorenzo/custom_platform_view_${viewId}_events',
    );
    late List<MethodCall> viewCalls;

    setUp(() {
      viewCalls = [];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(IN_APP_WEBVIEW_STATIC_CHANNEL, (
        call,
      ) async {
        if (call.method != 'createInAppWebView') return null;
        return {'id': viewId, 'renderMode': 'hwnd'};
      });
      messenger.setMockMethodCallHandler(viewChannel, (call) async {
        viewCalls.add(call);
        return null;
      });
      messenger.setMockStreamHandler(
        viewEvents,
        MockStreamHandler.inline(onListen: (arguments, events) {}),
      );
    });

    tearDown(() {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(IN_APP_WEBVIEW_STATIC_CHANNEL, null);
      messenger.setMockMethodCallHandler(viewChannel, null);
      messenger.setMockStreamHandler(viewEvents, null);
    });

    for (final testCase in [
      (name: 'רגיל ב-RTL', direction: TextDirection.rtl, compact: false),
      (name: 'קומפקטי ב-LTR', direction: TextDirection.ltr, compact: true),
    ]) {
      testWidgets('קיצור ארוך בשורה אחת, מעל התוסף — ${testCase.name}', (
        tester,
      ) async {
        const shortcut = 'CTRL + SHIFT + F';
        await tester.pumpWidget(
          MaterialApp(
            theme: appTheme(TargetPlatform.windows, compact: testCase.compact),
            home: Directionality(
              textDirection: testCase.direction,
              child: Scaffold(
                body: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    NavRailItem(
                      icon: OtzariaIcons.search_24_regular,
                      label: 'חיפוש',
                      tooltip: shortcut,
                      isSelected: false,
                      compact: testCase.compact,
                      onTap: () {},
                    ),
                    const Expanded(child: CustomPlatformView()),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        await tester.longPress(find.byType(IconButton));
        await tester.pumpAndSettle();

        final text = tester.renderObject<RenderParagraph>(find.text(shortcut));
        expect(
          text.size.height,
          lessThan(
            1.5 * text.getFullHeightForCaret(const TextPosition(offset: 0)),
          ),
          reason: 'הקיצור נשבר לכמה שורות',
        );

        final tooltipRect = tester.getRect(find.text(shortcut));
        final viewRect = tester.getRect(find.byType(CustomPlatformView));
        expect(tooltipRect.overlaps(viewRect), isTrue);
        final clips = viewCalls
            .where((call) => call.method == 'setHostWindowClip')
            .map((call) => call.arguments as Int32List)
            .toList();
        expect(
          clips,
          isNotEmpty,
          reason: 'חלון התוסף לא נחתך סביב הטולטיפ, ולכן הוא מסתיר אותו',
        );
        expect(clips.last, isNotEmpty);
      });
    }

    testWidgets('טקסט הטולטיפ גלוי בסרגל קומפקטי ב-Android', (tester) async {
      const shortcut = 'CTRL + SHIFT + F';
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(TargetPlatform.android, compact: true),
          home: Scaffold(
            body: Align(
              alignment: Alignment.centerLeft,
              child: NavRailItem(
                icon: OtzariaIcons.search_24_regular,
                label: 'חיפוש',
                tooltip: shortcut,
                isSelected: false,
                compact: true,
                onTap: () {},
              ),
            ),
          ),
        ),
      );
      await tester.longPress(find.byType(IconButton));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.text(shortcut)).width, greaterThan(0));
    });
  });
}
