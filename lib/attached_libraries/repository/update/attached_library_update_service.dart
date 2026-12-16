import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, debugPrint, visibleForTesting;
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/attached_libraries/models/attached_library.dart';
import 'package:otzaria/attached_libraries/models/attached_library_update_source.dart';
import 'package:otzaria/attached_libraries/models/attached_library_update_status.dart';
import 'package:otzaria/attached_libraries/models/attached_update_manifest.dart';
import 'package:otzaria/attached_libraries/models/official_attached_library.dart';
import 'package:otzaria/attached_libraries/repository/attached_libraries_repository.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_probe.dart';
import 'package:otzaria/attached_libraries/repository/attached_library_store.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_update_artifact_builder.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_update_artifact_planner.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_update_downloader.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_update_fetcher.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_update_file_swap.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_update_host_policy.dart';
import 'package:otzaria/attached_libraries/repository/update/official_offline_package.dart';
import 'package:otzaria/empty_library/services/library_package/package_folder.dart';
import 'package:otzaria/attached_libraries/repository/update/attached_update_signature.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/core/error_log_file.dart';
import 'package:otzaria/core/update_check_frequency.dart';
import 'package:otzaria/empty_library/services/library_space_estimate.dart'
    show isSameVolume;
import 'package:otzaria/migration/database/journal_mode.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/utils/file/disk_free_space.dart';
import 'package:otzaria/utils/file/native_sha256.dart';
import 'package:otzaria/utils/file/zstd_library.dart';
import 'package:path/path.dart' as p;
import 'package:seforim_library_updater/seforim_library_updater.dart'
    show PatchDownloadException, withFileOperationLock;

export 'official_offline_package.dart' show OfficialPackageResult;

class _BadSignature implements Exception {
  const _BadSignature();
}

class _NotEnoughSpace implements Exception {
  final int requiredBytes;
  const _NotEnoughSpace(this.requiredBytes);
}

class _UpdateFailure implements Exception {
  final AttachedUpdateError error;
  const _UpdateFailure(this.error);
}

/// בדיקה, הורדה והתקנה של עדכונים למסדים מצורפים.
///
/// Holds the per-database status (keyed by file path) that the settings card
/// shows. Nothing is fetched for a database without a pinned source, with a
/// changed source, in offline mode, or with software/book updates disabled.
class AttachedLibraryUpdateService {
  AttachedLibraryUpdateService({
    AttachedLibrariesRepository? repository,
    AttachedUpdateFetcher? fetcher,
    this.downloader = const AttachedUpdateDownloader(),
    this.planner = const AttachedUpdateArtifactPlanner(),
    Future<AttachedLibraryProbeResult> Function(String path)? probe,
    this.swap = const AttachedUpdateFileSwap(),
    Future<DiskSpaceInfo> Function(String path)? diskSpace,
    Future<String> Function()? workDirectory,
    bool Function()? isOfflineMode,
    bool Function()? areUpdatesEnabled,
    bool Function()? isAutoCheckDue,
    Future<void> Function()? recordCheck,
    bool? isAndroid,
    this._store = const AttachedLibraryStore(),
    DateTime Function()? now,
    Future<String> Function()? dropDirectory,
    DynamicLibrary Function()? openZstd,
  }) : _repositoryOverride = repository,
       _openZstd = openZstd ?? openZstandardLib,
       _now = now ?? DateTime.now,
       _dropDirectory = dropDirectory ?? defaultDropDirectory,
       _fetcher = fetcher ?? AttachedUpdateFetcher(),
       _probe = probe ?? AttachedLibraryProbe.probe,
       _diskSpace = diskSpace ?? getDiskSpaceInfo,
       _workDirectory = workDirectory ?? _defaultWorkDirectory,
       _isOfflineMode = isOfflineMode ?? _readOfflineMode,
       _areUpdatesEnabled = areUpdatesEnabled ?? _readUpdatesEnabled,
       _isAutoCheckDue = isAutoCheckDue ?? _readAutoCheckDue,
       _recordCheck = recordCheck ?? _writeLastCheck,
       _isAndroid = isAndroid ?? Platform.isAndroid;

  static AttachedLibraryUpdateService instance = AttachedLibraryUpdateService();

  final AttachedLibrariesRepository? _repositoryOverride;
  final AttachedUpdateFetcher _fetcher;
  final AttachedUpdateDownloader downloader;
  final AttachedUpdateArtifactPlanner planner;
  final Future<AttachedLibraryProbeResult> Function(String path) _probe;
  final AttachedUpdateFileSwap swap;
  final Future<DiskSpaceInfo> Function(String path) _diskSpace;
  final Future<String> Function() _workDirectory;
  final bool Function() _isOfflineMode;
  final bool Function() _areUpdatesEnabled;
  final bool Function() _isAutoCheckDue;
  final Future<void> Function() _recordCheck;
  final bool _isAndroid;
  final AttachedLibraryStore _store;
  final DateTime Function() _now;
  final Future<String> Function() _dropDirectory;
  final DynamicLibrary Function() _openZstd;

  /// Free-space headroom kept on each volume beyond the artifact itself.
  static const spaceMargin = 32 * 1024 * 1024;

  final _statuses = ValueNotifier<Map<String, AttachedUpdateStatus>>(const {});
  final _statusOrigins = <String, AttachedLibrary>{};
  final _cancelTokens = <String, AttachedUpdateCancelToken>{};
  final _observedOfficialPublications = <String>{};
  bool _pendingRestored = false;
  Future<void> _installQueue = Future.value();

  AttachedLibrariesRepository get _repository =>
      _repositoryOverride ?? AttachedLibrariesRepository.instance;

  ValueListenable<Map<String, AttachedUpdateStatus>> get statuses => _statuses;

  AttachedUpdateStatus statusOf(AttachedLibrary library) =>
      _statuses.value[library.path] ?? const AttachedUpdateIdle();

  /// מצב שמור ששייך למסד ולגרסה הרשומים כרגע.
  AttachedUpdateStatus statusForMetadata(AttachedLibrary library) =>
      _sameUpdateOrigin(library, _statusOrigins[library.path]) &&
          isEligible(library)
      ? statusOf(library)
      : const AttachedUpdateIdle();

  static bool _sameUpdateOrigin(
    AttachedLibrary first,
    AttachedLibrary? second,
  ) =>
      second != null &&
      first.addedAt == second.addedAt &&
      first.slug == second.slug &&
      first.fingerprint == second.fingerprint &&
      first.official == second.official &&
      sourceOf(first) == sourceOf(second) &&
      first.updateSourceMismatch == second.updateSourceMismatch;

  bool _isCurrent(AttachedLibrary library) {
    final current = _repository.libraries
        .where((entry) => p.equals(entry.path, library.path))
        .firstOrNull;
    return current?.isOk == true && _sameUpdateOrigin(library, current);
  }

  static Future<String> _defaultWorkDirectory() async =>
      p.join(await AppPaths.getAttachedLibrariesCopyPath(), '.updates');

  static bool _readOfflineMode() =>
      Settings.getValue<bool>(SettingsRepository.keyOfflineMode) ?? false;

  static bool _readUpdatesEnabled() =>
      Settings.getValue<bool>(
        SettingsRepository.keySoftwareAndBookUpdatesEnabled,
      ) ??
      true;

  /// The official library check also requires auto-sync and its cadence.
  static bool _readAutoCheckDue() =>
      (Settings.getValue<bool>(SettingsRepository.keyAutoSync) ?? true) &&
      isAutoUpdateCheckDue(
        SettingsRepository.keyLastAttachedLibraryUpdateCheck,
      );

  static Future<void> _writeLastCheck() => recordSuccessfulUpdateCheck(
    SettingsRepository.keyLastAttachedLibraryUpdateCheck,
  );

