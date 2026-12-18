import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:otzaria/plugins/bloc/plugin_updates_cubit.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/services/plugin_trust_store.dart';
import 'package:pinenacl/ed25519.dart' as ed;

/// זרע בדיקה קבוע; המפתח הציבורי שלו אינו המפתח המוצמד באפליקציה.
final ed.SigningKey _testKey = ed.SigningKey.fromSeed(
  Uint8List.fromList(List<int>.generate(32, (i) => i + 1)),
);

final String testTrustPublicKey = base64.encode(
  _testKey.verifyKey.asTypedList,
);

String _b64url(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

/// SHA-256 בדיוני וקבוע לבדיקות, לפי [seed].
String testSha(String seed) => sha256.convert(utf8.encode(seed)).toString();

/// אסימון חתום על בתי [payload] כפי שהם, כמו שהאתר חותם.
String signTestTrustPayload(String payload, {ed.SigningKey? key}) {
  final bytes = Uint8List.fromList(utf8.encode(payload));
  final signature = (key ?? _testKey).sign(bytes).signature.asTypedList;
  return '${_b64url(bytes)}.${_b64url(signature)}';
}

/// אסימון v2 בסדר המפתחות של האתר.
String signTestTrustToken({
  required String uid,
  String version = '1.0.0',
  required String sha256,
  bool isVerified = false,
  bool aiTorahContent = false,
  required int iat,
  int v = 2,
  ed.SigningKey? key,
}) => signTestTrustPayload(
  jsonEncode({
    'v': v,
    'uid': uid,
    'version': version,
    'sha256': sha256,
    'isVerified': isVerified,
    'aiTorahContent': aiTorahContent,
    'iat': iat,
  }),
  key: key,
);

/// אימות בלי isolate, כדי שיתאים ל-fake async של testWidgets.
Future<List<PluginTrustClaim?>> inlineTrustVerifier(
  List<(String, String)> tokens,
  String publicKey,
) async => PluginTrustStore.verifyInline(tokens, publicKey);

/// מאגר אמון שבו כל תוסף ב-[marks] מותקן בגרסה [version] מארכיון חתום.
Future<PluginTrustStore> trustStoreWithMarks(
  Map<String, PluginStoreTrust> marks, {
  String version = '1.0.0',
  String installRoot = '/plugins',
}) async {
  final store = PluginTrustStore(
    reader: () => null,
    writer: (_) async {},
    publicKey: testTrustPublicKey,
    verifier: inlineTrustVerifier,
  );
  for (final MapEntry(key: id, value: trust) in marks.entries) {
    final sha = testSha(id);
    await store.recordInstall(
      id,
      PluginArtifact(version: version, sha256: sha),
      installPath: '$installRoot/$id',
      sidecarToken: signTestTrustToken(
        uid: id,
        version: version,
        sha256: sha,
        isVerified: trust.isVerified,
        aiTorahContent: trust.aiTorahContent,
        iat: 1,
      ),
    );
  }
  return store;
}

/// קוביט שמסמן כל תוסף כמאומת, כדי שבדיקות של מכניקת המשגר יראו את התוספים
/// במסך "כלים" כמו לפני ההפרדה.
PluginUpdatesCubit allVerifiedUpdatesCubit() => _AllVerifiedUpdatesCubit();

class _AllVerifiedUpdatesCubit extends PluginUpdatesCubit {
  _AllVerifiedUpdatesCubit()
    : super(
        trustStore: PluginTrustStore(
          reader: () => null,
          writer: (_) async {},
          verifier: inlineTrustVerifier,
        ),
      ) {
    emit(const _AllVerifiedState());
  }
}

class _AllVerifiedState extends PluginUpdatesState {
  const _AllVerifiedState() : super(const {});

  @override
  PluginTrustMark trustMarkFor(InstalledPlugin plugin) =>
      PluginTrustMark.verified;
}
