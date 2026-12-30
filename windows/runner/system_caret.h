#ifndef RUNNER_SYSTEM_CARET_H_
#define RUNNER_SYSTEM_CARET_H_

#include <windows.h>

// סמן המערכת של Windows הולך אחרי הסמן של שדה הכתיבה ב-Dart, כדי שהזכוכית
// המגדלת ("עקוב אחרי סמן הטקסט") וכלים אחרים ידעו איפה המשתמש כותב.
// המנוע יוצר סמן 1x1 ב-(0,0) כשה-view מקבל פוקוס ומזיז אותו רק בזמן IME.
// Dart (lib/core/windowing/windows_system_caret.dart) שולח את המקום בערוץ
// otzaria/system_caret, רק כשהוא השתנה.
namespace system_caret {

// מזיז את סמן המערכת של ה-view שבפוקוס בחלון |window| ל-(x, y) בפיקסלים
// פיזיים של אזור הלקוח, בגובה |height|. לא עושה כלום כשהפוקוס אינו ב-view של
// Flutter בחלון הזה (למשל WebView2) או בזמן הרכבת IME, שבו המנוע ממקם אותו.
bool Move(HWND window, int x, int y, int height);

// מחזיר את הסמן למצב של המנוע: 1x1 ב-(0,0).
bool Park(HWND window);

}  // namespace system_caret

#endif  // RUNNER_SYSTEM_CARET_H_
