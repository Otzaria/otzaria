import 'package:flutter_inappwebview/flutter_inappwebview.dart';

// השהיית הלשונית מסתירה את הדף, אבל AudioContext ממשיך לרוץ: זרם השמע נשאר
// פתוח ושרשור ה-Web Audio צורך CPU גם כשאיש אינו רואה את התוסף. עצירת
// `audio`/`video` (setAllMediaPlaybackSuspended) אינה נוגעת בו, ובדף שבתוך
// iframe ממקור אחר אין לה גישה כלל. לכן כל frame עוקב אחרי ה-AudioContext-ים
// שלו, משהה את הפעילים כשהמסמך מוסתר ומחדש בחזרה רק את מה שהוא עצמו השהה.
const String _audioSuspendJs = r'''
(function () {
  if (window.__otzariaAudioSuspend) return;
  try {
    Object.defineProperty(window, '__otzariaAudioSuspend', { value: true });
  } catch (e) {
    return;
  }
  var refs = [];
  var held = new Set();
  function track(ctx) {
    refs.push(typeof WeakRef === 'function' ? new WeakRef(ctx) : { deref: function () { return ctx; } });
  }
  function live() {
    var out = [];
    refs = refs.filter(function (ref) {
      var ctx = ref.deref();
      if (!ctx || ctx.state === 'closed') return false;
      out.push(ctx);
      return true;
    });
    return out;
  }
  var wrapped = new Map();
  ['AudioContext', 'webkitAudioContext'].forEach(function (name) {
    var Native = window[name];
    if (typeof Native !== 'function') return;
    if (!wrapped.has(Native)) {
      var Tracked = class extends Native {
        constructor() {
          super(...arguments);
          track(this);
        }
      };
      try {
        Object.defineProperty(Tracked, 'name', { value: Native.name });
      } catch (e) {}
      wrapped.set(Native, Tracked);
    }
    try {
      window[name] = wrapped.get(Native);
    } catch (e) {}
  });
  document.addEventListener('visibilitychange', function () {
    if (document.visibilityState === 'hidden') {
      live().forEach(function (ctx) {
        if (ctx.state !== 'running') return;
        held.add(ctx);
        ctx.suspend().catch(function () {});
      });
    } else {
      held.forEach(function (ctx) {
        if (ctx.state === 'suspended') ctx.resume().catch(function () {});
      });
      held.clear();
    }
  }, true);
})();
''';

/// סקריפט שמשהה Web Audio של תוסף כשהלשונית שלו מוסתרת ומחדש אותו בחזרה.
///
/// מוזרק לכל frame ולפני קוד הדף — כדי לעקוב גם אחרי AudioContext שנוצר
/// ב-iframe (גם ממקור אחר) ואחרי הקשר שנוצר כבר בטעינה.
UserScript buildPluginAudioSuspendScript() {
  return UserScript(
    source: _audioSuspendJs,
    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
    forMainFrameOnly: false,
  );
}
