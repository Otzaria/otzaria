#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <initguid.h>
#include <knownfolders.h>
#include <shlobj.h>
#include <windows.h>

#include <chrono>
#include <iomanip>
#include <sstream>
#include <string>
#include <vector>

#include "activation_gate.h"
#include "crash_record.h"
#include "flutter_window.h"
#include "jump_list_manager.h"
#include "shift_key_normalizer.h"
#include "splash_window.h"
#include "hang_monitor.h"
#include "startup_watchdog.h"
#include "utils.h"
#include "webview_backend.h"

static const wchar_t* kSingleInstanceMutexName = L"OtzariaAppSingleInstance";
static const wchar_t* kFlutterWindowClassName = L"FLUTTER_RUNNER_WIN32_WINDOW";
// חלון Dart של המנוע (ריבוי תצוגות).
static const wchar_t* kDartHostWindowClassName = L"FLUTTER_HOST_WINDOW";
static const wchar_t* kMainWindowTitle = L"אוצריא";

// מאפיין שמסמן את החלון הראשי לזיהוי ממופע שני; הכותרת היא עזר נפילה-לאחור
// בלבד, כי `FindWindowW` מחזיר חלון שרירותי מבין המתאימים.
static const wchar_t* kMainWindowPropName = L"OtzariaMainWindow";

static std::wstring ExeDir() {
  wchar_t exe_path[MAX_PATH * 4] = {0};
  const DWORD len = ::GetModuleFileNameW(
      nullptr, exe_path, sizeof(exe_path) / sizeof(exe_path[0]));
  if (len == 0 || len >= sizeof(exe_path) / sizeof(exe_path[0])) {
    return std::wstring();
  }
  std::wstring exe_dir(exe_path, len);
  return exe_dir.substr(0, exe_dir.find_last_of(L"\\/"));
}

// Mirrors AppPaths.isPortable: a `portable.marker` *file* next to the exe.
static bool IsPortable(const std::wstring& exe_dir) {
  if (exe_dir.empty()) return false;
  const DWORD attrs =
      ::GetFileAttributesW((exe_dir + L"\\portable.marker").c_str());
  return attrs != INVALID_FILE_ATTRIBUTES &&
         !(attrs & FILE_ATTRIBUTE_DIRECTORY);
}

// Mirrors AppPaths.getDataRootPath() on Windows: `<exeDir>\otzaria_data` when
// portable, otherwise %APPDATA%\otzaria.
static std::wstring DataRootForExeDir(const std::wstring& exe_dir) {
  if (IsPortable(exe_dir)) return exe_dir + L"\\otzaria_data";

  wchar_t app_data_env[MAX_PATH * 4] = {0};
  const DWORD env_len = ::GetEnvironmentVariableW(
      L"APPDATA", app_data_env, sizeof(app_data_env) / sizeof(app_data_env[0]));
  if (env_len > 0 && env_len < sizeof(app_data_env) / sizeof(app_data_env[0])) {
    return std::wstring(app_data_env, env_len) + L"\\otzaria";
  }
  wchar_t* app_data_raw = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_RoamingAppData, KF_FLAG_DEFAULT,
                                   nullptr, &app_data_raw))) {
    return std::wstring();
  }
  std::wstring app_data(app_data_raw);
  CoTaskMemFree(app_data_raw);
  return app_data + L"\\otzaria";
}

static std::wstring DataRootPath() { return DataRootForExeDir(ExeDir()); }

// The data root of the process that owns |hwnd|, or empty when unknown.
static std::wstring DataRootOfWindowProcess(HWND hwnd) {
  DWORD pid = 0;
  ::GetWindowThreadProcessId(hwnd, &pid);
  HANDLE process =
      ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (process == nullptr) return std::wstring();
  wchar_t image[MAX_PATH * 4] = {0};
  DWORD size = sizeof(image) / sizeof(image[0]);
  const BOOL ok = ::QueryFullProcessImageNameW(process, 0, image, &size);
  ::CloseHandle(process);
  if (!ok) return std::wstring();
  std::wstring dir(image, size);
  return DataRootForExeDir(dir.substr(0, dir.find_last_of(L"\\/")));
}

