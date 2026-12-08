#include "tab_drag_ole.h"

#include <UIAutomation.h>
#include <commctrl.h>
#include <flutter_windows.h>
#include <ole2.h>
#include <shellapi.h>
#include <shlobj.h>
#include <wrl/client.h>

#include <algorithm>
#include <condition_variable>
#include <cstdint>
#include <cstdlib>
#include <cwchar>
#include <cwctype>
#include <iterator>
#include <memory>
#include <mutex>
#include <string>
#include <utility>
#include <vector>

#include "drag_preview_window.h"

namespace tab_drag_ole {
namespace {

using Microsoft::WRL::ComPtr;

// הפורמט היחיד שהגרירה מציעה. פרטי, ולכן אף יעד (Explorer, Word, WebView2)
// אינו מוכן לקבל אותה.
constexpr wchar_t kFormatName[] = L"Otzaria.TabDrag";

// אותה חתימה שה-engine בודק כדי לזהות הודעות עכבר שמקורן במגע או בעט.
constexpr ULONG_PTR kTouchOrPenSignature = 0xFF515700;
constexpr ULONG_PTR kSignatureMask = 0xFFFFFF00;

// מחוות ההצמדה: אזור ההתקרבות הוא פי 2 מזה של המסירה שבתוך החלון (56
// יחידות לוגיות), כדי שתישאר ללולאת ההזזה נסיעה שה-shell יראה ככניסה לקצה.
constexpr int kApproachBandFactor = 2;

// ריחוף על שורת המשימות: שקט של 800ms בתוך 4 פיקסלים הוא "המתנה לשחזור".
constexpr UINT kDwellTickMs = 50;
constexpr ULONGLONG kDwellMs = 800;
constexpr int kDwellSlop = 4;

// מזהה ה-subclass שמשחזר חלונות שלנו ממזעור בזמן הגרירה.
constexpr UINT_PTR kRestoreSubclassId = 0x6844;

// תקרה לכל קריאת UIA של ה-worker; ברירת המחדל של Windows היא כ-20 שניות.
constexpr DWORD kUiaTimeoutMs = 300;

HHOOK g_mouse_hook = nullptr;
bool g_touch_input = false;

// הגרירה הפעילה. thread יחיד, ולכן ללא נעילות; מונע גם כניסה כפולה.
bool g_running = false;
ULONGLONG g_last_restore = 0;

LRESULT CALLBACK MouseHookProc(int code, WPARAM wparam, LPARAM lparam) {
  if (code == HC_ACTION && lparam) {
    const auto* info = reinterpret_cast<const MOUSEHOOKSTRUCT*>(lparam);
    g_touch_input =
        (info->dwExtraInfo & kSignatureMask) == kTouchOrPenSignature;
  }
  return ::CallNextHookEx(nullptr, code, wparam, lparam);
}

std::wstring Lower(std::wstring text) {
  for (auto& ch : text) ch = static_cast<wchar_t>(::towlower(ch));
  return text;
}

std::wstring WindowText(HWND hwnd) {
  wchar_t buffer[256] = {0};
  ::GetWindowTextW(hwnd, buffer, static_cast<int>(std::size(buffer)));
  return buffer;
}

DWORD TaskbarProcessId() {
  const HWND tray = ::FindWindowW(L"Shell_TrayWnd", nullptr);
  DWORD pid = 0;
  if (tray) ::GetWindowThreadProcessId(tray, &pid);
  return pid;
}

// כפתור הגרירה הלוגי, לפי מצבו הפיזי (מתחשב בהחלפת כפתורים).
bool PhysicalDragButtonDown() {
  const int physical =
      ::GetSystemMetrics(SM_SWAPBUTTON) ? VK_RBUTTON : VK_LBUTTON;
  return (::GetAsyncKeyState(physical) & 0x8000) != 0;
}

// האם החלון העליון שתחת הסמן (בלי התצוגה) שייך לתהליך הזה.
bool OverOwnWindow(POINT pt) {
  const HWND under = drag_preview::WindowUnderCursor(pt);
  DWORD pid = 0;
  if (under) ::GetWindowThreadProcessId(under, &pid);
  return pid != 0 && pid == ::GetCurrentProcessId();
}

std::wstring ProcessAppId() {
  PWSTR id = nullptr;
  std::wstring out;
  if (SUCCEEDED(::GetCurrentProcessExplicitAppUserModelID(&id)) && id) {
    out = id;
  }
  if (id) ::CoTaskMemFree(id);
  return out;
}

// ── חלונות התהליך ────────────────────────────────────────────────────────

struct Collect {
  HWND preview = nullptr;
  std::vector<HWND>* out = nullptr;
};

BOOL CALLBACK CollectProc(HWND hwnd, LPARAM lparam) {
  auto* ctx = reinterpret_cast<Collect*>(lparam);
  if (hwnd == ctx->preview || !::IsWindowVisible(hwnd)) return TRUE;
  if (::GetWindow(hwnd, GW_OWNER) != nullptr) return TRUE;
  if (::GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOOLWINDOW) return TRUE;
  ctx->out->push_back(hwnd);
  return TRUE;
}

// החלונות העליונים של ה-thread שיש להם כפתור בשורת המשימות.
std::vector<HWND> OwnTopLevelWindows(HWND preview) {
  std::vector<HWND> windows;
  Collect ctx{preview, &windows};
  ::EnumThreadWindows(::GetCurrentThreadId(), CollectProc,
                      reinterpret_cast<LPARAM>(&ctx));
  return windows;
}

void RestoreOwnWindow(HWND hwnd) {
  // ⚠️ `SW_RESTORE` ולא `SW_SHOWNOACTIVATE`: רק הוא מחזיר חלון שמוזער
  // ממקסום למקסום. הפעלה אינה מבטלת את גרירת ה-OLE — הלכידה בידי OLE.
  ::ShowWindow(hwnd, SW_RESTORE);
  ::SetWindowPos(hwnd, HWND_TOP, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  g_last_restore = ::GetTickCount64();
}

// ⚠️ ה-shell שולח `SC_RESTORE` לחלון שמרחפים על כפתורו, אבל `DefWindowProc`
// מסרב כשאותו thread מחזיק גרירה (Mozilla 274205). לכן משחזרים בעצמנו.
LRESULT CALLBACK RestoreSubclassProc(HWND hwnd, UINT message, WPARAM wparam,
                                     LPARAM lparam, UINT_PTR, DWORD_PTR) {
  if (message == WM_SYSCOMMAND && (wparam & 0xFFF0) == SC_RESTORE &&
      ::IsIconic(hwnd)) {
    RestoreOwnWindow(hwnd);
    return 0;
  }
  if (message == WM_NCDESTROY) {
    ::RemoveWindowSubclass(hwnd, RestoreSubclassProc, kRestoreSubclassId);
  }
  return ::DefSubclassProc(hwnd, message, wparam, lparam);
}

// ── מחוות ההצמדה ─────────────────────────────────────────────────────────

class SnapGesture {
 public:
  explicit SnapGesture(POINT start)
      : last_(start),
        deepest_y_(start.y),
        min_x_(start.x),
        max_x_(start.x) {}

  // true כשהסמן נע אל קצה שמציע הצמדה ונסע אליו מספיק.
  bool Update(POINT pt) {
    const int dx = pt.x - last_.x;
    const int dy = pt.y - last_.y;
    last_ = pt;
    deepest_y_ = (std::max)(deepest_y_, static_cast<int>(pt.y));
    min_x_ = (std::min)(min_x_, static_cast<int>(pt.x));
    max_x_ = (std::max)(max_x_, static_cast<int>(pt.x));
    if (dx == 0 && dy == 0) return false;

    const HMONITOR monitor = ::MonitorFromPoint(pt, MONITOR_DEFAULTTONEAREST);
    MONITORINFO info{};
    info.cbSize = sizeof(info);
    if (!monitor || !::GetMonitorInfoW(monitor, &info)) return false;
    UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
    if (dpi == 0) dpi = 96;
    const int band = ::MulDiv(
        drag_preview::kTopApproachLogicalHeight * kApproachBandFactor, dpi, 96);
    const int travel = ::MulDiv(drag_preview::kUpwardTravelLogical, dpi, 96);
    const RECT& mon = info.rcMonitor;
    if (monitor != monitor_) {
      monitor_ = monitor;
      auto_hide_ = AutoHideEdges(mon);
    }
    const RECT work = EffectiveWork(info.rcWork, mon, auto_hide_);

    // ⚠️ אף פעם לא אל קצה שגובל בשורת משימות: זו המטרה שהגרירה מכוונת אליה.
    if (dy < 0 && work.top == mon.top && pt.y - mon.top <= band &&
        deepest_y_ - pt.y >= travel && !HasNeighbor({pt.x, mon.top - 1})) {
      return true;
    }

    // צדדים: תנועה אופקית בעיקרה, ורק בקצה החיצוני של שולחן העבודה.
    if (std::abs(dx) < 2 * std::abs(dy)) return false;
    if (NearReservedRow(pt, work, mon, band)) return false;
    if (dx < 0 && work.left == mon.left && pt.x - mon.left <= band &&
        max_x_ - pt.x >= travel && !HasNeighbor({mon.left - 1, pt.y})) {
      return true;
    }
    if (dx > 0 && work.right == mon.right && mon.right - 1 - pt.x <= band &&
        pt.x - min_x_ >= travel && !HasNeighbor({mon.right, pt.y})) {
      return true;
    }
    return false;
  }

 private:
  static bool HasNeighbor(POINT pt) {
    return ::MonitorFromPoint(pt, MONITOR_DEFAULTTONULL) != nullptr;
  }

  // קצוות הצג שיש בהם שורת משימות מוסתרת אוטומטית (ביט לכל `ABE_*`).
  static UINT AutoHideEdges(const RECT& mon) {
    UINT edges = 0;
    for (UINT edge : {ABE_LEFT, ABE_TOP, ABE_RIGHT, ABE_BOTTOM}) {
      APPBARDATA data{};
      data.cbSize = sizeof(data);
      data.uEdge = edge;
      data.rc = mon;
      if (::SHAppBarMessage(ABM_GETAUTOHIDEBAREX, &data) != 0) {
        edges |= 1u << edge;
      }
    }
    return edges;
  }

  // שורה מוסתרת אוטומטית אינה מקטינה את `rcWork`; פיקסל אחד מסמן את הקצה כשמור.
  static RECT EffectiveWork(RECT work, const RECT& mon, UINT edges) {
    if ((edges & (1u << ABE_LEFT)) && work.left == mon.left) ++work.left;
    if ((edges & (1u << ABE_TOP)) && work.top == mon.top) ++work.top;
    if ((edges & (1u << ABE_RIGHT)) && work.right == mon.right) --work.right;
    if ((edges & (1u << ABE_BOTTOM)) && work.bottom == mon.bottom) {
      --work.bottom;
    }
    return work;
  }

  // פינה ליד שורת משימות עליונה/תחתונה: הדרך אליה אינה מחוות הצמדה.
  static bool NearReservedRow(POINT pt, const RECT& work, const RECT& mon,
                              int band) {
    return (work.bottom < mon.bottom && work.bottom - pt.y <= band) ||
           (work.top > mon.top && pt.y - work.top <= band);
  }

  POINT last_;
  int deepest_y_;
  int min_x_;
  int max_x_;
  HMONITOR monitor_ = nullptr;
  UINT auto_hide_ = 0;
};

// ── IDataObject / IDropSource ────────────────────────────────────────────

class DataObject final : public IDataObject {
 public:
  explicit DataObject(CLIPFORMAT format) {
    format_.cfFormat = format;
    format_.ptd = nullptr;
    format_.dwAspect = DVASPECT_CONTENT;
    format_.lindex = -1;
    format_.tymed = TYMED_HGLOBAL;
  }

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** out) override {
    if (!out) return E_POINTER;
    if (riid == __uuidof(IUnknown) || riid == __uuidof(IDataObject)) {
      *out = static_cast<IDataObject*>(this);
      AddRef();
      return S_OK;
    }
    *out = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++refs_; }
  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG refs = --refs_;
    if (refs == 0) delete this;
    return refs;
  }

