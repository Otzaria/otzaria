import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/navigation/nav_rail_item.dart';

import '../../support/golden_fonts.dart';

void main() {
  // issue #7333: ב-Windows הטולטיפ של "חיפוש" (CTRL + SHIFT + F, כמה שורות
  // ברוחב הסרגל) הסתיר את "עיון" שמעליו; בסרגל המצומצם הוא נשבר תו אחר תו.
  // issue #7727: הבלון שמורכז על הפריט כוסה בסמן העכבר שמרחף על הכפתור.
  // גופן אמיתי (Rubik בשם Segoe UI), כדי שהשבירה לשורות תהיה כמו באפליקציה.
  setUpAll(loadGoldenFonts);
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
                        item('חיפוש', _shortcut),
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

        final message = find.text(_shortcut);
        expect(message, findsOneWidget);
        // הבלון כולו — המיכל המעוצב שעוטף את הטקסט.
        final bubble = tester.getRect(
          find.ancestor(of: message, matching: find.byType(Container)).first,
        );

        // השבירה לשורות היא לפי מילים, לא תו אחר תו.
        final paragraph = tester.renderObject<RenderParagraph>(message);
        for (final word in ['CTRL', 'SHIFT']) {
          final start = _shortcut.indexOf(word);
          final boxes = paragraph.getBoxesForSelection(
            TextSelection(baseOffset: start, extentOffset: start + word.length),
          );
          expect(
            boxes.map((b) => b.top).toSet(),
            hasLength(1),
            reason: '"$word" נשבר בין שורות בבלון $bubble',
          );
        }

        // לא על הכפתור שמרחפים עליו, שם הסמן מסתיר אותו (#7727), אלא לידו,
        // בצד התוכן (ב-RTL הסרגל מימין והתוכן משמאל).
        final searchButton = tester.getRect(
          find.descendant(
            of: find.widgetWithText(NavRailItem, 'חיפוש'),
            matching: find.byType(IconButton),
          ),
        );
        expect(
          bubble.overlaps(searchButton),
          isFalse,
          reason: 'bubble $bubble מכסה את הכפתור שמרחפים עליו $searchButton',
        );
        expect(
          bubble.right,
          lessThanOrEqualTo(
            tester.getRect(find.widgetWithText(NavRailItem, 'חיפוש')).left,
          ),
        );
        expect(
          (bubble.center.dy - searchIcon.dy).abs(),
          lessThan(1),
          reason: 'הבלון ממורכז על הכפתור, בגובה שלו',
        );

        // לא נוגע באייקון ובתווית של השכנים.
        for (final label in ['עיון', 'כלים']) {
          final item = find.widgetWithText(NavRailItem, label);
          for (final part in [
            find.descendant(of: item, matching: find.byType(IconButton)),
            find.descendant(of: item, matching: find.text(label)),
          ]) {
            expect(
              bubble.overlaps(tester.getRect(part)),
              isFalse,
              reason: 'bubble $bubble מכסה את $label ${tester.getRect(part)}',
            );
          }
        }

        // לחיצה על הכפתור מגיעה אליו.
        await gesture.down(searchIcon);
        await gesture.up();
        await tester.pump();
        expect(taps, ['חיפוש']);
      },
      variant: TargetPlatformVariant({
        TargetPlatform.windows,
        TargetPlatform.linux,
        TargetPlatform.macOS,
      }),
    );
  }
}

const _shortcut = 'CTRL + SHIFT + F';
