import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;
import 'package:otzaria/library_update/services/companion_assets_service.dart';
import 'package:otzaria/library_update/services/github_rate_limit.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_import_layout.dart';
import 'package:otzaria/semantic_search/models/semantic_model_identity.dart';
import 'package:otzaria/semantic_search/models/semantic_model_release.dart';
import 'package:otzaria/semantic_search/models/semantic_paths.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_family.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_release.dart';
import 'package:otzaria/semantic_search/repository/semantic_release_locator.dart';
import 'package:otzaria/semantic_search/repository/semantic_search_repository.dart'
    show SemanticFileDownloader;
import 'package:otzaria/utils/file/native_sha256.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart'
    show PatchDownloadCancelled;

/// נתוני החיפוש הסמנטי שמסייע ההורדה הכין ב-`<root>/semantic-import`.
///
/// אין כאן התקנה עצמאית: הקבצים משמשים רק בתוך עבודת ההורדה של המאגר, שכבר
/// מחייבת הסכמה, ומחליפים הורדה של קובץ שזהה לו בשם, בגודל וב-SHA-256.
class SemanticStagedImport {
  SemanticStagedImport(this._paths);

  final Future<SemanticPaths> Function() _paths;
  final _verified =
      <String, ({int size, String sha, DateTime modified, DateTime changed})>{};

  /// אימותים משותפים לתכנון המקום ולהעברה, למשך העבודה הנוכחית בלבד.
  void clearVerification() => _verified.clear();

  static void _checkCancelled(bool Function()? isCancelled) {
    if (isCancelled?.call() ?? false) throw const PatchDownloadCancelled();
  }

  /// תיקיית הנתונים המוכנים של [paths].
  static String directoryOf(SemanticPaths paths) =>
      p.join(paths.root, kSemanticImportFolderName);

  /// האם נשארו קבצים מוכנים שלא הועברו; המניפסט נשאר גם אחרי ההתקנה.
  Future<bool> hasData() async {
    final dir = Directory(directoryOf(await _paths()));
    try {
      return await dir.exists() &&
          await dir
              .list(recursive: true)
              .any(
                (entity) =>
                    entity is File &&
                    !entity.path.endsWith(kSemanticVectorsManifestSuffix),
              );
    } on FileSystemException {
      return false;
    }
  }

  /// [download] שמעדיף קובץ מוכן תואם; בלעדיו, במצב לא מקוון — [SemanticFailureKind.offline].
  ///
  /// [onChecking] מסמן את תחילת בדיקת ה-hash של קובץ מוכן ואת סופה.
  /// [onSource] מדווח אם הקובץ הנוכחי מגיע מהנתונים המוכנים או מהרשת.
  SemanticFileDownloader wrap(
    SemanticFileDownloader download, {
    required bool Function() isOffline,
    void Function(bool checking)? onChecking,
    void Function(bool staged)? onSource,
  }) =>
      ({
        required String url,
        required String destPath,
        required String resumeIdentity,
        int? expectedSize,
        String? expectedSha256,
        void Function(int received, int? total)? onProgress,
        bool Function()? isCancelled,
      }) async {
        _checkCancelled(isCancelled);
        if (expectedSize != null &&
            expectedSha256 != null &&
            await _adopt(
              url,
              destPath,
              expectedSize,
              expectedSha256,
              onChecking,
              isCancelled,
            )) {
          onSource?.call(true);
          onProgress?.call(expectedSize, expectedSize);
          return;
        }
        _checkCancelled(isCancelled);
        if (isOffline()) {
          throw const SemanticFailure(SemanticFailureKind.offline);
        }
        onSource?.call(false);
        await download(
          url: url,
          destPath: destPath,
          resumeIdentity: resumeIdentity,
          expectedSize: expectedSize,
          expectedSha256: expectedSha256,
          onProgress: onProgress,
          isCancelled: isCancelled,
        );
      };

