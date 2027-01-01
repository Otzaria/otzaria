import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/messages/common_messages.dart';
import 'package:otzaria/widgets/feedback/otzaria_error_state.dart';

void main() {
  Future<Icon> iconFor(WidgetTester tester, String title) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: OtzariaErrorState(title: title)),
      ),
    );
    return tester.widget<Icon>(find.byType(Icon).first);
  }

  // החיפוש, תיקון הקוראים ושמור וזכור מציגים "אין ספרייה" דרך אותו רכיב.
  testWidgets('"לא נמצאה ספרייה" מוצג כמו באיתור, בלי סמל שגיאה (nolib0101)', (
    tester,
  ) async {
    final icon = await iconFor(tester, CommonMessages.libraryMissing);
    final scheme = Theme.of(tester.element(find.byType(Scaffold))).colorScheme;
    expect(icon.icon, FluentIcons.library_24_regular);
    expect(icon.color, scheme.onSurfaceVariant);
  });

  testWidgets('שגיאה אחרת נשארת עם סמל השגיאה', (tester) async {
    final icon = await iconFor(tester, 'אירעה שגיאה בעת החיפוש');
    final scheme = Theme.of(tester.element(find.byType(Scaffold))).colorScheme;
    expect(icon.icon, FluentIcons.error_circle_24_regular);
    expect(icon.color, scheme.error);
  });
}
