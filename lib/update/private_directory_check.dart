/// Real "is this directory private to the current user" checks for the update download
/// directory: a DACL check on Windows (`icacls /save` gives locale-independent SDDL) and an
/// owner check on POSIX. Both read the system through small interfaces so unit tests can
/// feed any ACL or owner without touching the machine.
///
/// No Flutter imports, so it is unit-testable on every platform.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Windows: reads the DACL of a directory as SDDL, and the current user's SID.
abstract interface class WindowsAclSource {
  /// SDDL of [path] (e.g. `D:AI(A;OICIID;FA;;;SY)`), or `null` when it cannot be read.
  Future<String?> readSddl(String path);

  /// SID of the user running the process, or `null` when it cannot be determined.
  Future<String?> currentUserSid();

  /// Replaces the DACL of [path] with full control for [userSid], SYSTEM and Administrators
  /// only (no inheritance). Returns whether the command succeeded.
  Future<bool> restrictToOwner(String path, String userSid);
}

/// The real implementation, on top of `icacls` and `whoami`.
class IcaclsAclSource implements WindowsAclSource {
  const IcaclsAclSource();

  @override
  Future<String?> readSddl(String path) async {
    final scratch = await Directory.systemTemp.createTemp('otzaria_acl_');
    try {
      final out = File(p.join(scratch.path, 'acl.txt'));
      final result = await Process.run('icacls', [path, '/save', out.path]);
      if (result.exitCode != 0 || !await out.exists()) return null;
      final bytes = await out.readAsBytes();
      final text = _decodeUtf16le(bytes);
      for (final line in const LineSplitter().convert(text)) {
        if (line.startsWith('D:') || line.startsWith('O:')) return line;
      }
      return null;
    } on ProcessException {
      return null;
    } on FileSystemException {
      return null;
    } finally {
      try {
        await scratch.delete(recursive: true);
      } on FileSystemException {
        // A leftover scratch directory is not a reason to fail.
      }
    }
  }

  @override
  Future<String?> currentUserSid() async {
    try {
      final result = await Process.run('whoami', [
        '/user',
        '/fo',
        'csv',
        '/nh',
      ]);
      if (result.exitCode != 0) return null;
      final match = RegExp(r'"(S-1-[0-9-]+)"').firstMatch('${result.stdout}');
      return match?.group(1);
    } on ProcessException {
      return null;
    }
  }

  @override
  Future<bool> restrictToOwner(String path, String userSid) async {
    try {
      final result = await Process.run('icacls', [
        path,
        '/inheritance:r',
        '/grant:r',
        '*$userSid:(OI)(CI)F',
        '*S-1-5-18:(OI)(CI)F',
        '*S-1-5-32-544:(OI)(CI)F',
      ]);
      return result.exitCode == 0;
    } on ProcessException {
      return false;
    }
  }
}

String _decodeUtf16le(List<int> bytes) {
  var start = 0;
  if (bytes.length >= 2 && bytes[0] == 0xff && bytes[1] == 0xfe) start = 2;
  final units = <int>[
    for (var i = start; i + 1 < bytes.length; i += 2)
      bytes[i] | (bytes[i + 1] << 8),
  ];
  return String.fromCharCodes(units);
}

// Access-mask bits that let a principal change the directory or what is in it.
const int _writeBits =
    0x2 | // FILE_WRITE_DATA / add file
    0x4 | // FILE_APPEND_DATA / add subdirectory
    0x10 | // FILE_WRITE_EA
    0x40 | // FILE_DELETE_CHILD
    0x100 | // FILE_WRITE_ATTRIBUTES
    0x10000 | // DELETE
    0x40000 | // WRITE_DAC
    0x80000 | // WRITE_OWNER
    0x10000000 | // GENERIC_ALL
    0x40000000; // GENERIC_WRITE

const Map<String, int> _rightTokens = {
  'GA': 0x10000000,
  'GR': 0x80000000,
  'GW': 0x40000000,
  'GX': 0x20000000,
  'RC': 0x20000,
  'SD': 0x10000,
  'WD': 0x40000,
  'WO': 0x80000,
  'FA': 0x1f01ff,
  'FR': 0x120089,
  'FW': 0x100116,
  'FX': 0x1200a0,
  'KA': 0xf003f,
  'KR': 0x20019,
  'KW': 0x20006,
  'KX': 0x20019,
};