  /// ה-release של [libraryVersion]: מהרשת, ובהיעדר רשת — מהנתונים המוכנים.
  /// נתונים מוכנים של מועמד אחר מהראשון ב-[candidates] גוברים על הרשת, שהייתה
  /// מורידה במקומם את סט המועמד הראשון.
  Future<SemanticVectorsRelease?> locate(
    int libraryVersion, {
    required bool offline,
    required List<SemanticVectorsCandidate> candidates,
    required Future<SemanticVectorsRelease?> Function() online,
  }) async {
    final staged = await stagedRelease(libraryVersion, candidates);
    if (offline) {
      if (staged == null) {
        throw const SemanticFailure(SemanticFailureKind.offline);
      }
      return staged;
    }
    if (staged != null &&
        staged.family != candidates.first.family &&
        await _hasVectorPayload(staged)) {
      return staged;
    }
    try {
      return await online() ?? staged;
    } catch (error) {
      if (!_isUnreachable(error)) rethrow;
      if (staged == null) rethrow;
      debugPrint(
        '[SemanticSearch] release lookup failed ($error); '
        'using the staged vectors',
      );
      return staged;
    }
  }

  Future<bool> _hasVectorPayload(SemanticVectorsRelease release) async {
    final root = directoryOf(await _paths());
    for (final file in release.files) {
      try {
        final staged = File(
          p.join(root, kSemanticImportVectorsFolderName, file.name),
        );
        if (await staged.length() == file.size) return true;
      } on FileSystemException {
        // A manifest can outlive the payload moved into the installation.
      }
    }
    return false;
  }

  /// סט הוקטורים המוכן לגרסת הספרייה [libraryVersion] מאחד מ-[candidates],
  /// או `null`.
  Future<SemanticVectorsRelease?> stagedRelease(
    int libraryVersion,
    List<SemanticVectorsCandidate> candidates,
  ) async {
    final dir = Directory(
      p.join(directoryOf(await _paths()), kSemanticImportVectorsFolderName),
    );
    if (!await dir.exists()) return null;
    await for (final entity in dir.list()) {
      final name = p.basename(entity.path);
      if (entity is! File ||
          !name.startsWith(kSemanticVectorsManifestPrefix) ||
          !name.endsWith(kSemanticVectorsManifestSuffix)) {
        continue;
      }
      try {
        final release = parseStagedManifest(
          await entity.readAsBytes(),
          libraryVersion,
          candidates,
        );
        if (release != null) return release;
      } on FormatException catch (error) {
        debugPrint('[SemanticSearch] staged manifest $name ignored: $error');
      }
    }
    return null;
  }

  /// מפענח מניפסט וקטורים מוכן. `null` כשהוא של גרסת ספרייה אחרת, או
  /// כשהמודל או ה-chunking שלו אינם של אף מועמד ב-[candidates].
  ///
  /// ה-digest שנמסר למנוע הוא ה-SHA-256 של הבתים עצמם: המסייע אימת אותם מול
  /// מניפסט ה-release, וה-CI אימת אותו מול ה-digest שפורסם בהערות.
  static SemanticVectorsRelease? parseStagedManifest(
    List<int> bytes,
    int libraryVersion,
    List<SemanticVectorsCandidate> candidates,
  ) {
    final text = utf8.decode(bytes);
    final manifest = jsonDecode(text);
    if (manifest is! Map<String, dynamic>) {
      throw const FormatException('manifest is not an object');
    }
    final tag = manifest['libraryReleaseTag'];
    // רק base: המסייע אינו אורז deltas, והם מורדים רק מהרשת.
    if (manifest['kind'] != 'base' ||
        manifest['toLibraryVersion'] != libraryVersion ||
        tag is! String ||
        SemanticVectorsReleaseLocator.versionOfTag(tag) != libraryVersion) {
      return null;
    }
    final files = manifest['files'];
    final segmentSize = switch (manifest['segment']) {
      {'size': final int size} => size,
      _ => null,
    };
    if (files is! List || files.isEmpty || segmentSize is! int) {
      throw const FormatException('manifest files/segment missing');
    }
    final identity = SemanticVectorsRelease.identityOf(manifest, rawJson: text);
    final parsedFiles = [
      for (final entry in files)
        if (entry
            case {
              'file': final String name,
              'size': final int size,
              'sha256': final String sha,
            }
            when isPlainSemanticFileName(name))
          (name: name, size: size, sha: sha.toLowerCase())
        else
          throw const FormatException('manifest file entry'),
    ];
    final family = candidates
        .where(
          (c) =>
              c.modelFamilyId == identity.modelFamilyId &&
              c.chunkingIdentity == identity.chunkingIdentity,
        )
        .firstOrNull
        ?.family;
    if (family == null) return null;
    return SemanticVectorsRelease(
      libraryTag: tag,
      releaseTag: '${family.releaseTagPrefix}$tag',
      toLibraryVersion: libraryVersion,
      kind: 'base',
      manifestJson: text,
      publishedManifestSha256: sha256.convert(bytes).toString(),
      files: [
        for (final file in parsedFiles)
          SemanticVectorsFile(
            name: file.name,
            downloadUrl: semanticVectorsAssetUrl(
              tag,
              file.name,
              releaseTagPrefix: family.releaseTagPrefix,
            ),
            size: file.size,
            sha256: file.sha,
            assetId: '',
          ),
      ],
      segmentUncompressedSize: segmentSize,
      identityDigest: identity.identityDigest,
      modelFamilyId: identity.modelFamilyId,
      chunkingIdentity: identity.chunkingIdentity,
      family: family,
    );
  }

