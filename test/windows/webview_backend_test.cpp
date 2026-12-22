#include "webview_backend.h"

#include <cassert>
#include <iostream>

int main() {
  using otzaria::ShouldForceHwndWebView;

  // RDP: תמיד HWND, בכל גרסה וגם כשהגרסה לא ידועה.
  assert(ShouldForceHwndWebView(true, 26100));
  assert(ShouldForceHwndWebView(true, 17763));
  assert(ShouldForceHwndWebView(true, 0));

  // Windows 10 1809 (17763), כולל LTSC 2019: Direct3D11CaptureFramePool::Close
  // ממתין עד 2 שניות ל-thread הלכידה, ואחרת fail-fast לכל התהליך (#4211).
  assert(ShouldForceHwndWebView(false, 17763));
  assert(ShouldForceHwndWebView(false, 17134));
  assert(ShouldForceHwndWebView(false, 18361));

  // 1903/1909: Close לא ממתין ל-thread הלכידה, וה-thread נכנס בסיומו ל-lock
  // של frame pool שכבר נהרס (0xc0000005 ב-CloseInternal, #6999).
  assert(ShouldForceHwndWebView(false, 18362));
  assert(ShouldForceHwndWebView(false, 18363));
  assert(ShouldForceHwndWebView(false, 19040));

  // מ-2004 (19041) אין קריסה ידועה ב-Close.
  assert(!ShouldForceHwndWebView(false, 19041));
  assert(!ShouldForceHwndWebView(false, 19045));
  assert(!ShouldForceHwndWebView(false, 26100));

  // גרסה לא ידועה (RtlGetVersion נכשל): משאירים את ברירת המחדל.
  assert(!ShouldForceHwndWebView(false, 0));

  // Report capture must never create a pool whose Close can crash the process.
  for (const auto build : {0UL, 17763UL, 18362UL, 18363UL, 19040UL}) {
    assert(!otzaria::IsGraphicsCaptureSafe(build));
  }
  for (const auto build : {19041UL, 19045UL, 26100UL}) {
    assert(otzaria::IsGraphicsCaptureSafe(build));
  }

  std::cout << "WebView backend choice cases passed\n";
}
