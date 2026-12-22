#include "touch_keyboard.h"

#include <inputpaneinterop.h>
#include <roapi.h>
#include <windows.ui.viewmanagement.h>
#include <wrl/client.h>
#include <wrl/wrappers/corewrappers.h>

namespace touch_keyboard {

bool SetVisible(HWND fallback, bool visible) {
  using ABI::Windows::UI::ViewManagement::IInputPane;
  using ABI::Windows::UI::ViewManagement::IInputPane2;
  using Microsoft::WRL::ComPtr;
  using Microsoft::WRL::Wrappers::HStringReference;

  // כל חלונות ה-Dart רצים על ה-thread הזה, ולכן GetFocus מחזיר את החלון
  // שבו נמצא השדה שנגעו בו (גם בחלון משני), ו-InputPane שייך לחלון העליון.
  HWND focus = ::GetFocus();
  HWND window = focus ? ::GetAncestor(focus, GA_ROOT) : nullptr;
  if (!window) window = fallback;
  if (!window) return false;

  ComPtr<IInputPaneInterop> interop;
  if (FAILED(::RoGetActivationFactory(
          HStringReference(RuntimeClass_Windows_UI_ViewManagement_InputPane)
              .Get(),
          IID_PPV_ARGS(&interop)))) {
    return false;
  }
  ComPtr<IInputPane> pane;
  if (FAILED(interop->GetForWindow(window, IID_PPV_ARGS(&pane)))) return false;
  ComPtr<IInputPane2> pane2;
  if (FAILED(pane.As(&pane2))) return false;
  boolean done = false;
  const HRESULT hr = visible ? pane2->TryShow(&done) : pane2->TryHide(&done);
  return SUCCEEDED(hr) && done;
}

}  // namespace touch_keyboard
