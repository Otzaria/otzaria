import 'dart:isolate';

// מוזרק ב-AT_DOCUMENT_START ושומר בתור קריאות Otzaria.on() עד ל-_boot.
const String _sdkStubCore = r'''
  var _queue = [];
  var _realSdk = null;
  var _notReadyStream = function () {
    return {
      next: function () {
        return Promise.reject(new Error('Otzaria SDK not ready yet'));
      },
      [Symbol.asyncIterator]: function () { return this; }
    };
  };

  window.Otzaria = {
    call: function (method, payload) {
      if (_realSdk) return _realSdk.call(method, payload);
      if (method === 'search.query' || method === 'semantic.nearest' ||
          method === 'network.fetchStream') {
        return _notReadyStream();
      }
      return Promise.reject(new Error('Otzaria SDK not ready yet'));
    },
    on: function (event, cb, options) {
      if (_realSdk) return _realSdk.on(event, cb, options);
      _queue.push({ event: event, cb: cb, options: options });
    },
    off: function (event, cb) {
      if (_realSdk) _realSdk.off(event, cb);
    },
    /* Called by Flutter once the real SDK + boot payload are ready */
    _boot: function (sdk, payload) {
      _realSdk = sdk;
      // סמן חיוּת לדיספצ'ר: קיים רק ב-context שבו התוסף באמת רץ. context
      // טרי שנוצר אחרי השמדת ה-platform view מקבל את ה-stub מחדש אך לא את
      // ה-boot — והיעדר הדגל מזוהה בפינג ומפעיל reload.
      window.Otzaria._booted = true;
      // Re-register all listeners that were queued before boot
      _queue.forEach(function (item) { sdk.on(item.event, item.cb, item.options); });
      _queue = [];
      window.dispatchEvent(new CustomEvent('plugin.boot', { detail: payload }));
      window.dispatchEvent(new CustomEvent('plugin.ready', { detail: null }));
      // אפשרויות האירועים שנקבעו עד כאן חוזרות למארח עם ה-boot עצמו.
      return sdk._takeBootEventOptions ? sdk._takeBootEventOptions() : null;
    }
  };

  // Block window.open for security
  window.open = function () {
    console.error('window.open is locked for security.');
    return null;
  };
''';