  /// מקור העדכון: של מסד רשמי — מהקטלוג שבקוד בלבד; של מסד אחר — הנעוץ.
  static AttachedLibraryUpdateSource? sourceOf(AttachedLibrary library) =>
      switch (library.official) {
        final official? => OfficialAttachedLibraries.byId(
          official.libraryId,
        )?.source,
        null => library.updateSource,
      };

  static bool isEligible(AttachedLibrary library) =>
      library.isOk &&
      sourceOf(library) != null &&
      (library.official != null || !library.updateSourceMismatch);

  /// הבדיקה האוטומטית (אחרי חשיפת החלון). Same gates as the official library
  /// check: not offline, updates enabled, auto-sync on, and due by cadence.
  /// A verified official copy is then updated without asking.
  Future<void> runScheduledCheck() async {
    if (_isOfflineMode() || !_areUpdatesEnabled() || !_isAutoCheckDue()) {
      return;
    }
    await restorePending();
    var reachedAll = true;
    for (final library in _repository.libraries.where(isEligible)) {
      final status = await check(library);
      if (status case AttachedUpdateFailed(
        error: AttachedUpdateError.network || AttachedUpdateError.hostRejected,
      )) {
        reachedAll = false;
      }
      if (library.isOfficial && status is AttachedUpdateAvailable) {
        await install(library);
      }
    }
    if (reachedAll) await _recordCheck();
  }

  /// בדיקה ידנית או אוטומטית של מסד אחד.
  Future<AttachedUpdateStatus> check(AttachedLibrary library) async {
    final current = statusOf(library);
    if (current.isRunning) return current;
    final blocked = _blockedReason(library);
    if (blocked != null) {
      return _set(library.path, AttachedUpdateFailed(blocked));
    }
    final source = sourceOf(library)!;
    final checking = AttachedUpdateChecking();
    _set(library.path, checking, origin: library);
    bool isCurrent() =>
        identical(_statuses.value[library.path], checking) &&
        _isCurrent(library);

    AttachedUpdateStatus finish(
      AttachedUpdateStatus status, {
      AttachedLibrary? adopted,
    }) {
      if (identical(_statuses.value[library.path], checking)) {
        final origin = adopted ?? library;
        if (_isCurrent(origin)) {
          return _set(library.path, status, origin: origin);
        }
        _clearStatus(library.path);
      }
      return const AttachedUpdateIdle();
    }

    try {
      final signed = await _fetcher.fetchSignedManifest(source.manifestUrl);
      final offer = await _verify(signed.manifest, signed.signature, source);
      if (!isCurrent()) return finish(const AttachedUpdateIdle());
      final installed = int.tryParse(library.fingerprint?.dbVersion ?? '');
      if (offer.manifest.libraryId != source.libraryId || installed == null) {
        throw const _UpdateFailure(AttachedUpdateError.notApplicable);
      }
      // עותק רשמי שהשתנה מחוץ לתוכנה: מאומץ רק אם הוא בדיוק הקובץ המלא החתום.
      if (library.official case final official?
          when official.dbVersion != installed || !official.verified) {
        await _savePending(library.path, null);
        final adopted = await adoptIfSignedMatch(library.path, offer);
        if (adopted != null) {
          return finish(const AttachedUpdateUpToDate(), adopted: adopted);
        }
        return finish(
          AttachedUpdateFailed(
            AttachedUpdateError.integrityMismatch,
            offer: offer,
          ),
        );
      }
      if (offer.dbVersion <= installed) {
        await _savePending(library.path, null);
        return finish(const AttachedUpdateUpToDate());
      }
      final planned = await _planned(offer, library.path, installed);
      if (!isCurrent()) return finish(const AttachedUpdateIdle());
      await _savePending(library.path, offer);
      return finish(AttachedUpdateAvailable(planned));
    } catch (e, st) {
      _log(
        'check ${library.slug} (${Uri.tryParse(source.manifestUrl)?.host})',
        e,
        st,
      );
      return finish(AttachedUpdateFailed(errorOf(e)));
    }
  }

  /// מתקין את העדכון שהמשתמש אישר, או עדכון של עותק רשמי (בלי אישור).
  /// [forceFull] — עותק רשמי שאינו תואם לגרסתו מוחלף בקובץ המלא.
  Future<void> install(AttachedLibrary requested, {bool forceFull = false}) =>
      _oneAtATime(() => _install(requested, forceFull: forceFull));

