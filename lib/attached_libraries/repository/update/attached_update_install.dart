part of 'attached_library_update_service.dart';

extension _AttachedUpdateInstall on AttachedLibraryUpdateService {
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
    if (library == null ||
        !AttachedLibraryUpdateService._sameUpdateOrigin(requested, library)) {
      return;
    }
    final blocked = _blockedReason(library);
    if (blocked != null) {
      _set(path, AttachedUpdateFailed(blocked, offer: offer));
      return;
    }
    final source = AttachedLibraryUpdateService.sourceOf(library)!;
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
      final verified = await AttachedLibraryUpdateService._verify(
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
          await AttachedLibraryUpdateService._savePending(path, null);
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
          await AttachedLibraryUpdateService._savePending(path, null);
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
      await AttachedLibraryUpdateService._ensureWritable(staged);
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
              AttachedLibraryUpdateService.errorOf(e) !=
                      AttachedUpdateError.network &&
                  AttachedLibraryUpdateService.errorOf(e) !=
                      AttachedUpdateError.hostRejected,
          };
          if (!plan.isDelta || cancel.isCancelled || !canFallBack) rethrow;
          AttachedLibraryUpdateService._log('delta ${library.slug}', e, st);
          await AttachedLibraryUpdateService._deleteQuietly(inputPath);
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

      if (official == null) {
        await AttachedLibraryUpdateService._normalizeJournal(staged);
      }
      bool accept(AttachedLibraryProbeResult result) => official != null
          ? AttachedLibraryUpdateService.acceptsOfficial(
              result,
              libraryId: official.libraryId,
              dbVersion: manifest.dbVersion,
            )
          : AttachedLibraryUpdateService.acceptsInstalled(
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
        await AttachedLibraryUpdateService._savePending(path, null);
        if (!ownsStatus()) return;
        _clearStatus(path);
        if (_isCurrent(updated) &&
            !AttachedLibraryUpdateService._sameUpdateOrigin(
              updated,
              _statusOrigins[target],
            )) {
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
      await AttachedLibraryUpdateService._savePending(path, null);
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
      AttachedLibraryUpdateService._log('install ${library.slug}', e, st);
      final error = AttachedLibraryUpdateService.errorOf(e);
      // נעילה מתגלה רק אחרי הורדה שאומתה; הניסיון החוזר ממשיך ממנה (#6740).
      keepPartial =
          error == AttachedUpdateError.network ||
          error == AttachedUpdateError.fileLocked;
      final stillValid =
          error != AttachedUpdateError.notApplicable &&
          error != AttachedUpdateError.badSignature;
      if (!stillValid && ownsStatus()) {
        await AttachedLibraryUpdateService._savePending(path, null);
      }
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
      await AttachedLibraryUpdateService._deleteQuietly(staged);
      if (combined case final inputPath? when !keepPartial) {
        await AttachedLibraryUpdateService._deleteQuietly(inputPath);
      }
    }
  }

  Future<void> _installOfficial(OfficialAttachedLibrary entry) async {
    final key = AttachedLibraryUpdateService.officialKey(entry.libraryId);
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
      final manifest = (await AttachedLibraryUpdateService._verify(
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
      await AttachedLibraryUpdateService._ensureWritable(staged);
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
      bool accept(AttachedLibraryProbeResult result) =>
          AttachedLibraryUpdateService.acceptsOfficial(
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
      AttachedLibraryUpdateService._log(
        'install official ${entry.libraryId}',
        e,
        st,
      );
      final error = AttachedLibraryUpdateService.errorOf(e);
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
      if (staged != null) {
        await AttachedLibraryUpdateService._deleteQuietly(staged);
      }
      if (combined != null && !keepPartial) {
        await AttachedLibraryUpdateService._deleteQuietly(combined);
      }
    }
  }
}