  HRESULT STDMETHODCALLTYPE GetData(FORMATETC* format,
                                    STGMEDIUM* medium) override {
    if (!format || !medium) return E_INVALIDARG;
    if (!Matches(*format)) return DV_E_FORMATETC;
    // התוכן הוא רק מזהה התהליך; אין בו דבר שיעד זר יכול להשתמש בו.
    const HGLOBAL global = ::GlobalAlloc(GMEM_MOVEABLE, sizeof(DWORD));
    if (!global) return E_OUTOFMEMORY;
    if (auto* pid = static_cast<DWORD*>(::GlobalLock(global))) {
      *pid = ::GetCurrentProcessId();
      ::GlobalUnlock(global);
    }
    medium->tymed = TYMED_HGLOBAL;
    medium->hGlobal = global;
    medium->pUnkForRelease = nullptr;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE GetDataHere(FORMATETC*, STGMEDIUM*) override {
    return E_NOTIMPL;
  }
  HRESULT STDMETHODCALLTYPE QueryGetData(FORMATETC* format) override {
    return format && Matches(*format) ? S_OK : DV_E_FORMATETC;
  }
  HRESULT STDMETHODCALLTYPE GetCanonicalFormatEtc(FORMATETC*,
                                                  FORMATETC* out) override {
    if (out) out->ptd = nullptr;
    return E_NOTIMPL;
  }
  HRESULT STDMETHODCALLTYPE SetData(FORMATETC*, STGMEDIUM*, BOOL) override {
    return E_NOTIMPL;
  }
  HRESULT STDMETHODCALLTYPE EnumFormatEtc(DWORD direction,
                                          IEnumFORMATETC** out) override {
    if (!out) return E_POINTER;
    *out = nullptr;
    if (direction != DATADIR_GET) return E_NOTIMPL;
    return ::SHCreateStdEnumFmtEtc(1, &format_, out);
  }
  HRESULT STDMETHODCALLTYPE DAdvise(FORMATETC*, DWORD, IAdviseSink*,
                                    DWORD*) override {
    return OLE_E_ADVISENOTSUPPORTED;
  }
  HRESULT STDMETHODCALLTYPE DUnadvise(DWORD) override {
    return OLE_E_ADVISENOTSUPPORTED;
  }
  HRESULT STDMETHODCALLTYPE EnumDAdvise(IEnumSTATDATA**) override {
    return OLE_E_ADVISENOTSUPPORTED;
  }

 private:
  ~DataObject() = default;

  bool Matches(const FORMATETC& format) const {
    return format.cfFormat == format_.cfFormat &&
           (format.tymed & TYMED_HGLOBAL) != 0 &&
           format.dwAspect == DVASPECT_CONTENT;
  }

  ULONG refs_ = 1;
  FORMATETC format_{};
};

class DropSource final : public IDropSource {
 public:
  DropSource(POINT start, void (*follow)(POINT))
      : snap_(start), follow_(follow) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** out) override {
    if (!out) return E_POINTER;
    if (riid == __uuidof(IUnknown) || riid == __uuidof(IDropSource)) {
      *out = static_cast<IDropSource*>(this);
      AddRef();
      return S_OK;
    }
    *out = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++refs_; }
  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG refs = --refs_;
    if (refs == 0) delete this;
    return refs;
  }

