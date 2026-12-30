import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/text_book/view/selection/text_selection_manager.dart';

void main() {
  test('יציאה ממצב בחירה מודיעה רק כשהמצב השתנה', () {
    final manager = TextSelectionManager();
    addTearDown(manager.dispose);
    var notifications = 0;
    manager.addListener(() => notifications++);

    // כל לחיצה בקורא מנקה את הבחירה גם כשאין בחירה.
    manager.exitSelectionMode();
    expect(notifications, 0);

    manager.setAnchor(4);
    expect(notifications, 1);
    manager.exitSelectionMode();
    expect(notifications, 2);
    expect(manager.isInSelectionMode, isFalse);
    expect(manager.hasAnchor(), isFalse);

    manager.exitSelectionMode();
    expect(notifications, 2);

    manager.enterDoubleClickMode(7);
    manager.exitSelectionMode();
    expect(notifications, 4);
  });
}
