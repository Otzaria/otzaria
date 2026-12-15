import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/navigation/nav_rail_item.dart';

void main() {
  // issue #7333: ב-Windows הטולטיפ של "חיפוש" (CTRL + SHIFT + F, כמה שורות
  // ברוחב הסרגל) הסתיר את "עיון" שמעליו. בגופן הבדיקות כל תו רחב, ולכן
  // קיצור קצר — גם הוא ישב על "עיון".
  for (final compact in [false, true]) {
    testWidgets(
      'טולטיפ הקיצור בסרגל אינו מכסה את הפריטים הסמוכים${compact ? ' (סרגל מצומצם)' : ''}',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final taps = <String>[];
        NavRailItem item(String label, String tooltip) => NavRailItem(
          icon: FluentIcons.book_24_regular,
          label: label,
          compact: compact,
          isSelected: false,
          onTap: () => taps.add(label),
          tooltip: tooltip,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppThemeData.light(
              ColorScheme.fromSeed(seedColor: Colors.brown),
              compactMenuMode: false,
            ),
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.only(top: 200),
                  child: SizedBox(
                    width: compact
                        ? NavRailItem.compactWidth
                        : NavRailItem.width,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        item('עיון', 'CTRL + R'),
                        item('חיפוש', 'F3'),
                        item('כלים', 'CTRL + M'),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        addTearDown(gesture.removePointer);
        await gesture.addPointer(location: Offset.zero);
        final searchIcon = tester.getCenter(
          find.descendant(
            of: find.widgetWithText(NavRailItem, 'חיפוש'),
            matching: find.byType(IconButton),
          ),
        );
        await gesture.moveTo(searchIcon);
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        final message = find.text('F3');
        expect(message, findsOneWidget);
        // הבלון כולו — המיכל המעוצב שעוטף את הטקסט.
        final bubble = tester.getRect(
          find.ancestor(of: message, matching: find.byType(Container)).first,
        );

        Rect itemRect(String label) =>
            tester.getRect(find.widgetWithText(NavRailItem, label));

        expect(
          bubble.overlaps(itemRect('עיון')),
          isFalse,
          reason: 'bubble $bubble מכסה את עיון ${itemRect('עיון')}',
        );
        expect(
          bubble.overlaps(itemRect('כלים')),
          isFalse,
          reason: 'bubble $bubble מכסה את כלים ${itemRect('כלים')}',
        );

        // הבלון יושב על הכפתור עצמו — לחיצה עדיין מגיעה אליו.
        await gesture.down(searchIcon);
        await gesture.up();
        await tester.pump();
        expect(taps, ['חיפוש']);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }
}
