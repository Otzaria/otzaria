import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_theme_data.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';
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
        await tester.binding.setSurfaceSize(_window);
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

        // בשורה אחת (#7727).
        expect(
          paragraph.size.height,
          lessThan(
            1.5 *
                paragraph.getFullHeightForCaret(const TextPosition(offset: 0)),
          ),
          reason: 'הקיצור נשבר לכמה שורות בבלון $bubble',
        );

        // מעל הכפתור שמרחפים עליו, כמקובל (#7727): לא עליו, שם הסמן מסתיר
        // אותו, ולא לצד הסרגל.
        final searchButton = tester.getRect(
          find.descendant(
            of: find.widgetWithText(NavRailItem, 'חיפוש'),
            matching: find.byType(IconButton),
          ),
        );
        expect(
          bubble.bottom,
          lessThanOrEqualTo(searchButton.top),
          reason: 'bubble $bubble אינו מעל הכפתור שמרחפים עליו $searchButton',
        );
        expect(
          bubble.left <= searchIcon.dx && searchIcon.dx <= bubble.right,
          isTrue,
          reason: 'bubble $bubble אינו מעל הכפתור (x=${searchIcon.dx})',
        );
        // בתוך החלון (הסרגל בקצה הימני, הבלון רחב ממנו).
        expect(bubble.left, greaterThanOrEqualTo(0));
        expect(bubble.right, lessThanOrEqualTo(_window.width));

        // השכן שמעל: האייקון גלוי כולו (#7333 — הבלון הסתיר את "עיון" כולו).
        // מותר לכסות רק את התווית שלו.
        final upper = find.widgetWithText(NavRailItem, 'עיון');
        final upperIcon = tester.getRect(
          find.descendant(of: upper, matching: find.byType(RtlIcon)),
        );
        expect(
          bubble.overlaps(upperIcon),
          isFalse,
          reason: 'bubble $bubble מכסה את האייקון של "עיון" $upperIcon',
        );
        // השכן שמתחת אינו מכוסה כלל.
        final lower = find.widgetWithText(NavRailItem, 'כלים');
        for (final part in [
          find.descendant(of: lower, matching: find.byType(IconButton)),
          find.descendant(of: lower, matching: find.text('כלים')),
        ]) {
          expect(
            bubble.overlaps(tester.getRect(part)),
            isFalse,
            reason: 'bubble $bubble מכסה את "כלים" ${tester.getRect(part)}',
          );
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
  // הפריט הראשון בראש החלון: אין מקום מעליו, ולכן הבלון יורד מתחת לכפתור
  // (ההיפוך הרגיל של Flutter) — ולא עליו.
  testWidgets(
    'טולטיפ הקיצור של הפריט העליון יורד מתחת לכפתור כשאין מקום מעליו',
    (tester) async {
      await tester.binding.setSurfaceSize(_window);
      addTearDown(() => tester.binding.setSurfaceSize(null));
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
              child: NavRailItem(
                icon: FluentIcons.book_24_regular,
                label: 'ספרייה',
                isSelected: false,
                onTap: () {},
                tooltip: 'CTRL + L',
              ),
            ),
          ),
        ),
      );
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(gesture.removePointer);
      await gesture.addPointer(location: Offset.zero);
      final button = find.byType(IconButton);
      await gesture.moveTo(tester.getCenter(button));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      final message = find.text('CTRL + L');
      final bubble = tester.getRect(
        find.ancestor(of: message, matching: find.byType(Container)).first,
      );
      expect(
        bubble.top,
        greaterThanOrEqualTo(tester.getRect(button).bottom),
        reason: 'bubble $bubble אינו מתחת לכפתור ${tester.getRect(button)}',
      );
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
    }),
  );
}

const _shortcut = 'CTRL + SHIFT + F';
const _window = Size(1280, 800);