  // ⚠️ שחרור מחזיר `CANCEL` ולא `DROP`: כך אף `Drop` של יעד OLE אינו רץ —
  // גם לא ה-`WebViewDropTarget` שבחלונות שלנו, שמעביר ל-WebView2.
  HRESULT STDMETHODCALLTYPE QueryContinueDrag(BOOL escape,
                                              DWORD keys) override {
    started_ = true;
    POINT pt{};
    const bool have_pt = ::GetCursorPos(&pt) != FALSE;
    if (have_pt && follow_) follow_(pt);
    if (escape) return Finish(Outcome::kEscaped);
    if (!ButtonDown(keys)) {
      // DragLeave עלול להסתיר את חלונית התמונות לפני ש-DoDragDrop חוזר.
      if (have_pt) {
        const HWND under = drag_preview::WindowUnderCursor(pt);
        release_ = ReleaseTarget{pt, under, IsTaskbarWindow(under)};
      }
      return Finish(Outcome::kReleased);
    }
    // מעל חלון אוצריא (למשל רצועת הכרטיסיות שלו) — לא ללולאת ההזזה.
    if (have_pt && snap_.Update(pt) && !OverOwnWindow(pt)) {
      return Finish(Outcome::kHandOff);
    }
    return S_OK;
  }

  // סמן רגיל: היעדים אינם מקבלים את הפורמט, ובלי זה הסמן היה "אסור".
  HRESULT STDMETHODCALLTYPE GiveFeedback(DWORD) override {
    ::SetCursor(::LoadCursorW(nullptr, IDC_ARROW));
    return S_OK;
  }

