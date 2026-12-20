#ifndef RUNNER_WEBVIEW_BACKEND_H_
#define RUNNER_WEBVIEW_BACKEND_H_

namespace otzaria {

// עד 1809 Close של frame pool ב-GraphicsCapture.dll עושה fail-fast אחרי 2 שניות (#4211), וב-1903/1909
// ה-thread של הלכידה נכנס בסיומו ל-lock של pool שכבר נהרס (#6999). מ-2004 (19041) אין קריסה ידועה.
constexpr unsigned long kFirstBuildWithSafeCaptureClose = 19041;

inline bool IsGraphicsCaptureSafe(unsigned long build) {
  return build >= kFirstBuildWithSafeCaptureClose;
}

// האם לכפות על WebView של התוספים מצב HWND (FLUTTER_INAPPWEBVIEW_WINDOWS_FORCE_HWND)
// במקום מצב ה-composition. build הוא מספר הבנייה של Windows, ו-0 אם לא ידוע.
inline bool ShouldForceHwndWebView(bool remote_session, unsigned long build) {
  // ב-RDP שיתוף ה-D3D surface של ה-composition נכשל (מסך ריק בתוספים).
  if (remote_session) return true;
  // מצב HWND אינו משתמש ב-Windows.Graphics.Capture, ולכן לא מגיע ל-Close.
  return build != 0 && !IsGraphicsCaptureSafe(build);
}

}  // namespace otzaria

#endif  // RUNNER_WEBVIEW_BACKEND_H_
