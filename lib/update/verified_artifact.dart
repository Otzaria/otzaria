/// Trust-boundary helpers of the in-app updater: a verified download must not be swappable
/// between "it was verified" and "it is executed / extracted / installed" (TOCTOU).
///
/// 1. [createPrivateDirectory] makes the directory the download lives in owner-only (mkdtemp
///    on POSIX gives mode 0700 and an unpredictable name, so another user cannot pre-create
///    or pre-fill it; on Windows the DACL is cut down to the user, SYSTEM and Administrators
///    and read back, see private_directory_check.dart).
/// 2. [VerifiedArtifact] remembers the SHA-256 and size that the signed list vouched for and
///    re-hashes the file at the last moment before it is used ([assertUnchanged] /
///    [runVerified]): a file modified in between is refused.
///
/// No Flutter imports, so it is unit-testable on every platform.
library;

import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart' as crypto;
import 'package:meta/meta.dart';
import 'package:otzaria/utils/file/native_sha256.dart';

import 'private_directory_check.dart';
import 'signature/release_data.dart';

/// Creates a fresh directory under [parent] that only the current user can enter. The name
/// is unpredictable. Throws when the permissions cannot be guaranteed.
///
/// [acl] and [owner] are test seams for the Windows DACL and the POSIX owner; [isWindows]
/// selects the branch so both can be tested on any host.
Future<Directory> createPrivateDirectory(
  Directory parent, {
  String prefix = 'otzaria_update_',
  @visibleForTesting bool? isWindows,
  @visibleForTesting WindowsAclSource acl = const IcaclsAclSource(),
  @visibleForTesting PosixOwnerSource owner = const StatOwnerSource(),
}) async {
  await parent.create(recursive: true);
  final dir = await parent.createTemp(prefix);
  if (isWindows ?? Platform.isWindows) {
    if (!await makeWindowsDirectoryPrivate(dir, acl: acl)) {
      await dir.delete(recursive: true);
      throw FileSystemException(
        'could not restrict the update directory to the current user',
        dir.path,
      );
    }
    return dir;
  }
  // createTemp is mkdtemp (0700); chmod anyway so a umask or an unusual libc cannot widen it.
  final result = await Process.run('chmod', ['700', dir.path]);
  final mode = (await dir.stat()).mode & 0x1ff;
  if (result.exitCode != 0 ||
      mode & 0x3f != 0 ||
      !await isOwnedByCurrentUser(dir, owner: owner)) {
    await dir.delete(recursive: true);
    throw FileSystemException(
      'could not make the update directory private (mode ${mode.toRadixString(8)})',
      dir.path,
    );
  }
  return dir;
}

/// Whether [dir] is closed to everybody but its owner: on Windows only the current user,
/// SYSTEM and Administrators may write (a real DACL check); on POSIX the mode is 0700-like,
/// the directory is not a link, the current user owns it and can write in it. Fails closed
/// when the ACL or the owner cannot be read.
Future<bool> isPrivateDirectory(
  Directory dir, {
  @visibleForTesting bool? isWindows,
  @visibleForTesting WindowsAclSource acl = const IcaclsAclSource(),
  @visibleForTesting PosixOwnerSource owner = const StatOwnerSource(),
}) async {
  if (isWindows ?? Platform.isWindows) {
    if (await FileSystemEntity.isLink(dir.path) || !await dir.exists()) {
      return false;
    }
    return isWindowsDirectoryPrivate(dir, acl: acl);
  }
  final stat = await dir.stat();
  if (stat.type != FileSystemEntityType.directory ||
      (stat.mode & 0x3f) != 0 ||
      await FileSystemEntity.isLink(dir.path)) {
    return false;
  }
  // A 0700 directory that another user created passes the mode check (and, as root, even a
  // write): only the owner check proves it is ours.
  if (!await isOwnedByCurrentUser(dir, owner: owner)) return false;
  try {
    final probe = File('${dir.path}/.otzaria_write_probe');
    await probe.writeAsBytes(const [0]);
    await probe.delete();
  } on FileSystemException {
    return false;
  }
  return true;
}

/// A file whose bytes were vouched for by the signed release lists.
class VerifiedArtifact {
  VerifiedArtifact(this.file, this.identity);

  final File file;
  final VerifiedFile identity;

  String get sha256 => identity.sha256;

  /// Re-hashes the file; throws [ReleaseVerificationException] (mismatch) if it is not
  /// byte-identical to what was verified.
  Future<void> assertUnchanged() async {
    final FileStat stat;
    try {
      stat = await file.stat();
    } on FileSystemException {
      throw _changed('${identity.name} is gone');
    }
    if (stat.type != FileSystemEntityType.file) {
      throw _changed('${identity.name} is no longer a regular file');
    }
    if (stat.size != identity.size) {
      throw _changed(
        '${identity.name} has ${stat.size} bytes, verified ${identity.size}',
      );
    }
    final path = file.path;
    final digest = await Isolate.run(() => sha256OfFileFast(path));
    if (digest != identity.sha256) {
      throw _changed('${identity.name} was modified after it was verified');
    }
  }

  /// Runs [action] on the file right after re-verifying it. [beforeUse] is a test seam that
  /// runs between the re-verification and nothing else: it can only help a test that wants
  /// to prove that a change BEFORE the check is caught.
  Future<T> runVerified<T>(
    Future<T> Function(File file) action, {
    @visibleForTesting Future<void> Function(File file)? beforeCheck,
  }) async {
    if (beforeCheck != null) await beforeCheck(file);
    await assertUnchanged();
    return action(file);
  }

  ReleaseVerificationException _changed(String detail) =>
      ReleaseVerificationException(ReleaseVerificationFailure.mismatch, detail);
}

/// SHA-256 of a file (streamed).
Future<String> sha256Hex(File file) async =>
    (await crypto.sha256.bind(file.openRead()).first).toString();