  /// קובץ מוכן שתואם בגודל וב-SHA; האימות חוזר אם מטא־נתוני הקובץ השתנו.
  Future<File?> verifiedStagedFile(
    String name,
    int size,
    String sha, {
    void Function(bool checking)? onChecking,
    bool Function()? isCancelled,
  }) async {
    _checkCancelled(isCancelled);
    final staged = await stagedFile(name);
    if (staged == null) return null;
    final path = staged.path;
    try {
      final stat = await staged.stat();
      _checkCancelled(isCancelled);
      final signature = (
        size: size,
        sha: sha.toLowerCase(),
        modified: stat.modified,
        changed: stat.changed,
      );
      if (stat.size != size) return null;
      if (_verified[path] != signature) {
        onChecking?.call(true);
        final bool matches;
        try {
          _checkCancelled(isCancelled);
          matches = await Isolate.run(() => _fileMatches(path, size, sha));
        } finally {
          onChecking?.call(false);
        }
        _checkCancelled(isCancelled);
        if (!matches) return null;
        final after = await staged.stat();
        if (after.size != stat.size ||
            after.modified != stat.modified ||
            after.changed != stat.changed) {
          return null;
        }
        _verified[path] = signature;
      }
      _checkCancelled(isCancelled);
      return staged;
    } on FileSystemException {
      return null;
    }
  }

  /// מעביר קובץ מוכן תואם ל-[destPath]. קובץ שאינו תואם נשאר במקומו.
  Future<bool> _adopt(
    String url,
    String destPath,
    int size,
    String sha,
    void Function(bool checking)? onChecking,
    bool Function()? isCancelled,
  ) async {
    final staged = await verifiedStagedFile(
      Uri.tryParse(url)?.pathSegments.lastOrNull ?? '',
      size,
      sha,
      onChecking: onChecking,
      isCancelled: isCancelled,
    );
    if (staged == null) return false;
    _verified.remove(staged.path);
    _checkCancelled(isCancelled);
    await CompanionAssetsService.discardDownload(destPath);
    _checkCancelled(isCancelled);
    await Directory(p.dirname(destPath)).create(recursive: true);
    _checkCancelled(isCancelled);
    try {
      await staged.rename(destPath);
    } on FileSystemException {
      // בכונן אחר המקור נשמר עד שההעתקה הושלמה ללא ביטול.
      _checkCancelled(isCancelled);
      await staged.copy(destPath);
      _checkCancelled(isCancelled);
      await staged.delete();
      return true;
    }
    if (isCancelled?.call() ?? false) {
      await File(destPath).rename(staged.path);
      throw const PatchDownloadCancelled();
    }
    return true;
  }

