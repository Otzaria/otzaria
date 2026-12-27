part of 'attached_library_update_service.dart';

extension _AttachedUpdateOffline on AttachedLibraryUpdateService {
  Future<OfficialPackageResult> _importOfflinePackage(
    PackageFolder folder,
    String archiveName, {
    String? selectedName,
    void Function(List<PackageFileEntry>)? onExtracted,
  }) async {
    final officialDirectory = p.dirname(await _repository.officialPathFor('_'));
    await AttachedLibraryUpdateService._deleteLeftoverUnpacked(
      officialDirectory,
    );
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
        AttachedLibraryUpdateService._log(
          'offline package ${folder.displayName}/$archiveName',
          e,
          st,
        );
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
      await AttachedLibraryUpdateService._deleteQuietly(staged);
      await File(database).rename(staged);
      final id = entry.libraryId;
      bool accept(AttachedLibraryProbeResult result) =>
          AttachedLibraryUpdateService.acceptsOfficial(
            result,
            libraryId: id,
            dbVersion: manifest.dbVersion,
          );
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
        await AttachedLibraryUpdateService._savePending(existing.path, null);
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
      AttachedLibraryUpdateService._log(
        'offline install ${folder.displayName}/$archiveName',
        e,
        st,
      );
      return AttachedLibraryUpdateService.errorOf(e) ==
              AttachedUpdateError.noSpace
          ? OfficialPackageResult.noSpace
          : OfficialPackageResult.failed;
    } finally {
      if (staged != null) {
        await AttachedLibraryUpdateService._deleteQuietly(staged);
      }
      try {
        await Directory(unpacked).delete(recursive: true);
      } catch (e) {
        debugPrint('[AttachedUpdates] could not delete $unpacked: $e');
      }
    }
  }
}
