#ifndef RUNNER_TAB_DRAG_OLE_H_
#define RUNNER_TAB_DRAG_OLE_H_

#include <windows.h>

#include <optional>

// שלב ה-OLE של גרירת כרטיסיה מחוץ לחלון (#6844): שורת המשימות מגיבה לריחוף
// רק בגרירת OLE, ולולאת ההזזה נכנסת רק במחוות הצמדה ([Outcome::kHandOff]).
namespace tab_drag_ole {

// עוקב אחרי מקור הקלט (עכבר מול מגע/עט) מתחילת הגרירה ועד סופה.
void BeginInputTracking();
void EndInputTracking();

// האם הודעת העכבר האחרונה סונתזה ממגע או מעט; `DoDragDrop` אינו אמין שם.
bool LastInputFromTouchOrPen();

// האם גרירת OLE רצה כעת; גרירה מקוננת (מתוך הלולאה המודאלית) אסורה.
bool IsRunning();

// חלון עליון של שורת המשימות: מחלקות ה-tray, או חלון צף של התהליך שלה.
bool IsTaskbarWindow(HWND root);

enum class Outcome {
  // `DoDragDrop` לא התחיל, או נכשל כשהכפתור לחוץ — המשך בלולאת ההזזה.
  kNotStarted,
  // כבר רצה גרירה (כניסה חוזרת): אין לעשות דבר, גם לא לולאת הזזה.
  kBusy,
  // הכפתור שוחרר. אף יעד OLE אינו מקבל `Drop` — ההחלטה נשארת אצלנו.
  kReleased,
  kEscaped,
  // הסמן מתקרב לקצה שמציע הצמדה — יש להמשיך בלולאת ההזזה.
  kHandOff,
};

struct Options {
  // התצוגה הנגררת: אינה מנויה בין חלונות התהליך.
  HWND preview = nullptr;
  // חלון המקור: אינו משוחזר ממזעור.
  HWND source = nullptr;
  // מזיז את התצוגה אל הסמן.
  void (*follow)(POINT) = nullptr;
};

struct ReleaseTarget {
  POINT cursor;
  HWND window;
  bool is_taskbar;
};

// מריץ את גרירת ה-OLE וחוסם עד שהיא מסתיימת.
Outcome Run(const Options& options, std::optional<ReleaseTarget>& release);

}  // namespace tab_drag_ole

#endif  // RUNNER_TAB_DRAG_OLE_H_
