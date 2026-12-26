import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint, listEquals;
import 'package:otzaria/library_update/mirror/library_mirror.dart';
import 'package:otzaria/semantic_search/models/semantic_import_layout.dart';
import 'package:otzaria/semantic_search/models/semantic_model_catalog.dart';
import 'package:otzaria/semantic_search/models/semantic_paths.dart';
import 'package:otzaria/semantic_search/models/semantic_vectors_release.dart';
import 'package:otzaria/semantic_search/repository/semantic_release_locator.dart';
import 'package:otzaria/utils/file/native_sha256.dart';
import 'package:path/path.dart' as p;

/// מראה של קובצי ה-release שמסייע ההורדה הניח ב-[root] כמות שהם, בלי אינדקס:
/// הסט של [profile] והמודל שלו.
///
/// `null` כשאין סט כזה, או כשהוא לספרייה חדשה מ-[libraryVersion]. בלי [verify]
/// המראה מתאימה לזיהוי ולמחיקה בלבד: המנוע מסרב לקובצי מפתחות בלי digest.
Future<LibraryMirror?> preparedKeyedMirror(
  String root,
  SemanticCatalogProfile profile,
  int libraryVersion, {
  bool verify = true,
}) async {
  final folder = p.join(root, kSemanticImportVectorsFolderName);
  final sets = <_PreparedSet>[];
  final rotations = <String>[];
  await for (final entity in Directory(folder).list(followLinks: false)) {
    final name = p.basename(entity.path);
    if (entity is! File) continue;
    if (name.endsWith(kSemanticRotationSuffix)) rotations.add(name);
    if (!name.startsWith(kSemanticVectorsManifestPrefix) ||
        !name.endsWith(kSemanticVectorsManifestSuffix)) {
      continue;
    }
    try {
      final set = _PreparedSet.parse(name, await entity.readAsBytes(), profile);
      if (set != null) sets.add(set);
    } on FormatException catch (error) {
      debugPrint('[SemanticSearch] prepared manifest $name ignored: $error');
    }
  }
  if (sets.isEmpty) return null;
  sets.sort((a, b) => a.version.compareTo(b.version));
  // שם קובצי המפתחות אחיד, ולכן הם של הסט החדש ביותר.
  if (sets.last.version > libraryVersion) return null;

  final prefix = profile.family.releaseTagPrefix;
  final files = <Uri, LibraryMirrorFile>{};
  final releases = <Map<String, dynamic>>[];
  for (final set in sets) {
    final assets = <Map<String, dynamic>>[];
    void add(String name, int size, String? sha256) {
      final url = semanticVectorsAssetUrl(
        set.tag,
        name,
        releaseTagPrefix: prefix,
      );
      files[Uri.parse(url)] = LibraryMirrorFile(
        path: p.join(folder, name),
        size: size,
        sha256: sha256,
      );
      assets.add({'name': name, 'size': size, 'browser_download_url': url});
    }

    for (final file in set.files) {
      add(file.name, file.size, file.sha256);
    }
    if (set == sets.last) {
      for (final name in [...kSemanticKeyAssets, ...rotations]) {
        final file = File(p.join(folder, name));
        if (!await file.exists()) continue;
        final digest =
            verify &&
                set.version == libraryVersion &&
                kSemanticKeyAssets.contains(name)
            ? await _keyFileDigest(file.path)
            : null;
        add(name, await file.length(), digest);
      }
    }
    // אחרון: מחיקה שנקטעה ממשיכה כל עוד המניפסט קיים.
    add(set.manifest, set.bytes.length, sha256.convert(set.bytes).toString());
    releases.addAll([
      {'tag_name': '$prefix${set.tag}', 'assets': assets},
      // המנוע מוצא את תג הספרייה ברשימה, ורק ממנו את תג הסט.
      {'tag_name': set.tag, 'assets': const <Object>[]},
    ]);
  }

  final model = profile.release;
  final modelFiles = <Uri, LibraryMirrorFile>{};
  for (final file in [
    model.graph,
    model.tokenizer,
    model.identity,
    model.license,
    ?model.notice,
  ]) {
    final path = p.join(root, kSemanticModelFolderName, file.name);
    // קובץ בשם זהה בגודל אחר הוא של מודל קודם.
    if (await FileSystemEntity.isFile(path) &&
        await File(path).length() == file.size) {
      modelFiles[Uri.parse(model.urlOf(file))] = LibraryMirrorFile(
        path: path,
        size: file.size,
        sha256: file.sha256,
      );
    }
  }
  return LibraryMirror.ofReleases(
    root,
    releases: {kSemanticVectorsRepository: releases},
    files: {...modelFiles, ...files},
  );
}

/// ה-SHA-256 של קובץ מפתחות, או `null` כשהוא פגום: 32 הבתים האחרונים שלו הם
/// ה-SHA-256 של כל מה שלפניהם.
Future<String?> _keyFileDigest(String path) => Isolate.run(() async {
  final file = File(path);
  final body = await file.length() - 32;
  if (body < 0) return null;
  final digest = await sha256.bind(file.openRead(0, body)).first;
  final trailer = await file.openRead(body).expand((bytes) => bytes).toList();
  return listEquals(digest.bytes, trailer) ? sha256OfFileFast(path) : null;
});

/// מניפסט של סט מלא במבנה של המנוע, כפי שפורסם.
class _PreparedSet {
  _PreparedSet._(this.manifest, this.bytes, this.tag, this.version, this.files);

  final String manifest;
  final List<int> bytes;
  final String tag;
  final int version;
  final List<({String name, int size, String sha256})> files;

  /// `null` כשהמניפסט הוא של מבנה אחר, של מודל אחר או של delta.
  static _PreparedSet? parse(
    String name,
    List<int> bytes,
    SemanticCatalogProfile profile,
  ) {
    final text = utf8.decode(bytes);
    final manifest = jsonDecode(text);
    if (manifest is! Map<String, dynamic>) {
      throw const FormatException('manifest is not an object');
    }
    if (manifest['kind'] != 'base' || manifest['ivf'] is! Map) return null;
    final identity = SemanticVectorsRelease.identityOf(manifest, rawJson: text);
    if (identity.modelFamilyId != profile.identity.familyId ||
        identity.chunkingIdentity != profile.identity.chunkingIdentity) {
      return null;
    }
    final tag = manifest['libraryReleaseTag'];
    final version = tag is String
        ? SemanticVectorsReleaseLocator.versionOfTag(tag)
        : null;
    final files = manifest['files'];
    if (tag is! String ||
        version == null ||
        manifest['toLibraryVersion'] != version ||
        files is! List) {
      throw const FormatException('manifest library or files');
    }
    return _PreparedSet._(name, bytes, tag, version, [
      for (final entry in files)
        if (entry
            case {
              'file': final String file,
              'size': final int size,
              'sha256': final String sha256,
            }
            when isPlainSemanticFileName(file))
          (name: file, size: size, sha256: sha256.toLowerCase())
        else
          throw const FormatException('manifest file entry'),
    ]);
  }
}
