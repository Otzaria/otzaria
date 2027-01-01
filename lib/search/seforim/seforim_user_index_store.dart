part of 'seforim_backend.dart';

/// The user index of the backend's open library; a commit also refreshes
/// the result catalogue's document map.
class _UserIndexOfBackend implements UserIndexStore {
  _UserIndexOfBackend(this._backend);
  final SeforimBackend _backend;

  Future<_OpenIndex> get _open => _backend._opening ?? _backend._start();

  @override
  Future<List<UserDocumentInfo>> documents() async =>
      (await _open).lib.documents();

  @override
  Future<int> updateUserDocuments({
    List<UserDocument> put = const [],
    List<String> delete = const [],
    bool merge = true,
    bool economy = false,
  }) async {
    await _open;
    await (_backend._mergeEnd ??= _mergeEnded().whenComplete(
      () => _backend._mergeEnd = null,
    ));
    final open = await _open;
    final (lib, catalog) = (open.lib, open.catalog);
    // a search that starts during the commit is of neither state: a page that
    // follows one of before it, or of during it, is searched anew
    _backend._generation++;
    final int n;
    try {
      n = await lib.updateUserDocuments(
        put: put,
        delete: delete,
        merge: merge,
        threads: userIndexThreads,
        lowPriority: economy,
      );
    } finally {
      _backend._generation++;
    }
    try {
      await catalog.refreshUserBooks();
    } catch (e) {
      // the commit already landed: keep the old map and still attach
      debugPrint('seforim: refreshing the user books failed: $e');
    }
    catalog.attachUserDocuments(await lib.documents());
    return n;
  }

  /// The engine merges an index of several segments when it is opened. A
  /// search that starts during the open waits for it.
  @override
  Future<void> startMerge() async {
    final dir = await SeforimBackend.userIndexDir();
    await _filesSettled(dir);
    await updateUserDocuments(merge: false);
    await _filesSettled(dir);
    final open = await _open;
    final reopened = _backend._opening = () async {
      await _backend._openUserIndex(open.lib, deleted: false);
      return open;
    }();
    try {
      await reopened;
    } catch (_) {
      if (identical(open, _backend._ready)) await _backend.close();
      rethrow;
    }
  }

  /// The engine goes on merging for a moment after a commit. A write deletes
  /// only the files no merge reads, and an open sees only those there by then.
  /// Files that never stop changing are not waited for longer than a minute.
  static Future<void> _filesSettled(String path) => Isolate.run(() async {
    Map<String, int> sizes() => {
      for (final file in Directory(path).listSync())
        file.path: file.statSync().size,
    };
    final waited = Stopwatch()..start();
    for (
      var before = const <String, int>{}, now = sizes();
      !mapEquals(before, now) && waited.elapsed < const Duration(minutes: 1);
      now = sizes()
    ) {
      before = now;
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  });

  /// Waited for here, not by the write itself: there the searches would wait.
  static Future<void> _mergeEnded() async {
    final dir = await SeforimBackend.userIndexDir();
    await Isolate.run(() async {
      final index = SeforimIndex.openReadOnly(dir);
      try {
        while (index.backgroundMergeRunning) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      } finally {
        index.closeAndWait();
      }
    });
  }
}
