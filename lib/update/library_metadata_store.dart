import 'dart:convert';
import 'dart:io';

import 'package:otzaria/update/signature/library_metadata.dart';

/// Persists [LibraryMetadataState] per application release tag in one small JSON file (the same
/// layout as the Python verifier's `--state`). The state never travels with a download.
///
/// A missing or damaged file means "nothing seen yet": the built-in sequence floor still applies.
/// A write never lowers a stored sequence, whatever the caller does.
class LibraryMetadataStateStore {
  LibraryMetadataStateStore(this.file);

  final File file;
  Future<void> _queue = Future<void>.value();

  Future<Map<String, Object?>> _readAll() async {
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map &&
          decoded['schemaVersion'] == 1 &&
          decoded['releases'] is Map) {
        return Map<String, Object?>.from(decoded['releases'] as Map);
      }
    } on Object {
      // missing or damaged: treated as empty
    }
    return <String, Object?>{};
  }

  Future<LibraryMetadataState?> read(String appTag) async =>
      LibraryMetadataState.tryFromJson((await _readAll())[appTag]);

  Future<void> write(String appTag, LibraryMetadataState state) {
    final next = _queue.then((_) async {
      final all = await _readAll();
      final stored = LibraryMetadataState.tryFromJson(all[appTag]);
      if (stored != null && stored.sequence > state.sequence) {
        throw StateError('refusing to lower the stored sequence of $appTag');
      }
      all[appTag] = state.toJson();
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(
        '${jsonEncode({'schemaVersion': 1, 'releases': all})}\n',
        flush: true,
      );
      await temporary.rename(file.path);
    });
    _queue = next.catchError((Object _) {});
    return next;
  }
}