  bool started() const { return started_; }
  bool finished() const { return finished_; }
  Outcome outcome() const { return outcome_; }
  const std::optional<ReleaseTarget>& release() const { return release_; }

 private:
  ~DropSource() = default;

  HRESULT Finish(Outcome outcome) {
    outcome_ = outcome;
    finished_ = true;
    return DRAGDROP_S_CANCEL;
  }

  // הכפתור הלוגי שלחוץ בקריאה הראשונה הוא כפתור הגרירה (גם בהחלפת כפתורים).
  bool ButtonDown(DWORD keys) {
    if (tracked_ == 0 && !tracked_resolved_) {
      tracked_resolved_ = true;
      if (keys & MK_LBUTTON) {
        tracked_ = MK_LBUTTON;
      } else if (keys & MK_RBUTTON) {
        tracked_ = MK_RBUTTON;
      }
    }
    if (tracked_ != 0) return (keys & tracked_) != 0;
    return PhysicalDragButtonDown();
  }

  ULONG refs_ = 1;
  SnapGesture snap_;
  void (*follow_)(POINT) = nullptr;
  DWORD tracked_ = 0;
  bool tracked_resolved_ = false;
  bool started_ = false;
  bool finished_ = false;
  Outcome outcome_ = Outcome::kReleased;
  std::optional<ReleaseTarget> release_;
};

