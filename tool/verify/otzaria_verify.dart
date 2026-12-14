/// Standalone release verifier for the Otzaria download assistants.
///
/// The assistants (Windows Inno Setup, Linux C, macOS Swift) download `SHA256SUMS`,
/// `SHA256SUMS.asc`, the public key block and the manifests, then run this program, which
/// reuses the very same pure-Dart code as the in-app updater (`lib/update/signature`). It
/// needs no gpg or GitHub CLI; network discovery is explicit.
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
///     otzaria_verify library-metadata
///         --fingerprint <40 hex>   (repeat; or env OTZARIA_PINNED_FINGERPRINTS)
///         --discover | --document otzaria-library-metadata.json [--document-sig <f>] --document-key <key block>
///         --sums SHA256SUMS [--sums-sig <f>] --sums-key <key block> --manifest otzaria-release-manifest.json
///         --app-tag <release tag> --library-tag <library tag> [--state <file>] [--offline] [--minimum-sequence <n>]
///         [--ledger-tag <scoped issuance tag>] [--output-manifest <new file>]
///
/// Checks the signed library metadata document of the ledger against the PERMANENT release it is bound to.
/// Exit 0 accepted (read `freshness` and `allowAutomaticUpdate`), 20 rejected, 21 ignored (expired while
/// online); on failure an opted-in assistant omits optional remote semantic components.
/// `--state` keeps the highest sequence per application/library pair; rewritten only on accept.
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

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import '../../lib/update/library_metadata_store.dart';
import '../../lib/update/signature/library_metadata.dart';
import '../../lib/update/signature/library_metadata_discovery.dart';
import '../../lib/update/signature/openpgp.dart' show OpenPgpException;
import '../../lib/update/signature/release_data.dart';
import '../../lib/update/signature/trusted_release_keys.dart';
import 'library_metadata_manifest.dart';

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
  LibraryMetadataRequest? libraryMetadataRequest,
}) async {
  int finish(Map<String, Object?> json, int code) {
    out.writeln(jsonEncode(json));
    return code;
  }

  if (args.isNotEmpty && args.first == 'library-metadata') {
    return _runLibraryMetadata(
      args.sublist(1),
      out: out,
      err: err,
      environment: environment ?? Platform.environment,
      revokedSubkeys: revokedSubkeys,
      minimumKeyUpdateSeconds: minimumKeyUpdateSeconds,
      request: libraryMetadataRequest,
    );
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

const int exitLibraryMetadataRejected = 20;
const int exitLibraryMetadataExpired = 21;

Future<int> _runLibraryMetadata(
  List<String> args, {
  required StringSink out,
  required StringSink err,
  required Map<String, String> environment,
  required Iterable<String> revokedSubkeys,
  required int minimumKeyUpdateSeconds,
  LibraryMetadataRequest? request,
}) async {
  int finish(Map<String, Object?> json, int code) {
    out.writeln(jsonEncode(json));
    return code;
  }

  if (args.length == 1 && args.single == '--help') {
    out.writeln(
      r'''usage: otzaria_verify library-metadata
  --fingerprint HEX (repeatable; alternatively OTZARIA_PINNED_FINGERPRINTS)
  --discover | --document FILE [--document-sig FILE.asc] --document-key FILE
  --sums FILE [--sums-sig FILE.asc] --sums-key FILE
  --manifest otzaria-release-manifest.json --app-tag TAG --library-tag TAG
  [--state FILE] [--minimum-sequence N] [--ledger-tag SCOPED_TAG]
  [--output-manifest NEW_FILE] [--offline] [--now UTC_TIMESTAMP]

--discover opts into bounded online discovery for the explicit application/library
pair. All three files come from one immutable meta-<app SHA256>-<library SHA256>-N
tag; the highest published issuance is verified without falling back to older data.
The total network deadline is 60 seconds, with bounded responses and requests.
Without --discover only the supplied local files are read.
Signature pins, the permanent release binding and the compiled sequence floor apply.
--minimum-sequence may raise the compiled floor, never lower it.
--state is persistent client state outside the download folder; share this path
between callers, including portable installations:
Windows: %APPDATA%/otzaria/library_metadata_state.json
macOS: $HOME/Library/Application Support/otzaria/library_metadata_state.json
Linux: $XDG_DATA_HOME/otzaria/library_metadata_state.json, or
       $HOME/.local/share/otzaria/library_metadata_state.json.
Verification and persistence use the same cross-process lock. State is per pair;
legacy application-only state is preserved as a migration floor.
Without --state the result is authenticity only: allowAutomaticUpdate is false.
--offline never permits automatic selection, including for an unexpired document.

--discover requires online mode, --state and a positive sequence floor.
--output-manifest opts into download selection. It also requires --discover or an
explicit --ledger-tag. It writes a new manifest only after
verification and durable state storage; only compatible semantic components change.
The library tag must match the packaged database. Keep the original manifest for
subsequent verification of application binaries. On failure, omit optional semantic
components; continue only with the verified fixed application/database components.
No output file is written on rejection. Exit 0 = accepted, 20 = rejected,
21 = expired online, 2 = usage, 3 = input/output failure.

Windows assistant builds opt in with /DLedgerMetadata=1 and a positive
/DLedgerMinimumSequence=N. Prepare N using
python tool/release/set_library_metadata_floor.py --help.
The ledger must already exist and publish signed immutable issuances. These options
do not create a repository, enable a workflow, or change production settings.''',
    );
    return exitOk;
  }

  final pins = <String>[];
  final fromEnv = environment['OTZARIA_PINNED_FINGERPRINTS'];
  if (fromEnv != null) {
    pins.addAll(fromEnv.split(RegExp(r'[\s,;]+')).where((s) => s.isNotEmpty));
  }
  final values = <String, String>{};
  var offline = false;
  var discover = false;
  const valued = {
    '--document',
    '--document-sig',
    '--document-key',
    '--sums',
    '--sums-sig',
    '--sums-key',
    '--manifest',
    '--app-tag',
    '--library-tag',
    '--state',
    '--minimum-sequence',
    '--ledger-tag',
    '--output-manifest',
    '--now',
  };
  try {
    for (var i = 0; i < args.length; i++) {
      final a = args[i];
      if (a == '--offline') {
        offline = true;
      } else if (a == '--discover') {
        discover = true;
      } else if (a == '--fingerprint' || valued.contains(a)) {
        if (i + 1 >= args.length) throw _Usage('$a needs a value');
        if (a == '--fingerprint') {
          pins.add(args[++i]);
        } else {
          values[a] = args[++i];
        }
      } else {
        throw _Usage('unknown option $a');
      }
    }
    for (final name in const [
      '--sums',
      '--sums-key',
      '--manifest',
      '--app-tag',
      '--library-tag',
    ]) {
      if (values[name] == null) throw _Usage('$name is required');
    }
    if (discover) {
      if (offline ||
          const [
            '--document',
            '--document-sig',
            '--document-key',
            '--ledger-tag',
          ].any(values.containsKey)) {
        throw _Usage(
          '--discover cannot be combined with local document options or --offline',
        );
      }
    } else {
      for (final name in const ['--document', '--document-key']) {
        if (values[name] == null) {
          throw _Usage('$name is required without --discover');
        }
      }
    }
  } on _Usage catch (e) {
    err.writeln(e.message);
    return finish({
      'ok': false,
      'code': 'usage',
      'detail': e.message,
    }, exitUsage);
  }
  final appTag = values['--app-tag']!;
  final libraryTag = values['--library-tag']!;
  final statePath = values['--state'];
  try {
    final requestedFloor = values['--minimum-sequence'] == null
        ? kMinimumLibraryMetadataSequence
        : int.tryParse(values['--minimum-sequence']!);
    if (requestedFloor == null ||
        requestedFloor < 0 ||
        requestedFloor > kMaxLibraryMetadataSequence) {
      throw _Usage('--minimum-sequence must be a non-negative safe integer');
    }
    final minimumSequence = requestedFloor < kMinimumLibraryMetadataSequence
        ? kMinimumLibraryMetadataSequence
        : requestedFloor;
    libraryMetadataScopeKey(appTag, libraryTag);
    if (discover && (statePath == null || minimumSequence == 0)) {
      throw _Usage('--discover requires --state and a positive sequence floor');
    }
    final outputPath = values['--output-manifest'];
    if (outputPath != null) {
      if (offline ||
          statePath == null ||
          minimumSequence == 0 ||
          (!discover && values['--ledger-tag'] == null)) {
        throw _Usage(
          '--output-manifest requires online mode, --state, --discover or --ledger-tag and a positive sequence floor',
        );
      }
      final output = File(outputPath).absolute.uri.normalizePath();
      if (await File(outputPath).exists() ||
          values.entries.any(
            (entry) =>
                entry.key != '--output-manifest' &&
                entry.key != '--app-tag' &&
                entry.key != '--library-tag' &&
                entry.key != '--ledger-tag' &&
                entry.key != '--now' &&
                entry.key != '--minimum-sequence' &&
                File(entry.value).absolute.uri.normalizePath() == output,
          )) {
        throw _Usage('--output-manifest must name a new, separate file');
      }
    }
    final now = values['--now'] == null
        ? DateTime.now().toUtc()
        : DateTime.parse(values['--now']!).toUtc();
    final sumsPath = values['--sums']!;
    final sums = _read(sumsPath, kMaxSignedListBytes);
    final sumsSignature = _read(
      values['--sums-sig'] ?? '$sumsPath.asc',
      kMaxSignatureBytes,
    );
    final sumsKey = _read(values['--sums-key']!, kMaxKeyBlockBytes);
    final manifest = _read(values['--manifest']!, kMaxSignedListBytes);
    final LibraryMetadataBundle bundle;
    if (discover) {
      final found = await fetchLibraryMetadataBundle(
        appTag: appTag,
        libraryTag: libraryTag,
        request: request,
      );
      if (found == null) {
        throw const LibraryMetadataDiscoveryException(
          'no published issuance for this scope',
        );
      }
      bundle = found;
    } else {
      final documentPath = values['--document']!;
      bundle = LibraryMetadataBundle(
        document: _read(documentPath, kMaxLibraryMetadataBytes),
        signature: _read(
          values['--document-sig'] ?? '$documentPath.asc',
          kMaxSignatureBytes,
        ),
        key: _read(values['--document-key']!, kMaxKeyBlockBytes),
        releaseTag: values['--ledger-tag'],
      );
    }
    Uint8List? selectedManifest;
    LibraryMetadataVerdict verify(LibraryMetadataState? state) {
      final verdict = verifyLibraryMetadata(
        document: bundle.document,
        documentSignature: bundle.signature,
        documentKey: bundle.key,
        sums: sums,
        sumsSignature: sumsSignature,
        sumsKey: sumsKey,
        manifest: manifest,
        appTag: appTag,
        libraryTag: libraryTag,
        pinnedFingerprints: pins,
        now: now,
        state: state,
        offline: offline,
        minimumSequence: minimumSequence,
        ledgerTag: bundle.releaseTag,
        revokedSubkeys: revokedSubkeys,
        minimumKeyUpdate: minimumKeyUpdateSeconds <= 0
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                minimumKeyUpdateSeconds * 1000,
                isUtc: true,
              ),
      );
      if (outputPath != null && !verdict.expired) {
        selectedManifest = libraryMetadataManifest(manifest, verdict);
      }
      return verdict;
    }

    final verdict = statePath == null
        ? verify(null)
        : await LibraryMetadataStateStore(File(statePath))
              .accept(appTag, verify, libraryTag: libraryTag);
    if (verdict.expired) {
      return finish({
        'ok': true,
        'result': 'ignored',
        'code': 'expired',
      }, exitLibraryMetadataExpired);
    }
    if (outputPath != null && selectedManifest != null) {
      final output = File(outputPath);
      await output.parent.create(recursive: true);
      final temporaryDir = await output.parent.createTemp(
        '.library-selection-',
      );
      try {
        final temporary = File('${temporaryDir.path}/manifest.json');
        await temporary.writeAsBytes(selectedManifest!, flush: true);
        await temporary.rename(output.path);
      } finally {
        await temporaryDir.delete(recursive: true);
      }
    }
    final document = verdict.document!;
    return finish({
      'ok': true,
      'result': 'accepted',
      'kind': verdict.kind!.name,
      'freshness': verdict.freshness!.code,
      'allowAutomaticUpdate':
          statePath != null &&
          minimumSequence > 0 &&
          verdict.allowAutomaticUpdate,
      'warning': verdict.warning,
      'sequence': document.sequence,
      'libraryReleaseTag': document.libraryReleaseTag,
      'components': document.components.length,
    }, exitOk);
  } on _Usage catch (e) {
    err.writeln(e.message);
    return finish({
      'ok': false,
      'code': 'usage',
      'detail': e.message,
    }, exitUsage);
  } on LibraryMetadataException catch (e) {
    err.writeln('library metadata rejected (${e.code}): ${e.detail}');
    return finish({
      'ok': false,
      'result': 'rejected',
      'code': e.code,
      'detail': e.detail,
    }, exitLibraryMetadataRejected);
  } on ReleaseVerificationException catch (e) {
    return finish({
      'ok': false,
      'result': 'rejected',
      'code': 'malformed',
      'detail': e.detail,
    }, exitLibraryMetadataRejected);
  } on FormatException catch (e) {
    return finish({
      'ok': false,
      'code': 'usage',
      'detail': e.message,
    }, exitUsage);
  } on ArgumentError catch (e) {
    return finish({'ok': false, 'code': 'usage', 'detail': '$e'}, exitUsage);
  } on LibraryMetadataDiscoveryException catch (e) {
    return finish({
      'ok': false,
      'code': 'network',
      'detail': e.detail,
    }, exitUnreadable);
  } on TimeoutException {
    return finish({
      'ok': false,
      'code': 'network',
      'detail': 'metadata network deadline exceeded',
    }, exitUnreadable);
  } on SocketException {
    return finish({
      'ok': false,
      'code': 'network',
      'detail': 'metadata network request failed',
    }, exitUnreadable);
  } on HttpException {
    return finish({
      'ok': false,
      'code': 'network',
      'detail': 'metadata HTTP request failed',
    }, exitUnreadable);
  } on StateError catch (e) {
    return finish({
      'ok': false,
      'code': 'invalid-state',
      'detail': '$e',
    }, exitUnreadable);
  } on FileSystemException catch (e) {
    final detail = '${e.message}: ${e.path}';
    err.writeln(detail);
    return finish({
      'ok': false,
      'code': 'unreadable',
      'detail': detail,
    }, exitUnreadable);
  } on IOException {
    return finish({
      'ok': false,
      'code': 'network',
      'detail': 'metadata network connection failed',
    }, exitUnreadable);
  }
}

Future<void> main(List<String> args) async {
  exitCode = await run(args, out: stdout, err: stderr);
}