  /// הקובץ המוכן בשם [name] (במודל או בוקטורים), או `null`.
  Future<File?> stagedFile(String name) async {
    if (!isPlainSemanticFileName(name)) return null;
    final root = directoryOf(await _paths());
    for (final folder in const [
      kSemanticModelFolderName,
      kSemanticImportVectorsFolderName,
    ]) {
      final candidate = File(p.join(root, folder, name));
      if (await candidate.exists()) return candidate;
    }
    return null;
  }

  /// מוחק נתונים במבנה הקודם, שהמנוע של היום אינו קורא: קבצים שהמניפסט שלהם
  /// או [kSemanticModelReleases] מונים, באותו שם וגודל. כל קובץ אחר נשאר.
  Future<void> deleteSegmentData() async {
    final root = directoryOf(await _paths());
    final found = <String>[];
    Future<void> add(String folder, Object? name, Object? size) async {
      if (name is! String || !isPlainSemanticFileName(name)) return;
      final path = p.join(root, folder, name);
      if (await FileSystemEntity.type(path, followLinks: false) ==
              FileSystemEntityType.file &&
          await File(path).length() == size) {
        found.add(path);
      }
    }

    const folder = kSemanticImportVectorsFolderName;
    final vectors = Directory(p.join(root, folder));
    if (await vectors.exists()) {
      await for (final entity in vectors.list(followLinks: false)) {
        final name = p.basename(entity.path);
        if (entity is! File ||
            !name.startsWith(kSemanticVectorsManifestPrefix) ||
            !name.endsWith(kSemanticVectorsManifestSuffix)) {
          continue;
        }
        try {
          final manifest = jsonDecode(await entity.readAsString());
          // סט במבנה של היום, שממתין לספרייה שלו.
          if (manifest case {'ivf': Map()}) continue;
          if (manifest case {'files': final List<dynamic> files}) {
            for (final file in files.whereType<Map<String, dynamic>>()) {
              await add(folder, file['file'], file['size']);
            }
            found.add(entity.path);
          }
        } on FormatException catch (error) {
          debugPrint('[SemanticSearch] staged manifest $name ignored: $error');
        }
      }
    }
    final model = kSemanticModelReleases[SemanticQuantization.int8]!;
    for (final file in [
      model.graph,
      ?model.passageGraph,
      model.tokenizer,
      model.identity,
      model.license,
    ]) {
      await add(kSemanticModelFolderName, file.name, file.size);
    }
    await deleteFiles(root, found);
  }

  /// מוחק את [paths] שתחת [root], לפי הסדר, ואז את התיקיות שהתרוקנו. קישור
  /// שמוביל אל מחוץ ל-[root] נשאר, וגם הקובץ שהוא מצביע עליו.
  static Future<void> deleteFiles(String root, List<String> paths) async {
    if (paths.isEmpty) return;
    final real = await Directory(root).resolveSymbolicLinks();
    final folders = <String>{};
    for (final path in paths) {
      final file = File(path);
      if (await file.exists() &&
          p.isWithin(real, await file.resolveSymbolicLinks())) {
        await file.delete();
      }
      for (
        var folder = p.dirname(path);
        folder == root || p.isWithin(root, folder);
        folder = p.dirname(folder)
      ) {
        folders.add(folder);
      }
    }
    // תיקייה פנימית לפני זו שמכילה אותה
    for (final folder
        in folders.toList()..sort((a, b) => b.length.compareTo(a.length))) {
      final directory = Directory(folder);
      if (await directory.exists() && await directory.list().isEmpty) {
        await directory.delete();
      }
    }
  }

  static bool _isUnreachable(Object error) =>
      error is IOException ||
      error is http.ClientException ||
      error is TimeoutException ||
      error is GithubRateLimitException;
}

Future<bool> _fileMatches(String path, int size, String sha) async {
  final file = File(path);
  if (await file.length() != size) return false;
  return await sha256OfFileFast(path) == sha.toLowerCase();
}