// ── גלאי הריחוף: רשת ביטחון כשה-shell אינו שולח `SC_RESTORE` ──────────────

// ⚠️ UIA הוא קריאה בין-תהליכית ל-explorer ועלול להיתקע; לכן הוא רץ ב-worker
// משלו (MTA), וה-UI רק דוגם את התוצאה בטיימר.
struct LookupResult {
  bool on_taskbar = false;
  bool app_id = false;
  std::vector<std::wstring> names;
};

// משותף ל-worker ול-Session; ה-worker מנותק ומחזיק עותק עד שהוא מסיים.
struct LookupChannel {
  std::mutex mutex;
  std::condition_variable wake;
  bool stop = false;
  uint64_t request_gen = 0;
  POINT pt{};
  DWORD tray_pid = 0;
  std::wstring app_id;
  uint64_t result_gen = 0;
  LookupResult result;
};

ComPtr<IUIAutomation> CreateAutomation() {
  ComPtr<IUIAutomation> automation;
  if (FAILED(::CoCreateInstance(__uuidof(CUIAutomation8), nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&automation))) &&
      FAILED(::CoCreateInstance(__uuidof(CUIAutomation), nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&automation)))) {
    return nullptr;
  }
  ComPtr<IUIAutomation2> timeouts;
  if (SUCCEEDED(automation.As(&timeouts))) {
    timeouts->put_ConnectionTimeout(kUiaTimeoutMs);
    timeouts->put_TransactionTimeout(kUiaTimeoutMs);
  }
  return automation;
}

std::wstring TakeBstr(BSTR text) {
  std::wstring out;
  if (text) {
    out = Lower(std::wstring(text, ::SysStringLen(text)));
    ::SysFreeString(text);
  }
  return out;
}

// ב-Windows 11 ה-AutomationId של כפתור הוא "Appid: <AUMID>".
bool MatchesAppId(std::wstring id, const std::wstring& app_id) {
  if (app_id.empty()) return false;
  constexpr wchar_t kPrefix[] = L"appid:";
  constexpr size_t kPrefixLength = std::size(kPrefix) - 1;
  if (id.compare(0, kPrefixLength, kPrefix) == 0) {
    id.erase(0, kPrefixLength);
    const size_t first = id.find_first_not_of(L' ');
    id.erase(0, first == std::wstring::npos ? id.size() : first);
  }
  return id == app_id;
}

