#include "jump_list_manager.h"

#include <windows.h>

#include <knownfolders.h>
#include <objbase.h>
#include <propvarutil.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <algorithm>
#include <cstring>
#include <mutex>
#include <optional>
#include <set>
#include <string>
#include <thread>
#include <utility>

namespace {

using Microsoft::WRL::ComPtr;

// PKEY_Title — מוגדר מקומית במקום להסתמך על <propkey.h>, שמספק רק הצהרה
// (לא הגדרה) ללא INITGUID, ועלול להיכלל מראש דרך shell headers ולשבור את
// הקישור. ה-GUID וה-pid הם הערכים הקבועים של PKEY_Title.
const PROPERTYKEY kPropertyKeyTitle = {
    {0xF29F85E0,
     0x4FF9,
     0x1068,
     {0xAB, 0x91, 0x08, 0x00, 0x2B, 0x27, 0xB3, 0xD9}},
    2};

// בנייד שהקיצור במחשב שייך לו, המשימה עוברת דרך המפעיל (launcher/launcher.cpp):
// עד הלחיצה ברשימה המוצמדת אות הכונן עשויה להשתנות.
std::wstring TaskTargetPath(const std::wstring& exe_path) {
  const std::wstring dir = exe_path.substr(0, exe_path.find_last_of(L"\\/"));
  if (::GetFileAttributesW((dir + L"\\portable.marker").c_str()) ==
      INVALID_FILE_ATTRIBUTES) {
    return exe_path;
  }
  wchar_t* local_raw = nullptr;
  if (FAILED(::SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_DEFAULT,
                                    nullptr, &local_raw))) {
    return exe_path;
  }
  const std::wstring host = std::wstring(local_raw) + L"\\OtzariaPortable";
  ::CoTaskMemFree(local_raw);

  wchar_t host_id[64] = {0};
  ::GetPrivateProfileStringW(L"Otzaria", L"Id", L"", host_id, 64,
                             (host + L"\\launcher.ini").c_str());
  char own_id[64] = {0};
  DWORD read = 0;
  const HANDLE file = ::CreateFileW(
      (dir + L"\\otzaria_data\\portable_id").c_str(), GENERIC_READ,
      FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file != INVALID_HANDLE_VALUE) {
    ::ReadFile(file, own_id, sizeof(own_id) - 1, &read, nullptr);
    ::CloseHandle(file);
  }
  // המזהה הוא GUID ב-ASCII; קיצור של עותק אחר היה פותח את העותק ההוא.
  const std::wstring own(own_id, own_id + strcspn(own_id, " \t\r\n"));
  if (own.empty() || _wcsicmp(host_id, own.c_str()) != 0) return exe_path;

  const std::wstring launcher = host + L"\\otzaria_launcher.exe";
  return ::GetFileAttributesW(launcher.c_str()) != INVALID_FILE_ATTRIBUTES
             ? launcher
             : exe_path;
}

// יוצר IShellLink למשימה: מריץ את ה-exe הנוכחי עם ה-URI הנתון, וכותרתו
// להצגה נקבעת דרך PKEY_Title.
HRESULT CreateTaskShellLink(const std::wstring& arguments,
                            const std::wstring& title, IShellLinkW** out_link) {
  *out_link = nullptr;

  ComPtr<IShellLinkW> link;
  HRESULT hr = ::CoCreateInstance(CLSID_ShellLink, nullptr,
                                  CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&link));
  if (FAILED(hr)) {
    return hr;
  }

  wchar_t exe_path[MAX_PATH];
  if (::GetModuleFileNameW(nullptr, exe_path, MAX_PATH) == 0) {
    return HRESULT_FROM_WIN32(::GetLastError());
  }
  const std::wstring target = TaskTargetPath(exe_path);
  link->SetPath(target.c_str());
  link->SetIconLocation(target.c_str(), 0);
  link->SetArguments(arguments.c_str());

  // הכותרת הנראית ב-Jump List נקבעת דרך PKEY_Title על ה-IPropertyStore של
  // הקיצור — IShellLink::SetDescription לבדו אינו מספיק.
  ComPtr<IPropertyStore> store;
  hr = link.As(&store);
  if (FAILED(hr)) {
    return hr;
  }

  PROPVARIANT title_value;
  hr = ::InitPropVariantFromString(title.c_str(), &title_value);
  if (FAILED(hr)) {
    return hr;
  }
  hr = store->SetValue(kPropertyKeyTitle, title_value);
  ::PropVariantClear(&title_value);
  if (FAILED(hr)) {
    return hr;
  }
  hr = store->Commit();
  if (FAILED(hr)) {
    return hr;
  }

  *out_link = link.Detach();
  return S_OK;
}

