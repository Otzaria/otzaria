/// בדיקת בעלות והרשאות של תיקיית העדכון, עם מקורות ניתנים להחלפה לבדיקות יחידה.
library;

import 'dart:io';

/// קורא בעלות ו־DACL מאותו מתאר אבטחה ב־Windows, ואת מזהה המשתמש הנוכחי.
abstract interface class WindowsAclSource {
  /// מחזיר SDDL הכולל owner ו־DACL של [path], או null אם הקריאה נכשלה.
  Future<String?> readSddl(String path);

  /// SID of the user running the process, or `null` when it cannot be determined.
  Future<String?> currentUserSid();

  /// Replaces the DACL of [path] with full control for [userSid], SYSTEM and Administrators
  /// only (no inheritance). Returns whether the command succeeded.
  Future<bool> restrictToOwner(String path, String userSid);
}

/// קורא מתאר אבטחה דרך PowerShell ומגביל הרשאות באמצעות icacls.
class IcaclsAclSource implements WindowsAclSource {
  const IcaclsAclSource();

  @override
  Future<String?> readSddl(String path) async {
    try {
      final result = await Process.run(
        'powershell.exe',
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          r'''
$ErrorActionPreference = 'Stop'
$acl = Get-Acl -LiteralPath $env:OTZARIA_UPDATE_ACL_PATH
$sections = [System.Security.AccessControl.AccessControlSections]::Owner -bor [System.Security.AccessControl.AccessControlSections]::Access
$acl.GetSecurityDescriptorSddlForm($sections)
''',
        ],
        // PowerShell 7 module paths cannot be loaded by Windows PowerShell 5.1.
        environment: {
          for (final entry in Platform.environment.entries)
            if (entry.key.toUpperCase() != 'PSMODULEPATH')
              entry.key: entry.value,
          'OTZARIA_UPDATE_ACL_PATH': path,
        },
        includeParentEnvironment: false,
      );
      if (result.exitCode != 0) return null;
      final sddl = result.stdout.toString().trim();
      return sddl.isEmpty ? null : sddl;
    } on ProcessException {
      return null;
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
    if (!RegExp(r'^0[xX][0-9a-fA-F]{1,8}$').hasMatch(field)) return null;
    final mask = int.parse(field.substring(2), radix: 16);
    return mask & ~0xf01f01ff == 0 ? mask : null;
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

final _sid = RegExp(r'^S-1-[0-9]+(?:-[0-9]+){1,15}$');
final _sidAlias = RegExp(r'^[A-Z]{2}$');
final _descriptorPrefix = RegExp(r'^(?:O:([^:()]*))?(?:G:([^:()]*))?D:');
final _ace = RegExp(r'\(([^()]*)\)');
final _daclFlags = RegExp(r'P|AR|AI');
final _aceFlags = RegExp(r'OI|CI|NP|IO|ID');

bool _isSddlTrustee(String value) =>
    _sid.hasMatch(value) || _sidAlias.hasMatch(value);

bool _onlySddlFlags(String value, RegExp pattern) {
  final flags = pattern.allMatches(value).map((m) => m.group(0)!).toList();
  return flags.join() == value && flags.toSet().length == flags.length;
}

/// בודק הרשאות כתיבה ב־DACL רגיל; מבנה שאינו נתמך או אינו מפוענח במלואו נדחה.
/// רשומות deny נבדקות תחבירית בלבד, משום שהן אינן מרחיבות גישה.
bool windowsSddlIsPrivate(String sddl, String currentUserSid) {
  final user = currentUserSid.toUpperCase();
  if (!_sid.hasMatch(user)) return false;
  // SDDL writes the built-in Administrator account (RID 500) as the alias LA, not as a SID.
  final trusted = {..._alwaysTrusted, user, if (user.endsWith('-500')) 'LA'};

  final descriptor = _descriptorPrefix.matchAsPrefix(sddl);
  if (descriptor == null) return false;
  final owner = descriptor.group(1);
  final group = descriptor.group(2);
  if (owner != null &&
      (owner.toUpperCase() == 'CO' || !trusted.contains(owner.toUpperCase()))) {
    return false;
  }
  if (group != null && !_isSddlTrustee(group.toUpperCase())) return false;

  final firstAce = sddl.indexOf('(', descriptor.end);
  var offset = firstAce < 0 ? sddl.length : firstAce;
  if (!_onlySddlFlags(sddl.substring(descriptor.end, offset), _daclFlags)) {
    return false;
  }
  while (offset < sddl.length) {
    final match = _ace.matchAsPrefix(sddl, offset);
    if (match == null) return false;
    final parts = match.group(1)!.split(';');
    if (parts.length != 6 ||
        (parts[0] != 'A' && parts[0] != 'D') ||
        !_onlySddlFlags(parts[1], _aceFlags) ||
        parts[3].isNotEmpty ||
        parts[4].isNotEmpty ||
        !_isSddlTrustee(parts[5].toUpperCase())) {
      return false;
    }
    final rights = _sddlRights(parts[2]);
    if (rights == null) return false;
    if (parts[0] == 'A' &&
        rights & _writeBits != 0 &&
        !trusted.contains(parts[5].toUpperCase())) {
      return false;
    }
    offset = match.end;
  }
  return true;
}

/// מאשר בעלות והרשאות כתיבה רק למשתמש הנוכחי, SYSTEM ו־Administrators.
/// בעלות חסרה או הרשאות שאינן ניתנות לקריאה נדחות.
Future<bool> isWindowsDirectoryPrivate(
  Directory dir, {
  WindowsAclSource acl = const IcaclsAclSource(),
}) async {
  final sid = await acl.currentUserSid();
  if (sid == null) return false;
  final sddl = await acl.readSddl(dir.path);
  if (sddl == null || !sddl.startsWith('O:')) return false;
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
