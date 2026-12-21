#include "taskbar_concealer.h"

#include <dwmapi.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <map>
#include <set>
#include <vector>

namespace taskbar_concealer {
namespace {

// אירועים רצופים (גרירת חלון) מתאחדים לחישוב אחד.
constexpr UINT kCoalesceMs = 50;

DWORD g_thread = 0;
std::vector<HWINEVENTHOOK> g_hooks;
UINT_PTR g_timer = 0;
Microsoft::WRL::ComPtr<ITaskbarList2> g_taskbar;
bool g_taskbar_failed = false;
struct MarkState {
  bool fullscreen = false;
  bool covers = false;
};
std::map<HWND, MarkState> g_marked;

bool IsCloaked(HWND hwnd) {
  DWORD cloaked = 0;
  return SUCCEEDED(::DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &cloaked,
                                           sizeof(cloaked))) &&
         cloaked != 0;
}

// חלון ראשי של האפליקציה, שהמשתמש רואה: לא חלון בבעלות, כלים או תצוגת גרירה.
bool IsRelevant(HWND hwnd) {
  if (::GetWindowThreadProcessId(hwnd, nullptr) != g_thread) return false;
  if (!::IsWindowVisible(hwnd) || ::IsIconic(hwnd) || IsCloaked(hwnd)) {
    return false;
  }
  if (::GetWindow(hwnd, GW_OWNER)) return false;
  const LONG_PTR ex = ::GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
  return (ex & (WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE)) == 0;
}

// מסך מלא (של window_manager ושל המנוע) מסיר את WS_THICKFRAME ומכסה את המסך.
// חלון ממוקסם מכסה את המסך רק כששורת המשימות מוסתרת אוטומטית, ושומר עליו.
bool CoversMonitor(HWND hwnd, HMONITOR monitor) {
  if (::GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_THICKFRAME) return false;
  MONITORINFO info = {sizeof(info)};
  RECT client;
  if (!::GetMonitorInfoW(monitor, &info) || !::GetClientRect(hwnd, &client)) {
    return false;
  }
  POINT origin = {0, 0};
  ::ClientToScreen(hwnd, &origin);
  return origin.x <= info.rcMonitor.left && origin.y <= info.rcMonitor.top &&
         origin.x + client.right >= info.rcMonitor.right &&
         origin.y + client.bottom >= info.rcMonitor.bottom;
}

ITaskbarList2* Taskbar() {
  if (!g_taskbar && !g_taskbar_failed) {
    if (FAILED(::CoCreateInstance(CLSID_TaskbarList, nullptr,
                                  CLSCTX_INPROC_SERVER,
                                  IID_PPV_ARGS(&g_taskbar))) ||
        FAILED(g_taskbar->HrInit())) {
      g_taskbar.Reset();
      g_taskbar_failed = true;
    }
  }
  return g_taskbar.Get();
}

// המנוע מסמן בעצמו בכניסה למסך מלא וביציאה ממנו, ולכן שינוי כיסוי שולח שוב.
void Mark(HWND hwnd, bool fullscreen, bool covers, bool force) {
  const auto it = g_marked.find(hwnd);
  if (!force && it != g_marked.end() && it->second.fullscreen == fullscreen &&
      it->second.covers == covers) {
    return;
  }
  ITaskbarList2* taskbar = Taskbar();
  if (!taskbar) return;
  taskbar->MarkFullscreenWindow(hwnd, fullscreen ? TRUE : FALSE);
  g_marked[hwnd] = {fullscreen, covers};
}

void Update(bool force) {
  std::set<HMONITOR> decided;
  std::set<HWND> seen;
  for (HWND hwnd = ::GetTopWindow(nullptr); hwnd;
       hwnd = ::GetWindow(hwnd, GW_HWNDNEXT)) {
    if (!IsRelevant(hwnd)) continue;
    const HMONITOR monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
    const bool covers = CoversMonitor(hwnd, monitor);
    // חלון "תמיד עליון" שאינו מסך מלא לא מכריע, כמו תמונה-בתוך-תמונה.
    const bool topmost =
        (::GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST) != 0;
    if (topmost && !covers) continue;
    seen.insert(hwnd);
    const bool first_on_monitor = decided.insert(monitor).second;
    Mark(hwnd, first_on_monitor && covers, covers, force);
  }
  for (auto it = g_marked.begin(); it != g_marked.end();) {
    if (seen.count(it->first)) {
      ++it;
      continue;
    }
    if (it->second.fullscreen && ::IsWindow(it->first) && Taskbar()) {
      g_taskbar->MarkFullscreenWindow(it->first, FALSE);
    }
    it = g_marked.erase(it);
  }
}

void CALLBACK OnTimer(HWND, UINT, UINT_PTR id, DWORD) {
  ::KillTimer(nullptr, id);
  if (id == g_timer) g_timer = 0;
  Update(false);
}

void Schedule() {
  if (g_timer) return;
  g_timer = ::SetTimer(nullptr, 0, kCoalesceMs, OnTimer);
  if (!g_timer) Update(false);
}

void CALLBACK OnWinEvent(HWINEVENTHOOK, DWORD event, HWND hwnd, LONG object,
                         LONG child, DWORD, DWORD) {
  if (!hwnd || object != OBJID_WINDOW || child != CHILDID_SELF) return;
  // חלון שנהרס כבר אינו שייך ל-thread; מספיק שסימנו אותו.
  const bool ours = event == EVENT_OBJECT_DESTROY
                        ? g_marked.count(hwnd) > 0
                        : ::GetWindowThreadProcessId(hwnd, nullptr) == g_thread;
  if (ours) Schedule();
}

}  // namespace

void Start() {
  if (!g_hooks.empty()) return;
  g_thread = ::GetCurrentThreadId();
  const DWORD process = ::GetCurrentProcessId();
  const DWORD ranges[][2] = {
      {EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND},
      {EVENT_SYSTEM_MINIMIZESTART, EVENT_SYSTEM_MINIMIZEEND},
      {EVENT_OBJECT_DESTROY, EVENT_OBJECT_HIDE},
      {EVENT_OBJECT_LOCATIONCHANGE, EVENT_OBJECT_LOCATIONCHANGE},
      {EVENT_OBJECT_CLOAKED, EVENT_OBJECT_UNCLOAKED},
  };
  for (const auto& range : ranges) {
    if (HWINEVENTHOOK hook = ::SetWinEventHook(
            range[0], range[1], nullptr, OnWinEvent, process, 0,
            WINEVENT_OUTOFCONTEXT)) {
      g_hooks.push_back(hook);
    }
  }
}

void Stop() {
  for (HWINEVENTHOOK hook : g_hooks) ::UnhookWinEvent(hook);
  g_hooks.clear();
  if (g_timer) ::KillTimer(nullptr, g_timer);
  g_timer = 0;
  g_marked.clear();
  g_taskbar.Reset();
}

bool IsTaskbarCreatedMessage(UINT message) {
  static const UINT taskbar_created =
      ::RegisterWindowMessageW(L"TaskbarCreated");
  return message != 0 && message == taskbar_created;
}

void Refresh() {
  if (g_hooks.empty()) return;
  // ה-ITaskbarList2 הישן שייך ל-Explorer שנסגר.
  g_taskbar.Reset();
  g_taskbar_failed = false;
  Update(true);
}

}  // namespace taskbar_concealer
