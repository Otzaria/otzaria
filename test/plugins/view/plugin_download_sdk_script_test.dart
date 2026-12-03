import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_handler.dart';
import 'package:otzaria/plugins/view/plugin_sdk_scripts.dart';

void main() {
  test('אירוע הורדה שכבר נשלח מגיע רק למסמך שיזם את ההורדה', () async {
    try {
      if ((await Process.run('node', ['--version'])).exitCode != 0) {
        markTestSkipped('node אינו זמין');
        return;
      }
    } on ProcessException {
      markTestSkipped('node אינו זמין');
      return;
    }

    String boot(int page) => buildPluginBootScript(
      nonceJson: '"test"',
      payloadJson: '{}',
      downloadPage: page,
    );
    final dispatch = PluginBridgeHandler.eventDispatchScript(
      'network.downloadProgress',
      {'downloadId': 'book', 'state': 'completed'},
      downloadPage: 1,
    );
    final result = await Process.run('node', [
      '-e',
      '''
const assert = require('node:assert/strict');
let window;
let calls = [];
let events = [];
function reset() {
  window = new EventTarget();
  window.flutter_inappwebview = {
    callHandler: (_, request) => {
      calls.push(request);
      return Promise.resolve({ success: true });
    }
  };
  $pluginSdkStubScript
}
reset();
${boot(1)}
window.Otzaria.call('network.download', { downloadId: 'book' });
window.Otzaria.on('network.downloadProgress', event => events.push(event));
$dispatch
assert.deepEqual(events, [{ downloadId: 'book', state: 'completed' }]);

reset();
${boot(2)}
window.Otzaria.call('network.download', { downloadId: 'book' });
window.Otzaria.on('network.downloadProgress', event => events.push(event));
$dispatch
assert.equal(events.length, 1);
window.Otzaria.call('network.cancelDownload', { downloadId: 'book' });
assert.deepEqual(calls.map(request => request.downloadPage), [1, 2, 2]);
''',
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
  });
}