const String _hostShortcutsJs = r'''

  // מקשי מקלדת נבלעים ב-WebView ולא מגיעים ל-Flutter — מעבירים ESC (יציאה
  // ממסך מלא) ואת קיצורי הניווט של התוכנה (הרשימה מוזרקת מ-Flutter).
  window.__otzariaHostShortcuts = [];
  window.__otzariaSetHostShortcuts = function (list) {
    window.__otzariaHostShortcuts = Array.isArray(list) ? list : [];
  };
  window.__otzariaMatchHostShortcut = function (e, list) {
    for (var i = 0; i < list.length; i++) {
      var s = list[i];
      var keyMatches = (s.key && e.key === s.key) || s.codes.indexOf(e.code) !== -1;
      if (keyMatches &&
          !!e.ctrlKey === !!s.ctrl && !!e.shiftKey === !!s.shift &&
          !!e.altKey === !!s.alt && !!e.metaKey === !!s.meta) {
        return s;
      }
    }
    return null;
  };
  var _nonTextInputTypes = ['button', 'checkbox', 'radio', 'submit', 'reset',
    'range', 'color', 'file', 'image'];
  window.__otzariaIsEditableTarget = function (e) {
    var t = e.composedPath ? e.composedPath()[0] : e.target;
    if (!t) return false;
    if (t.isContentEditable) return true;
    if (t.tagName === 'TEXTAREA') return true;
    return t.tagName === 'INPUT' &&
        _nonTextInputTypes.indexOf(String(t.type).toLowerCase()) === -1;
  };
  // כמו בשדה Flutter (#6626): בשדה עריכה קיצור בלי Ctrl/Alt/Cmd הוא הקלדה,
  // חוץ ממקשי F1-F12.
  function _typesInField(e, match) {
    return !(match.ctrl || match.meta || match.alt ||
        /^F(?:[1-9]|1[0-2])$/.test(e.key));
  }
  window.addEventListener('keydown', function (e) {
    if (!window.flutter_inappwebview) return;
    _forwardEscapeAfterPage(e);
    // מאזיני התוסף נרשמים אחרי ה-stub. ב-bubble הם צריכים לקבל קדימות,
    // ועדיין אפשר למנוע את פעולת ברירת המחדל לפני סיום האירוע.
    window.removeEventListener('keydown', _forwardHostShortcut);
    window.addEventListener('keydown', _forwardHostShortcut);
    _forwardFieldTabShortcutAfterPage(e);
  }, true);
  // קיצורי הלשוניות בשדה עריכה (#3942). האירוע לא נחסם — כמו בשאר הקיצורים
  // שנשארים בשדה.
  var _fieldTabShortcutIds =
      /^key-shortcut-(close-tab|close-all-tabs|restore-closed-tab)$/;
  function _forwardFieldTabShortcutAfterPage(e) {
    if (!e.isTrusted || e.repeat || !window.__otzariaIsEditableTarget(e)) return;
    var match = window.__otzariaMatchHostShortcut(e, window.__otzariaHostShortcuts);
    if (!match || !_fieldTabShortcutIds.test(match.id) ||
        _typesInField(e, match)) return;
    _afterPage(e, function () {
      window.flutter_inappwebview.callHandler('otzaria_host_shortcut', match.id);
    });
  }
  // Escape יוצא ממסך מלא רק כשהדף לא השתמש בו לסגירת שכבה משלו.
  function _forwardEscapeAfterPage(e) {
    if (e.key !== 'Escape' || !e.isTrusted || e.repeat ||
        e.ctrlKey || e.shiftKey || e.altKey || e.metaKey ||
        e.isComposing || e.keyCode === 229 || _browserClosesOnEscape()) return;
    _afterPage(e, function () {
      window.flutter_inappwebview.callHandler('otzaria_escape_pressed');
    });
  }
  // שכבות שהדפדפן סוגר בעצמו ב-Escape, בלי סימן באירוע. WebView ישן זורק על
  // סלקטור שאינו מכיר.
  function _browserClosesOnEscape() {
    if (typeof document === 'undefined') return false;
    if (document.fullscreenElement) return true;
    return ['dialog:modal:not([closedby="none"])',
      ':popover-open:not([popover="manual"])'].some(function (selector) {
      try {
        return !!document.querySelector(selector);
      } catch (_) {
        return false;
      }
    });
  }
  // קורא ל-callback אחרי שהאירוע סיים לעבור בדף, ורק אם הדף לא טיפל בו:
  // כך גם מאזין שהתוסף רשם באמצע ההקשה קודם למארח.
  function _afterPage(e, callback) {
    var stopped = false;
    ['stopPropagation', 'stopImmediatePropagation'].forEach(function (name) {
      var stop = e[name];
      e[name] = function () {
        stopped = true;
        return stop.apply(e, arguments);
      };
    });
    var cancelBubbleDescriptor =
        Object.getOwnPropertyDescriptor(Event.prototype, 'cancelBubble');
    if (cancelBubbleDescriptor && cancelBubbleDescriptor.set) {
      Object.defineProperty(e, 'cancelBubble', {
        configurable: true,
        get: function () { return cancelBubbleDescriptor.get.call(e); },
        set: function (value) {
          stopped = stopped || !!value;
          cancelBubbleDescriptor.set.call(e, value);
        }
      });
    }
    setTimeout(function () {
      if (stopped || e.defaultPrevented ||
          !window.flutter_inappwebview) return;
      callback();
    }, 0);
  }
  // שלב bubble: קיצור שהתוסף טיפל בו (preventDefault) נשאר שלו. בשדה עריכה
  // מועברים הקיצורים הקבועים, חיפוש חדש ואיתור; קיצורי עריכה נשארים.
  function _forwardHostShortcut(e) {
    if (!window.flutter_inappwebview || e.key === 'Escape') return;
    if (e.repeat || e.defaultPrevented) return;
    var match = window.__otzariaMatchHostShortcut(e, window.__otzariaHostShortcuts);
    if (!match) return;
    var isFindRef = match.id === 'key-shortcut-open-find-ref';
    if (isFindRef && (!e.isTrusted || e.isComposing || e.keyCode === 229)) return;
    if (window.__otzariaIsEditableTarget(e)) {
      // כמו בשדה Flutter, Shift לבדו ותווים מ-AltGr נשארים לעריכה.
      if (_typesInField(e, match)) return;
      if (isFindRef ? e.getModifierState?.('AltGraph')
          : match.id.indexOf('fixed:') !== 0 &&
            match.id !== 'key-shortcut-open-new-search') {
        return;
      }
    }
    e.preventDefault();
    e.stopImmediatePropagation();
    window.flutter_inappwebview.callHandler('otzaria_host_shortcut', match.id);
  }
  window.addEventListener('keydown', _forwardHostShortcut);
''';

