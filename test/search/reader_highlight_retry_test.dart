import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/search/reader_highlight_pattern.dart';

/// קורא גלוי שהבאת תבנית ההדגשה שלו נכשלה (למשל המנוע הוחלף באמצע) ממשיך
/// בלי הדגשת וריאנטים מהאינדקס — שגיאות כתיב, קידומות וחלק ממילה — עד שמנסים
/// שוב. הניסיון החוזר נעצר כשהקורא נסגר או כשההבאה הצליחה.
void main() {
  const noWait = [Duration.zero, Duration.zero];

  test('הבאה שנכשלה מנוסה שוב עד שהצליחה', () async {
    var calls = 0;
    await retryWhileVisible(
      attempt: () async => ++calls == 3,
      isVisible: () => true,
      delays: noWait,
    );
    expect(calls, 3);
  });

  test('כשל מתמשך נעצר אחרי מספר הניסיונות החוקי', () async {
    var calls = 0;
    await retryWhileVisible(
      attempt: () async {
        calls++;
        return false;
      },
      isVisible: () => true,
      delays: noWait,
    );
    expect(calls, noWait.length + 1);
  });

  test('קורא שנסגר באמצע אינו מנסה שוב', () async {
    var calls = 0;
    var visible = true;
    await retryWhileVisible(
      attempt: () async {
        calls++;
        visible = false;
        return false;
      },
      isVisible: () => visible,
      delays: noWait,
    );
    expect(calls, 1);
  });

  test('הבאה שהסתיימה בלי כשל אינה מנוסה שוב', () async {
    var calls = 0;
    await retryWhileVisible(
      attempt: () async {
        calls++;
        return true;
      },
      isVisible: () => true,
      delays: noWait,
    );
    expect(calls, 1);
  });
}
