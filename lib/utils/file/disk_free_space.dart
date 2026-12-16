import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart';

/// מקום פנוי בכונן של נתיב, עם מזהה volume להשוואה בין שני נתיבים.
class DiskSpaceInfo {
  /// מזהה הכרך או נקודת העגינה ב-Windows, ושדה ה-filesystem של df ב-POSIX.
  final String? volumeId;

  /// בייטים פנויים, או -1 כשלא ניתן לקבוע.
  final int freeBytes;

  /// false = הכרך מפורמט ב-FAT/FAT32 ואינו מחזיק קובץ מעל 4GiB-1. כשלא ניתן
  /// לקבוע — true, והכשל האמיתי יעלה בכתיבה עצמה.
  final bool supportsLargeFiles;

  const DiskSpaceInfo({
    required this.volumeId,
    required this.freeBytes,
    this.supportsLargeFiles = true,
  });

  static const unknown = DiskSpaceInfo(volumeId: null, freeBytes: -1);
}

/// המקום הפנוי בכונן שמכיל את [dirPath]. לעולם לא זורק — כשל בבדיקה מחזיר
/// [DiskSpaceInfo.unknown] והקורא מדלג עליה.
Future<DiskSpaceInfo> getDiskSpaceInfo(String dirPath) async {
  try {
    final existing = await _existingAncestor(dirPath);
    return Platform.isWindows
        ? await Isolate.run(() => _windowsDiskSpace(existing))
        : await _posixDiskSpace(existing);
  } catch (_) {
    return DiskSpaceInfo.unknown;
  }
}

/// שאילתת המקום הפנוי דורשת נתיב קיים — מטפסים לאב הקיים הקרוב.
Future<String> _existingAncestor(String dirPath) async {
  var current = p.normalize(p.absolute(dirPath));
  while (!await Directory(current).exists()) {
    final parent = p.dirname(current);
    if (parent == current) break;
    current = parent;
  }
  return current;
}

DiskSpaceInfo _windowsDiskSpace(String dirPath) => using((arena) {
  // ל-UNC נדרש לוכסן סופי גם כאשר הנתיב המנורמל הוא שורש השיתוף.
  final dir = dirPath.startsWith(r'\\') && !dirPath.endsWith(r'\')
      ? '$dirPath\\'
      : dirPath;
  final dirPtr = arena.pcwstr(dir);
  final freeBytes = arena<Uint64>();
  if (!GetDiskFreeSpaceEx(dirPtr, freeBytes, null, null).value) {
    return DiskSpaceInfo.unknown;
  }
  String resolved;
  try {
    resolved = Directory(dirPath).resolveSymbolicLinksSync();
  } on FileSystemException {
    resolved = dir;
  }
  const capacity = 32768;
  final mount = PWSTR(arena<Uint16>(capacity).cast());
  if (!GetVolumePathName(arena.pcwstr(resolved), mount, capacity).value) {
    return DiskSpaceInfo(volumeId: null, freeBytes: freeBytes.value);
  }
  final volume = PWSTR(arena<Uint16>(64).cast());
  final id =
      GetVolumeNameForVolumeMountPoint(
        PCWSTR(mount),
        volume,
        64,
      ).value
      ? volume.toDartString()
      : mount.toDartString();
  final fileSystem = PWSTR(arena<Uint16>(MAX_PATH + 1).cast());
  final hasFileSystem = GetVolumeInformation(
    PCWSTR(mount),
    null,
    0,
    null,
    null,
    null,
    fileSystem,
    MAX_PATH + 1,
  ).value;
  return DiskSpaceInfo(
    volumeId: id.toUpperCase(),
    freeBytes: freeBytes.value,
    // "FAT" ו-"FAT32"; ל-exFAT ול-NTFS אין מגבלת 4GiB לקובץ.
    supportsLargeFiles:
        !hasFileSystem ||
        !fileSystem.toDartString().toUpperCase().startsWith('FAT'),
  );
});

/// `df -k` נתמך גם ב-toybox של אנדרואיד וגם ב-coreutils.
Future<DiskSpaceInfo> _posixDiskSpace(String dirPath) async {
  final result = await Process.run('df', ['-k', dirPath], runInShell: false);
  if (result.exitCode != 0) return DiskSpaceInfo.unknown;
  final lines = result.stdout.toString().trim().split('\n');
  if (lines.length < 2) return DiskSpaceInfo.unknown;
  // שורת הנתונים של df -k: Filesystem 1K-blocks Used Available Use% Mount
  final parts = lines.last.trim().split(RegExp(r'\s+'));
  if (parts.length < 4) return DiskSpaceInfo.unknown;
  final availableKb = int.tryParse(parts[3]);
  if (availableKb == null) return DiskSpaceInfo.unknown;
  return DiskSpaceInfo(volumeId: parts[0], freeBytes: availableKb * 1024);
}
