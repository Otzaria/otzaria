// What the APPLICATION itself knows about the release key, independent of the key file that comes
// with a release (docs/security/update-verification.md, "ביטול והחלפת מפתחות"):
//   * a signing subkey on its revocation list never signs, even when the key file shows no
//     revocation (a stale copy from before the revocation);
//   * a key file older than the minimum the application knows is refused;
//   * a key file that holds several keys (migration, or an attacker's extra key) is read
//     through the pinned primary key only;
//   * the compiled-in lists stay equal to tool/signing/keys/keyring.json.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/update/signature/openpgp.dart';
import 'package:otzaria/update/signature/release_data.dart';
import 'package:otzaria/update/signature/trusted_release_keys.dart';

const _dir = 'test/update/signature/fixtures/release';
Uint8List _bytes(String name) => File('$_dir/$name').readAsBytesSync();
String _text(String name) => File('$_dir/$name').readAsStringSync();
String _fp(String name) => _text(name).trim();
const _tag = '1.0.0+5';
final _now = DateTime.utc(2026, 11, 30);

SignedRelease _verify({
  Uint8List? keyBlock,
  Iterable<String> revokedSubkeys = const [],
  DateTime? minimumKeyUpdate,
  List<String>? pins,
}) => verifySignedRelease(
  sums: _bytes('SHA256SUMS'),
  sumsSignature: _bytes('SHA256SUMS.asc'),
  keyBlock: keyBlock ?? _bytes('key.asc'),
  manifest: _bytes('otzaria-release-assets.json'),
  manifestSignature: _bytes('otzaria-release-assets.json.asc'),
  pinnedFingerprints: pins ?? [_fp('key.fingerprint')],
  now: _now,
  expectedTag: _tag,
  revokedSubkeys: revokedSubkeys,
  minimumKeyUpdate: minimumKeyUpdate,
);

void expectCode(void Function() run, ReleaseVerificationFailure code) {
  try {
    run();
  } on ReleaseVerificationException catch (e) {
    expect(e.code, code, reason: '$e');
    return;
  }
  fail('expected ${code.name} but nothing was thrown');
}

void main() {
  final signingSubkey = parsePublicKeyBlock(
    _text('key.asc'),
  ).subkeyFingerprints.single;

  test('baseline: the fixture release verifies', () {
    expect(_verify().releaseTag, _tag);
  });

  group('a signing subkey on the application revocation list', () {
    test('never signs, although the key file itself shows no revocation', () {
      expectCode(
        () => _verify(revokedSubkeys: [signingSubkey]),
        ReleaseVerificationFailure.badSignature,
      );
    });

    test(
      'the list is read as fingerprints (spaces and case do not matter)',
      () {
        final spaced = signingSubkey
            .toLowerCase()
            .replaceAllMapped(RegExp(r'.{4}'), (m) => '${m[0]} ')
            .trim();
        expectCode(
          () => _verify(revokedSubkeys: [spaced]),
          ReleaseVerificationFailure.badSignature,
        );
      },
    );

    test('an unrelated entry changes nothing', () {
      _verify(revokedSubkeys: ['0' * 40]);
    });
  });

  group('minimum age of the key file', () {
    test('a key file whose newest self-signature is older than the minimum is stale', () {
      expectCode(
        () => _verify(minimumKeyUpdate: DateTime.utc(2100)),
        ReleaseVerificationFailure.badSignature,
      );
    });

    test('a minimum in the past passes', () {
      _verify(minimumKeyUpdate: DateTime.utc(2020));
    });
  });

  group('a key file with several keys', () {
    test('an attacker key block next to the real one changes nothing', () {
      final both = Uint8List.fromList(
        utf8.encode('${_text('key.asc')}\n${_text('attacker-key.asc')}'),
      );
      expect(_verify(keyBlock: both).releaseTag, _tag);
    });

    test('the attacker key alone is not pinned', () {
      expectCode(
        () => _verify(keyBlock: _bytes('attacker-key.asc')),
        ReleaseVerificationFailure.untrustedKey,
      );
    });

    test('migration: pinning the old and the new key accepts either', () {
      final both = Uint8List.fromList(
        utf8.encode('${_text('attacker-key.asc')}\n${_text('key.asc')}'),
      );
      expect(
        _verify(
          keyBlock: both,
          pins: [_fp('attacker-key.fingerprint'), _fp('key.fingerprint')],
        ).releaseTag,
        _tag,
      );
    });
  });

  group('the lists compiled into the application', () {
    final keyring = jsonDecode(
      File('tool/signing/keys/keyring.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final released = <String>{
      for (final key in (keyring['keys'] as List).cast<Map<String, dynamic>>())
        if (key['purpose'] == 'release-manifest')
          for (final f in (key['revokedSubkeys'] as List? ?? const []))
            normalizeFingerprint(f as String),
    };

    test('kRevokedReleaseSigningSubkeys equals the revokedSubkeys of the release key', () {
      expect({
        for (final f in kRevokedReleaseSigningSubkeys) normalizeFingerprint(f),
      }, released);
    });

    test('entries are well-formed v4 fingerprints, without duplicates', () {
      final normalized = [
        for (final f in kRevokedReleaseSigningSubkeys) normalizeFingerprint(f),
      ];
      expect(normalized.toSet().length, normalized.length);
    });

    test('a pinned primary key is never also on the revoked list', () {
      final revoked = {
        for (final f in kRevokedReleaseSigningSubkeys) normalizeFingerprint(f),
      };
      for (final pin in kTrustedReleaseKeyFingerprints) {
        expect(revoked, isNot(contains(normalizeFingerprint(pin))));
      }
    });
  });
}