// מספר הבנייה האמיתי של Windows, או 0 אם לא ידוע. GetVersionEx כפופה
// למניפסט ומסומנת deprecated; RtlGetVersion מחזירה את הגרסה בפועל.
static unsigned long WindowsBuildNumber() {
  using RtlGetVersionFn = LONG(WINAPI*)(PRTL_OSVERSIONINFOW);
  const HMODULE ntdll = ::GetModuleHandleW(L"ntdll.dll");
  const auto rtl_get_version =
      ntdll ? reinterpret_cast<RtlGetVersionFn>(
                  ::GetProcAddress(ntdll, "RtlGetVersion"))
            : nullptr;
  RTL_OSVERSIONINFOW info{};
  info.dwOSVersionInfoSize = sizeof(info);
  if (!rtl_get_version || rtl_get_version(&info) != 0) return 0;
  return info.dwBuildNumber;
}

static bool SameDataRoot(const std::wstring& a, const std::wstring& b) {
  return !a.empty() &&
         ::CompareStringOrdinal(a.c_str(), static_cast<int>(a.size()),
                                b.c_str(), static_cast<int>(b.size()),
                                TRUE) == CSTR_EQUAL;
}

namespace {

struct MainWindowSearch {
  // רק חלונות של מופע עם אותו שורש נתונים — עותק נייד ומותקן אינם מעלים זה את זה.
  std::wstring data_root;
  // חלון אוצריא **גלוי**, אם נמצא — היעד המועדף.
  HWND visible = nullptr;
  // חלון אוצריא כלשהו, כנפילה-לאחור.
  HWND any = nullptr;
};

BOOL CALLBACK FindMainWindowProc(HWND hwnd, LPARAM param) {
  wchar_t class_name[64] = {0};
  ::GetClassNameW(hwnd, class_name,
                  sizeof(class_name) / sizeof(class_name[0]));
  const bool is_runner_window =
      ::wcscmp(class_name, kFlutterWindowClassName) == 0;
  // חלון Dart גלוי הוא יעד כשהראשי מוסתר; הראשי הגלוי עדיין מועדף.
  if (!is_runner_window &&
      ::wcscmp(class_name, kDartHostWindowClassName) != 0) {
    return TRUE;
  }
  auto* search = reinterpret_cast<MainWindowSearch*>(param);
  if (!SameDataRoot(DataRootOfWindowProcess(hwnd), search->data_root)) {
    return TRUE;
  }

  // גלוי קודם לכול: ראשי שהמשתמש סגר מוסתר ולא נהרס, וחלון Dart גלוי עדיף עליו.
  if (::IsWindowVisible(hwnd)) {
    // בין חלונות גלויים מעדיפים את זה שנושא את המאפיין — הראשי.
    if (search->visible == nullptr ||
        ::GetPropW(hwnd, kMainWindowPropName) != nullptr) {
      search->visible = hwnd;
    }
    return TRUE;
  }
  if (is_runner_window && search->any == nullptr &&
      ::GetPropW(hwnd, kMainWindowPropName) != nullptr) {
    search->any = hwnd;
  }
  return TRUE;
}

// החלון של המופע שרץ שיש להעלות, או nullptr.
//
// נפילה-לאחור ל-`FindWindowW`: מופע שרץ מבנייה קודמת אינו מציב את המאפיין,
// והתנהגות ההעלאה שלו צריכה להישאר כשהייתה.
HWND FindRunningMainWindow() {
  MainWindowSearch search;
  search.data_root = DataRootPath();
  ::EnumWindows(FindMainWindowProc, reinterpret_cast<LPARAM>(&search));
  if (search.visible) return search.visible;
  if (search.any) return search.any;
  const HWND fallback = ::FindWindowW(kFlutterWindowClassName, kMainWindowTitle);
  return fallback != nullptr &&
                 SameDataRoot(DataRootOfWindowProcess(fallback),
                              search.data_root)
             ? fallback
             : nullptr;
}

struct ProcessWindows {
  DWORD pid = 0;
  std::vector<HWND> windows;
};

BOOL CALLBACK CollectProcessWindowsProc(HWND hwnd, LPARAM param) {
  auto* search = reinterpret_cast<ProcessWindows*>(param);
  DWORD pid = 0;
  if (::GetWindowThreadProcessId(hwnd, &pid) && pid == search->pid) {
    search->windows.push_back(hwnd);
  }
  return TRUE;
}

// חלון אוצריא שהיה פעיל אחרון במופע [pid] — ר' otzaria::PickLinkRaiseWindow.
HWND FindLinkRaiseWindow(DWORD pid) {
  if (pid == 0) return nullptr;
  ProcessWindows search;
  search.pid = pid;
  ::EnumWindows(CollectProcessWindowsProc, reinterpret_cast<LPARAM>(&search));
  return otzaria::PickLinkRaiseWindow(
      search.windows,
      [](HWND hwnd) {
        wchar_t name[64] = {};
        ::GetClassNameW(hwnd, name, ARRAYSIZE(name));
        return otzaria::ClassifyFocusWindow(name);
      },
      [](HWND hwnd) { return ::IsWindowVisible(hwnd) != FALSE; },
      [](HWND hwnd) { return ::IsIconic(hwnd) != FALSE; });
}

}  // namespace

