/// Standalone, offline release verifier for the Otzaria download assistants.
///
/// The assistants (Windows Inno Setup, Linux C, macOS Swift) download `SHA256SUMS`,
/// `SHA256SUMS.asc`, the public key block and the manifests, then run this program, which
/// reuses the very same pure-Dart code as the in-app updater (`lib/update/signature`). It
/// needs no gpg, no GitHub CLI and no network.
///
///     dart compile exe tool/verify/otzaria_verify.dart -o otzaria_verify
///
/// Usage:
///
///     otzaria_verify verify
///         --fingerprint <40 hex>   (repeat; or env OTZARIA_PINNED_FINGERPRINTS, space separated)
///         --sums SHA256SUMS --sums-sig SHA256SUMS.asc --key otzaria-release-signing-key.asc
///         [--manifest otzaria-release-assets.json --manifest-sig otzaria-release-assets.json.asc]
///         [--legacy-manifest otzaria-release-manifest.json]
///         [--tag <release tag>] [--repository Otzaria/otzaria] [--installed-version <v>]
///         [--platform <p>]... [--architecture <a>]...
///         [--file <path>]... [--list <file with one path per line>] [<path>...]
///
/// Every `--file` is looked up BY ITS BASE NAME in the verified SHA256SUMS (and in the signed
/// manifest when one is given) and must match in SHA-256 and, with a manifest, in size.
///
/// Output: exactly one JSON object on stdout; diagnostics on stderr never contain secrets.
/// Exit codes: 0 verified; 2 usage; 3 an input file cannot be read; 10 unsigned (a signature
/// or signed file is missing); 11 bad signature; 12 untrusted key (also: no pinned
/// fingerprint); 13 mismatch (digest, size, listing, platform/architecture); 14 wrong release
/// or product; 15 malformed list; 16 rollback (release not newer than --installed-version).
library;

// The relative imports below are deliberate: `package:otzaria/...` would make the compiler resolve the
// whole Flutter application, but this program is compiled with plain `dart compile exe` and may only reuse the
// pure-Dart signature code (no Flutter, no dart:ui).
// ignore_for_file: avoid_relative_lib_imports

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import '../../lib/update/signature/openpgp.dart' show OpenPgpException;
import '../../lib/update/signature/release_data.dart';
import '../../lib/update/signature/trusted_release_keys.dart';

const int exitOk = 0;
const int exitUsage = 2;
const int exitUnreadable = 3;

int exitCodeFor(ReleaseVerificationFailure code) => switch (code) {
  ReleaseVerificationFailure.unsigned => 10,
  ReleaseVerificationFailure.badSignature => 11,
  ReleaseVerificationFailure.untrustedKey => 12,
  ReleaseVerificationFailure.mismatch => 13,
  ReleaseVerificationFailure.wrongRelease => 14,
  ReleaseVerificationFailure.malformed => 15,
  ReleaseVerificationFailure.rollback => 16,
  ReleaseVerificationFailure.network => 3,
};

class _Usage implements Exception {
  _Usage(this.message);
  final String message;
}

class _Options {
  final pins = <String>[];
  final platforms = <String>[];
  final architectures = <String>[];
  final files = <String>[];
  String? sums, sumsSig, key, manifest, manifestSig, legacy, tag, installed;
  String? list, now;
  String repository = kReleaseRepository;
}

_Options _parse(List<String> args, Map<String, String> environment) {
  final o = _Options();
  final fromEnv = environment['OTZARIA_PINNED_FINGERPRINTS'];
  if (fromEnv != null) {
    o.pins.addAll(fromEnv.split(RegExp(r'[\s,;]+')).where((s) => s.isNotEmpty));
  }
  var i = 0;
  String value(String flag) {
    if (i + 1 >= args.length) throw _Usage('$flag needs a value');
    return args[++i];
  }

  for (; i < args.length; i++) {
    final a = args[i];
    switch (a) {
      case '--fingerprint':
        o.pins.add(value(a));
      case '--sums':
        o.sums = value(a);
      case '--sums-sig':
        o.sumsSig = value(a);
      case '--key':
        o.key = value(a);
      case '--manifest':
        o.manifest = value(a);
      case '--manifest-sig':
        o.manifestSig = value(a);
      case '--legacy-manifest':
        o.legacy = value(a);
      case '--tag':
        o.tag = value(a);
      case '--repository':
        o.repository = value(a);
      case '--installed-version':
        o.installed = value(a);
      case '--platform':
        o.platforms.add(value(a));
      case '--architecture':
        o.architectures.add(value(a));
      case '--file':
        o.files.add(value(a));
      case '--list':
        o.list = value(a);
      case '--now':
        o.now = value(a);
      default:
        if (a.startsWith('--')) throw _Usage('unknown option $a');
        o.files.add(a);
    }
  }
  return o;
}