// ב-Windows וב-Linux ה-WebView אינו משתתף בזירת המחוות של Flutter, ולכן
// Flutter שואל בתחילת מחווה אם מתחת לנקודה יש אלמנט שנגלל לרוחב — גם תפריט
// מקונן, ב-Shadow DOM או ב-slot שלו (issue #3640).
const String _horizontalScrollQueryJs = r'''

  function _scrollsX(el) {
    if (el.scrollWidth <= el.clientWidth) return false;
    var overflow = getComputedStyle(el).overflowX;
    if (el !== document.scrollingElement) {
      return overflow === 'auto' || overflow === 'scroll';
    }
    // overflow של body עובר לחלון כשזה של השורש visible.
    if (overflow === 'visible' && document.body) {
      overflow = getComputedStyle(document.body).overflowX;
    }
    return overflow !== 'hidden' && overflow !== 'clip';
  }
  window.__otzariaScrollsXAt = function (x, y) {
    var el = document.elementFromPoint(x, y);
    while (el && el.shadowRoot && el.shadowRoot.elementFromPoint) {
      var inner = el.shadowRoot.elementFromPoint(x, y);
      if (!inner || inner === el) break;
      el = inner;
    }
    // הורה הפריסה של אלמנט משובץ הוא ה-slot שלו, לא ה-host.
    for (var node = el; node; node = node.assignedSlot || node.parentNode || node.host) {
      if (node.nodeType === 1 && _scrollsX(node)) return true;
    }
    return false;
  };
''';

/// ה-stub של מופע רקע.
const String pluginBackgroundSdkStubScript =
    '(function () {\n$_sdkStubCore})();\n';

/// ה-stub של לשונית תוסף, שמעביר גם מקשים ל-Flutter ועונה על גלילה אופקית.
const String pluginSdkStubScript =
    '(function () {\n$_sdkStubCore$_hostShortcutsJs$_horizontalScrollQueryJs})();\n';

/// מרכיב את הסקריפט עם הגופנים מחוץ ל-UI, בלי ללכוד State או משאבי פלטפורמה.
Future<String> buildPluginBootScriptWithFonts({
  required String nonceJson,
  required String payloadJson,
  required String fontFaceJson,
  int? downloadPage,
}) => Isolate.run(
  () => buildPluginBootScript(
    nonceJson: nonceJson,
    payloadJson: payloadJson,
    fontFaceJson: fontFaceJson,
    downloadPage: downloadPage,
  ),
);

