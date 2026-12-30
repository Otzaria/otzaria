// #8458: מה רשומת התקיעה אומרת על WM_SYSCOMMAND ועל מי ש-UI ממתין לו.
// עיצוב השורות נבדק בכל מערכת; ב-Windows גם התרחיש האמיתי שנמדד.
#include "ui_wait_chain.h"

#include <iostream>
#include <string>

#ifdef _WIN32
#include <thread>
#endif

namespace {

int failures = 0;

void Check(bool ok, const char* name) {
  std::cout << (ok ? "ok   " : "FAIL ") << name << std::endl;
  if (!ok) ++failures;
}

bool Contains(const std::string& text, const std::string& part) {
  return text.find(part) != std::string::npos;
}

void FormatTests() {
  using namespace ui_wait_chain;
  Check(FormatSysCommand(0xF022, 13600, true) ==
            "Last system command: SC_MINIMIZE (0xF020), 13600ms ago, "
            "still running\n",
        "system command line keeps the command and whether it returned");
  Check(Contains(FormatSysCommand(0xF120, 5, false), "SC_RESTORE (0xF120)"),
        "restore is named");
  Check(Contains(FormatSysCommand(0xF140, 5, false), "other (0xF140)"),
        "unknown command keeps its value");

  std::vector<Node> chain = {
      {kThreadType, kBlockedStatus, 100, 1, ""},
      {kSendMessageType, 6, 0, 0, ""},
      {kThreadType, kBlockedStatus, 200, 7, "msedgewebview2.exe"},
  };
  Check(FormatChain(chain, false, 100) ==
            "UI wait chain: thread 1 (blocked) -> SendMessage -> thread 7 in "
            "msedgewebview2.exe pid 200 (blocked)\n",
        "chain names the other process and thread");
  chain[2].pid = 100;
  Check(FormatChain(chain, true, 100) ==
            "UI wait chain: thread 1 (blocked) -> SendMessage -> thread 7 "
            "(blocked) (deadlock)\n",
        "same process: thread only, and a cycle is marked");
  Check(FormatChain({}, false, 100).empty(), "no chain, no line");
}

#ifdef _WIN32
LRESULT CALLBACK Proc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
  return ::DefWindowProcW(hwnd, message, wparam, lparam);
}

// התרחיש שנמדד ב-windows-2025: popup בבעלות החלון, ב-thread שאינו שולף.
void RealChainTest() {
  WNDCLASSW window_class = {};
  window_class.lpfnWndProc = Proc;
  window_class.hInstance = ::GetModuleHandleW(nullptr);
  window_class.lpszClassName = L"UiWaitChainTest";
  ::RegisterClassW(&window_class);
  const HWND top = ::CreateWindowExW(
      0, window_class.lpszClassName, L"", WS_OVERLAPPEDWINDOW, 0, 0, 300, 200,
      nullptr, nullptr, window_class.hInstance, nullptr);
  ::ShowWindow(top, SW_SHOW);

  const HANDLE created = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
  DWORD popup_thread = 0;
  std::thread popup([&] {
    popup_thread = ::GetCurrentThreadId();
    ::CreateWindowExW(WS_EX_TOOLWINDOW, window_class.lpszClassName, L"",
                      WS_POPUP | WS_VISIBLE, 0, 0, 50, 50, top, nullptr,
                      window_class.hInstance, nullptr);
    ::SetEvent(created);
    ::Sleep(4000);  // לא שולף הודעות
    MSG message;
    while (::PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE))
      ::DispatchMessageW(&message);
  });
  // יצירת ה-popup מפעילה אותו ושולחת לחלון הזה הודעות סינכרוניות.
  while (::MsgWaitForMultipleObjects(1, &created, FALSE, INFINITE,
                                     QS_ALLINPUT) != WAIT_OBJECT_0) {
    MSG message;
    while (::PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE))
      ::DispatchMessageW(&message);
  }

  std::string chain;
  const DWORD ui_thread = ::GetCurrentThreadId();
  std::thread watcher([&] {
    ::Sleep(1000);
    chain = ui_wait_chain::Describe(ui_thread, 2000);
  });
  const ULONGLONG start = ::GetTickCount64();
  ::DefWindowProcW(top, WM_SYSCOMMAND, SC_MINIMIZE, 0);
  const ULONGLONG blocked = ::GetTickCount64() - start;
  watcher.join();
  popup.join();
  ::DestroyWindow(top);

  std::cout << "     minimize took " << blocked << "ms; " << chain << std::flush;
  Check(blocked >= 2500, "SC_MINIMIZE waits for the owned popup's thread");
  Check(Contains(chain, "SendMessage -> thread " + std::to_string(popup_thread)),
        "the wait chain names the popup's thread");
}
#endif

}  // namespace

int main() {
  FormatTests();
#ifdef _WIN32
  RealChainTest();
#endif
  return failures == 0 ? 0 : 1;
}
