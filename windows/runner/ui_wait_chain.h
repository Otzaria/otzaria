#ifndef RUNNER_UI_WAIT_CHAIN_H_
#define RUNNER_UI_WAIT_CHAIN_H_

// על מה ה-thread הראשי ממתין בתקיעה (#8458). נמדד ב-windows-2025: חלון
// popup בבעלות החלון הראשי, ש-thread שלו אינו שולף הודעות, תוקע את
// DefWindowProc של WM_SYSCOMMAND (מזעור/הגדלה) בתוך NtUserMessageCall; ה-stack
// לבדו אינו מראה למי. WCT מראה: SendMessage אל thread מסוים, ובאיזה תהליך.

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#ifdef _WIN32
#include <windows.h>
#include <wct.h>
#include <memory>
#pragma comment(lib, "advapi32.lib")
#endif

namespace ui_wait_chain {

// ערכי WCT_OBJECT_TYPE ו-WCT_OBJECT_STATUS (wct.h), כדי שהעיצוב ייבדק גם
// מחוץ ל-Windows.
constexpr int kSendMessageType = 2;
constexpr int kThreadType = 8;
constexpr int kBlockedStatus = 3;

struct Node {
  int type = 0;
  int status = 0;
  unsigned long pid = 0;
  unsigned long tid = 0;
  std::string image;  // שם קובץ התהליך בלבד, לתהליך אחר.
};

inline const char* SysCommandName(unsigned command) {
  switch (command & 0xFFF0) {
    case 0xF000: return "SC_SIZE";
    case 0xF010: return "SC_MOVE";
    case 0xF020: return "SC_MINIMIZE";
    case 0xF030: return "SC_MAXIMIZE";
    case 0xF060: return "SC_CLOSE";
    case 0xF090: return "SC_MOUSEMENU";
    case 0xF100: return "SC_KEYMENU";
    case 0xF120: return "SC_RESTORE";
    default: return "other";
  }
}

// ללא מספרים בתחילת השורה ובלי "Stack"/"Message:" — המפענח קורא אותן.
inline std::string FormatSysCommand(unsigned command, unsigned long long age_ms,
                                    bool running) {
  char line[128];
  snprintf(line, sizeof(line),
           "Last system command: %s (0x%04X), %llums ago, %s\n",
           SysCommandName(command), command & 0xFFF0, age_ms,
           running ? "still running" : "returned");
  return line;
}

inline const char* TypeName(int type) {
  constexpr const char* kNames[] = {
      "?", "CriticalSection", "SendMessage", "Mutex", "Alpc",
      "Com", "ThreadWait", "ProcessWait", "Thread", "ComActivation",
      "Unknown", "SocketIo", "SmbIo"};
  return type > 0 && type < 13 ? kNames[type] : "?";
}

inline std::string FormatChain(const std::vector<Node>& nodes, bool cycle,
                               unsigned long own_pid) {
  if (nodes.empty()) return "";
  std::string line = "UI wait chain:";
  for (size_t i = 0; i < nodes.size(); ++i) {
    const Node& node = nodes[i];
    char part[200];
    if (node.type == kThreadType && node.pid != own_pid) {
      snprintf(part, sizeof(part), " thread %lu in %s pid %lu%s", node.tid,
               node.image.empty() ? "?" : node.image.c_str(), node.pid,
               node.status == kBlockedStatus ? " (blocked)" : "");
    } else if (node.type == kThreadType) {
      snprintf(part, sizeof(part), " thread %lu%s", node.tid,
               node.status == kBlockedStatus ? " (blocked)" : "");
    } else {
      snprintf(part, sizeof(part), " %s", TypeName(node.type));
    }
    if (i != 0) line += " ->";
    line += part;
  }
  if (cycle) line += " (deadlock)";
  return line + "\n";
}

#ifdef _WIN32
namespace internal {

struct Pending {
  HANDLE done = nullptr;
  DWORD thread_id = 0;
  bool ok = false;
  DWORD error = 0;
  DWORD count = WCT_MAX_NODE_COUNT;
  BOOL cycle = FALSE;
  WAITCHAIN_NODE_INFO nodes[WCT_MAX_NODE_COUNT] = {};
  ~Pending() {
    if (done != nullptr) ::CloseHandle(done);
  }
};

inline DWORD WINAPI Query(LPVOID context) {
  auto pending = std::unique_ptr<std::shared_ptr<Pending>>(
      static_cast<std::shared_ptr<Pending>*>(context));
  Pending& query = **pending;
  const HWCT session = ::OpenThreadWaitChainSession(0, nullptr);
  if (session != nullptr) {
    query.ok = ::GetThreadWaitChain(session, 0, WCT_OUT_OF_PROC_FLAG,
                                    query.thread_id, &query.count,
                                    query.nodes, &query.cycle) != FALSE;
    if (!query.ok) query.error = ::GetLastError();
    ::CloseThreadWaitChainSession(session);
  } else {
    query.error = ::GetLastError();
  }
  ::SetEvent(query.done);
  return 0;
}

inline std::string ImageName(DWORD pid) {
  const HANDLE process =
      ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (process == nullptr) return "";
  wchar_t path[MAX_PATH] = {};
  DWORD size = MAX_PATH;
  const bool ok = ::QueryFullProcessImageNameW(process, 0, path, &size);
  ::CloseHandle(process);
  if (!ok) return "";
  const wchar_t* name = path;
  for (const wchar_t* ch = path; *ch != L'\0'; ++ch) {
    if (*ch == L'\\') name = ch + 1;
  }
  char utf8[MAX_PATH * 3] = {};
  const int bytes = ::WideCharToMultiByte(CP_UTF8, 0, name, -1, utf8,
                                          sizeof(utf8), nullptr, nullptr);
  return bytes > 0 ? std::string(utf8) : std::string();
}

}  // namespace internal

// רק מ-thread צדדי. WCT סינכרוני רץ ב-thread משלו עם מגבלת זמן; בפקיעה
// הוא ממשיך לבד ומשחרר את התוצאה כשיסיים.
inline std::string Describe(DWORD thread_id, DWORD timeout_ms) {
  auto pending = std::make_shared<internal::Pending>();
  pending->thread_id = thread_id;
  pending->done = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (pending->done == nullptr) return "";
  auto* context = new std::shared_ptr<internal::Pending>(pending);
  const HANDLE thread =
      ::CreateThread(nullptr, 0, internal::Query, context, 0, nullptr);
  if (thread == nullptr) {
    delete context;
    return "";
  }
  ::CloseHandle(thread);
  const bool finished =
      ::WaitForSingleObject(pending->done, timeout_ms) == WAIT_OBJECT_0;
  if (!finished) return "UI wait chain: not available\n";
  if (!pending->ok) {
    char line[64];
    snprintf(line, sizeof(line), "UI wait chain: error %lu\n", pending->error);
    return line;
  }
  std::vector<Node> nodes;
  for (DWORD i = 0; i < pending->count; ++i) {
    const WAITCHAIN_NODE_INFO& info = pending->nodes[i];
    Node node;
    node.type = static_cast<int>(info.ObjectType);
    node.status = static_cast<int>(info.ObjectStatus);
    if (info.ObjectType == WctThreadType) {
      node.pid = info.ThreadObject.ProcessId;
      node.tid = info.ThreadObject.ThreadId;
      if (node.pid != ::GetCurrentProcessId())
        node.image = internal::ImageName(node.pid);
    }
    nodes.push_back(node);
  }
  return FormatChain(nodes, pending->cycle != FALSE, ::GetCurrentProcessId());
}
#endif

}  // namespace ui_wait_chain

#endif  // RUNNER_UI_WAIT_CHAIN_H_