  /// עדכון, הורדה רשמית וייבוא לא-מקוון עשויים לכתוב לאותו קובץ staged.
  Future<T> _oneAtATime<T>(Future<T> Function() run) {
    final result = _installQueue.then((_) => run());
    _installQueue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<void> _install(
    AttachedLibrary requested, {
    bool forceFull = false,
  }) async {
    final path = requested.path;
    final currentStatus = statusOf(requested);
    final offer = currentStatus.offer;
    if (offer == null || currentStatus.isRunning) return;
    AttachedUpdateStatus? activeStatus = currentStatus;
    bool ownsStatus() =>
        activeStatus != null && identical(_statuses.value[path], activeStatus);

    void report(AttachedUpdateStatus status) {
      if (!ownsStatus()) return;
      activeStatus = status;
      _set(path, status);
    }

    final library = _repository.libraries
        .where((l) => p.equals(l.path, path))
        .firstOrNull;
    if (library == null || !_sameUpdateOrigin(requested, library)) return;
    final blocked = _blockedReason(library);
    if (blocked != null) {
      _set(path, AttachedUpdateFailed(blocked, offer: offer));
      return;
    }
    final source = sourceOf(library)!;
    final official = library.official;
    final manifest = offer.manifest;
    // קובץ מקושר של המשתמש לעולם אינו נכתב: העדכון מותקן כעותק מנוהל.
    final migrate =
        official != null && library.mode == AttachedLibraryMode.link;
    final target = migrate
        ? await _repository.officialPathFor(official.libraryId)
        : path;
    if (!ownsStatus()) return;
    final cancel = AttachedUpdateCancelToken();
    _cancelTokens[path] = cancel;
    report(
      AttachedUpdateInProgress(offer, phase: AttachedUpdatePhase.download),
    );
    final staged = AttachedUpdateFileSwap.stagedPathFor(target);
    String? combined;
    var keepPartial = false;
    void settle(AttachedUpdateStatus status) {
      if (!ownsStatus()) return;
      if (_isCurrent(library)) {
        report(status);
      } else {
        _clearStatus(path);
      }
    }

    try {
      // The approved offer is re-verified against the pinned key.
      final verified = await _verify(
        offer.manifestBytes,
        offer.signature,
        source,
      );
      await _repository.recoverInterruptedUpdates(swap: swap);
      if (!await File(path).exists()) {
        throw const _UpdateFailure(AttachedUpdateError.fileMissing);
      }
      // The version on disk, not the cached fingerprint: a stale cache
      // would let an older signed manifest replace a newer file.
      final onDisk = await _probe(path);
      final installed = int.tryParse(onDisk.fingerprint?.dbVersion ?? '');
      if (installed == null) {
        throw const _UpdateFailure(AttachedUpdateError.notApplicable);
      }
      if (forceFull) {
        // מניפסט ישן מהגרסה שהותקנה אינו מוריד אותה לאחור.
        if (official == null ||
            verified.manifest.libraryId != official.libraryId ||
            verified.manifest.dbVersion < official.dbVersion) {
          throw const _UpdateFailure(AttachedUpdateError.notApplicable);
        }
        final adopted = await adoptIfSignedMatch(path, verified);
        if (adopted != null) {
          if (!ownsStatus()) return;
          await _savePending(path, null);
          if (ownsStatus() && _isCurrent(adopted)) {
            _set(
              path,
              AttachedUpdateInstalled(manifest.dbVersion),
              origin: adopted,
            );
          }
          return;
        }
      } else {
        // Already installed (e.g. the file was replaced by hand): nothing to offer.
        if (installed >= verified.manifest.dbVersion) {
          if (!ownsStatus()) return;
          await _savePending(path, null);
          report(const AttachedUpdateIdle());
          return;
        }
        verified.manifest.checkApplicable(
          pinned: source,
          installedDbVersion: '$installed',
        );
        if (official != null) {
          report(
            AttachedUpdateInProgress(
              offer,
              phase: AttachedUpdatePhase.assemble,
            ),
          );
          await _checkOfficialIntegrity(path, official, installed);
        }
      }
      await Directory(p.dirname(target)).create(recursive: true);
      await _ensureWritable(staged);
      final full = AttachedUpdatePlan(verified.manifest.full);
      var installedArtifact = full.artifact;
      combined = await _downloadCachedFull(
        target,
        library.slug,
        verified.manifest,
        staged: staged,
        cancel: cancel,
        offer: offer,
        report: report,
      );
      if (combined == null) {
        final plan = forceFull
            ? full
            : await planner.plan(
                verified.manifest,
                installedPath: path,
                installedDbVersion: installed,
              );
        final reporters = _reporters(offer, report);
        Future<String> preparePlan(AttachedUpdatePlan selected) async {
          final inputPath = await _combinedPathFor(
            target,
            library.slug,
            manifest,
            selected,
          );
          combined = inputPath;
          await ensureSpace(
            selected.artifact,
            staged: staged,
            combined: inputPath,
          );
          return inputPath;
        }

        Future<void> downloadPlan(
          AttachedUpdatePlan selected,
          String inputPath,
        ) async {
          await downloader.download(
            selected.artifact,
            combinedPath: inputPath,
            outputPath: staged,
            basePath: selected.isDelta ? path : null,
            cancel: cancel,
            onProgress: reporters.onProgress,
            onExtractionProgress: reporters.onExtraction,
            onWaitingForWifi: reporters.onWaitingForWifi,
          );
          installedArtifact = selected.artifact;
        }

        final inputPath = await preparePlan(plan);
        try {
          await downloadPlan(plan, inputPath);
        } catch (e, st) {
          // דלתא חסרה או פגומה חוזרת למלא; ניתוק ושגיאת מדיניות אינם חוזרים.
          final canFallBack = switch (e) {
            AttachedUpdateHttpException(statusCode: HttpStatus.notFound) =>
              true,
            AttachedUpdateCancelled() => false,
            _ =>
              errorOf(e) != AttachedUpdateError.network &&
                  errorOf(e) != AttachedUpdateError.hostRejected,
          };
          if (!plan.isDelta || cancel.isCancelled || !canFallBack) rethrow;
          _log('delta ${library.slug}', e, st);
          await _deleteQuietly(inputPath);
          await downloadPlan(full, await preparePlan(full));
        }
      }
      if (cancel.isCancelled || !ownsStatus()) {
        throw const AttachedUpdateCancelled();
      }
      _cancelTokens.remove(path);
      report(
        AttachedUpdateInProgress(offer, phase: AttachedUpdatePhase.install),
      );

      if (official == null) await _normalizeJournal(staged);
      bool accept(AttachedLibraryProbeResult result) => official != null
          ? acceptsOfficial(
              result,
              libraryId: official.libraryId,
              dbVersion: manifest.dbVersion,
            )
          : acceptsInstalled(
              result,
              pinned: source,
              dbVersion: manifest.dbVersion,
            );
      // Rejecting here leaves the old file untouched.
      if (!accept(await _probe(staged))) {
        throw const AttachedUpdateVerificationFailed();
      }
      final installedOfficial = official == null
          ? null
          : AttachedOfficialInstall(
              libraryId: official.libraryId,
              dbVersion: manifest.dbVersion,
              sha256: installedArtifact.sha256,
            );
      if (!ownsStatus()) return;
      if (migrate) {
        final updated = await _repository.installOfficial(
          staged,
          official: installedOfficial!,
          accept: accept,
          replacing: library,
          swap: swap,
        );
        if (!ownsStatus()) return;
        await _savePending(path, null);
        if (!ownsStatus()) return;
        _clearStatus(path);
        if (_isCurrent(updated) &&
            !_sameUpdateOrigin(updated, _statusOrigins[target])) {
          _set(
            target,
            AttachedUpdateInstalled(manifest.dbVersion),
            origin: updated,
          );
        }
        return;
      }
      final updated = await _repository.installUpdate(
        library,
        staged,
        accept: accept,
        swap: swap,
        official: installedOfficial,
      );
      if (!ownsStatus()) return;
      await _savePending(path, null);
      if (ownsStatus() && _isCurrent(updated)) {
        _set(
          path,
          AttachedUpdateInstalled(manifest.dbVersion),
          origin: updated,
        );
      }
    } on AttachedUpdateCancelled {
      settle(AttachedUpdateAvailable(offer));
    } catch (e, st) {
      _log('install ${library.slug}', e, st);
      final error = errorOf(e);
      // נעילה מתגלה רק אחרי הורדה שאומתה; הניסיון החוזר ממשיך ממנה (#6740).
      keepPartial =
          error == AttachedUpdateError.network ||
          error == AttachedUpdateError.fileLocked;
      final stillValid =
          error != AttachedUpdateError.notApplicable &&
          error != AttachedUpdateError.badSignature;
      if (!stillValid && ownsStatus()) await _savePending(path, null);
      settle(
        AttachedUpdateFailed(
          error,
          offer: stillValid ? offer : null,
          requiredBytes: e is _NotEnoughSpace ? e.requiredBytes : null,
        ),
      );
    } finally {
      activeStatus = null;
      _cancelTokens.remove(path);
      await _deleteQuietly(staged);
      if (combined case final inputPath? when !keepPartial) {
        await _deleteQuietly(inputPath);
      }
    }
  }

  /// Stops a running download; the offer stays available.
  void cancel(AttachedLibrary library) => _cancelTokens[library.path]?.cancel();

  /// מסד שהוסר: עוצר עדכון או הורדה רשמית לאותו נתיב ומוחק את מצבם.
  Future<void> forget(AttachedLibrary library) async {
    final path = library.path;
    _cancelTokens[path]?.cancel();
    for (final entry in OfficialAttachedLibraries.catalog) {
      if (p.equals(await _repository.officialPathFor(entry.libraryId), path)) {
        cancelOfficial(entry.libraryId);
      }
    }
    _clearStatus(path);
    await _savePending(path, null);
    if (library.official case final official? when official.verified) {
      unawaited(_rememberOfficialPublication(official.libraryId));
    }
  }

  /// מוחק הורדות עבודה של גרסאות קודמות כשהן אינן בשימוש.
  static Future<void> _pruneKeptDownloads(
    String directory,
    String slug,
    int version,
  ) async {
    final kept = RegExp(
      '^${RegExp.escape(slug)}-(\\d+)(?:-from\\d+)?\\.download\$',
    );
    try {
      await for (final entity in Directory(
        directory,
      ).list(followLinks: false)) {
        if (entity is! File) continue;
        final savedVersion = kept.firstMatch(p.basename(entity.path))?[1];
        if (savedVersion == null || savedVersion == '$version') continue;
        try {
          await withFileOperationLock(
            entity.path,
            () => _deleteQuietly(entity.path),
          );
        } on PatchDownloadException catch (e) {
          debugPrint('[AttachedUpdates] could not lock ${entity.path}: $e');
        }
      }
    } on FileSystemException catch (e) {
      debugPrint('[AttachedUpdates] could not prune downloads of $slug: $e');
    }
  }

  /// מפתח המצב של הצעת הורדה למסד רשמי שאינו מותקן; אינו מתנגש בנתיב.
  static String officialKey(String libraryId) => 'official:$libraryId';

  AttachedUpdateStatus officialStatusOf(String libraryId) =>
      _statuses.value[officialKey(libraryId)] ?? const AttachedUpdateIdle();

  /// מסדים רשמיים פעילים שאין להם עותק רשמי מותקן.
  static List<OfficialAttachedLibrary> notInstalledOfficial(
    List<AttachedLibrary> libraries,
  ) => [
    for (final entry in OfficialAttachedLibraries.catalog)
      if (entry.isActive &&
          !libraries.any((l) => l.official?.libraryId == entry.libraryId))
        entry,
  ];

  /// בודק זמינות וגודל הורדה בפתיחת כרטיס המסדים או דיאלוג ההגדרה.
  /// סירוב ישן למסד שטרם פורסם מסתיר את ההצעה, והבדיקה מגלה מתי להציג
  /// אותה בשורה המצומצמת.
  Future<void> checkOfficialOffers() async {
    final declined = _store.loadDeclinedOfficial();
    final published = publishedOfficial();
    for (final entry in notInstalledOfficial(_repository.libraries)) {
      if (declined.contains(entry.libraryId) &&
          published.contains(entry.libraryId)) {
        continue;
      }
      final key = officialKey(entry.libraryId);
      final current = officialStatusOf(entry.libraryId);
      if (current.isRunning || current is AttachedUpdateAvailable) continue;
      final blocked = _networkBlockedReason();
      if (blocked != null) {
        _set(key, AttachedUpdateFailed(blocked));
        continue;
      }
      _set(key, const AttachedUpdateChecking());
      try {
        final source = entry.source!;
        final signed = await _fetcher.fetchSignedManifest(source.manifestUrl);
        final offer = await _verify(signed.manifest, signed.signature, source);
        if (offer.manifest.libraryId != entry.libraryId) {
          throw const _UpdateFailure(AttachedUpdateError.notApplicable);
        }
        await _rememberOfficialPublication(entry.libraryId);
        _set(key, AttachedUpdateAvailable(offer));
      } catch (e, st) {
        _log('official offer ${entry.libraryId}', e, st);
        _set(key, AttachedUpdateFailed(errorOf(e)));
      }
    }
  }

  /// מוריד את המסד הרשמי ומתקין אותו כעותק מנוהל, אחרי אימות החתימה
  /// במפתח שבקוד וה-sha256 שבמניפסט.
  Future<void> installOfficial(OfficialAttachedLibrary entry) =>
      _oneAtATime(() => _installOfficial(entry));

  Future<void> _installOfficial(OfficialAttachedLibrary entry) async {
    final key = officialKey(entry.libraryId);
    final status = officialStatusOf(entry.libraryId);
    final offer = status.offer;
    final source = entry.source;
    if (offer == null || status.isRunning || source == null) return;
    final blocked = _networkBlockedReason();
    if (blocked != null) {
      _set(key, AttachedUpdateFailed(blocked, offer: offer));
      return;
    }
    final cancel = AttachedUpdateCancelToken();
    _cancelTokens[key] = cancel;
    _set(
      key,
      AttachedUpdateInProgress(offer, phase: AttachedUpdatePhase.download),
    );
    String? staged;
    String? combined;
    var keepPartial = false;
    try {
      final manifest = (await _verify(
        offer.manifestBytes,
        offer.signature,
        source,
      )).manifest;
      if (manifest.libraryId != entry.libraryId) {
        throw const _UpdateFailure(AttachedUpdateError.notApplicable);
      }
      final target = await _repository.officialPathFor(entry.libraryId);
      if (await File(target).exists()) {
        final onDisk = await _probe(target);
        final version = int.tryParse(onDisk.fingerprint?.dbVersion ?? '');
        if (onDisk.slug == entry.libraryId &&
            version != null &&
            version > manifest.dbVersion) {
          throw const AttachedOfficialOlderVersion();
        }
        if (await adoptIfSignedMatch(target, offer) != null) {
          await _store.setOfficialDeclined(entry.libraryId, declined: false);
          _set(key, AttachedUpdateInstalled(manifest.dbVersion));
          return;
        }
      }
      await Directory(p.dirname(target)).create(recursive: true);
      staged = AttachedUpdateFileSwap.stagedPathFor(target);
      await _ensureWritable(staged);
      void report(AttachedUpdateStatus status) {
        _set(key, status);
      }

      combined = await _downloadCachedFull(
        target,
        entry.libraryId,
        manifest,
        staged: staged,
        cancel: cancel,
        offer: offer,
        report: report,
      );
      if (combined == null) {
        final plan = AttachedUpdatePlan(manifest.full);
        combined = await _combinedPathFor(
          target,
          entry.libraryId,
          manifest,
          plan,
        );
        await ensureSpace(manifest.full, staged: staged, combined: combined);
        final reporters = _reporters(offer, report);
        await downloader.download(
          manifest.full,
          combinedPath: combined,
          outputPath: staged,
          cancel: cancel,
          onProgress: reporters.onProgress,
          onExtractionProgress: reporters.onExtraction,
          onWaitingForWifi: reporters.onWaitingForWifi,
        );
      }
      if (cancel.isCancelled) throw const AttachedUpdateCancelled();
      _cancelTokens.remove(key);
      _set(
        key,
        AttachedUpdateInProgress(offer, phase: AttachedUpdatePhase.install),
      );
      bool accept(AttachedLibraryProbeResult result) => acceptsOfficial(
        result,
        libraryId: entry.libraryId,
        dbVersion: manifest.dbVersion,
      );
      if (!accept(await _probe(staged))) {
        throw const AttachedUpdateVerificationFailed();
      }
      await _repository.installOfficial(
        staged,
        official: AttachedOfficialInstall(
          libraryId: entry.libraryId,
          dbVersion: manifest.dbVersion,
          sha256: manifest.full.sha256,
        ),
        accept: accept,
        swap: swap,
      );
      await _store.setOfficialDeclined(entry.libraryId, declined: false);
      _set(key, AttachedUpdateInstalled(manifest.dbVersion));
    } on AttachedUpdateCancelled {
      _set(key, AttachedUpdateAvailable(offer));
    } catch (e, st) {
      _log('install official ${entry.libraryId}', e, st);
      final error = errorOf(e);
      // נעילה מתגלה רק אחרי הורדה שאומתה; הניסיון החוזר ממשיך ממנה (#6740).
      keepPartial =
          error == AttachedUpdateError.network ||
          error == AttachedUpdateError.fileLocked;
      final stillValid =
          error != AttachedUpdateError.notApplicable &&
          error != AttachedUpdateError.badSignature;
      _set(
        key,
        AttachedUpdateFailed(
          error,
          offer: stillValid ? offer : null,
          requiredBytes: e is _NotEnoughSpace ? e.requiredBytes : null,
        ),
      );
    } finally {
      _cancelTokens.remove(key);
      if (staged != null) await _deleteQuietly(staged);
      if (combined != null && !keepPartial) await _deleteQuietly(combined);
    }
  }

  /// מאמץ את הקובץ שב-[path] כעותק רשמי בגרסת [offer] בלי להוריד אותו: רק
  /// כשהמניפסט חתום במפתח שבקוד למזהה שלו, הקובץ מצהיר על אותו מזהה ואותה
  /// גרסה, וה-sha256 שלו (מחושב ב-isolate) שווה ל-`full.sha256`.
  Future<AttachedLibrary?> adoptIfSignedMatch(
    String path,
    AttachedUpdateOffer offer,
  ) async {
    final source = OfficialAttachedLibraries.byId(offer.manifest.libraryId)
        ?.source;
    if (source == null) return null;
    try {
      final manifest = (await _verify(
        offer.manifestBytes,
        offer.signature,
        source,
      )).manifest;
      if (manifest.libraryId != source.libraryId) return null;
      await _rememberOfficialPublication(manifest.libraryId);
      bool accept(AttachedLibraryProbeResult result) => acceptsOfficial(
        result,
        libraryId: manifest.libraryId,
        dbVersion: manifest.dbVersion,
      );
      final before = await _probe(path);
      if (!accept(before) ||
          await planner.installedSha256(path) != manifest.full.sha256) {
        return null;
      }
      return await _repository.adoptOfficial(
        path,
        official: AttachedOfficialInstall(
          libraryId: manifest.libraryId,
          dbVersion: manifest.dbVersion,
          sha256: manifest.full.sha256,
        ),
        // קובץ שהשתנה אחרי החישוב אינו מאומץ.
        accept: (result) =>
            accept(result) && result.fingerprint == before.fingerprint,
      );
    } catch (e, st) {
      _log('adopt $path', e, st);
      return null;
    }
  }

  /// ניסיון זיהוי חוזר של אותו קובץ בלי שינוי — לכל היותר פעם בתקופה זו.
  static const adoptionRetryInterval = Duration(days: 7);

  /// מזהה עותקים שצורפו ידנית (ייבוא או סריקת תיקייה) של מסד רשמי: מוריד את
  /// המניפסט החתום של הגרסה שהקובץ מצהיר עליה, ואם ה-sha256 תואם — מאמץ.
  /// בלי רשת או בלי רילייס לגרסה (404) הקובץ נשאר מסד אישי רגיל, בשקט.
  Future<void> adoptManualCopies() async {
    if (_networkBlockedReason() != null) return;
    final attempts = _loadAdoptionAttempts();
    var changed = false;
    for (final library in [..._repository.libraries]) {
      final entry = OfficialAttachedLibraries.byId(library.slug);
      final source = entry?.source;
      final fingerprint = library.fingerprint;
      final version = int.tryParse(fingerprint?.dbVersion ?? '');
      final url = version == null
          ? null
          : entry?.releaseManifestUrlFor(version);
      if (source == null || url == null || library.isOfficial) continue;
      if (library.status != AttachedLibraryStatus.ok &&
          library.status != AttachedLibraryStatus.duplicateSlug) {
        continue;
      }
      if (_repository.libraries.any(
        (l) => l.isOfficial && l.official!.libraryId == library.slug,
      )) {
        continue;
      }
      if (_recentlyTried(attempts[library.path], fingerprint!)) continue;
      try {
        final signed = await _fetcher.fetchSignedManifest(url);
        final offer = await _verify(signed.manifest, signed.signature, source);
        if (offer.manifest.dbVersion == version &&
            await adoptIfSignedMatch(library.path, offer) != null) {
          changed |= attempts.remove(library.path) != null;
          continue;
        }
      } on AttachedUpdateHttpException {
        // אין רילייס לגרסה: נרשם כניסיון, בלי שגיאה.
      } on AttachedUpdateNetworkException {
        continue; // ניתוק אינו נרשם — ננסה שוב בתהליך הבא.
      } catch (e, st) {
        _log('identify ${library.slug}', e, st);
      }
      attempts[library.path] = {
        'file': fingerprint.toJson(),
        'at': _now().millisecondsSinceEpoch,
      };
      changed = true;
    }
    if (changed) {
      await Settings.setValue<String>(
        SettingsRepository.keyOfficialAdoptionAttempts,
        jsonEncode(attempts),
      );
    }
  }

  bool _recentlyTried(Object? attempt, AttachedLibraryFingerprint file) {
    if (attempt is! Map) return false;
    if (AttachedLibraryFingerprint.fromJson(attempt['file']) != file) {
      return false;
    }
    final at = DateTime.fromMillisecondsSinceEpoch(
      (attempt['at'] as num?)?.toInt() ?? 0,
    );
    return _now().difference(at) < adoptionRetryInterval;
  }

  static Map<String, Object?> _loadAdoptionAttempts() {
    final raw = Settings.getValue<String>(
      SettingsRepository.keyOfficialAdoptionAttempts,
    );
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, Object?>.from(decoded) : {};
    } on FormatException {
      return {};
    }
  }