// הכפתור שתחת הסמן והוריו — רק כל עוד הם של תהליך שורת המשימות.
void Lookup(IUIAutomation* automation, POINT pt, DWORD tray_pid,
            const std::wstring& app_id, LookupResult* out) {
  if (tray_pid == 0) return;
  ComPtr<IUIAutomationTreeWalker> walker;
  if (FAILED(automation->get_ControlViewWalker(&walker)) || !walker) return;
  ComPtr<IUIAutomationElement> element;
  if (FAILED(automation->ElementFromPoint(pt, &element)) || !element) return;
  for (int depth = 0; depth < 4 && element; ++depth) {
    int pid = 0;
    if (FAILED(element->get_CurrentProcessId(&pid)) ||
        static_cast<DWORD>(pid) != tray_pid) {
      break;
    }
    out->on_taskbar = true;
    BSTR id = nullptr;
    if (SUCCEEDED(element->get_CurrentAutomationId(&id)) &&
        MatchesAppId(TakeBstr(id), app_id)) {
      out->app_id = true;
    }
    BSTR name = nullptr;
    if (SUCCEEDED(element->get_CurrentName(&name)) && name) {
      out->names.push_back(TakeBstr(name));
    }
    ComPtr<IUIAutomationElement> parent;
    if (FAILED(walker->GetParentElement(element.Get(), &parent))) break;
    element = parent;
  }
}

DWORD WINAPI LookupThread(void* param) {
  std::shared_ptr<LookupChannel> channel;
  {
    std::unique_ptr<std::shared_ptr<LookupChannel>> arg(
        static_cast<std::shared_ptr<LookupChannel>*>(param));
    channel = std::move(*arg);
  }
  if (FAILED(::CoInitializeEx(nullptr, COINIT_MULTITHREADED))) return 0;
  {
    const ComPtr<IUIAutomation> automation = CreateAutomation();
    uint64_t taken = 0;
    for (;;) {
      POINT pt{};
      DWORD tray_pid = 0;
      std::wstring app_id;
      {
        std::unique_lock<std::mutex> lock(channel->mutex);
        channel->wake.wait(lock, [&] {
          return channel->stop || channel->request_gen != taken;
        });
        if (channel->stop) break;
        taken = channel->request_gen;
        pt = channel->pt;
        tray_pid = channel->tray_pid;
        app_id = channel->app_id;
      }
      LookupResult result;
      if (automation) Lookup(automation.Get(), pt, tray_pid, app_id, &result);
      std::lock_guard<std::mutex> lock(channel->mutex);
      // בקשה חדשה יותר כבר ממתינה — התוצאה הזו ישנה.
      if (channel->request_gen == taken) {
        channel->result_gen = taken;
        channel->result = std::move(result);
      }
    }
  }
  ::CoUninitialize();
  return 0;
}

class Session;
Session* g_session = nullptr;

class Session {
 public:
  explicit Session(const Options& options) : options_(options) {
    g_session = this;
    for (HWND hwnd : OwnTopLevelWindows(options.preview)) {
      if (::SetWindowSubclass(hwnd, RestoreSubclassProc, kRestoreSubclassId,
                              0)) {
        subclassed_.push_back(hwnd);
      }
    }
    ::GetCursorPos(&anchor_);
    since_ = ::GetTickCount64();
    timer_ = ::SetTimer(nullptr, 0, kDwellTickMs, &Session::TimerProc);
  }

  ~Session() {
    if (timer_) ::KillTimer(nullptr, timer_);
    for (HWND hwnd : subclassed_) {
      if (::IsWindow(hwnd)) {
        ::RemoveWindowSubclass(hwnd, RestoreSubclassProc, kRestoreSubclassId);
      }
    }
    // ה-worker אינו מצורף: חיפוש תקוע יסתיים בעצמו ויראה את `stop`.
    if (channel_) {
      {
        std::lock_guard<std::mutex> lock(channel_->mutex);
        channel_->stop = true;
      }
      channel_->wake.notify_all();
    }
    g_session = nullptr;
  }

