import 'dart:io';
import 'dart:math' as math;

import 'package:seforim_library_updater/seforim_library_updater.dart';

/// בייטים שהמוריד יכול למחזר לפי זהות הנכס ו-validator של הקובץ החלקי.
Future<int> reusableDownloadBytes(
  String filePath,
  String identity,
  int expectedSize,
) async {
  try {
    final file = File(filePath);
    if (!await file.exists()) return 0;
    final sidecar = File(PatchDownloader.resumeSidecarPath(filePath));
    if (!await sidecar.exists()) return 0;
    final lines = (await sidecar.readAsString()).split('\n');
    if (lines.first != identity) return 0;
    final length = await file.length();
    if (expectedSize > 0 && length == expectedSize) return length;
    if (length <= 0 || (expectedSize > 0 && length > expectedSize)) return 0;
    final etag = lines.length > 1 ? lines[1].trim() : '';
    return etag.isNotEmpty && !etag.startsWith('W/') ? length : 0;
  } catch (_) {
    return 0;
  }
}

/// תפוסה נוספת בשיא ההורדה, ומה שנשאר ממנה לקראת החילוץ.
typedef DownloadSpace = ({int peak, int retained});

/// תוספת השטח, בניכוי בייטים שניתנים להמשך לפי חוזה המוריד. בשיא נכלל גם
/// העותק שהמוריד מחזיק בזמן צירוף טווחים ([PatchDownloader.segmentAssemblyOverhead]).
/// [url] ו-[sha256] — של הקובץ היחיד; בנכס מפוצל נלקחים אלה של החלקים.
Future<DownloadSpace> additionalDownloadSpace({
  required PatchDownloader downloader,
  required String destPath,
  required String identity,
  required int size,
  required String url,
  String? sha256,
  SplitAsset? split,
}) async {
  if (split == null) {
    if (size <= 0) return (peak: 0, retained: 0);
    final remaining =
        size - await reusableDownloadBytes(destPath, identity, size);
    final assembly = downloader.segmentAssemblyOverhead(
      destPath: destPath,
      url: url,
      expectedSize: size,
      expectedSha256: sha256,
      resumeToken: identity,
    );
    return (peak: remaining + assembly, retained: remaining);
  }
  final joined = await reusableDownloadBytes(
    destPath,
    '$identity|joined:${split.sha256}',
    split.size,
  );
  if (joined == split.size) return (peak: 0, retained: 0);
  var reusableParts = 0;
  var assembly = 0;
  for (var i = 0; i < split.parts.length; i++) {
    final part = split.parts[i];
    final partPath = PatchDownloader.splitPartPath(destPath, i);
    final partToken = '$identity|${part.name}|${part.sha256}';
    reusableParts += await _reusablePartBytes(partPath, partToken, part.size);
    // החלקים יורדים בזה אחר זה, ולכן רק צירוף אחד מתקיים בכל רגע.
    assembly = math.max(
      assembly,
      downloader.segmentAssemblyOverhead(
        destPath: partPath,
        url: part.downloadUrl,
        expectedSize: part.size,
        expectedSha256: part.sha256,
        resumeToken: partToken,
      ),
    );
  }
  // החלקים הם הארכיון: הם אינם מחוברים לעותק נוסף, ונקראים ישירות בחילוץ.
  final remaining = split.size - reusableParts;
  return (peak: remaining + assembly, retained: remaining);
}

/// חלק בגודל המלא נספר גם בלי סימון תואם (למשל אחרי
/// [PatchDownloader.invalidateSplitParts]): המוריד מאמת אותו מול ה-sha256 של
/// החלק ומאמץ אותו בלי רשת, וחלק פגום נמחק לפני שהמחליף נכתב.
Future<int> _reusablePartBytes(String path, String identity, int size) async {
  try {
    final file = File(path);
    if (size > 0 && await file.exists() && await file.length() == size) {
      return size;
    }
  } catch (_) {}
  return reusableDownloadBytes(path, identity, size);
}

/// האם נשמר קובץ חלקי של הנכס שהמוריד ימשיך ממנו (ראו [additionalDownloadSpace]).
Future<bool> hasReusableDownload({
  required String destPath,
  required String identity,
  required int size,
  SplitAsset? split,
}) async {
  if (split == null) {
    return await reusableDownloadBytes(destPath, identity, size) > 0;
  }
  final joinedIdentity = '$identity|joined:${split.sha256}';
  if (await reusableDownloadBytes(destPath, joinedIdentity, split.size) > 0) {
    return true;
  }
  for (var i = 0; i < split.parts.length; i++) {
    final part = split.parts[i];
    final partBytes = await _reusablePartBytes(
      PatchDownloader.splitPartPath(destPath, i),
      '$identity|${part.name}|${part.sha256}',
      part.size,
    );
    if (partBytes > 0) return true;
  }
  return false;
}