// מחלק את [budget] המקומות בין הקטגוריות בסבב, כדי שחלון עם הרבה
// כרטיסיות לא ידחק את האחרים מהרשימה.
// ⚠️ ב-heap ולא משוחרר: thread עובד שנותק ביציאה עדיין ניגש אליו אחרי
// שהאובייקטים הסטטיים נהרסו.
struct WorkerState {
  std::mutex mutex;
  std::optional<std::vector<jump_list::Category>> pending;
  bool running = false;
  bool stopping = false;
  // פריטים שהמשתמש הסיר ("הסר מרשימה זו"); ה-Shell מדווח עליהם פעם אחת,
  // ופריט כזה ב-AppendCategory מפיל את כל הקטגוריה.
  std::set<std::wstring> removed;
  // מסומן כל עוד אין thread עובד.
  HANDLE idle = ::CreateEventW(nullptr, TRUE, TRUE, nullptr);
};

WorkerState& State() {
  static WorkerState* state = new WorkerState();
  return *state;
}

void RememberRemoved(IObjectArray* removed) {
  UINT count = 0;
  if (!removed || FAILED(removed->GetCount(&count))) return;
  for (UINT i = 0; i < count; ++i) {
    ComPtr<IShellLinkW> link;
    if (FAILED(removed->GetAt(i, IID_PPV_ARGS(&link)))) continue;
    wchar_t arguments[INFOTIPSIZE] = {0};
    if (SUCCEEDED(link->GetArguments(arguments, INFOTIPSIZE))) {
      std::lock_guard<std::mutex> lock(State().mutex);
      State().removed.insert(arguments);
    }
  }
}

bool WasRemoved(const std::wstring& arguments) {
  std::lock_guard<std::mutex> lock(State().mutex);
  return State().removed.count(arguments) > 0;
}

std::vector<size_t> AllocateSlots(
    const std::vector<jump_list::Category>& categories, size_t budget) {
  std::vector<size_t> taken(categories.size(), 0);
  bool progress = true;
  while (budget > 0 && progress) {
    progress = false;
    for (size_t i = 0; i < categories.size() && budget > 0; ++i) {
      if (taken[i] < categories[i].items.size()) {
        ++taken[i];
        --budget;
        progress = true;
      }
    }
  }
  return taken;
}

HRESULT CreateCollection(ComPtr<IObjectCollection>* out) {
  return ::CoCreateInstance(CLSID_EnumerableObjectCollection, nullptr,
                            CLSCTX_INPROC_SERVER,
                            IID_PPV_ARGS(out->GetAddressOf()));
}

}  // namespace

