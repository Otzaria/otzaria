#include "touch_keyboard.h"

#include <inputpaneinterop.h>
#include <roapi.h>
#include <windows.ui.viewmanagement.h>
#include <wrl/client.h>
#include <wrl/wrappers/corewrappers.h>

namespace touch_keyboard {

bool SetVisible(HWND window, bool visible) {
  using ABI::Windows::UI::ViewManagement::IInputPane;
  using ABI::Windows::UI::ViewManagement::IInputPane2;
  using Microsoft::WRL::ComPtr;
  using Microsoft::WRL::Wrappers::HStringReference;
  using Microsoft::WRL::Wrappers::RoInitializeWrapper;

  if (!window || !::IsWindow(window)) return false;
  if (visible && ::GetAncestor(::GetFocus(), GA_ROOT) != window) return false;

  // מאתחלים WinRT רק בתגובה לבקשה, על אותו STA שמחזיק את החלון.
  RoInitializeWrapper winrt(RO_INIT_SINGLETHREADED);
  if (FAILED(winrt)) return false;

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