Uint8List _read(String path, int maxBytes) {
  final file = File(path);
  if (!file.existsSync()) throw FileSystemException('not found', path);
  final length = file.lengthSync();
  if (length > maxBytes) {
    throw ReleaseVerificationException(
      ReleaseVerificationFailure.malformed,
      '$path is larger than $maxBytes bytes',
    );
  }
  return file.readAsBytesSync();
}

/// SHA-256 of a file, streamed. (The in-app verifier has its own Flutter-side variant that hashes
/// in a background isolate; this tool has no Flutter, so it uses `package:crypto` directly.)
Future<String> sha256OfFile(File file) async =>
    (await crypto.sha256.bind(file.openRead()).first).toString();

String _baseName(String path) {
  final parts = path.split(RegExp(r'[\\/]'));
  return parts.last;
}

Future<int> run(
  List<String> args, {
  required StringSink out,
  required StringSink err,
  Map<String, String>? environment,
  Iterable<String> revokedSubkeys = kRevokedReleaseSigningSubkeys,
  int minimumKeyUpdateSeconds = kMinimumReleaseKeyBundleUpdatedSeconds,
}) async {
  int finish(Map<String, Object?> json, int code) {
    out.writeln(jsonEncode(json));
    return code;
  }

  if (args.isEmpty || args.first != 'verify') {
    err.writeln(
      'usage: otzaria_verify verify --fingerprint <fpr> --sums <f> ...',
    );
    return finish({
      'ok': false,
      'code': 'usage',
      'detail': 'expected the verify command',
    }, exitUsage);
  }
  final _Options o;
  try {
    o = _parse(args.sublist(1), environment ?? Platform.environment);
    if (o.sums == null || o.sumsSig == null || o.key == null) {
      throw _Usage('--sums, --sums-sig and --key are required');
    }
    if ((o.manifest == null) != (o.manifestSig == null)) {
      throw _Usage('--manifest and --manifest-sig go together');
    }
    if (o.list != null) {
      o.files.addAll(
        File(o.list!)
            .readAsLinesSync()
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty),
      );
    }
  } on _Usage catch (e) {
    err.writeln(e.message);
    return finish({
      'ok': false,
      'code': 'usage',
      'detail': e.message,
    }, exitUsage);
  } on FileSystemException catch (e) {
    err.writeln('cannot read ${e.path}');
    return finish({
      'ok': false,
      'code': 'unreadable',
      'detail': 'cannot read ${e.path}',
    }, exitUnreadable);
  }

  final DateTime now;
  try {
    now = o.now == null
        ? DateTime.now().toUtc()
        : DateTime.parse(o.now!).toUtc();
  } on FormatException {
    return finish({
      'ok': false,
      'code': 'usage',
      'detail': 'bad --now',
    }, exitUsage);
  }

  try {
    final minimumKeyUpdate = minimumKeyUpdateSeconds <= 0
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            minimumKeyUpdateSeconds * 1000,
            isUtc: true,
          );
    final sumsBytes = _read(o.sums!, kMaxSignedListBytes);
    final sumsSig = _read(o.sumsSig!, kMaxSignatureBytes);
    final keyBlock = _read(o.key!, kMaxKeyBlockBytes);
    final Map<String, String> sums;
    final String signer;
    SignedRelease? release;
    if (o.manifest != null) {
      release = verifySignedRelease(
        sums: sumsBytes,
        sumsSignature: sumsSig,
        keyBlock: keyBlock,
        manifest: _read(o.manifest!, kMaxSignedListBytes),
        manifestSignature: _read(o.manifestSig!, kMaxSignatureBytes),
        pinnedFingerprints: o.pins,
        now: now,
        expectedTag: o.tag,
        installedVersion: o.installed,
        expectedRepository: o.repository,
        revokedSubkeys: revokedSubkeys,
        minimumKeyUpdate: minimumKeyUpdate,
      );
      sums = release.sums;
      signer = release.signerFingerprint;
    } else {
      final verified = verifySignedSums(
        sums: sumsBytes,
        sumsSignature: sumsSig,
        keyBlock: keyBlock,
        pinnedFingerprints: o.pins,
        now: now,
        revokedSubkeys: revokedSubkeys,
        minimumKeyUpdate: minimumKeyUpdate,
      );
      sums = verified.sums;
      signer = verified.signer;
      if (o.installed != null || o.tag != null) {
        throw _Usage(
          '--tag and --installed-version need --manifest (the signed tag)',
        );
      }
    }

    final report = <String, Object?>{
      'ok': true,
      'signer': signer,
      'sumsEntries': sums.length,
      if (release != null) 'tag': release.releaseTag,
    };

    if (o.legacy != null) {
      final legacyBytes = _read(o.legacy!, kMaxSignedListBytes);
      final legacyName = _baseName(o.legacy!);
      final listed = sums[legacyName];
      if (listed == null) {
        throw ReleaseVerificationException(
          ReleaseVerificationFailure.mismatch,
          '$legacyName is not in the signed SHA256SUMS',
        );
      }
      final actual = await sha256OfFile(File(o.legacy!));
      if (actual != listed) {
        throw ReleaseVerificationException(
          ReleaseVerificationFailure.mismatch,
          '$legacyName has SHA-256 $actual, the signed list says $listed',
        );
      }
      final tag = release?.releaseTag ?? o.tag;
      if (tag == null) {
        throw _Usage('--legacy-manifest needs --tag (or --manifest)');
      }
      final legacy = crossCheckLegacyManifest(
        legacyBytes,
        sums,
        releaseTag: tag,
        repository: o.repository,
      );
      report['legacyManifest'] = {
        'checked': legacy.checked,
        'external': legacy.external.length,
      };
    }

    final verifiedFiles = <Map<String, Object?>>[];
    for (final path in o.files) {
      final name = _baseName(path);
      final VerifiedFile expected;
      if (release != null) {
        expected = release.expectedFile(
          name,
          platforms: o.platforms.isEmpty ? null : o.platforms,
          architectures: o.architectures.isEmpty ? null : o.architectures,
        );
      } else {
        final listed = sums[name];
        if (listed == null) {
          throw ReleaseVerificationException(
            ReleaseVerificationFailure.mismatch,
            '$name is not in the signed SHA256SUMS',
          );
        }
        expected = VerifiedFile(name: name, sha256: listed, size: -1);
      }
      final File file = File(path);
      if (!file.existsSync()) throw FileSystemException('not found', path);
      final actual = await sha256OfFile(file);
      if (actual != expected.sha256) {
        throw ReleaseVerificationException(
          ReleaseVerificationFailure.mismatch,
          '$name has SHA-256 $actual, the signed list says ${expected.sha256}',
        );
      }
      final length = await file.length();
      if (expected.size >= 0 && length != expected.size) {
        throw ReleaseVerificationException(
          ReleaseVerificationFailure.mismatch,
          '$name has $length bytes, the signed manifest says ${expected.size}',
        );
      }
      verifiedFiles.add({'name': name, 'sha256': actual, 'size': length});
    }
    report['files'] = verifiedFiles;
    return finish(report, exitOk);
  } on ReleaseVerificationException catch (e) {
    err.writeln('verification failed (${e.code.name}): ${e.detail}');
    return finish({
      'ok': false,
      'code': e.code.name,
      'detail': e.detail,
    }, exitCodeFor(e.code));
  } on _Usage catch (e) {
    err.writeln(e.message);
    return finish({
      'ok': false,
      'code': 'usage',
      'detail': e.message,
    }, exitUsage);
  } on FileSystemException catch (e) {
    err.writeln('cannot read ${e.path}');
    return finish({
      'ok': false,
      'code': 'unreadable',
      'detail': 'cannot read ${e.path}',
    }, exitUnreadable);
  } on OpenPgpException catch (e) {
    return finish({
      'ok': false,
      'code': 'untrustedKey',
      'detail': e.message,
    }, 12);
  }
}

Future<void> main(List<String> args) async {
  exitCode = await run(args, out: stdout, err: stderr);
}