// Escapes a UTF-8 string for safe embedding inside a JSON string value.
static std::string JsonEscape(const std::string& s) {
  std::string out;
  out.reserve(s.size());
  for (unsigned char c : s) {
    switch (c) {
      case '"':  out += "\\\""; break;
      case '\\': out += "\\\\"; break;
      case '\b': out += "\\b";  break;
      case '\f': out += "\\f";  break;
      case '\n': out += "\\n";  break;
      case '\r': out += "\\r";  break;
      case '\t': out += "\\t";  break;
      default:
        if (c < 0x20) {
          char buf[8];
          snprintf(buf, sizeof(buf), "\\u%04x", c);
          out += buf;
        } else {
          out += static_cast<char>(c);
        }
    }
  }
  return out;
}

// Percent-encodes a UTF-8 string for safe use as a URL query component.
// Reserves unreserved chars (RFC 3986): A-Z a-z 0-9 - _ . ~
static std::string UrlEncodeQueryComponent(const std::string& s) {
  std::string out;
  out.reserve(s.size() * 3);
  for (unsigned char c : s) {
    const bool unreserved =
        (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
        (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.' || c == '~';
    if (unreserved) {
      out += static_cast<char>(c);
    } else {
      char buf[4];
      snprintf(buf, sizeof(buf), "%%%02X", c);
      out += buf;
    }
  }
  return out;
}

// Case-insensitive ASCII string equality.
static bool EqualsIgnoreCase(const std::string& a, const std::string& b) {
  if (a.size() != b.size()) return false;
  for (size_t i = 0; i < a.size(); ++i) {
    char ca = a[i];
    char cb = b[i];
    if (ca >= 'A' && ca <= 'Z') ca = static_cast<char>(ca - 'A' + 'a');
    if (cb >= 'A' && cb <= 'Z') cb = static_cast<char>(cb - 'A' + 'a');
    if (ca != cb) return false;
  }
  return true;
}

// Returns true when the command-line indicates a CLI sub-command that must
// run without a visible window and without the single-instance guard
// (e.g. `otzaria.exe pack-plugin <path>`). Strips a leading `--` / `/` and
// underscores so `--pack-plugin` and `pack_plugin` are also accepted.
//
// `info` prints a JSON report to stdout: it must skip the single-instance
// guard so it works while the GUI is running, and must never raise or show a
// window — the caller is another program reading our stdout.
//
// Note: |args| is the list returned by GetCommandLineArguments(), which
// already strips argv[0]. The first user-supplied argument is therefore at
// index 0.
static bool IsCliInvocation(const std::vector<std::string>& args) {
  if (args.empty()) return false;
  std::string cmd = args[0];
  while (!cmd.empty() && (cmd.front() == '-' || cmd.front() == '/')) {
    cmd.erase(cmd.begin());
  }
  for (auto& c : cmd) {
    if (c == '_') c = '-';
  }
  return EqualsIgnoreCase(cmd, "pack-plugin") || EqualsIgnoreCase(cmd, "info") ||
         EqualsIgnoreCase(cmd, "build-release-index");
}

// Case-insensitive check whether `s` ends with `suffix` (ASCII only).
static bool EndsWithIgnoreCase(const std::string& s, const std::string& suffix) {
  if (s.size() < suffix.size()) return false;
  for (size_t i = 0; i < suffix.size(); ++i) {
    char a = s[s.size() - suffix.size() + i];
    char b = suffix[i];
    if (a >= 'A' && a <= 'Z') a = static_cast<char>(a - 'A' + 'a');
    if (b >= 'A' && b <= 'Z') b = static_cast<char>(b - 'A' + 'a');
    if (a != b) return false;
  }
  return true;
}

// The single instance is per data root, like the activation queue it feeds.
// The installed copy keeps the public name (installer, offline updater).
static std::wstring SingleInstanceMutexName() {
  const std::wstring exe_dir = ExeDir();
  if (!IsPortable(exe_dir)) return kSingleInstanceMutexName;
  std::wstring root = DataRootPath();
  ::CharLowerBuffW(root.data(), static_cast<DWORD>(root.size()));
  unsigned long long hash = 14695981039346656037ULL;  // FNV-1a 64
  for (wchar_t c : root) {
    hash ^= static_cast<unsigned long long>(c);
    hash *= 1099511628211ULL;
  }
  wchar_t suffix[24] = {0};
  swprintf_s(suffix, L"-%016llx", hash);
  return std::wstring(kSingleInstanceMutexName) + suffix;
}

// Appends a URI string to the external-activation queue file so the already-
// running instance can pick it up.
static bool EnqueueUri(const std::string& uri_utf8) {
  const std::wstring root = DataRootPath();
  if (root.empty()) return false;
  // Must match ExternalActivationQueue: Dart watches only this directory.
  const std::wstring dir = root + L"\\external_activations";
  std::wstring queue_path =
      dir + L"\\pending_external_activations.jsonl";

  // Ensure the parent directories exist.
  CreateDirectoryW(root.c_str(), nullptr);
  CreateDirectoryW(dir.c_str(), nullptr);

  // Build ISO-8601 timestamp (UTC).
  auto now = std::chrono::system_clock::now();
  std::time_t tt = std::chrono::system_clock::to_time_t(now);
  struct tm utc {};
  gmtime_s(&utc, &tt);
  std::ostringstream ts;
  ts << std::put_time(&utc, "%Y-%m-%dT%H:%M:%SZ");

  std::string record =
      "{\"uri\":\"" + JsonEscape(uri_utf8) + "\",\"createdAt\":\"" +
      ts.str() + "\"}";

  // Append as a single JSONL line (UTF-8).
  HANDLE fh = CreateFileW(queue_path.c_str(), FILE_APPEND_DATA,
                          FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                          OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (fh != INVALID_HANDLE_VALUE) {
    std::string line = record + "\n";
    DWORD written = 0;
    const bool queued = WriteFile(fh, line.c_str(), static_cast<DWORD>(line.size()),
                                  &written, nullptr) && written == line.size();
    CloseHandle(fh);
    return queued;
  }
  return false;
}

// Restores a minimized window and brings it to the foreground.
static void BringWindowToFront(HWND hwnd) {
  if (hwnd == nullptr) return;
  if (IsIconic(hwnd)) {
    ShowWindow(hwnd, SW_RESTORE);
  }
  SetForegroundWindow(hwnd);
}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t* command_line, _In_ int show_command) {
  crash_record::Install();

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // CLI sub-commands (e.g. `pack-plugin`) must skip the single-instance check
  // so they work even when the GUI is already running, and must not raise the
  // existing GUI window. The Dart entrypoint will call exit() before any UI
  // is rendered.
  std::vector<std::string> early_args = GetCommandLineArguments();
  const bool is_cli_invocation = IsCliInvocation(early_args);


  // Single-instance check: must happen before the Flutter engine starts so
  // that the second instance never acquires any shared resources (DB, etc.).
  // bInitialOwner = FALSE: we don't need ownership, just existence of the object.
  // If CreateMutexW fails (returns NULL), treat as first instance so the app
  // can still start rather than being permanently blocked.
  HANDLE mutex = is_cli_invocation
                     ? nullptr
                     : CreateMutexW(nullptr, FALSE,
                                    SingleInstanceMutexName().c_str());
  bool is_second_instance =
      (mutex != nullptr && GetLastError() == ERROR_ALREADY_EXISTS);

  if (is_second_instance) {
    const HWND running_window = FindRunningMainWindow();
    DWORD running_pid = 0;
    if (running_window && GetWindowThreadProcessId(running_window, &running_pid)) {
      // המופע הקיים יעלה את יעד הקישור בלי להחליף קודם את החלון הפעיל.
      AllowSetForegroundWindow(running_pid);
    }
    // Enqueue any otzaria:// URIs (and .otzplugin file paths) passed on the
    // command line so the first instance can handle them via its file-watcher,
    // then exit immediately.
    bool queued_uri = false;
    for (const auto& arg : early_args) {
      if (arg.size() >= 8 &&
          _strnicmp(arg.c_str(), "otzaria:", 8) == 0) {
        queued_uri |= EnqueueUri(arg);
      } else if (EndsWithIgnoreCase(arg, ".otzplugin")) {
        queued_uri |= EnqueueUri("otzaria://plugin/install-local?path=" +
                                 UrlEncodeQueryComponent(arg));
      }
    }
    // ההרשאה לבדה לא מעלה את המופע הקיים מעל וורד (#6956). מופע זה הופעל
    // מהחלון הפעיל ורשאי להעלות חלון: מעלים את החלון שהיה פעיל אחרון ולא את
    // הראשי, והמנתב — שתהליכו כבר בחזית — מעלה משם את חלון היעד.
    BringWindowToFront(queued_uri ? FindLinkRaiseWindow(running_pid)
                                  : running_window);
    CloseHandle(mutex);
    return EXIT_SUCCESS;
  }

  if (!is_cli_invocation) crash_record::BeginSession();

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  // חובה להיות זהה ל-AppUserModelID שבקיצורי המתקין, אחרת קיצור עם פרמטר
  // (למשל לוח שנה) מקבל כפתור נפרד בשורת המשימות במקום להתאחד עם הסמל המוצמד.
  // לנייד מזהה משלו, זהה לקיצור של launcher/launcher.cpp: הצמדה תפעיל את המפעיל.
  ::SetCurrentProcessExplicitAppUserModelID(
      IsPortable(ExeDir()) ? L"Otzaria.Otzaria.Portable" : L"Otzaria.Otzaria");

  // משימות ה-Jump List נרשמות פעם אחת לתהליך, ורק אחרי ה-AppUserModelID —
  // אחרת הרשימה נקשרת למזהה אחר ולא מופיעה תחת הסמל המוצמד.
  if (!is_cli_invocation) {
    jump_list::AddUserTasksAsync();
  }

  // Show the independent, non-activating splash before loading the engine.
  // Dart closes it via "otzaria/splash" when the main window is revealed.
  if (!is_cli_invocation) {
    splash::Show();
    // ⚠️ לפני יצירת המנוע: ה-UI isolate של Dart רץ על ה-thread הזה, וקוד
    // נייטיב סינכרוני חוסם גם פריימים וגם טיימרים (issue #1192).
    startup_watchdog::Start();
  }

  flutter::DartProject project(L"data");
  // מתי כופים HWND על WebView של התוספים — ראו webview_backend.h.
  if (otzaria::ShouldForceHwndWebView(::GetSystemMetrics(SM_REMOTESESSION) != 0,
                                      WindowsBuildNumber()) &&
      ::GetEnvironmentVariableW(L"FLUTTER_INAPPWEBVIEW_WINDOWS_FORCE_HWND",
                                nullptr, 0) == 0) {
    ::SetEnvironmentVariableW(L"FLUTTER_INAPPWEBVIEW_WINDOWS_FORCE_HWND", L"1");
  }
  // Impeller compiles every shader through ANGLE before the first frame, with
  // no disk cache: ~2s on each launch (#1565, flutter/flutter#191860).
  // TODO: Please follow: https://github.com/flutter/flutter/issues/191860
  // https://github.com/Otzaria/otzaria/issues/1565
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  // Holding Shift while Otzaria starts opens it in safe mode, without plugins.
  if (!is_cli_invocation && (::GetAsyncKeyState(VK_SHIFT) & 0x8000)) {
    command_line_arguments.push_back("--safe-mode");
  }

  // ⚠️ בלי זה `main(List<String> args)` מקבל רשימה ריקה תמיד, ואז:
  // `IsCliInvocation` עוקף את המופע היחיד בנייטיב, אבל Dart אינו רואה את
  // תת-הפקודה ומעלה ממשק מלא — שני מופעים על אותה ספרייה. בנוסף נבלעים
  // קישורי `otzaria://` והתקנות תוספים בהפעלה קרה.
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));


  FlutterWindow window(project, /*headless=*/is_cli_invocation);
  Win32Window::Point origin(10, 10);
  // The main window is created hidden and is NOT shown on the first frame (see
  // FlutterWindow::OnCreate). It stays hidden until Dart reveals it
  // (window_manager.show in presentMainWindow) once the active tab's content is
  // ready, so it appears directly at its final size/position with content — no
  // resize, no jump, no blank gap. The native floating-icon splash
  // (splash::Show above) is the only thing visible until then. Initial size is
  // irrelevant (the window is never shown at this size).
  Win32Window::Size size(240, 240);
  if (!window.Create(kMainWindowTitle, origin, size)) {
    startup_watchdog::Stop();
    splash::Close();
    if (mutex) CloseHandle(mutex);
    ::CoUninitialize();
    return EXIT_FAILURE;
  }
  startup_watchdog::RefreshModules();
  // סגירת הראשי מסתירה אותו; היציאה נקבעת ב-`FlutterWindow::OnWindowHidden`
  // ובמסלול הסגירה של Dart, לפי חלונות ה-Dart הגלויים.
  window.SetQuitOnClose(false);

  // ראו [kMainWindowPropName].
  if (const HWND main_hwnd = window.GetHandle()) {
    ::SetPropW(main_hwnd, kMainWindowPropName, reinterpret_cast<HANDLE>(1));
    if (!is_cli_invocation) hang_monitor::SetMainWindow(main_hwnd);
  }

  const HHOOK focus_guard = otzaria::InstallViewFocusGuard();

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    // גלילה מעל חלון אוצריא היא אינטראקציה גם כשהוא לא קיבל פוקוס.
    // ההודעה מיועדת לרוב ל-Flutter child, ולכן מטפלים בה לפני DispatchMessage.
    if ((msg.message == WM_MOUSEWHEEL || msg.message == WM_MOUSEHWHEEL) &&
        msg.hwnd != nullptr) {
      const HWND root = ::GetAncestor(msg.hwnd, GA_ROOT);
      wchar_t window_class[64] = {};
      if (root && ::GetClassNameW(root, window_class, 64) &&
          (::wcscmp(window_class, kFlutterWindowClassName) == 0 ||
           ::wcscmp(window_class, kDartHostWindowClassName) == 0)) {
        window.StopAttentionFlash(root);
      }
    }
    NormalizeFlutterKeyboardMessage(msg);
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }
  if (focus_guard) ::UnhookWindowsHookEx(focus_guard);

  // ⚠️ מאפיין חלון שלא הוסר לפני ההריסה נחשב דליפה על ידי Windows
  // (`DestroyWindow` מדווח עליו ב-debug heap). המסלול הרגיל יוצא ב-
  // `TerminateProcess` ולא מגיע לכאן; זה המסלול המסודר.
  if (const HWND main_hwnd = window.GetHandle()) {
    ::RemovePropW(main_hwnd, kMainWindowPropName);
  }

  hang_monitor::Stop();
  startup_watchdog::Stop();
  jump_list::WaitForPendingTasks(200);
  if (mutex) CloseHandle(mutex);
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
