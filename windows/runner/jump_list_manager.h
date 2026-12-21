#ifndef RUNNER_JUMP_LIST_MANAGER_H_
#define RUNNER_JUMP_LIST_MANAGER_H_

#include <windows.h>

#include <string>
#include <vector>

namespace jump_list {

// פריט בקטגוריה: הכותרת המוצגת וה-URI שהוא מריץ.
struct Item {
  std::wstring title;
  std::wstring uri;
};

// קטגוריה מתחת ל"משימות" — כרטיסיות של חלון אחד.
struct Category {
  std::wstring title;
  std::vector<Item> items;
};

// בונה את ה-Jump List מחדש: משימת "חלון חדש" (`otzaria://window/new`) ואחריה
// [categories]. כל CommitList מחליף את הרשימה כולה, ולכן המשימה נבנית בכל
// עדכון. חובה לקרוא מ-thread שאיתחל COM. מחזיר true בהצלחה.
bool Commit(const std::vector<Category>& categories);

// רושם את המשימה בלבד, ברקע. עדכון קטגוריות מאוחר יותר מחליף אותו.
void AddUserTasksAsync();

// כמו [Commit], אך על thread עובד עם STA משלו, וחוזר מיד.
//
// ⚠️ אסור להריץ את הבנייה על ה-UI thread: CommitList של ה-Shell נמשך
// במחשבים מסוימים 30–180 שניות, ומאחר שה-isolate של Dart רץ על אותו thread,
// החלון הראשי לא היה מופיע כל אותו זמן (issue #1192). עדכון שמגיע בזמן שאחר
// רץ מחליף את הממתין — רק הרשימה האחרונה נכתבת.
void UpdateAsync(std::vector<Category> categories);

// ממתין עד [timeout_ms] לסיום הבנייה שרצה ברקע, ומפסיק לקבל עדכונים;
// לקריאה לפני היציאה מהתהליך.
void WaitForPendingTasks(DWORD timeout_ms);

}  // namespace jump_list

#endif  // RUNNER_JUMP_LIST_MANAGER_H_
