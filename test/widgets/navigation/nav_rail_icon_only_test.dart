import 'dart:ui' show Tristate;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/feedback/edge_scrollbar_behavior.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';
import 'package:otzaria/widgets/navigation/nav_rail_column.dart';
import 'package:otzaria/widgets/navigation/nav_rail_item.dart';

import '../../support/golden_fonts.dart';

const _names = ['ספרייה', 'איתור', 'עיון', 'חיפוש', 'כלים', 'הרחבות'];
const _shortcut = 'CTRL + SHIFT + F';

ThemeData _theme() => AppThemeData.light(
  ColorScheme.fromSeed(seedColor: Colors.brown),
  compactMenuMode: true,
);

void main() {
  setUpAll(loadGoldenFonts);

  group('NavRailItem כאייקון בלבד', () {
    Future<void> pumpItem(
      WidgetTester tester, {
      bool iconOnly = true,
      String? tooltip = _shortcut,
      bool isSelected = true,
      bool isTourHighlighted = false,
      double textScale = 1,
    }) => tester.pumpWidget(
      MaterialApp(
        theme: _theme(),
        home: MediaQuery.withClampedTextScaling(
          minScaleFactor: textScale,
          maxScaleFactor: textScale,
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Align(
              alignment: AlignmentDirectional.topStart,
              child: NavRailItem(
                icon: FluentIcons.library_24_regular,
                label: 'ספרייה',
                tooltip: tooltip,
                isSelected: isSelected,
                isTourHighlighted: isTourHighlighted,
                compact: true,
                iconOnly: iconOnly,
                onTap: () {},
              ),
            ),
          ),
        ),
      ),
    );

    for (final (platform, target) in [
      (TargetPlatform.windows, 40.0),
      (TargetPlatform.android, 48.0),
    ]) {
      testWidgets(
        'הפריט ברוחב יעד הלחיצה, $target, בכל גודל טקסט',
        (tester) async {
          for (final textScale in [1.0, 1.3, 2.0]) {
            await pumpItem(tester, textScale: textScale);
            expect(find.text('ספרייה'), findsNothing);
            expect(
              tester.getSize(find.byType(IconButton)),
              Size.square(target),
            );
            expect(
              tester.getSize(find.byType(NavRailItem)),
              Size(target, target + 4),
            );
          }
          // גם כשהפריט לא נבחר הכפתור לא מוקטן על המסך, ולחיצה בפינה נקלטת.
          await pumpItem(tester, isSelected: false);
          await tester.pumpAndSettle();
          final button = tester.getRect(find.byType(IconButton));
          expect(button.width, closeTo(target, .01));
          expect(button.height, closeTo(target, .01));
          await pumpItem(tester, iconOnly: false);
          expect(find.text('ספרייה'), findsOneWidget);
          expect(
            tester.getSize(find.byType(NavRailItem)).width,
            NavRailItem.compactWidth,
          );
        },
        variant: TargetPlatformVariant.only(platform),
      );
    }

    testWidgets('קורא המסך: השם, הקיצור והבחירה כמו עם תווית, והשם פעם אחת', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      SemanticsData data() =>
          tester.getSemantics(find.byType(IconButton)).getSemanticsData();
      for (final iconOnly in [false, true]) {
        await pumpItem(tester, iconOnly: iconOnly);
        expect(data().label, 'ספרייה');
        expect(data().tooltip, _shortcut);
        expect(data().flagsCollection.isSelected, Tristate.isTrue);
        expect(data().flagsCollection.isButton, isTrue);
        expect(data().hasAction(SemanticsAction.tap), isTrue);
      }
      await pumpItem(tester, tooltip: null);
      expect(data().label, 'ספרייה');
      expect(data().tooltip, isEmpty);
      handle.dispose();
    });

    testWidgets('יעד הסיור מסומן גם בלי תווית', (tester) async {
      Color? iconColor() => tester
          .widget<Icon>(
            find.descendant(
              of: find.byType(RtlIcon),
              matching: find.byType(Icon),
            ),
          )
          .color;
      final primary = _theme().colorScheme.primary;
      await pumpItem(tester, isSelected: false);
      expect(iconColor(), isNot(primary));
      await pumpItem(tester, isSelected: false, isTourHighlighted: true);
      await tester.pumpAndSettle();
      expect(iconColor(), primary);
    });

    testWidgets('פריט בלי קיצור (כלי מוצמד או תוסף): השם לבדו בבלון', (
      tester,
    ) async {
      await pumpItem(tester, tooltip: null);
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(gesture.removePointer);
      await gesture.addPointer(location: const Offset(400, 400));
      // בפינת הכפתור, לא על האייקון: כל הכפתור מציג את השם.
      await gesture.moveTo(
        tester.getTopLeft(find.byType(IconButton)) + const Offset(4, 4),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('ספרייה'), findsOneWidget);
    });
  });

  group('NavRailColumn של אייקונים בלבד', () {
    for (final direction in TextDirection.values) {
      testWidgets(
        'הבלון לצד הסרגל: שם וקיצור, בלי לכסות כפתור (${direction.name})',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(1366, 500));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          await tester.pumpWidget(_rail(height: 500, direction: direction));
          final gesture = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          addTearDown(gesture.removePointer);
          await gesture.addPointer(location: const Offset(683, 250));
          for (final name in [..._names, 'הגדרות']) {
            final button = tester.getRect(_button(name));
            await gesture.moveTo(button.center);
            await tester.pump(const Duration(seconds: 2));
            await tester.pumpAndSettle();
            final message = find.text('$name\n$_shortcut');
            expect(message, findsOneWidget);
            final bubble = tester.getRect(
              find
                  .ancestor(of: message, matching: find.byType(DecoratedBox))
                  .first,
            );
            for (final other in [..._names, 'הגדרות']) {
              expect(
                bubble.overlaps(tester.getRect(_button(other))),
                isFalse,
                reason: 'הבלון של $name מכסה את $other',
              );
            }
            expect(bubble.center.dy, closeTo(button.center.dy, 1));
            expect(bubble.left, greaterThanOrEqualTo(0));
            expect(bubble.right, lessThanOrEqualTo(1366));
            final text = tester.renderObject<RenderParagraph>(message);
            expect(text.size.height, inInclusiveRange(30, 50));
            expect(text.didExceedMaxLines, isFalse);
          }
        },
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );
    }

    testWidgets(
      'בחלון נמוך הסרגל גולל, ופס הגלילה לא מצר את הכפתורים',
      (tester) async {
        await tester.pumpWidget(_rail(height: 200));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          Scrollable.of(
            tester.element(_button('ספרייה')),
          ).position.maxScrollExtent,
          greaterThan(0),
        );
        expect(tester.getSize(_button('ספרייה')), const Size.square(40));
        // האייקון (24) מחוץ לרצועה שהפס מצויר בה.
        final column = tester.getRect(find.byType(NavRailColumn));
        final icon = find.descendant(
          of: _button('ספרייה'),
          matching: find.byType(RtlIcon),
        );
        expect(
          column.right - tester.getRect(icon).right,
          greaterThanOrEqualTo(8),
        );
        await tester.ensureVisible(_button('הגדרות'));
        await tester.pump();
        expect(_button('הגדרות').hitTestable(), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  });
}

Finder _button(String label) => find.descendant(
  of: find.byWidgetPredicate((w) => w is NavRailItem && w.label == label),
  matching: find.byType(IconButton),
);

Widget _rail({
  required double height,
  TextDirection direction = TextDirection.rtl,
}) {
  NavRailItem item(String label) => NavRailItem(
    icon: FluentIcons.book_24_regular,
    label: label,
    tooltip: _shortcut,
    isSelected: false,
    compact: true,
    iconOnly: true,
    onTap: () {},
  );
  return MaterialApp(
    theme: _theme(),
    scrollBehavior: const EdgeScrollbarBehavior.right(),
    home: Directionality(
      textDirection: direction,
      child: Align(
        alignment: AlignmentDirectional.topStart,
        child: Builder(
          builder: (context) => SizedBox(
            width: NavRailItem.iconOnlyWidth(context),
            height: height,
            child: NavRailColumn(
              items: [for (final name in _names) item(name)],
              bottomItem: item('הגדרות'),
            ),
          ),
        ),
      ),
    ),
  );
}
