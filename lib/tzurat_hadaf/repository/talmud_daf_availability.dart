import 'package:otzaria/data/constants/database_constants.dart';

import 'integrated_page_database.dart';

import 'dart:async';
import 'dart:isolate';

import 'package:flutter/widgets.dart';
import 'package:otzaria/models/books.dart';

import 'talmud_daf_repository.dart';
import 'daf_source_coverage.dart';

import '../utils/talmud_daf_locator.dart';

class TalmudDafAvailability {
  static final changes = ValueNotifier<int>(0);
  static Set<(int, String)> _sourceBooks = const {};
  static String? _path;
  static Future<void>? _loading;
  static final _pendingReads = <Future<void>>{};
  static bool _loaded = false, _observing = false;
  static int _generation = 0;
  static final _lifecycle = _AvailabilityLifecycle();

  static Future<String> databasePath() async =>
      DatabaseConstants.getDatabasePath();

  static void _signal() => scheduleMicrotask(() => changes.value++);

  static void invalidate() {
    _generation++;
    _sourceBooks = const {};
    _loading = null;
    _loaded = false;
    _signal();
  }

  static Future<void> ensureLoaded() async {
    if (TalmudDafRepository.libraryWriting) return;
    final String path;
    try {
      path = await databasePath();
    } catch (_) {
      _sourceBooks = const {};
      _loaded = true;
      _signal();
      return;
    }
    if (TalmudDafRepository.libraryWriting) return;
    if (_path != path) {
      invalidate();
      _path = path;
    }
    if (_loaded) return;
    if (_loading != null) return _loading!;
    final generation = _generation;
    final job =
        Isolate.run(() {
          final index = readIntegratedPageIndex(path);
          return (
            titles: <String>{},
            books: <(int, String)>{
              for (final runs
                  in index?.coverage.pages.values ?? <List<DafCoveredRun>>[])
                for (final run in runs)
                  if (run.source != null)
                    (run.source!.bookId, run.source!.title),
            },
          );
        }).then<void>(
          (titles) {
            if (generation != _generation || _path != path) return;
            _sourceBooks = Set.unmodifiable(titles.books);
            _loaded = true;
            _signal();
          },
          onError: (Object error, StackTrace stack) {
            if (generation != _generation || _path != path) return;
            _sourceBooks = const {};
            _loaded = true;
            _signal();
          },
        );
    _pendingReads.add(job);
    _loading = job;
    try {
      await job;
    } finally {
      _pendingReads.remove(job);
      if (identical(_loading, job)) _loading = null;
    }
  }

  static Future<void> waitForReads() async {
    await Future.wait(_pendingReads.toList());
  }

  static bool isCandidate(Book book) =>
      book is TextBook &&
      book.isOfficialLibraryBook &&
      book.versionTitle == null;

  static bool supports(Book book) {
    if (!isCandidate(book)) {
      return false;
    }
    if (!_observing) {
      WidgetsBinding.instance.addObserver(_lifecycle);
      _observing = true;
    }
    if (_path != null && _path != DatabaseConstants.getDatabasePath()) {
      invalidate();
    }
    if (!_loaded) unawaited(ensureLoaded());
    return book is TextBook &&
        book.id != null &&
        _sourceBooks.contains((book.id!, book.title));
  }

  static Future<bool> canOpen(TextBook book, List<TocEntry> toc) async {
    if (!isCandidate(book)) {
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