String _fontFaceJs(String fontFaceJson) =>
    '''
  try {
    var __css = $fontFaceJson;
    if (__css) {
      var __style = document.createElement('style');
      __style.setAttribute('data-otzaria-fonts', '1');
      __style.appendChild(document.createTextNode(__css));
      (document.head || document.documentElement).appendChild(__style);
    }
  } catch (e) { console.error('font-face inject failed', e); }
''';

/// ה-SDK האמיתי, מוזרק אחרי הטעינה וקורא ל-_boot. [fontFaceJson] מזריק לפניו
/// את הגופנים של התוכנה.
String buildPluginBootScript({
  required String nonceJson,
  required String payloadJson,
  String? fontFaceJson,
  int? downloadPage,
}) =>
    '''
(function () {
${fontFaceJson == null ? '' : _fontFaceJs(fontFaceJson)}  var _ls = {};
  var _bootEventOptions = [];
  var _searchStreams = {};
  var _searchSequence = 0;
  var _searchEvent = '__otzaria.search.query.chunk';
  var _networkStreams = {};
  var _networkSequence = 0;
  var _networkEvent = '__otzaria.network.fetchStream.chunk';
  var _semanticStreams = {};
  var _semanticDocument = null;
  var _semanticSequence = 0;
  var _semanticEvent = '__otzaria.semantic.nearest.chunk';
  var downloadPage = $downloadPage;
  window.__otzariaDownloadPage = downloadPage;
  var rpc = function (method, payload) {
    var request = { method: method, payload: payload || {}, nonce: $nonceJson };
    if (method === 'network.download' || method === 'network.cancelDownload') {
      request.downloadPage = downloadPage;
    } else if (method === 'ui.verifySaferMode') {
      request.pageGeneration = downloadPage;
    }
    return window.flutter_inappwebview.callHandler('otzaria_rpc', request);
  };
  window.addEventListener(_searchEvent, function (event) {
    var detail = event.detail || {};
    var stream = _searchStreams[detail.streamId];
    if (stream) stream.push(detail.chunk);
  });
  window.addEventListener(_networkEvent, function (event) {
    var detail = event.detail || {};
    var stream = _networkStreams[detail.streamId];
    if (stream) stream.push(detail.chunk);
  });
  window.addEventListener(_semanticEvent, function (event) {
    var detail = event.detail || {};
    var stream = _semanticStreams[detail.streamId];
    if (stream) stream.push(detail.chunk);
  });
  var createRpcStream = function (method, payload, streams, streamId) {
    var maxQueuedChunks = 256;
    var queue = [];
    var waiters = [];
    var ended = false;
    var failure = null;
    var flush = function () {
      while (waiters.length && queue.length) {
        waiters.shift().resolve({ value: queue.shift(), done: false });
      }
      if (queue.length || !ended) return;
      while (waiters.length) {
        var waiter = waiters.shift();
        if (failure) waiter.reject(failure);
        else waiter.resolve({ value: undefined, done: true });
      }
    };
    var session = {
      push: function (chunk) {
        if (ended) return;
        if (queue.length >= maxQueuedChunks) {
          session.fail(new Error('Stream consumer is too slow'));
          void rpc(method, { __cancelStreamId: streamId });
          return;
        }
        queue.push(chunk);
        flush();
      },
      finish: function () {
        if (ended) return;
        ended = true;
        delete streams[streamId];
        flush();
      },
      fail: function (error) {
        if (ended) return;
        failure = error instanceof Error ? error : new Error(String(error));
        if (method === 'semantic.nearest') queue.length = 0;
        ended = true;
        delete streams[streamId];
        flush();
      }
    };
    streams[streamId] = session;
    var request = Object.assign({}, payload || {}, { __streamId: streamId });
    rpc(method, request).then(function (response) {
      if (!response || response.success !== true) {
        var error = response && response.error;
        var failure = new Error((error && error.message) || 'Stream failed');
        if (error && error.code) failure.code = error.code;
        if (error && error.retryable !== undefined) failure.retryable = error.retryable;
        session.fail(failure);
        return;
      }
      if (method === 'semantic.nearest' && response.data && !response.data.completed) {
        queue.length = 0;
      }
      session.finish();
    }, session.fail);
    return {
      next: function () {
        if (queue.length) return Promise.resolve({ value: queue.shift(), done: false });
        if (ended) {
          return failure
            ? Promise.reject(failure)
            : Promise.resolve({ value: undefined, done: true });
        }
        return new Promise(function (resolve, reject) {
          waiters.push({ resolve: resolve, reject: reject });
        });
      },
      return: function () {
        if (method === 'semantic.nearest') queue.length = 0;
        if (!ended) {
          ended = true;
          delete streams[streamId];
          flush();
          void rpc(method, { __cancelStreamId: streamId });
        }
        return Promise.resolve({ value: undefined, done: true });
      },
      [Symbol.asyncIterator]: function () { return this; }
    };
  };
  var createSearchStream = function (payload) {
    var id = 'search_' + Date.now().toString(36) + '_' + (++_searchSequence).toString(36);
    return createRpcStream('search.query', payload, _searchStreams, id);
  };
  var createNetworkFetchStream = function (payload) {
    var id = 'network_' + Date.now().toString(36) + '_' + (++_networkSequence).toString(36);
    return createRpcStream('network.fetchStream', payload, _networkStreams, id);
  };
  var createSemanticNearestStream = function (payload) {
    if (_semanticDocument === null) {
      var bytes = window.crypto.getRandomValues(new Uint8Array(16));
      _semanticDocument = Array.from(bytes, function (byte) {
        return byte.toString(16).padStart(2, '0');
      }).join('');
      window.__otzariaSemanticDocument = _semanticDocument;
    }
    var id = 'semantic_' + _semanticDocument + '_' + (++_semanticSequence);
    return createRpcStream('semantic.nearest', payload, _semanticStreams, id);
  };
  // בתוך ה-boot רק נרשמת, והמארח מחיל את כולן לפי הסדר לפני מסירת אירועים.
  var recordBootEventOptions = function (request) {
    _bootEventOptions.push(request);
    return Promise.resolve({ success: true, data: request });
  };
  var realSdk = {
    call: function (method, payload) {
      if (method === 'search.query') return createSearchStream(payload);
      if (method === 'network.fetchStream') return createNetworkFetchStream(payload);
      if (method === 'semantic.nearest') return createSemanticNearestStream(payload);
      if (method === 'events.setOptions' && _bootEventOptions) {
        return recordBootEventOptions(payload);
      }
      return rpc(method, payload);
    },
    on: function (event, cb, options) {
      if (!_ls[event]) _ls[event] = [];
      var w = function (e) { cb(e.detail); };
      _ls[event].push({ orig: cb, wrap: w });
      window.addEventListener(event, w);
      // אפשרות מסירה של הנושא כולו במופע הזה, עד טעינה מחדש של הדף.
      if (options && options.rawDivineNames !== undefined) {
        var request = { topic: event, rawDivineNames: options.rawDivineNames };
        if (_bootEventOptions) return recordBootEventOptions(request);
        return rpc('events.setOptions', request).then(function (response) {
          if (response && response.success === false) {
            console.debug('events.setOptions', event, response.error);
          }
          return response;
        }, function (error) {
          console.debug('events.setOptions', event, error);
          return { success: false, error: { code: 'error.internal', message: String(error) } };
        });
      }
    },
    _takeBootEventOptions: function () {
      var options = _bootEventOptions;
      _bootEventOptions = null;
      return options;
    },
    off: function (event, cb) {
      var list = _ls[event];
      if (!list) return;
      for (var i = 0; i < list.length; i++) {
        if (list[i].orig === cb) {
          window.removeEventListener(event, list[i].wrap);
          list.splice(i, 1);
          break;
        }
      }
    }
  };
  return window.Otzaria._boot(realSdk, $payloadJson);
})();
''';