bool jump_list::Commit(const std::vector<Category>& categories) {
  ComPtr<ICustomDestinationList> destination_list;
  HRESULT hr =
      ::CoCreateInstance(CLSID_DestinationList, nullptr, CLSCTX_INPROC_SERVER,
                         IID_PPV_ARGS(&destination_list));
  if (FAILED(hr)) {
    return false;
  }

  PWSTR app_id = nullptr;
  if (SUCCEEDED(::GetCurrentProcessExplicitAppUserModelID(&app_id))) {
    hr = destination_list->SetAppID(app_id);
    ::CoTaskMemFree(app_id);
    if (FAILED(hr)) return false;
  }

  UINT max_slots = 0;
  ComPtr<IObjectArray> removed;
  hr = destination_list->BeginList(&max_slots, IID_PPV_ARGS(&removed));
  if (FAILED(hr)) {
    return false;
  }
  RememberRemoved(removed.Get());

  ComPtr<IObjectCollection> tasks;
  ComPtr<IShellLinkW> new_window;
  if (SUCCEEDED(CreateCollection(&tasks)) &&
      SUCCEEDED(CreateTaskShellLink(L"otzaria://window/new", L"חלון חדש",
                                    &new_window))) {
    tasks->AddObject(new_window.Get());
    ComPtr<IObjectArray> task_items;
    if (SUCCEEDED(tasks.As(&task_items))) {
      destination_list->AddUserTasks(task_items.Get());
    }
  }

  // מעבר ל-max_slots המערכת לא מציגה, ו-AppendCategory נכשל. מקום אחד
  // שמור למשימה.
  const size_t budget = max_slots > 1 ? max_slots - 1 : 0;
  std::vector<Category> shown = categories;
  for (Category& category : shown) {
    auto& items = category.items;
    items.erase(std::remove_if(items.begin(), items.end(),
                               [](const Item& item) {
                                 return item.title.empty() ||
                                        WasRemoved(item.uri);
                               }),
                items.end());
  }
  const std::vector<size_t> taken = AllocateSlots(shown, budget);
  for (size_t i = 0; i < shown.size(); ++i) {
    if (taken[i] == 0) continue;
    ComPtr<IObjectCollection> collection;
    if (FAILED(CreateCollection(&collection))) continue;
    for (size_t j = 0; j < taken[i]; ++j) {
      const Item& item = shown[i].items[j];
      ComPtr<IShellLinkW> link;
      if (SUCCEEDED(CreateTaskShellLink(item.uri, item.title, &link))) {
        collection->AddObject(link.Get());
      }
    }
    ComPtr<IObjectArray> items;
    if (FAILED(collection.As(&items))) continue;
    // כשל בקטגוריה אחת אינו מבטל את האחרות ואת המשימה.
    destination_list->AppendCategory(shown[i].title.c_str(), items.Get());
  }

  return SUCCEEDED(destination_list->CommitList());
}

namespace {

void RunPendingUpdates() {
  const HRESULT hr = ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  for (;;) {
    std::vector<jump_list::Category> categories;
    {
      WorkerState& state = State();
      std::lock_guard<std::mutex> lock(state.mutex);
      if (!state.pending.has_value() || state.stopping) {
        state.pending.reset();
        state.running = false;
        ::SetEvent(state.idle);
        break;
      }
      categories = std::move(*state.pending);
      state.pending.reset();
    }
    if (SUCCEEDED(hr)) jump_list::Commit(categories);
  }
  if (SUCCEEDED(hr)) ::CoUninitialize();
}

}  // namespace

void jump_list::AddUserTasksAsync() { UpdateAsync({}); }

void jump_list::UpdateAsync(std::vector<Category> categories) {
  WorkerState& state = State();
  std::lock_guard<std::mutex> lock(state.mutex);
  if (state.stopping) return;
  state.pending = std::move(categories);
  if (state.running) return;
  state.running = true;
  ::ResetEvent(state.idle);
  try {
    std::thread(RunPendingUpdates).detach();
  } catch (const std::exception&) {
    // בלי thread ה-Jump List נשאר ישן; זה עדיף על עצירת ה-UI thread.
    state.running = false;
    state.pending.reset();
    ::SetEvent(state.idle);
  }
}

void jump_list::WaitForPendingTasks(DWORD timeout_ms) {
  WorkerState& state = State();
  {
    std::lock_guard<std::mutex> lock(state.mutex);
    state.stopping = true;
    state.pending.reset();
    if (!state.running) return;
  }
  // ExitProcess באמצע CommitList הורג את ה-thread בתוך קוד ה-Shell — מסלול
  // ידוע לתקיעה ביציאה. ממתינים מעט; ה-thread מנותק ממילא.
  ::WaitForSingleObject(state.idle, timeout_ms);
}
