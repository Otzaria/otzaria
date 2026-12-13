import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/core/last_request_recorder.dart';

void main() {
  test('אין בקשה עדיין — אין מה לרשום', () {
    final recorder = LastRequestRecorder(
      MockClient((_) async => http.Response('', 200)),
    );
    expect(recorder.lastRequestForLog, isNull);
  });

  test('זוכר את הבקשה שנכשלה בלי אסימונים ופרטי משתמש', () async {
    final recorder = LastRequestRecorder(
      MockClient((request) async {
        if (request.url.host == 'api.github.com') return http.Response('', 200);
        throw const HandshakeException('boom');
      }),
    );

    await recorder.get(Uri.parse('https://api.github.com/repos/a/b'));
    await expectLater(
      recorder.get(
        Uri.parse(
          'https://user:pw@release-assets.example.com:8443/x/file.zst'
          '?sig=SECRET&exp=1#frag',
        ),
      ),
      throwsA(isA<HandshakeException>()),
    );

    expect(
      recorder.lastRequestForLog,
      'https://release-assets.example.com:8443/x/file.zst',
    );
  });

  test('forget מוחק את הבקשה הקודמת', () async {
    final recorder = LastRequestRecorder(
      MockClient((_) async => http.Response('', 200)),
    );
    await recorder.get(Uri.parse('https://api.github.com/repos/a/b'));
    recorder.forget();
    expect(recorder.lastRequestForLog, isNull);
  });
}