/// The access mask of an SDDL rights field (`FA`, `0x1301bf`, `FRFX`...), or `null` when it
/// cannot be parsed (the caller then treats the entry as dangerous).
int? _sddlRights(String field) {
  if (field.isEmpty) return 0;
  if (field.startsWith('0x') || field.startsWith('0X')) {
    return int.tryParse(field.substring(2), radix: 16);
  }
  if (field.length.isOdd) return null;
  var mask = 0;
  for (var i = 0; i < field.length; i += 2) {
    final bits = _rightTokens[field.substring(i, i + 2)];
    if (bits == null) return null;
    mask |= bits;
  }
  return mask;
}

/// Trustees that may always write: SYSTEM, Administrators, and creator-owner.
const Set<String> _alwaysTrusted = {
  'SY',
  'BA',
  'CO',
  'S-1-5-18',
  'S-1-5-32-544',
};

/// Whether the DACL in [sddl] lets only [currentUserSid], SYSTEM and Administrators write
/// (and, when the SDDL carries an owner, whether that owner is one of them). Deny entries
/// are ignored: they can only narrow access, so ignoring them is the strict reading.
bool windowsSddlIsPrivate(String sddl, String currentUserSid) {
  // SDDL writes the built-in Administrator account (RID 500) as the alias LA, not as a SID.
  final trusted = {
    ..._alwaysTrusted,
    currentUserSid.toUpperCase(),
    if (currentUserSid.endsWith('-500')) 'LA',
  };

  final owner = RegExp(r'O:([^:()]+?)(?=[GDS]:|$)').firstMatch(sddl)?.group(1);
  if (owner != null && !trusted.contains(owner.toUpperCase())) return false;

  final daclStart = sddl.indexOf('D:');
  if (daclStart < 0) return false; // no DACL = everybody has full access
  var dacl = sddl.substring(daclStart + 2);
  final saclStart = dacl.indexOf('S:');
  if (saclStart >= 0) dacl = dacl.substring(0, saclStart);

  final aces = RegExp(r'\(([^()]*)\)').allMatches(dacl);
  for (final match in aces) {
    final parts = match.group(1)!.split(';');
    if (parts.length < 6) return false;
    // Only allow entries grant access.
    if (parts[0] != 'A' && parts[0] != 'OA') continue;
    final rights = _sddlRights(parts[2]);
    if (rights == null) return false;
    if (rights & _writeBits == 0) continue;
    if (!trusted.contains(parts[5].toUpperCase())) return false;
  }
  return true;
}

/// Whether [dir] is closed for writing to everybody but the current user, SYSTEM and
/// Administrators. Fails closed: an unreadable ACL is not private.
Future<bool> isWindowsDirectoryPrivate(
  Directory dir, {
  WindowsAclSource acl = const IcaclsAclSource(),
}) async {
  final sid = await acl.currentUserSid();
  if (sid == null) return false;
  final sddl = await acl.readSddl(dir.path);
  if (sddl == null) return false;
  return windowsSddlIsPrivate(sddl, sid);
}

/// Hardens [dir] (drops inherited entries, grants only the current user, SYSTEM and
/// Administrators) and verifies the result. Returns whether it is private afterwards.
Future<bool> makeWindowsDirectoryPrivate(
  Directory dir, {
  WindowsAclSource acl = const IcaclsAclSource(),
}) async {
  final sid = await acl.currentUserSid();
  if (sid == null) return false;
  if (!await acl.restrictToOwner(dir.path, sid)) return false;
  return isWindowsDirectoryPrivate(dir, acl: acl);
}

/// POSIX: owner of a path and the current user, as numeric uids.
abstract interface class PosixOwnerSource {
  Future<int?> ownerUid(String path);
  Future<int?> currentUid();
}

/// The real implementation, on top of `stat` and `id`.
class StatOwnerSource implements PosixOwnerSource {
  const StatOwnerSource();

  @override
  Future<int?> ownerUid(String path) async {
    try {
      final result = await Process.run(
        'stat',
        Platform.isMacOS ? ['-f', '%u', path] : ['-c', '%u', path],
      );
      return result.exitCode == 0
          ? int.tryParse('${result.stdout}'.trim())
          : null;
    } on ProcessException {
      return null;
    }
  }

  @override
  Future<int?> currentUid() async {
    try {
      final result = await Process.run('id', ['-u']);
      return result.exitCode == 0
          ? int.tryParse('${result.stdout}'.trim())
          : null;
    } on ProcessException {
      return null;
    }
  }
}

/// Whether [dir] belongs to the current user. Fails closed when either uid is unknown.
Future<bool> isOwnedByCurrentUser(
  Directory dir, {
  PosixOwnerSource owner = const StatOwnerSource(),
}) async {
  final mine = await owner.currentUid();
  final theirs = await owner.ownerUid(dir.path);
  return mine != null && theirs != null && mine == theirs;
}
