#ifndef RUNNER_TOUCH_KEYBOARD_H_
#define RUNNER_TOUCH_KEYBOARD_H_

#include <windows.h>

// מקלדת המגע של Windows (InputPane) לחלון שבו נגעו בשדה כתיבה (issue #6563).
// המנוע של Flutter ל-Windows אינו פותח אותה בעצמו; ה-Dart מחליט מתי — רק
// בנגיעה מפורשת באצבע או בעט — ושולח show/hide בערוץ otzaria/touch_keyboard.
namespace touch_keyboard {

// [fallback] משמש כשאין חלון עם פוקוס ב-thread הזה. מחזיר אם המערכת הציגה
// (או הסתירה) את המקלדת; כשל או גרסת Windows בלי InputPane מחזירים false.
bool SetVisible(HWND fallback, bool visible);

}  // namespace touch_keyboard

#endif  // RUNNER_TOUCH_KEYBOARD_H_
