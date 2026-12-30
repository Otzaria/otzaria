// issue #8537: תקיעה של 15.6 שניות בתוך WebView2, בכתיבת JSON של תשובת
// callHandler לדף התוסף. בדוח אין מזהה תוסף, שיטה וגודל תשובה, ולכן אי אפשר
// לדעת איזו תשובה זו. התשובה מקודדת עכשיו ב-PluginBridgeHandler (אותו
// jsonEncode שהיה רץ בתוך flutter_inappwebview), ותשובה גדולה נרשמת פעם אחת.

import 'dart:convert';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_handler.dart';
import 'package:otzaria/plugins/bridge/plugin_reply_size_log.dart';

void main() {
  final reports = <Map<String, String?>>[];

  setUp(() {
    reports.clear();
    PluginReplySizeLog.resetForTesting();
    PluginReplySizeLog.reportForTesting = reports.add;
  });
  tearDown(PluginReplySizeLog.resetForTesting);

  Map<String, Object?> request(String method) => {
    'method': method,
    'payload': {'title': 'טקסט פרטי שאסור לרשום'},
  };

  test('הדף מקבל בדיוק את אותו JSON כמו קודם', () {
    final values = <Object?>[
      null,
      {'success': true, 'data': null, 'error': null},
      {
        'success': true,
        'data': {
          'big': 9007199254740993,
          'neg': -0.0,
          'pi': 3.141592653589793,
          'text': 'שורה\u2028שנייה </script> "ציטוט"',
          'list': [1, 2.5, 'א', null, true],
        },
        'error': null,
      },
    ];
    for (final value in values) {
      final reply = PluginBridgeHandler.encodeReply(
        value,
        pluginId: 'p',
        request: request('library.getBookToc'),
      );
      expect(reply.json, jsonEncode(value));
      expect(JavaScriptHandlerJsonResult.encode(reply), jsonEncode(value));
    }
    const ready = JavaScriptHandlerJsonResult('{"success":true,"data":[1]}');
    expect(
      PluginBridgeHandler.encodeReply(
        ready,
        pluginId: 'p',
        request: request('plugin.storage.read'),
      ).json,
      ready.json,
    );
    expect(reports, isEmpty);
  });

  test('תשובה גדולה נרשמת פעם אחת לכל תוסף ושיטה, בלי תוכן', () {
    final big = {
      'success': true,
      'data': List.filled(PluginReplySizeLog.largeReplyChars ~/ 4, 1.5),
      'error': null,
    };
    for (var i = 0; i < 3; i++) {
      PluginBridgeHandler.encodeReply(
        big,
        pluginId: 'demo.plugin',
        request: request('database.query'),
      );
    }
    PluginBridgeHandler.encodeReply(
      big,
      pluginId: 'demo.plugin',
      request: request('reader.getFixedPageLayout'),
    );
    PluginBridgeHandler.encodeReply(
      big,
      pluginId: 'other.plugin',
      request: request('database.query'),
    );
    // שם שיטה שאינו בקטלוג אינו נרשם כמות שהוא.
    PluginBridgeHandler.encodeReply(
      big,
      pluginId: 'other.plugin',
      request: request('טקסט חופשי'),
    );

    expect(reports, hasLength(4));
    expect(reports.first['Plugin'], 'demo.plugin');
    expect(reports.first['Method'], 'database.query');
    expect(
      int.parse(reports.first['ReplyChars']!),
      jsonEncode(big).length,
    );
    expect(reports.first['EncodeMs'], isNotNull);
    expect(reports[1]['Method'], 'reader.getFixedPageLayout');
    expect(reports[2]['Plugin'], 'other.plugin');
    expect(reports[3]['Method'], 'unknown');
    for (final r in reports) {
      expect(r.values.join(' '), isNot(contains('פרטי')));
    }
  });

  test('תשובה רגילה אינה נרשמת', () {
    PluginBridgeHandler.encodeReply(
      {
        'success': true,
        'data': 'x' * 1000,
        'error': null,
      },
      pluginId: 'demo.plugin',
      request: request('library.getBookContent'),
    );
    expect(reports, isEmpty);
  });

  // QA: ערך שאי אפשר לקודד נכשל באותה שגיאה שהחבילה הייתה זורקת (שתיהן בתוך
  // ה-try של flutter_inappwebview, שדוחה את ה-Promise בדף).
  test('QA: ערך שאינו JSON נכשל כמו קודם, ובקשה בלי שיטה נרשמת כ-unknown', () {
    expect(
      () => PluginBridgeHandler.encodeReply(
        {'data': Object()},
        pluginId: 'p',
        request: request('database.query'),
      ),
      throwsA(isA<JsonUnsupportedObjectError>()),
    );
    final big = 'x' * PluginReplySizeLog.largeReplyChars;
    for (final req in <Object?>[null, 'not a map', <String, Object?>{}]) {
      PluginReplySizeLog.resetForTesting();
      PluginReplySizeLog.reportForTesting = reports.add;
      PluginBridgeHandler.encodeReply(big, pluginId: 'p', request: req);
    }
    expect(reports.map((r) => r['Method']), ['unknown', 'unknown', 'unknown']);
  });

  test('QA: לכל היותר 20 רשומות בהפעלה, גם מתוספים רבים', () {
    final big = 'x' * PluginReplySizeLog.largeReplyChars;
    for (var i = 0; i < 30; i++) {
      PluginBridgeHandler.encodeReply(
        big,
        pluginId: 'plugin.$i',
        request: request('database.query'),
      );
    }
    expect(reports, hasLength(20));
  });
}
