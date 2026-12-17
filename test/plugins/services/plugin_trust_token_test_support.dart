import 'dart:convert';
import 'dart:typed_data';

import 'package:pinenacl/ed25519.dart' as ed;

/// זרע בדיקה קבוע; המפתח הציבורי שלו אינו המפתח המוצמד באפליקציה.
final ed.SigningKey _testKey = ed.SigningKey.fromSeed(
  Uint8List.fromList(List<int>.generate(32, (i) => i + 1)),
);

final String testTrustPublicKey = base64.encode(
  _testKey.verifyKey.asTypedList,
);

String _b64url(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

/// אסימון חתום על בתי [payload] כפי שהם, כמו שהאתר חותם.
String signTestTrustPayload(String payload, {ed.SigningKey? key}) {
  final bytes = Uint8List.fromList(utf8.encode(payload));
  final signature = (key ?? _testKey).sign(bytes).signature.asTypedList;
  return '${_b64url(bytes)}.${_b64url(signature)}';
}

String signTestTrustToken({
  required String uid,
  bool isVerified = false,
  bool aiTorahContent = false,
  required int iat,
  int v = 1,
  ed.SigningKey? key,
}) => signTestTrustPayload(
  jsonEncode({
    'v': v,
    'uid': uid,
    'isVerified': isVerified,
    'aiTorahContent': aiTorahContent,
    'iat': iat,
  }),
  key: key,
);
