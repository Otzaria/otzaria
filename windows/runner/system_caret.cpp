#include "system_caret.h"

#include <imm.h>
#include <wchar.h>

namespace system_caret {
namespace {

// ה-view של Flutter שבפוקוס, אם הוא בחלון |window|; אחרת nullptr.
//
// ⚠️ רק FLUTTERVIEW: לסמן יש בעלים אחד לכל thread. כשהפוקוס ב-WebView2 או
// בחלון אחר, הסמן אינו שלנו ואסור לגעת בו (#8257).
HWND FocusedFlutterView(HWND window) {
  const HWND focus = ::GetFocus();
  if (!focus || !window || ::GetAncestor(focus, GA_ROOT) != window) {
    return nullptr;
  }
  wchar_t name[32] = {};
  if (!::GetClassNameW(focus, name, 32) || wcscmp(name, L"FLUTTERVIEW") != 0) {
    return nullptr;
  }
  return focus;
}

// בזמן הרכבה המנוע מציב את הסמן בתחילת הטקסט המורכב, וחלק מה-IME ממקמים לפיו
// את חלון המועמדים (`TextInputManager::MoveImeWindow`): לא מתערבים.
bool Composing(HWND view) {
  const HIMC context = ::ImmGetContext(view);
  if (!context) return false;
  const LONG bytes = ::ImmGetCompositionStringW(context, GCS_COMPSTR, nullptr, 0);
  ::ImmReleaseContext(view, context);
  return bytes > 0;
}

// הסמן הנוכחי של ה-thread, אם הוא של |view|.
bool CurrentCaret(HWND view, RECT* rect) {
  GUITHREADINFO info{};
  info.cbSize = sizeof(info);
  if (!::GetGUIThreadInfo(::GetCurrentThreadId(), &info)) return false;
  if (info.hwndCaret != view) return false;
  *rect = info.rcCaret;
  return true;
}

}  // namespace

bool Move(HWND window, int x, int y, int height) {
  const HWND view = FocusedFlutterView(window);
  if (!view || Composing(view)) return false;
  if (height < 1) height = 1;
  RECT caret{};
  // הסמן של המנוע הוא 1x1, ואחרי הרכבת IME המנוע הורס אותו (DestroyImeWindow)
  // אף שהפוקוס נשאר. יוצרים אותו מחדש בגובה השורה; בלי ShowCaret, כמו במנוע,
  // ולכן אין סמן שני על המסך.
  if (!CurrentCaret(view, &caret) || caret.bottom - caret.top != height) {
    if (!::CreateCaret(view, nullptr, 1, height)) return false;
  }
  return ::SetCaretPos(x, y) != FALSE;
}

bool Park(HWND window) {
  const HWND view = FocusedFlutterView(window);
  RECT caret{};
  if (!view || Composing(view) || !CurrentCaret(view, &caret)) return false;
  if (caret.bottom - caret.top != 1 && !::CreateCaret(view, nullptr, 1, 1)) {
    return false;
  }
  return ::SetCaretPos(0, 0) != FALSE;
}

}  // namespace system_caret