  /// מיקום האיסוף: מסייע ההורדה מניח כאן את חלקי `<name>-offline.tar.zst`
  /// ואת מניפסט החלקים, והתוכנה מתקינה אותם אחרי חשיפת החלון. ראו
  /// docs/attached_libraries_architecture.md.
  static Future<String> defaultDropDirectory() async =>
      p.join(await AppPaths.getAttachedLibrariesCopyPath(), 'להתקנה');

  /// חבילות במיקום האיסוף: חבילה שהותקנה, שכבר מותקנת או ישנה מהמותקנת
  /// נמחקת. חבילה שנדחתה נשארת, ואינה נפרסת שוב עד שקובציה משתנים.
  Future<Map<OfficialAttachedLibrary, OfficialPackageResult>>
  importDroppedPackages() => _oneAtATime(_importDroppedPackages);

  Future<Map<OfficialAttachedLibrary, OfficialPackageResult>>
  _importDroppedPackages() async {
    final results = <OfficialAttachedLibrary, OfficialPackageResult>{};
    final directory = await _dropDirectory();
    final folder = DirectoryPackageFolder(directory);
    final rejected = _loadRejectedPackages();
    var changed = false;
    for (final entry in OfficialAttachedLibraries.catalog) {
      final name = entry.offlinePackageName;
      if (name == null || !entry.isActive) continue;
      final files = await offlinePackageFiles(directory, name);
      final whole = p.join(directory, name);
      final splitManifest = p.join(directory, '$name.manifest.json');
      final groups = [
        (
          key: '$name:whole',
          files: files.where((path) => p.equals(path, whole)).toList(),
        ),
        (
          key: '$name:parts',
          files: files.where((path) => !p.equals(path, whole)).toList(),
        ),
      ];
      changed |= rejected.remove(name) != null;
      for (final group in groups) {
        if (group.files.isEmpty) {
          changed |= rejected.remove(group.key) != null;
          continue;
        }
        final snapshot = {
          for (final file in group.files)
            p.basename(file): await _dropFileStamp(file),
        };
        final stamp =
            snapshot.entries.map((e) => '${e.key}:${e.value}').toList()..sort();
        final encodedStamp = jsonEncode(stamp);
        if (rejected[group.key] == encodedStamp) continue;
        final selected = group.files.contains(splitManifest)
            ? splitManifest
            : (group.files..sort()).first;
        var consumed = const <PackageFileEntry>[];
        final result = await _importOfflinePackage(
          folder,
          name,
          selectedName: p.basename(selected),
          onExtracted: (files) => consumed = files,
        );
        if (result == OfficialPackageResult.installed ||
            result == OfficialPackageResult.alreadyInstalled ||
            result == OfficialPackageResult.olderVersion) {
          for (final file in consumed) {
            final path = folder.localPath(file);
            if (snapshot[file.name] case final previous?
                when await _dropFileStamp(path) == previous) {
              await _deleteQuietly(path);
            }
          }
          changed |= rejected.remove(group.key) != null;
        } else if (result != OfficialPackageResult.noSpace &&
            result != OfficialPackageResult.failed) {
          rejected[group.key] = encodedStamp;
          changed = true;
        }
        if (!results.containsKey(entry) ||
            result == OfficialPackageResult.installed) {
          results[entry] = result;
        }
      }
    }
    if (changed) {
      await Settings.setValue<String>(
        SettingsRepository.keyRejectedOfficialPackages,
        jsonEncode(rejected),
      );
    }
    return results;
  }

