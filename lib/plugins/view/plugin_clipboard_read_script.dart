import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// שם ה-handler שבו `navigator.clipboard.readText()` של דף התוסף קורא את
/// הלוח דרך המארח (issue #6988).
const pluginClipboardReadTextHandler = 'otzaria_clipboard_read_text';

// ב-WebView2 הקריאה של הדפדפן מקבלת "" אם האישור בדיאלוג לקח יותר מ-5 שניות
// (ראו PluginWebViewPermissionGate.readClipboardText). המארח מחליט באותו שער
// הרשאות וקורא את הטקסט בעצמו. בלי פוקוס המסמך — אותה דחייה כמו של Chromium.
// בלי bridge (דף שנטען לפני החיבור) — המסלול של הדפדפן, עם אותו שער.
const String _clipboardReadJs = r'''
(function () {
  var clipboard = navigator.clipboard;
  if (!clipboard || typeof clipboard.readText !== 'function') return;
  var nativeReadText = clipboard.readText;
  function notAllowed(message) {
    return new DOMException(message, 'NotAllowedError');
  }
  function denied() {
    throw notAllowed('Read permission denied.');
  }
  function readText() {
    var bridge = window.flutter_inappwebview;
    if (!bridge || typeof bridge.callHandler !== 'function') {
      return nativeReadText.call(clipboard);
    }
    if (!document.hasFocus()) {
      return Promise.reject(notAllowed('Document is not focused.'));
    }
    return bridge
      .callHandler('otzaria_clipboard_read_text')
      .then(function (result) {
        if (result && result.ok === true) return String(result.text);
        denied();
      }, denied);
  }
  try {
    Object.defineProperty(clipboard, 'readText', {
      value: readText,
      writable: false,
      configurable: false,
    });
  } catch (e) {}
})();
''';

/// הסקריפטים שמעבירים את `readText()` של דף התוסף דרך המארח.
///
/// Windows בלבד: שם נמדד שהקריאה שפתחה את הדיאלוג מקבלת "" (בדיקה 16.12).
/// למסגרת הראשית בלבד: ב-iframe נשאר המסלול של הדפדפן, ו-iframe שקורא
/// ל-handler ישירות נדחה במארח ([PluginWebViewPermissionGate.readClipboardText]).
List<UserScript> buildPluginClipboardReadScripts(TargetPlatform platform) {
  if (platform != TargetPlatform.windows) return const [];
  return [
    UserScript(
      source: _clipboardReadJs,
      injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
    ),
  ];
}
