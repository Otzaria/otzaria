/// The per-file hashes of an installed tree as published (and signed through SHA256SUMS) in
/// `otzaria-app-files-<platform>-<arch>.json`. Used to check a tree that was extracted from a
/// full package against SIGNED data before it is swapped in, so the swap plan can never be
/// built from whatever happens to be on disk. Pure Dart.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'differential/managed_paths.dart';
import 'signature/release_data.dart';

/// `path -> sha256` of the managed files of a signed app-file manifest.
Map<String, String> parseSignedAppFileHashes(Uint8List bytes) {
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(bytes));
  } on Object catch (e) {
    throw ReleaseVerificationException(
      ReleaseVerificationFailure.malformed,
      'unreadable app file manifest: $e',
    );
  }
  final files = decoded is Map ? decoded['files'] : null;
  if (files is! List || files.isEmpty) {
    throw ReleaseVerificationException(
      ReleaseVerificationFailure.malformed,
      'the app file manifest lists no files',
    );
  }
  final result = <String, String>{};
  for (final file in files) {
    final path = file is Map ? file['path'] : null;
    final sha = file is Map ? file['sha256'] : null;
    if (path is! String ||
        managedApplicationPathError(path) != null ||
        sha is! String ||
        !isSha256Hex(sha) ||
        result.containsKey(path)) {
      throw ReleaseVerificationException(
        ReleaseVerificationFailure.malformed,
        'invalid or duplicate entry in the app file manifest',
      );
    }
    result[path] = sha;
  }
  return result;
}

/// Throws unless every file of [staged] (`path -> sha256`, user data already excluded) is
/// listed in [signed] with the same digest. Files that are signed but absent from the staged
/// tree are fine (a partial package); extra or different files are not.
void requireStagedTreeMatchesSignedFiles(
  Map<String, String> staged,
  Map<String, String> signed,
) {
  for (final entry in staged.entries) {
    final expected = signed[entry.key];
    if (expected == null) {
      throw ReleaseVerificationException(
        ReleaseVerificationFailure.mismatch,
        '${entry.key} is not in the signed list of application files',
      );
    }
    if (expected != entry.value) {
      throw ReleaseVerificationException(
        ReleaseVerificationFailure.mismatch,
        '${entry.key} differs from the signed list of application files',
      );
    }
  }
}