  Session(const Session&) = delete;
  Session& operator=(const Session&) = delete;

 private:
  static void CALLBACK TimerProc(HWND, UINT, UINT_PTR id, DWORD) {
    // שחזור חלון שולח הודעות; השמירה מונעת כניסה חוזרת של הטיימר.
    if (!g_session || g_session->timer_ != id || g_session->in_tick_) return;
    g_session->in_tick_ = true;
    g_session->Tick();
    g_session->in_tick_ = false;
  }

  void Tick() {
    POINT pt{};
    if (!::GetCursorPos(&pt)) return;
    const ULONGLONG now = ::GetTickCount64();
    if (std::abs(pt.x - anchor_.x) > kDwellSlop ||
        std::abs(pt.y - anchor_.y) > kDwellSlop) {
      anchor_ = pt;
      since_ = now;
      done_ = false;
      awaiting_ = 0;
      return;
    }
    if (awaiting_ != 0) {
      const HWND under = ::WindowFromPoint(pt);
      if (PhysicalDragButtonDown() &&
          IsTaskbarWindow(under ? ::GetAncestor(under, GA_ROOT) : nullptr)) {
        PollLookup();
      } else {
        awaiting_ = 0;
      }
      return;
    }
    if (done_ || now - since_ < kDwellMs) return;
    done_ = true;
    // ה-shell כבר שחזר (דרך ה-subclass) — אין מה להוסיף.
    if (g_last_restore >= since_) return;
    const HWND under = ::WindowFromPoint(pt);
    if (!IsTaskbarWindow(under ? ::GetAncestor(under, GA_ROOT) : nullptr)) {
      return;
    }
    if (MinimizedWindows().empty()) return;
    RequestLookup(pt);
  }

  std::vector<HWND> MinimizedWindows() const {
    std::vector<HWND> minimized;
    for (HWND hwnd : OwnTopLevelWindows(options_.preview)) {
      if (hwnd != options_.source && ::IsIconic(hwnd)) {
        minimized.push_back(hwnd);
      }
    }
    return minimized;
  }

  bool EnsureWorker() {
    if (channel_) return true;
    if (worker_failed_) return false;
    auto channel = std::make_shared<LookupChannel>();
    auto* arg = new std::shared_ptr<LookupChannel>(channel);
    const HANDLE thread =
        ::CreateThread(nullptr, 0, &LookupThread, arg, 0, nullptr);
    if (!thread) {
      delete arg;
      worker_failed_ = true;
      return false;
    }
    ::CloseHandle(thread);
    channel_ = std::move(channel);
    app_id_ = Lower(ProcessAppId());
    return true;
  }

  void RequestLookup(POINT pt) {
    if (!EnsureWorker()) return;
    const DWORD tray_pid = TaskbarProcessId();
    {
      std::lock_guard<std::mutex> lock(channel_->mutex);
      awaiting_ = ++channel_->request_gen;
      channel_->pt = pt;
      channel_->tray_pid = tray_pid;
      channel_->app_id = app_id_;
    }
    channel_->wake.notify_one();
  }

  void PollLookup() {
    LookupResult result;
    {
      std::lock_guard<std::mutex> lock(channel_->mutex);
      if (channel_->result_gen != awaiting_) return;
      result = std::move(channel_->result);
    }
    awaiting_ = 0;
    Apply(result);
  }

  // משחזר רק התאמה חד-משמעית; בקבוצה עמומה התמונות של ה-shell נותנות לבחור.
  void Apply(const LookupResult& result) {
    if (!result.on_taskbar || g_last_restore >= since_) return;
    const std::vector<HWND> minimized = MinimizedWindows();
    if (minimized.empty()) return;
    const auto mentions = [&](const std::wstring& needle) {
      return std::any_of(result.names.begin(), result.names.end(),
                         [&](const std::wstring& name) {
                           return name.find(needle) != std::wstring::npos;
                         });
    };
    std::vector<HWND> titled;
    for (HWND hwnd : minimized) {
      const std::wstring text = Lower(WindowText(hwnd));
      if (!text.empty() && mentions(text)) titled.push_back(hwnd);
    }
    HWND target = nullptr;
    if (titled.size() == 1) {
      target = titled.front();
    } else if (titled.empty() && minimized.size() == 1 &&
               (result.app_id || mentions(L"otzaria") ||
                mentions(Lower(L"אוצריא")))) {
      target = minimized.front();
    }
    if (target && ::IsIconic(target)) RestoreOwnWindow(target);
  }

