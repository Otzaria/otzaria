#ifndef RUNNER_TAB_DRAG_OLE_H_
#define RUNNER_TAB_DRAG_OLE_H_

#include <windows.h>

// שלב ה-OLE של גרירת כרטיסיה מחוץ לחלון (#6844).
//
// ⚠️ לולאת ההזזה של Windows כולאת את הסמן באזור העבודה, ושורת המשימות
// מגיבה לריחוף רק בגרירת OLE. לכן מחוץ לחלון הגרירה היא `DoDragDrop`,
// ולולאת ההזזה נכנסת רק במחוות הצמדה (ראו [Outcome::kHandOff]).
namespace tab_drag_ole {

// עוקב אחרי מקור הקלט (עכבר מול מגע/עט) מתחילת הגרירה ועד סופה.
void BeginInputTracking();
void EndInputTracking();

// האם הודעת העכבר האחרונה סונתזה ממגע או מעט; `DoDragDrop` אינו אמין שם.
bool LastInputFromTouchOrPen();

enum class Outcome {
  // `DoDragDrop` לא התחיל — המשך בלולאת ההזזה.
  kNotStarted,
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

// מריץ את גרירת ה-OLE וחוסם עד שהיא מסתיימת.
Outcome Run(const Options& options);

}  // namespace tab_drag_ole

#endif  // RUNNER_TAB_DRAG_OLE_H_
