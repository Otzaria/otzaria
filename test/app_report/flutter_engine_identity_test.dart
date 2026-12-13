import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app_report/services/flutter_engine_identity.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;
  late String dll;
  late String digest;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('engine_identity_');
    dll = p.join(dir.path, 'flutter_windows.dll');
    File(dll).writeAsStringSync('engine bytes');
    digest = sha256.convert(utf8.encode('engine bytes')).toString();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<Map<String, dynamic>> describe(String pinned, String mode) =>
      FlutterEngineIdentity.describe(
        dll,
        pinnedSha256: pinned,
        buildMode: mode,
      );

  test('release with the pinned hash is patched', () async {
    final identity = await describe(digest.toUpperCase(), 'release');
    expect(identity['verdict'], 'patched');
    expect(identity['sha256'], digest);
    expect(identity['bytes'], 12);
  });

  test('release with another hash is not patched', () async {
    final identity = await describe('0' * 64, 'release');
    expect(identity['verdict'], 'notPatched');
    expect(identity['pinnedSha256'], '0' * 64);
  });

  test('local release build without a pinned hash is unverified', () async {
    final identity = await describe('', 'release');
    expect(identity['verdict'], 'unverified');
    expect(identity.containsKey('pinnedSha256'), isFalse);
  });

  test('debug and profile use the official engine by design', () async {
    for (final mode in ['debug', 'profile']) {
      expect((await describe('0' * 64, mode))['verdict'], 'officialByDesign');
    }
  });

  test('a missing engine DLL is reported, not thrown', () async {
    File(dll).deleteSync();
    final identity = await describe('', 'release');
    expect(identity['error'], contains('not found'));
  });
}