  Options options_;
  std::vector<HWND> subclassed_;
  UINT_PTR timer_ = 0;
  POINT anchor_{};
  ULONGLONG since_ = 0;
  bool done_ = false;
  bool in_tick_ = false;
  std::shared_ptr<LookupChannel> channel_;
  bool worker_failed_ = false;
  uint64_t awaiting_ = 0;
  std::wstring app_id_;
};

}  // namespace

void BeginInputTracking() {
  g_touch_input = false;
  if (g_mouse_hook) return;
  g_mouse_hook = ::SetWindowsHookExW(WH_MOUSE, MouseHookProc, nullptr,
                                     ::GetCurrentThreadId());
}

void EndInputTracking() {
  if (g_mouse_hook) ::UnhookWindowsHookEx(g_mouse_hook);
  g_mouse_hook = nullptr;
}

bool LastInputFromTouchOrPen() { return g_touch_input; }

bool IsRunning() { return g_running; }

bool IsTaskbarWindow(HWND root) {
  wchar_t name[64] = {0};
  if (!root || !::GetClassNameW(root, name, static_cast<int>(std::size(name))))
    return false;
  if (::wcscmp(name, L"Shell_TrayWnd") == 0 ||
      ::wcscmp(name, L"Shell_SecondaryTrayWnd") == 0 ||
      ::wcscmp(name, L"TopLevelWindowForOverflowXamlIsland") == 0) {
    return true;
  }
  DWORD pid = 0;
  ::GetWindowThreadProcessId(root, &pid);
  const DWORD tray = TaskbarProcessId();
  if (tray == 0 || pid != tray) return false;
  // חלונות צפים של שורת המשימות הם topmost; שולחן העבודה וחלונות Explorer אינם.
  return ::wcscmp(name, L"TaskListThumbnailWnd") == 0 ||
         ::wcscmp(name, L"XamlExplorerHostIslandWindow") == 0 ||
         (::GetWindowLongPtrW(root, GWL_EXSTYLE) & WS_EX_TOPMOST) != 0;
}

Outcome Run(const Options& options, std::optional<ReleaseTarget>& release) {
  if (g_running) return Outcome::kBusy;
  static const UINT format = ::RegisterClipboardFormatW(kFormatName);
  if (format == 0) return Outcome::kNotStarted;

  POINT start{};
  if (!::GetCursorPos(&start)) return Outcome::kNotStarted;

  g_running = true;
  struct Reset {
    ~Reset() { g_running = false; }
  } reset;

  // רק הגרירה זקוקה ל-OLE. ה-COM של ה-runner נשאר פעיל במשך חיי ה-thread.
  if (FAILED(::OleInitialize(nullptr))) return Outcome::kNotStarted;
  struct UninitializeOle {
    ~UninitializeOle() { ::OleUninitialize(); }
  } uninitialize_ole;

  Session session(options);
  ComPtr<IDataObject> data;
  data.Attach(new DataObject(static_cast<CLIPFORMAT>(format)));
  ComPtr<DropSource> source;
  source.Attach(new DropSource(start, options.follow));

  DWORD effect = DROPEFFECT_NONE;
  const HRESULT hr =
      ::DoDragDrop(data.Get(), source.Get(), DROPEFFECT_MOVE, &effect);
  if (!source->started()) return Outcome::kNotStarted;
  release = source->release();
  // `DROP` אינו אמור לקרות (השחרור מחזיר `CANCEL`), אבל משמעותו זהה.
  if (hr == DRAGDROP_S_DROP) return Outcome::kReleased;
  // כשל באמצע: כפתור לחוץ — ממשיכים בלולאת ההזזה; אחרת זה שחרור.
  if (FAILED(hr) && !source->finished()) {
    return PhysicalDragButtonDown() ? Outcome::kNotStarted
                                    : Outcome::kReleased;
  }
  return source->outcome();
}

}  // namespace tab_drag_ole
