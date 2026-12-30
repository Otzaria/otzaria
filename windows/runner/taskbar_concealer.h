#ifndef RUNNER_TASKBAR_CONCEALER_H_
#define RUNNER_TASKBAR_CONCEALER_H_

#include <windows.h>

// שורת המשימות מוסתרת רק מאחורי החלון העליון שלנו בכל מסך, ורק כשהוא במסך מלא
// (issue #7981). ה-shell מייחס לחלון רגיל את מסך מלא של חלון אחר באותו thread.
namespace taskbar_concealer {

// אחרי החשיפה הראשונה, מה-thread של החלונות; קריאה חוזרת אינה עושה דבר.
void Start();

void Stop();

// ההודעה ש-Explorer משדר כשהוא עולה מחדש; הסימונים שלו אבדו איתו.
bool IsTaskbarCreatedMessage(UINT message);

// מתזמן שליחה מחדש גם של סימונים שלא השתנו.
void Refresh();

}  // namespace taskbar_concealer

#endif  // RUNNER_TASKBAR_CONCEALER_H_
