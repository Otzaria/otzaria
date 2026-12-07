import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';

import 'dart:async';
import 'dart:isolate';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/models/books.dart';
import 'package:tzurat_hadaf/tzurat_hadaf.dart';

import 'talmud_daf_repository.dart';
import 'daf_source_coverage.dart';

import 'package:otzaria/utils/file/native_sha256.dart';

import '../utils/talmud_daf_locator.dart';

class TalmudDafAvailability {
  static final changes = ValueNotifier<int>(0);
  static Set<String> _titles = const {};
  static Set<(int, String)> _sourceBooks = const {};
  static String? _path;
  static Future<void>? _loading;
  static bool _loaded = false, _observing = false;
  static int _generation = 0;
  static final _lifecycle = _AvailabilityLifecycle();

  static Future<String> databasePath() async => p.join(
    await AppPaths.getDataRootPath(),
    'page_layouts',
    kTalmudDafDbFileName,
  );

  static void _signal() => scheduleMicrotask(() => changes.value++);

  static void invalidate() {
    _generation++;
    _titles = const {};
    _sourceBooks = const {};
    _loading = null;
    _loaded = false;
    _signal();
  }

  static Future<void> ensureLoaded() async {
    final trusted = TalmudDafRepository.trustedCoverage;
    if (trusted.isEmpty) return;
    final String path;
    try {
      path = await databasePath();
    } catch (_) {
      _titles = const {};
      _sourceBooks = const {};
      _loaded = true;
      _signal();
      return;
    }
    if (_path != path) {
      invalidate();
      _path = path;
    }
    if (_loaded) return;
    if (_loading != null) return _loading!;
    final generation = _generation;
    final job =
        Isolate.run(() async {
          final coverage = trusted[await sha256OfFileFast(path)];
          if (coverage == null) {
            return (titles: <String>{}, books: <(int, String)>{});
          }
          final db = DafDatabase.open(path);
          try {
            final sourceFree = coverage.pages.values.every(
              (runs) => runs.every((run) => run.source == null),
            );
            return (
              titles: {
                for (final t in db.tracts)
                  if (t.pages > 0 && sourceFree) t.name,
              },
              books: {
                for (final p in db.allPages())
                  for (final run
                      in coverage.pages[DafSourceCoverage.pageKey(
                            p.tract,
                            p.page,
                          )] ??
                          <DafCoveredRun>[])
                    if (run.source != null)
                      (run.source!.bookId, run.source!.title),
              },
            );
          } finally {
            db.close();
          }
        }).then<void>(
          (titles) {
            if (generation != _generation || _path != path) return;
            _titles = Set.unmodifiable(titles.titles);
            _sourceBooks = Set.unmodifiable(titles.books);
            _loaded = true;
            _signal();
          },
          onError: (Object error, StackTrace stack) {
            if (generation != _generation || _path != path) return;
            _titles = const {};
            _sourceBooks = const {};
            _loaded = true;
            _signal();
          },
        );
    _loading = job;
    try {
      await job;
    } finally {
      if (identical(_loading, job)) _loading = null;
    }
  }

  static bool isCandidate(Book book) =>
      book is TextBook &&
      book.isOfficialLibraryBook &&
      book.versionTitle == null;

  static bool supports(Book book) {
    if (!isCandidate(book) || TalmudDafRepository.trustedCoverage.isEmpty) {
      return false;
    }
    if (!_observing) {
      WidgetsBinding.instance.addObserver(_lifecycle);
      _observing = true;
    }
    final root = AppPaths.cachedDataRootPath;
    if (root != null &&
        _path != null &&
        _path != p.join(root, 'page_layouts', kTalmudDafDbFileName)) {
      invalidate();
    }
    if (!_loaded) unawaited(ensureLoaded());
    return (book is TextBook &&
            book.id != null &&
            _sourceBooks.contains((book.id!, book.title))) ||
        (isTalmudBavliBook(book) && _titles.contains(book.title.trim()));
  }

  static Future<bool> canOpen(TextBook book, List<TocEntry> toc) async {
    if (!isCandidate(book) || TalmudDafRepository.trustedCoverage.isEmpty) {
      return false;
    }
    await ensureLoaded();
    if (!supports(book)) return false;
    TalmudDafRepository? repository;
    try {
      repository = await TalmudDafRepository.acquire(await databasePath());
      return await locateTalmudDaf(book, 0, repository, toc: toc) != null;
    } catch (_) {
      return false;
    } finally {
      await repository?.release();
    }
  }
}

class _AvailabilityLifecycle extends WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      TalmudDafAvailability.invalidate();
      unawaited(TalmudDafAvailability.ensureLoaded());
    }
  }
}
