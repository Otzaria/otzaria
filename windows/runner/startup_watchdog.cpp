#include "startup_watchdog.h"

#include "image_identity.h"

#include <windows.h>

#include <psapi.h>
#include <shlobj.h>

#include <algorithm>
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <initializer_list>
#include <memory>
#include <string>
#include <thread>
#include <vector>

namespace startup_watchdog {

namespace {

// סף התקיעה, המרווח בין צילומים ומספרם המרבי — הדוח נועד לאבחון עלייה,
// לא לניטור רציף.
constexpr DWORD kStallThresholdMs = 3000;
constexpr DWORD kCaptureIntervalMs = 5000;
constexpr int kMaxCaptures = 6;
constexpr DWORD kHeartbeatIntervalMs = 250;
constexpr ULONGLONG kMaxLifetimeMs = 300000;
// מגבלת הפרישה. בדוח נכתבים הראש, שממנו נגזרת החתימה (error_log_blocks.dart),
// קצה ה-Dart החיצוני עם כניסת המנוע שמתחתיו, והתחתית.
constexpr size_t kMaxFrames = 8192;
constexpr size_t kTopFrames = 48;
constexpr size_t kOuterDartFrames = 96;
constexpr size_t kBelowDartFrames = 16;
constexpr size_t kBottomFrames = 32;
// כל מחסנית ה-thread הראשי (1MB, ברירת המחדל של ה-linker); מועתק רק החלק שבשימוש.
constexpr size_t kMaxStackCopyBytes = 1024 * 1024;
// אפסים אחרי העותק: פרישת המסגרת האחרונה קוראת מעבר לקצהו.
constexpr size_t kStackCopyPaddingBytes = 64 * 1024;

struct ModuleRange {
  ULONG_PTR base = 0;
  ULONG_PTR size = 0;
  std::string name;
};

std::atomic<ULONGLONG> g_last_beat{0};
std::atomic<bool> g_stop{false};
std::atomic<bool> g_started{false};
HANDLE g_main_thread = nullptr;
UINT_PTR g_timer = 0;
ULONGLONG g_start_tick = 0;
std::thread g_watcher;

using ModuleSnapshot = std::vector<ModuleRange>;
std::shared_ptr<const ModuleSnapshot> g_modules =
    std::make_shared<const ModuleSnapshot>();

void CALLBACK HeartbeatProc(HWND, UINT, UINT_PTR, DWORD) {
  const ULONGLONG now = ::GetTickCount64();
  g_last_beat.store(now, std::memory_order_relaxed);
  if (now - g_start_tick > kMaxLifetimeMs) return RequestStop();
}

std::string NarrowPathTail(const std::wstring& path) {
  const size_t slash = path.find_last_of(L"\\/");
  const std::wstring tail =
      slash == std::wstring::npos ? path : path.substr(slash + 1);
  const int len = ::WideCharToMultiByte(CP_UTF8, 0, tail.c_str(), -1, nullptr,
                                        0, nullptr, nullptr);
  if (len <= 1) return std::string();
  std::string out(static_cast<size_t>(len), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, tail.c_str(), -1, &out[0], len, nullptr,
                        nullptr);
  out.resize(static_cast<size_t>(len - 1));
  return out;
}

std::shared_ptr<const ModuleSnapshot> BuildModuleSnapshot() {
  HMODULE handles[512];
  DWORD needed = 0;
  if (!::EnumProcessModules(::GetCurrentProcess(), handles, sizeof(handles),
                            &needed)) {
    return nullptr;
  }
  const size_t count =
      (std::min)(static_cast<size_t>(needed / sizeof(HMODULE)),
                 sizeof(handles) / sizeof(handles[0]));
  auto fresh = std::make_shared<ModuleSnapshot>();
  fresh->reserve(count);
  for (size_t i = 0; i < count; ++i) {
    MODULEINFO info = {};
    if (!::GetModuleInformation(::GetCurrentProcess(), handles[i], &info,
                                sizeof(info))) {
      continue;
    }
    wchar_t path[MAX_PATH] = {0};
    if (::GetModuleFileNameW(handles[i], path, MAX_PATH) == 0) continue;
    ModuleRange range;
    range.base = reinterpret_cast<ULONG_PTR>(info.lpBaseOfDll);
    range.size = info.SizeOfImage;
    range.name = NarrowPathTail(path);
    fresh->push_back(std::move(range));
  }
  return fresh;
}

bool ReadBytes(ULONG_PTR address, void* out, size_t size) {
  __try {
    memcpy(out, reinterpret_cast<const void*>(address), size);
    return true;
  } __except (EXCEPTION_EXECUTE_HANDLER) {
    return false;
  }
}

// ה-loader של Dart טוען את app.so ל-VirtualAlloc אחד בלי מודול, וכותרת ה-ELF
// בבסיסו; ההיסט ממנו הוא הכתובת הווירטואלית שבקובץ הסמלים.
ULONG_PTR DartImageBase(ULONG_PTR address) {
  MEMORY_BASIC_INFORMATION info = {};
  if (::VirtualQuery(reinterpret_cast<LPCVOID>(address), &info,
                     sizeof(info)) == 0 ||
      info.Type != MEM_PRIVATE ||
      (info.Protect & (PAGE_EXECUTE | PAGE_EXECUTE_READ)) == 0) {
    return 0;
  }
  const auto base = reinterpret_cast<ULONG_PTR>(info.AllocationBase);
  // הקריאה מדף שמור (PAGE_GUARD) מבטלת את ההגנה גם אם החריגה נתפסת.
  MEMORY_BASIC_INFORMATION header = {};
  if (::VirtualQuery(reinterpret_cast<LPCVOID>(base), &header,
                     sizeof(header)) == 0 || header.State != MEM_COMMIT ||
      (header.Protect & (PAGE_NOACCESS | PAGE_EXECUTE | PAGE_GUARD)) != 0) {
    return 0;
  }
  unsigned char magic[4] = {};
  if (!ReadBytes(base, magic, sizeof(magic))) return 0;
  return memcmp(magic, "\x7f" "ELF", sizeof(magic)) == 0 ? base : 0;
}

// שורת "Module PDB:" לכל מודול PE שמופיע בפריימים; app.so אינו PE.
void AppendModulePdbLines(const std::vector<ULONG_PTR>& frames,
                          std::string* report) {
  std::vector<ULONG_PTR> seen;
  for (const ULONG_PTR frame : frames) {
    MEMORY_BASIC_INFORMATION info = {};
    if (::VirtualQuery(reinterpret_cast<LPCVOID>(frame), &info,
                       sizeof(info)) == 0 || info.Type != MEM_IMAGE) {
      continue;
    }
    const auto base = reinterpret_cast<ULONG_PTR>(info.AllocationBase);
    if (std::find(seen.begin(), seen.end(), base) != seen.end()) continue;
    seen.push_back(base);
    const std::string key = image_identity::ModulePdbKey(ReadBytes, base);
    if (key.empty()) continue;
    wchar_t path[MAX_PATH] = {};
    const DWORD length = ::GetMappedFileNameW(
        ::GetCurrentProcess(), reinterpret_cast<LPVOID>(frame), path, MAX_PATH);
    if (length == 0 || length >= MAX_PATH) continue;
    const std::string name = NarrowPathTail(path);
    *report += "Module PDB: " + name + " " + key + "\n";
    // ל-WebView2 אין PDB ציבורי; הגרסה מקשרת את הפריימים לבאגים ידועים
    // בסביבת הריצה.
    if (_stricmp(name.c_str(), "EmbeddedBrowserWebView.dll") != 0) continue;
    const std::string version =
        image_identity::ModuleFileVersion(ReadBytes, base);
    if (!version.empty()) *report += "WebView2 runtime: " + version + "\n";
  }
}

std::string DescribeAddress(ULONG_PTR address) {
  char buffer[160];
  const auto modules =
      std::atomic_load_explicit(&g_modules, std::memory_order_acquire);
  for (const ModuleRange& range : *modules) {
    if (address >= range.base && address < range.base + range.size) {
      snprintf(buffer, sizeof(buffer), "%s+0x%llx", range.name.c_str(),
               static_cast<unsigned long long>(address - range.base));
      return buffer;
    }
  }
  const ULONG_PTR dart_base = DartImageBase(address);
  if (dart_base != 0) {
    snprintf(buffer, sizeof(buffer), "app.so+0x%llx",
             static_cast<unsigned long long>(address - dart_base));
    return buffer;
  }
  // מיפוי לפי כתובת מזהה DLL מאוחר בלי לגשת לרשימת ה-loader.
  // נקרא רק בעת דיווח, אחרי חידוש ה-thread הראשי.
  MEMORY_BASIC_INFORMATION info = {};
  if (::VirtualQuery(reinterpret_cast<LPCVOID>(address), &info, sizeof(info)) != 0 &&
      info.Type == MEM_IMAGE) {
    wchar_t path[MAX_PATH] = {0};
    const DWORD length = ::GetMappedFileNameW(
        ::GetCurrentProcess(), reinterpret_cast<LPVOID>(address), path, MAX_PATH);
    if (length > 0 && length < MAX_PATH) {
      const std::string name = NarrowPathTail(path);
      if (!name.empty()) {
        snprintf(buffer, sizeof(buffer), "%s+0x%llx", name.c_str(),
                 static_cast<unsigned long long>(
                     address - reinterpret_cast<ULONG_PTR>(info.AllocationBase)));
        return buffer;
      }
    }
  }
  snprintf(buffer, sizeof(buffer), "0x%llx",
           static_cast<unsigned long long>(address));
  return buffer;
}

#if defined(_M_X64) || defined(_M_ARM64)

#if defined(_M_X64)
#define WD_PC(ctx) ((ctx).Rip)
#define WD_SP(ctx) ((ctx).Rsp)
#else
#define WD_PC(ctx) ((ctx).Pc)
#define WD_SP(ctx) ((ctx).Sp)
#endif

// קריאת מילה מהמחסנית שהועתקה — כתובת פגומה תפיל את התהליך בלי זה.
bool ReadStackWord(ULONG_PTR address, ULONG_PTR* out) {
  __try {
    *out = *reinterpret_cast<ULONG_PTR*>(address);
    return true;
  } __except (EXCEPTION_EXECUTE_HANDLER) {
    return false;
  }
}

// עותק שנחתך או מודול שנפרק אחרי החידוש מסתיימים במחסנית קטועה, לא בקריסה.
bool UnwindFrame(CONTEXT* context, bool* has_function) {
  __try {
    DWORD64 image_base = 0;
    PRUNTIME_FUNCTION function =
        ::RtlLookupFunctionEntry(WD_PC(*context), &image_base, nullptr);
    *has_function = function != nullptr;
    if (function == nullptr) return true;
    PVOID handler_data = nullptr;
    DWORD64 establisher_frame = 0;
    ::RtlVirtualUnwind(UNW_FLAG_NHANDLER, image_base, WD_PC(*context), function,
                       context, &handler_data, &establisher_frame, nullptr);
    return true;
  } __except (EXCEPTION_EXECUTE_HANDLER) {
    return false;
  }
}

// פורשת מחסנית שהועתקה; RtlLookupFunctionEntry נוטלת נעילות של ה-loader, ולכן
// רצה רק אחרי שה-thread חודש.
void UnwindCopiedStack(CONTEXT* context, ULONG_PTR stack_begin,
                       ULONG_PTR stack_end, size_t frame_limit,
                       std::vector<ULONG_PTR>* frames) {
  while (frames->size() < frame_limit) {
    const ULONG_PTR pc = static_cast<ULONG_PTR>(WD_PC(*context));
    if (pc == 0) break;
    frames->push_back(pc);
    const ULONG_PTR sp = static_cast<ULONG_PTR>(WD_SP(*context));
    if (sp < stack_begin || sp >= stack_end) break;

    bool has_function = false;
    if (!UnwindFrame(context, &has_function)) break;
    if (!has_function) {
#if defined(_M_X64)
      ULONG_PTR return_address = 0;
      if (!ReadStackWord(static_cast<ULONG_PTR>(WD_SP(*context)),
                         &return_address)) {
        break;
      }
      WD_PC(*context) = return_address;
      WD_SP(*context) += sizeof(ULONG_PTR);
#else
      if (context->Lr == 0 || context->Lr == WD_PC(*context)) break;
      WD_PC(*context) = context->Lr;
#endif
      continue;
    }
    if (WD_PC(*context) == 0) break;
  }
}

bool CopyStackBytes(ULONG_PTR from, void* to, size_t size) {
  __try {
    memcpy(to, reinterpret_cast<const void*>(from), size);
    return true;
  } __except (EXCEPTION_EXECUTE_HANDLER) {
    return false;
  }
}

// מצביע לתוך המחסנית המקורית מצביע אחרי הפרישה לתוך העותק.
void Relocate(ULONG_PTR* value, ULONG_PTR from, size_t size, ULONG_PTR to) {
  if (*value >= from && *value - from < size) *value = *value - from + to;
}

// בזמן ההשהיה רק syscalls ו-memcpy: thread מושהה שמחזיק נעילה שה-watcher
// צריך היה נשאר מושהה לתמיד.
bool CaptureSuspendedStack(HANDLE thread, std::vector<ULONG_PTR>* frames,
                           size_t frame_limit) {
  if (thread == nullptr || frame_limit == 0) return false;
  std::vector<ULONG_PTR> copy(
      (kMaxStackCopyBytes + kStackCopyPaddingBytes) / sizeof(ULONG_PTR));
  if (::SuspendThread(thread) == static_cast<DWORD>(-1)) return false;

  CONTEXT context = {};
  context.ContextFlags = CONTEXT_CONTROL | CONTEXT_INTEGER;
  const bool got_context = ::GetThreadContext(thread, &context) != FALSE;
  const ULONG_PTR sp = static_cast<ULONG_PTR>(WD_SP(context));
  size_t copied = 0;
  MEMORY_BASIC_INFORMATION info = {};
  if (got_context &&
      ::VirtualQuery(reinterpret_cast<LPCVOID>(sp), &info, sizeof(info)) != 0 &&
      info.State == MEM_COMMIT) {
    const ULONG_PTR end =
        reinterpret_cast<ULONG_PTR>(info.BaseAddress) + info.RegionSize;
    copied = (std::min)(static_cast<size_t>(end - sp), kMaxStackCopyBytes) &
             ~(sizeof(ULONG_PTR) - 1);
    if (!CopyStackBytes(sp, copy.data(), copied)) copied = 0;
  }
  ::ResumeThread(thread);
  if (!got_context) return false;
  if (copied == 0) {
    frames->push_back(static_cast<ULONG_PTR>(WD_PC(context)));
    return true;
  }

  const ULONG_PTR to = reinterpret_cast<ULONG_PTR>(copy.data());
  for (size_t i = 0; i < copied / sizeof(ULONG_PTR); ++i) {
    Relocate(&copy[i], sp, copied, to);
  }
#if defined(_M_X64)
  for (DWORD64* reg : {&context.Rbp, &context.Rbx, &context.Rsi, &context.Rdi,
                       &context.R12, &context.R13, &context.R14,
                       &context.R15}) {
    Relocate(reinterpret_cast<ULONG_PTR*>(reg), sp, copied, to);
  }
#else
  for (int i = 19; i <= 28; ++i) {
    Relocate(reinterpret_cast<ULONG_PTR*>(&context.X[i]), sp, copied, to);
  }
  Relocate(reinterpret_cast<ULONG_PTR*>(&context.Fp), sp, copied, to);
#endif
  WD_SP(context) = to;
  UnwindCopiedStack(&context, to, to + copied, frame_limit, frames);
  return true;
}

#else  // ארכיטקטורה בלי פרישת מחסנית מבוססת-טבלאות (x86)

bool CaptureSuspendedStack(HANDLE, std::vector<ULONG_PTR>*, size_t) {
  return false;
}

#endif

bool CaptureMainThreadStack(std::vector<ULONG_PTR>* frames) {
  return CaptureSuspendedStack(g_main_thread, frames, kMaxFrames);
}

std::wstring ResolveLogPath() {
  wchar_t exe_path[MAX_PATH] = {0};
  if (::GetModuleFileNameW(nullptr, exe_path, MAX_PATH) != 0) {
    std::wstring dir(exe_path);
    const size_t slash = dir.find_last_of(L"\\/");
    if (slash != std::wstring::npos) {
      dir = dir.substr(0, slash);
      // חייב לשקף את AppPaths.isPortable, אחרת הדוח נכתב לקובץ שהמשתמש הנייד
      // אינו רואה.
      if (::GetFileAttributesW((dir + L"\\portable.marker").c_str()) !=
          INVALID_FILE_ATTRIBUTES) {
        return dir + L"\\otzaria_data\\logs\\errors.txt";
      }
    }
  }

  wchar_t* app_data_raw = nullptr;
  if (FAILED(::SHGetKnownFolderPath(FOLDERID_RoamingAppData, KF_FLAG_DEFAULT,
                                    nullptr, &app_data_raw))) {
    return std::wstring();
  }
  std::wstring app_data(app_data_raw);
  ::CoTaskMemFree(app_data_raw);
  return app_data + L"\\otzaria\\logs\\errors.txt";
}

void CreateParentDirectories(const std::wstring& path) {
  const size_t slash = path.find_last_of(L'\\');
  if (slash == std::wstring::npos) return;
  const std::wstring dir = path.substr(0, slash);
  const size_t parent = dir.find_last_of(L'\\');
  if (parent != std::wstring::npos) {
    ::CreateDirectoryW(dir.substr(0, parent).c_str(), nullptr);
  }
  ::CreateDirectoryW(dir.c_str(), nullptr);
}

bool AppendToLog(const std::string& text) {
  const std::wstring path = ResolveLogPath();
  if (path.empty()) return false;
  CreateParentDirectories(path);
  HANDLE file = ::CreateFileW(path.c_str(), FILE_APPEND_DATA,
                              FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                              OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  DWORD written = 0;
  const bool complete =
      ::WriteFile(file, text.c_str(), static_cast<DWORD>(text.size()), &written,
                  nullptr) &&
      written == text.size();
  ::CloseHandle(file);
  return complete;
}

std::string Timestamp() {
  SYSTEMTIME utc = {};
  ::GetSystemTime(&utc);
  char buffer[32];
  snprintf(buffer, sizeof(buffer), "%04u-%02u-%02uT%02u:%02u:%02uZ", utc.wYear,
           utc.wMonth, utc.wDay, utc.wHour, utc.wMinute, utc.wSecond);
  return buffer;
}

// התרגום לשמות מודולים נעשה רק כאן, אחרי שה-thread הראשי חודש.
void AppendStackSection(const std::vector<ULONG_PTR>& frames,
                        std::string* report) {
  if (frames.empty()) {
    *report += "Stack: unavailable\n";
    return;
  }
  *report += "Stack (module+RVA):\n";
  const size_t count = frames.size();
  // בתחתית יש לרוב רק לולאת ההודעות; מי שהתחיל את העבודה הוא קצה ה-Dart שמעליה.
  size_t outer_begin = 0;
  size_t outer_end = 0;
  if (count > kTopFrames + kBottomFrames) {
    for (size_t i = count; i > kTopFrames - kBelowDartFrames; --i) {
      if (DartImageBase(frames[i - 1]) != 0) {
        outer_begin = i - (std::min)(i, kOuterDartFrames);
        outer_end = (std::min)(count, i + kBelowDartFrames);
        break;
      }
    }
  }
  const size_t bottom_begin = count > kBottomFrames ? count - kBottomFrames : 0;
  auto kept = [&](size_t i) {
    return i < kTopFrames || (i >= outer_begin && i < outer_end) ||
           i >= bottom_begin;
  };
  bool first_gap = true;
  for (size_t i = 0; i < count;) {
    if (kept(i)) {
      const ULONG_PTR frame = frames[i++];
      *report += "  " + DescribeAddress(frame) + "\n";
      continue;
    }
    size_t end = i;
    while (end < count && !kept(end)) ++end;
    char marker[96];
    snprintf(marker, sizeof(marker), "  ... (%zu frames omitted%s) ...\n",
             end - i,
             first_gap && count >= kMaxFrames ? ", unwind limit reached" : "");
    *report += marker;
    first_gap = false;
    i = end;
  }
}

// לפני שורת Stack: הפרסר של הלוג קורא כפריימים את כל מה שאחריה.
void AppendBuildIdentitySection(const std::vector<ULONG_PTR>& frames,
                                std::string* report) {
#ifdef OTZARIA_BUILD_COMMIT
  *report += std::string("Build commit: ") + OTZARIA_BUILD_COMMIT + "\n";
#endif
#ifdef OTZARIA_BUILD_SOURCE
  *report += std::string("Build source: ") + OTZARIA_BUILD_SOURCE + "\n";
#endif
  for (const ULONG_PTR frame : frames) {
    const ULONG_PTR base = DartImageBase(frame);
    if (base == 0) continue;
    const std::string build_id = image_identity::DartBuildId(ReadBytes, base);
    if (!build_id.empty()) *report += "Dart build-id: " + build_id + "\n";
    break;
  }
  AppendModulePdbLines(frames, report);
}

void ReportStall(int capture_index, ULONGLONG stalled_for_ms,
                 ULONGLONG since_launch_ms,
                 const std::vector<ULONG_PTR>& frames) {
  std::string report =
      "\n=== Startup heartbeat delay " + Timestamp() + " ===\n";
#ifdef FLUTTER_VERSION
  report += std::string("Version: ") + FLUTTER_VERSION + "\n";
#endif
  char header[192];
  snprintf(header, sizeof(header),
           "Message-loop timer delayed for %llums, at %llums after launch "
           "(the thread may be blocked or WM_TIMER starved) "
           "(capture %d/%d)\n",
           static_cast<unsigned long long>(stalled_for_ms),
           static_cast<unsigned long long>(since_launch_ms), capture_index,
           kMaxCaptures);
  report += header;
  AppendBuildIdentitySection(frames, &report);
  AppendStackSection(frames, &report);
  AppendToLog(report);
}

void WatcherLoop() {
  int captures = 0;
  ULONGLONG last_capture = 0;

  while (!g_stop.load(std::memory_order_relaxed)) {
    ::Sleep(kHeartbeatIntervalMs);
    const ULONGLONG now = ::GetTickCount64();
    if (now - g_start_tick > kMaxLifetimeMs) return;

    const ULONGLONG beat = g_last_beat.load(std::memory_order_relaxed);
    const ULONGLONG gap = now > beat ? now - beat : 0;

    if (gap < kStallThresholdMs) continue;

    if (captures >= kMaxCaptures) continue;
    if (last_capture != 0 && now - last_capture < kCaptureIntervalMs) continue;

    std::vector<ULONG_PTR> frames;
    CaptureMainThreadStack(&frames);
    last_capture = now;
    ++captures;
    ReportStall(captures, gap, now - g_start_tick, frames);
  }
}

}  // namespace

bool CaptureMainStack(std::vector<ULONG_PTR>* frames) {
  return CaptureMainThreadStack(frames);
}

bool CaptureThreadStack(HANDLE thread, std::vector<ULONG_PTR>* frames,
                        size_t frame_limit) {
  return CaptureSuspendedStack(thread, frames, frame_limit);
}

bool IsDartFrame(ULONG_PTR address) { return DartImageBase(address) != 0; }

std::string DescribeFrame(ULONG_PTR address) { return DescribeAddress(address); }

void AppendStack(const std::vector<ULONG_PTR>& frames, std::string* report) {
  AppendStackSection(frames, report);
}

void AppendBuildIdentity(const std::vector<ULONG_PTR>& frames,
                         std::string* report) {
  AppendBuildIdentitySection(frames, report);
}

bool AppendReport(const std::string& text) { return AppendToLog(text); }

std::wstring ErrorLogPath() { return ResolveLogPath(); }

std::string UtcTimestamp() { return Timestamp(); }

void Start() {
  if (g_started.exchange(true)) return;
  g_stop.store(false, std::memory_order_relaxed);
  g_start_tick = ::GetTickCount64();
  g_last_beat.store(g_start_tick, std::memory_order_relaxed);

  if (!::DuplicateHandle(::GetCurrentProcess(), ::GetCurrentThread(),
                         ::GetCurrentProcess(), &g_main_thread,
                         THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT |
                             THREAD_QUERY_INFORMATION,
                         FALSE, 0)) {
    g_main_thread = nullptr;
  }

  RefreshModules();
  g_timer = ::SetTimer(nullptr, 0, kHeartbeatIntervalMs, HeartbeatProc);
  if (g_timer == 0) {
    if (g_main_thread != nullptr) {
      ::CloseHandle(g_main_thread);
      g_main_thread = nullptr;
    }
    g_started.store(false, std::memory_order_relaxed);
    return;
  }
  g_watcher = std::thread(WatcherLoop);
}

void RefreshModules() {
  const auto fresh = BuildModuleSnapshot();
  if (fresh != nullptr) {
    std::atomic_store_explicit(&g_modules, fresh, std::memory_order_release);
  }
}

void RequestStop() {
  g_stop.store(true, std::memory_order_relaxed);
  if (g_timer != 0) {
    ::KillTimer(nullptr, g_timer);
    g_timer = 0;
  }
}

void Stop() {
  RequestStop();
  if (g_watcher.joinable()) g_watcher.join();
  if (g_main_thread != nullptr) {
    ::CloseHandle(g_main_thread);
    g_main_thread = nullptr;
  }
  g_started.store(false, std::memory_order_relaxed);
}

}  // namespace startup_watchdog