  static Future<String?> _dropFileStamp(String path) async {
    final stat = await File(path).stat();
    if (stat.type != FileSystemEntityType.file) return null;
    return '${stat.size}:${stat.modified.microsecondsSinceEpoch}:'
        '${stat.changed.microsecondsSinceEpoch}';
  }

  static Map<String, Object?> _loadRejectedPackages() {
    final raw = Settings.getValue<String>(
      SettingsRepository.keyRejectedOfficialPackages,
    );
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, Object?>.from(decoded) : {};
    } on FormatException {
      return {};
    }
  }

  /// מתקין חבילה לא-מקוונת של מסד רשמי בלי רשת. [path] הוא חלק, מניפסט
  /// החלקים או הארכיון השלם של `<name>-offline.tar.zst`. חתימת המניפסט
  /// נבדקת במפתח שבקוד, וה-sha256 של המסד מול המניפסט; רק אז המסד מותקן
  /// כעותק מנוהל רשמי ומאומת. גרסה ישנה מהמותקנת נדחית.
  Future<OfficialPackageResult> importOfflinePackage(String path) =>
      importOfflinePackageFromFolder(
        DirectoryPackageFolder(p.dirname(path)),
        offlineArchiveNameOf(path),
        selectedName: p.basename(path),
      );

  /// מתקין את החבילה מתיקייה שנבחרה, לרבות תיקיית SAF באנדרואיד.
  Future<OfficialPackageResult> importOfflinePackageFromFolder(
    PackageFolder folder,
    String archiveName, {
    String? selectedName,
  }) => _oneAtATime(
    () =>
        _importOfflinePackage(folder, archiveName, selectedName: selectedName),
  );

  Future<OfficialPackageResult> _importOfflinePackage(
    PackageFolder folder,
    String archiveName, {
    String? selectedName,
    void Function(List<PackageFileEntry>)? onExtracted,
  }) async {
    final officialDirectory = p.dirname(await _repository.officialPathFor('_'));
    await _deleteLeftoverUnpacked(officialDirectory);
    final unpacked = p.join(
      officialDirectory,
      '.offline-${DateTime.now().microsecondsSinceEpoch}',
    );
    String? staged;
    try {
      await Directory(unpacked).create(recursive: true);
      try {
        final files = await extractOfflinePackage(
          folder,
          archiveName,
          unpacked,
          selectedName: selectedName,
          openZstd: _openZstd,
        );
        onExtracted?.call(files);
      } on FileSystemException {
        rethrow;
      } catch (e, st) {
        _log('offline package ${folder.displayName}/$archiveName', e, st);
        return OfficialPackageResult.notPackage;
      }
      final manifestFile = File(p.join(unpacked, 'manifest.json'));
      final signatureFile = File(p.join(unpacked, 'manifest.json.sig'));
      if (!await manifestFile.exists() ||
          !await signatureFile.exists() ||
          await manifestFile.length() >
              AttachedUpdateManifest.maxManifestBytes ||
          await signatureFile.length() >
              AttachedUpdateManifest.maxSignatureBytes) {
        return OfficialPackageResult.notPackage;
      }
      final match = await _signedPackageEntry(
        unpacked,
        await manifestFile.readAsBytes(),
        await signatureFile.readAsBytes(),
      );
      if (match == null) return OfficialPackageResult.badSignature;
      final (entry, manifest) = match;
      await _rememberOfficialPublication(entry.libraryId);
      final database = p.join(unpacked, entry.offlineDatabaseName!);
      final expected = manifest.full;
      if (await File(database).length() != expected.size ||
          await Isolate.run(() => sha256OfFileFast(database)) !=
              expected.sha256) {
        return OfficialPackageResult.hashMismatch;
      }
      final managed = await _repository.officialPathFor(entry.libraryId);
      final existing = _repository.libraries
          .where((l) => l.official?.libraryId == entry.libraryId)
          .firstOrNull;
      final inPlace = existing?.mode == AttachedLibraryMode.copy;
      final target = inPlace ? existing!.path : managed;
      final currentPath = existing?.path ?? managed;
      if (await File(currentPath).exists()) {
        final onDisk = await _probe(currentPath);
        final installed = int.tryParse(onDisk.fingerprint?.dbVersion ?? '');
        if (onDisk.slug == entry.libraryId && installed != null) {
          if (installed > manifest.dbVersion) {
            return OfficialPackageResult.olderVersion;
          }
          if (installed == manifest.dbVersion &&
              existing?.isOk == true &&
              existing?.isOfficial == true &&
              await planner.installedSha256(currentPath) ==
                  manifest.full.sha256) {
            return OfficialPackageResult.alreadyInstalled;
          }
        }
      }
      staged = AttachedUpdateFileSwap.stagedPathFor(target);
      await _deleteQuietly(staged);
      await File(database).rename(staged);
      final id = entry.libraryId;
      bool accept(AttachedLibraryProbeResult result) =>
          acceptsOfficial(result, libraryId: id, dbVersion: manifest.dbVersion);
      if (!accept(await _probe(staged))) {
        return OfficialPackageResult.hashMismatch;
      }
      final official = AttachedOfficialInstall(
        libraryId: id,
        dbVersion: manifest.dbVersion,
        sha256: expected.sha256,
      );
      if (inPlace) {
        final updated = await _repository.installUpdate(
          existing!,
          staged,
          accept: accept,
          swap: swap,
          official: official,
        );
        await _savePending(existing.path, null);
        _set(
          existing.path,
          AttachedUpdateInstalled(manifest.dbVersion),
          origin: updated,
        );
      } else {
        final updated = await _repository.installOfficial(
          staged,
          official: official,
          accept: accept,
          replacing: existing,
          swap: swap,
        );
        _set(
          target,
          AttachedUpdateInstalled(manifest.dbVersion),
          origin: updated,
        );
      }
      await _store.setOfficialDeclined(id, declined: false);
      return OfficialPackageResult.installed;
    } on AttachedOfficialOlderVersion {
      return OfficialPackageResult.olderVersion;
    } catch (e, st) {
      _log('offline install ${folder.displayName}/$archiveName', e, st);
      return errorOf(e) == AttachedUpdateError.noSpace
          ? OfficialPackageResult.noSpace
          : OfficialPackageResult.failed;
    } finally {
      if (staged != null) await _deleteQuietly(staged);
      try {
        await Directory(unpacked).delete(recursive: true);
      } catch (e) {
        debugPrint('[AttachedUpdates] could not delete $unpacked: $e');
      }
    }
  }

  /// תיקיות פריסה שנשארו מקריסה. הייבוא רץ בתור, ולכן אף אחת אינה בשימוש.
  static Future<void> _deleteLeftoverUnpacked(String directory) async {
    if (!await Directory(directory).exists()) return;
    try {
      await for (final entity in Directory(directory).list()) {
        if (entity is Directory &&
            p.basename(entity.path).startsWith('.offline-')) {
          await entity.delete(recursive: true);
        }
      }
    } on FileSystemException catch (e) {
      debugPrint('[AttachedUpdates] leftover unpack folders: $e');
    }
  }

  /// הרשומה בקטלוג שהמפתח שלה חתם על המניפסט, ושהמסד שלה נפרס מהחבילה.
  /// מזהה המניפסט נקרא רק אחרי שהחתימה אומתה.
  Future<(OfficialAttachedLibrary, AttachedUpdateManifest)?>
  _signedPackageEntry(
    String unpacked,
    Uint8List manifest,
    Uint8List signature,
  ) async {
    for (final entry in OfficialAttachedLibraries.catalog) {
      final source = entry.source;
      final dbName = entry.offlineDatabaseName;
      if (source == null || dbName == null) continue;
      if (!await File(p.join(unpacked, dbName)).exists()) continue;
      try {
        final offer = await _verify(manifest, signature, source);
        if (offer.manifest.libraryId == entry.libraryId) {
          return (entry, offer.manifest);
        }
      } catch (_) {
        // חתימה של מפתח אחר — ממשיכים לרשומה הבאה.
      }
    }
    return null;
  }

  /// הורדה שהתבקשה מחוץ לכרטיס (מסך הספרייה הריקה), באותו מנגנון: הצעה
  /// חתומה ואז [installOfficial]. מסד שכבר מותקן אינו מורד שוב.
  Future<void> downloadOfficial(OfficialAttachedLibrary entry) async {
    if (!entry.isActive) return;
    await setOfficialDeclined(entry.libraryId, declined: false);
    await checkOfficialOffers();
    if (officialStatusOf(entry.libraryId) is AttachedUpdateAvailable) {
      await installOfficial(entry);
    }
  }

  void cancelOfficial(String libraryId) =>
      _cancelTokens[officialKey(libraryId)]?.cancel();

  Set<String> declinedOfficial() => _store.loadDeclinedOfficial();

  Set<String> publishedOfficial() => {
    ..._store.loadPublishedOfficial(),
    ..._observedOfficialPublications,
  };

  Future<void> _rememberOfficialPublication(String libraryId) async {
    _observedOfficialPublications.add(libraryId);
    try {
      await _store.markOfficialPublished(libraryId);
    } catch (e, st) {
      _log('remember official publication $libraryId', e, st);
    }
  }

  /// סירוב או הסרה: ההצעה אינה מוצגת עוד מעצמה, ונשארת זמינה בהגדרות.
  Future<void> setOfficialDeclined(
    String libraryId, {
    required bool declined,
  }) async {
    await _store.setOfficialDeclined(libraryId, declined: declined);
    if (declined && !officialStatusOf(libraryId).isRunning) {
      _set(officialKey(libraryId), const AttachedUpdateIdle());
    }
  }

  AttachedUpdateError? _networkBlockedReason() {
    if (_isOfflineMode()) return AttachedUpdateError.offline;
    if (!_areUpdatesEnabled()) return AttachedUpdateError.updatesDisabled;
    return null;
  }

  /// עותק רשמי: אותו `library_id` ובדיוק גרסת המניפסט. המפתח שבקובץ אינו
  /// נבדק — האמון בא מהחתימה וה-sha256 שכבר אומתו.
  static bool acceptsOfficial(
    AttachedLibraryProbeResult result, {
    required String libraryId,
    required int dbVersion,
  }) =>
      result.isOk &&
      result.slug == libraryId &&
      int.tryParse(result.fingerprint?.dbVersion ?? '') == dbVersion;

  /// The new file must be the same library, signed by the same key, at
  /// exactly the version of the manifest the user approved.
  static bool acceptsInstalled(
    AttachedLibraryProbeResult result, {
    required AttachedLibraryUpdateSource pinned,
    required int dbVersion,
  }) {
    final declared = result.updateSource;
    return result.isOk &&
        declared != null &&
        declared.libraryId == pinned.libraryId &&
        declared.publicKey == pinned.publicKey &&
        int.tryParse(result.fingerprint?.dbVersion ?? '') == dbVersion;
  }

  /// Shows offers found in an earlier session, after re-verifying each with
  /// the pinned key and the installed version.
  Future<void> restorePending() async {
    if (_pendingRestored) return;
    _pendingRestored = true;
    final stored = _loadPending();
    for (final library in _repository.libraries) {
      final json = stored[library.path];
      if (json is! Map || !isEligible(library)) continue;
      bool canRestore() =>
          statusOf(library) is AttachedUpdateIdle && _isCurrent(library);
      if (!canRestore()) continue;
      try {
        final source = sourceOf(library)!;
        final offer = await _verify(
          base64.decode(json['manifest'] as String),
          base64.decode(json['signature'] as String),
          source,
        );
        final installedDbVersion = library.fingerprint?.dbVersion;
        offer.manifest.checkApplicable(
          pinned: source,
          installedDbVersion: installedDbVersion,
        );
        final installed = int.parse(installedDbVersion!.trim());
        final planned = await _planned(offer, library.path, installed);
        if (canRestore()) {
          _set(library.path, AttachedUpdateAvailable(planned), origin: library);
        }
      } catch (e) {
        if (canRestore()) await _savePending(library.path, null);
      }
    }
  }

  AttachedUpdateError? _blockedReason(AttachedLibrary library) {
    if (sourceOf(library) == null) return AttachedUpdateError.noSource;
    if (library.official == null && library.updateSourceMismatch) {
      return AttachedUpdateError.sourceMismatch;
    }
    if (!library.isOk) return AttachedUpdateError.fileMissing;
    return _networkBlockedReason();
  }

  // Static: an isolate closure must not capture the service's context.
  static Future<void> _normalizeJournal(String path) =>
      Isolate.run(() => normalizeJournalModeForReadOnly(path, untrusted: true));

  /// Signature first, with the pinned key only; unsigned bytes are never
  /// parsed. Runs off the UI isolate (ed25519 over up to 1 MB).
  static Future<AttachedUpdateOffer> _verify(
    Uint8List manifestBytes,
    Uint8List signature,
    AttachedLibraryUpdateSource source,
  ) async {
    final manifest = await Isolate.run(() {
      if (!AttachedUpdateSignature.verify(
        message: manifestBytes,
        signatureText: signature,
        publicKey: source.publicKey,
      )) {
        throw const _BadSignature();
      }
      return AttachedUpdateManifest.parse(manifestBytes);
    });
    return AttachedUpdateOffer(
      manifest: manifest,
      manifestBytes: manifestBytes,
      signature: signature,
      domain: source.host,
    );
  }

  /// הדיאלוג מציג את גודל ההורדה של הארטיפקט שייבחר, לא של הקובץ המלא.
  Future<AttachedUpdateOffer> _planned(
    AttachedUpdateOffer offer,
    String installedPath,
    int installedDbVersion,
  ) async {
    final plan = await planner.plan(
      offer.manifest,
      installedPath: installedPath,
      installedDbVersion: installedDbVersion,
    );
    return offer.withPlannedDownloadSize(plan.artifact.compressedSize);
  }

  /// הורדה מלאה שאומתה בדיסק זמינה גם כשאין רשת או כשהבסיס לדלתא אינו זמין.
  Future<String?> _downloadCachedFull(
    String target,
    String slug,
    AttachedUpdateManifest manifest, {
    required String staged,
    required AttachedUpdateCancelToken cancel,
    required AttachedUpdateOffer offer,
    required void Function(AttachedUpdateStatus) report,
  }) async {
    final full = AttachedUpdatePlan(manifest.full);
    final path = await _combinedPathName(target, slug, manifest, full);
    final stat = await FileStat.stat(path);
    if (stat.type != FileSystemEntityType.file ||
        stat.size != full.artifact.compressedSize) {
      return null;
    }
    await ensureSpace(full.artifact, staged: staged, combined: path);
    final reporters = _reporters(offer, report);
    try {
      await downloader.download(
        full.artifact,
        combinedPath: path,
        outputPath: staged,
        input: AttachedUpdateInput.cacheOnly,
        cancel: cancel,
        onProgress: reporters.onProgress,
        onExtractionProgress: reporters.onExtraction,
      );
      return path;
    } on AttachedUpdateCacheMiss {
      return null;
    } on AttachedUpdateArtifactMismatch {
      return null;
    }
  }

  Future<String> _combinedPathFor(
    String targetPath,
    String slug,
    AttachedUpdateManifest manifest,
    AttachedUpdatePlan plan,
  ) async {
    final path = await _combinedPathName(targetPath, slug, manifest, plan);
    if (plan.artifact.compression != AttachedUpdateCompression.none) {
      final directory = p.dirname(path);
      await Directory(directory).create(recursive: true);
      await _pruneKeptDownloads(directory, slug, manifest.dbVersion);
    }
    return path;
  }

  Future<String> _combinedPathName(
    String targetPath,
    String slug,
    AttachedUpdateManifest manifest,
    AttachedUpdatePlan plan,
  ) async {
    if (plan.artifact.compression == AttachedUpdateCompression.none) {
      return AttachedUpdateFileSwap.localDownloadPathFor(targetPath);
    }
    // שם נפרד לכל מקור דלתא: הורדה חלקית של תיקון אינה קלט תקף לאחר.
    final suffix = plan.delta == null
        ? ''
        : '-from${plan.delta!.fromDbVersion}';
    return p.join(
      await _workDirectory(),
      '$slug-${manifest.dbVersion}$suffix.download',
    );
  }

  ({
    AttachedUpdateProgress onProgress,
    AttachedUpdateProgress onExtraction,
    void Function() onWaitingForWifi,
  })
  _reporters(
    AttachedUpdateOffer offer,
    void Function(AttachedUpdateStatus) report,
  ) => (
    onProgress: (received, total) => report(
      AttachedUpdateInProgress(
        offer,
        phase: total == 0
            ? AttachedUpdatePhase.assemble
            : AttachedUpdatePhase.download,
        received: received,
        total: total,
      ),
    ),
    onExtraction: (written, total) => report(
      AttachedUpdateInProgress(
        offer,
        phase: AttachedUpdatePhase.assemble,
        received: written,
        total: total,
      ),
    ),
    onWaitingForWifi: () => report(
      AttachedUpdateInProgress(
        offer,
        phase: AttachedUpdatePhase.waitingForWifi,
      ),
    ),
  );

  /// עדכון (גם דלתא) מוחל רק על הקובץ שהותקן בפועל: גרסה ו-sha256 כפי שנרשמו.
  Future<void> _checkOfficialIntegrity(
    String path,
    AttachedOfficialInstall official,
    int installedDbVersion,
  ) async {
    if (installedDbVersion != official.dbVersion ||
        await planner.installedSha256(path) != official.sha256) {
      throw const _UpdateFailure(AttachedUpdateError.integrityMismatch);
    }
  }

  /// A read-only folder or a missing drive fails here, before any download.
  static Future<void> _ensureWritable(String staged) async {
    final file = File(staged);
    await file.writeAsBytes(const [], flush: true);
    await file.delete();
  }

  @visibleForTesting
  Future<void> ensureSpace(
    AttachedUpdateArtifact artifact, {
    required String staged,
    required String combined,
  }) async {
    final partial = await File(combined).exists()
        ? await File(combined).length()
        : 0;
    final download = (artifact.compressedSize - partial).clamp(
      0,
      artifact.compressedSize,
    );
    final uncompressed = artifact.compression == AttachedUpdateCompression.none;
    final targetInfo = await _diskSpace(p.dirname(staged));
    final workInfo = await _diskSpace(p.dirname(combined));
    final sameVolume =
        uncompressed ||
        isSameVolume(
          p.dirname(staged),
          targetInfo,
          p.dirname(combined),
          workInfo,
          isAndroid: _isAndroid,
        );
    final needs = <(DiskSpaceInfo, int)>[
      if (sameVolume)
        (targetInfo, (uncompressed ? download : artifact.size + download))
      else ...[
        (targetInfo, artifact.size),
        (workInfo, download),
      ],
    ];
    for (final (info, bytes) in needs) {
      final required = bytes + spaceMargin;
      if (info.freeBytes >= 0 && info.freeBytes < required) {
        throw _NotEnoughSpace(required);
      }
    }
  }

  /// Maps any failure to what the card can say about it.
  static AttachedUpdateError errorOf(Object e) => switch (e) {
    _UpdateFailure(:final error) => error,
    _NotEnoughSpace() => AttachedUpdateError.noSpace,
    _BadSignature() => AttachedUpdateError.badSignature,
    AttachedUpdateHostRejected() => AttachedUpdateError.hostRejected,
    AttachedUpdateNetworkException() => AttachedUpdateError.network,
    AttachedUpdatePartMismatch() ||
    AttachedUpdateArtifactMismatch() => AttachedUpdateError.downloadCorrupt,
    AttachedUpdateManifestException() => AttachedUpdateError.badManifest,
    AttachedUpdateVerificationFailed() => AttachedUpdateError.verifyFailed,
    AttachedOfficialOlderVersion() => AttachedUpdateError.notApplicable,
    AttachedUpdateFileLocked() => AttachedUpdateError.fileLocked,
    FileSystemException(:final osError) => _fileError(osError?.errorCode),
    _ => AttachedUpdateError.unknown,
  };

  // Win32 and errno numbers overlap (21 is ERROR_NOT_READY but EISDIR), so
  // each table applies only on its own platform.
  static AttachedUpdateError _fileError(int? code) => Platform.isWindows
      ? switch (code) {
          // ERROR_DISK_FULL, ERROR_HANDLE_DISK_FULL
          112 || 39 => AttachedUpdateError.noSpace,
          // ERROR_FILE/PATH_NOT_FOUND, ERROR_NOT_READY (drive removed)
          2 || 3 || 21 => AttachedUpdateError.fileMissing,
          // ERROR_ACCESS_DENIED, ERROR_WRITE_PROTECT
          5 || 19 => AttachedUpdateError.readOnly,
          32 || 33 => AttachedUpdateError.fileLocked,
          _ => AttachedUpdateError.unknown,
        }
      : switch (code) {
          28 => AttachedUpdateError.noSpace, // ENOSPC
          2 => AttachedUpdateError.fileMissing, // ENOENT
          1 || 13 || 30 => AttachedUpdateError.readOnly, // EPERM, EACCES, EROFS
          _ => AttachedUpdateError.unknown,
        };

  void _clearStatus(String path) {
    _statusOrigins.remove(path);
    _statuses.value = {..._statuses.value}..remove(path);
  }

  AttachedUpdateStatus _set(
    String path,
    AttachedUpdateStatus status, {
    AttachedLibrary? origin,
  }) {
    if (origin != null) {
      _statusOrigins[path] = origin;
    }
    _statuses.value = {..._statuses.value, path: status};
    return status;
  }

  static Map<String, Object?> _loadPending() {
    final raw = Settings.getValue<String>(
      SettingsRepository.keyAttachedLibraryPendingUpdates,
    );
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, Object?>.from(decoded) : {};
    } on FormatException {
      return {};
    }
  }

  static Future<void> _savePending(
    String path,
    AttachedUpdateOffer? offer,
  ) async {
    final pending = _loadPending();
    if (offer == null) {
      if (!pending.containsKey(path)) return;
      pending.remove(path);
    } else {
      pending[path] = offer.toJson();
    }
    await Settings.setValue<String>(
      SettingsRepository.keyAttachedLibraryPendingUpdates,
      jsonEncode(pending),
    );
  }

  static Future<void> _deleteQuietly(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (e) {
      debugPrint('[AttachedUpdates] could not delete $path: $e');
    }
  }

  static void _log(String what, Object error, StackTrace stackTrace) {
    if (error is AttachedUpdateCancelled) return;
    ErrorLogFile.appendInBackground(
      title: '[AttachedUpdates] $what failed',
      error: error,
      stackTrace: stackTrace,
    );
  }
}
