import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';

import '../support/preview_selection_helpers.dart';

part 'app_context_menu_hover_cases.dart';
part 'app_context_menu_open_cases.dart';
part 'app_context_menu_preview_cases.dart';
part 'app_context_menu_selection_cases.dart';
part 'app_context_menu_touch_cases.dart';

Future<void> openContextMenu(
  WidgetTester tester, {
  required List<AppContextMenuEntry> entries,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: AppContextMenuRegion(
            menuBuilder: (_, _) => entries,
            child: const SizedBox(
              width: 100,
              height: 100,
              child: ColoredBox(color: Colors.amber),
            ),
          ),
        ),
      ),
    ),
  );

  final gesture = await tester.createGesture(
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryButton,
  );
  await gesture.addPointer(location: Offset.zero);
  addTearDown(gesture.removePointer);

  final regionCenter = tester.getCenter(find.byType(AppContextMenuRegion));
  await gesture.moveTo(regionCenter);
  await gesture.down(regionCenter);
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

Future<bool> rightClickAndReportOuterFired(
  WidgetTester tester, {
  required bool preserveSelection,
}) async {
  var outerFired = false;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          // מדמה את ה-TapGestureRecognizer לכפתור הימני של SelectableRegion (אב)
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onSecondaryTapDown: (_) => outerFired = true,
            child: AppContextMenuRegion(
              shouldPreserveSelectionOnSecondaryTap: (_) => preserveSelection,
              menuBuilder: (_, _) => [
                AppContextMenuEntry(label: 'העתק', onTap: () {}),
              ],
              child: const SizedBox(
                width: 100,
                height: 100,
                child: ColoredBox(color: Colors.amber),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  final gesture = await tester.createGesture(
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryButton,
  );
  await gesture.addPointer(location: Offset.zero);
  addTearDown(gesture.removePointer);

  final regionCenter = tester.getCenter(find.byType(AppContextMenuRegion));
  await gesture.moveTo(regionCenter);
  await gesture.down(regionCenter);
  // החזקה מעבר ל-kPressTimeout (100ms) — כך שאצל האב ה-deadline היה יורה
  // onSecondaryTapDown אלמלא נדחה מהזירה.
  await tester.pump(const Duration(milliseconds: 200));
  await gesture.up();
  await tester.pumpAndSettle();
  return outerFired;
}

Future<bool> touchHoldAndReportOuterTapDown(
  WidgetTester tester, {
  required bool preserveSelection,
  Duration hold = const Duration(milliseconds: 600),
  Offset moveBy = Offset.zero,
}) async {
  var outerFired = false;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          // מדמה את ה-onTapDown הנורה ב-deadline של SelectableRegion (אב)
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTapDown: (_) => outerFired = true,
            child: AppContextMenuRegion(
              shouldPreserveSelectionOnSecondaryTap: (_) => preserveSelection,
              menuBuilder: (_, _) => [
                AppContextMenuEntry(label: 'העתק', onTap: () {}),
              ],
              child: const SizedBox(
                width: 100,
                height: 100,
                child: ColoredBox(color: Colors.amber),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  final gesture = await tester.createGesture(kind: PointerDeviceKind.touch);
  addTearDown(gesture.removePointer);

  final regionCenter = tester.getCenter(find.byType(AppContextMenuRegion));
  await gesture.down(regionCenter);
  if (moveBy != Offset.zero) {
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(moveBy);
  }
  await tester.pump(hold);
  await gesture.up();
  await tester.pumpAndSettle();
  return outerFired;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // חלונית מקובעת שורדת את סגירת התפריט — יש לסגור אותה בין טסטים.
  tearDown(LinkPreviewOverlay.dismiss);

  // ───────────────────────────────────────────────────────────────────────
  // הקבצים הקשורים לבאג: בעת פתיחת תפריט הקשר, הסימון הוויזואלי של
  // SelectionArea היה נעלם כשהעכבר נכנס לאזור התפריט. הסיבה: MenuItemButton
  // ו-SubmenuButton של Flutter קוראים requestFocus() על focusNode פנימי
  // בריחוף, מה שגורם ל-SelectableRegion להפסיד את הפוקוס ולהפעיל
  // clearSelection(). כעת שני הסוגים אינם גוזלים פוקוס.
  // ───────────────────────────────────────────────────────────────────────

  _focusAndHoverTests();

  _selectionTests();

  _openAndRefreshTests();

  _hoverPreviewTests();

  _touchAndKeyboardTests();
}
