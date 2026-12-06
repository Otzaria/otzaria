import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:http/http.dart' as http;
import 'package:otzaria/core/download_http_client.dart';
import 'package:otzaria/core/download_network_policy.dart';
import 'package:seforim_library_updater/seforim_library_updater.dart';
import 'package:otzaria/utils/file/atomic_file_publication.dart';
import 'package:otzaria/utils/file/native_sha256.dart';
import 'package:sqlite3/sqlite3.dart';

import 'talmud_daf_availability.dart';
import 'talmud_daf_repository.dart';

enum DafDataUpdateResult {
  disabled,
  noRelease,
  noAsset,
  unverifiedAsset,
  unapprovedAsset,
  current,
  updated,
  inUse,
  cancelled,
}

enum DafDataUpdatePhase { checking, downloading, validating, applying }

typedef DafAssetDownload = Future<void> Function({
  required String url,
  required String destPath,
  required String resumeIdentity,
  int? expectedSize,
  String? expectedSha256,
  void Function(int received, int? total)? onProgress,
  bool Function()? isCancelled,
  void Function()? onWaitingForWifi,
});

/// Installs an optional public release asset through the library downloader.
/// The contract does not imply that a release has already been published.
class DafDataUpdater {
  static const latestReleaseApi =
      'https://api.github.com/repos/Otzaria/tzurat_hadaf/releases/latest';
  static final _jobs = <String, Future<DafDataUpdateResult>>{};
  final DafAssetDownload download;
  final http.Client Function() clientFactory;
  final Future<String> Function() destination;
  final Future<void> Function(String) validate;

  DafDataUpdater({
    required this.download,
    http.Client Function()? clientFactory,
    Future<String> Function()? destination,
    Future<void> Function(String)? validate,
  }) : clientFactory = clientFactory ?? http.Client.new,
       destination = destination ?? TalmudDafAvailability.databasePath,
       validate = validate ?? validateDatabase;

  Future<DafDataUpdateResult> ensureLatest({
    void Function(DafDataUpdatePhase)? onPhase,
    void Function(int received, int? total)? onProgress,
    bool Function()? isCancelled,
    void Function()? onWaitingForWifi,
  }) async {
    if (TalmudDafRepository.trustedCoverage.isEmpty) {
      return DafDataUpdateResult.disabled;
    }
    final path = File(await destination()).absolute.path;
    final existing = _jobs[path];
    if (existing != null) return existing;
    final job = _update(
      path,
      onPhase,
      onProgress,
      isCancelled ?? () => false,
      onWaitingForWifi,
    );
    _jobs[path] = job;
    try {
      return await job;
    } finally {
      if (identical(_jobs[path], job)) _jobs.remove(path);
    }
  }

  Future<DafDataUpdateResult> _update(
    String path,
    void Function(DafDataUpdatePhase)? phase,
    void Function(int received, int? total)? progress,
    bool Function() cancelled,
    void Function()? waiting,
  ) async {
    if (cancelled()) return DafDataUpdateResult.cancelled;
    phase?.call(DafDataUpdatePhase.checking);
    final client = createDownloadClient(clientFactory());
    late final http.Response response;
    try {
      response = await DownloadNetworkPolicy.instance.runResumable(
        () => client
            .get(
              Uri.parse(latestReleaseApi),
              headers: {'Accept': 'application/vnd.github+json'},
            )
            .timeout(const Duration(seconds: 30)),
        checkCancelled: () {
          if (cancelled()) throw const PatchDownloadCancelled();
        },
        onWaiting: waiting,
      );
    } finally {
      client.close();
    }
    if (cancelled()) return DafDataUpdateResult.cancelled;
    if (response.statusCode == 404) return DafDataUpdateResult.noRelease;
    if (response.statusCode != 200) {
      throw HttpException('Daf release API: ${response.statusCode}');
    }
    final release = jsonDecode(response.body) as Map<String, dynamic>;
    final assets = (release['assets'] as List?) ?? const [];
    final matches = assets.whereType<Map>().where(
      (a) => a['name'] == kTalmudDafDbFileName,
    );
    if (matches.isEmpty) return DafDataUpdateResult.noAsset;
    if (matches.length != 1) throw const FormatException('Ambiguous daf asset');
    final asset = matches.single;
    final digest = asset['digest'];
    final size = asset['size'];
    if (digest is! String ||
        !RegExp(r'^sha256:[0-9a-fA-F]{64}$').hasMatch(digest) ||
        size is! int ||
        size <= 0) {
      return DafDataUpdateResult.unverifiedAsset;
    }
    final sha = digest.substring(7).toLowerCase();
    if (!TalmudDafRepository.trustedCoverage.containsKey(sha)) {
      return DafDataUpdateResult.unapprovedAsset;
    }
    final url = Uri.tryParse(asset['browser_download_url']?.toString() ?? '');
    if (url == null ||
        url.scheme != 'https' ||
        url.host != 'github.com' ||
        !url.path.startsWith('/Otzaria/tzurat_hadaf/releases/download/') ||
        url.userInfo.isNotEmpty) {
      throw const FormatException('Invalid daf asset URL');
    }
    final installed = File(path);
    if (await installed.exists() &&
        await installed.length() == size &&
        await _hash(path) == sha) {
      return DafDataUpdateResult.current;
    }
    if (TalmudDafRepository.isInUse(path)) return DafDataUpdateResult.inUse;
    await installed.parent.create(recursive: true);
    final staged = '$path.download';
    phase?.call(DafDataUpdatePhase.downloading);
    await download(
      url: url.toString(),
      destPath: staged,
      resumeIdentity: 'daf:$sha',
      expectedSize: size,
      expectedSha256: sha,
      onProgress: progress,
      isCancelled: cancelled,
      onWaitingForWifi: waiting,
    );
    if (cancelled()) return DafDataUpdateResult.cancelled;
    phase?.call(DafDataUpdatePhase.validating);
    // Verify again at the publication boundary, independent of resume state.
    if (await File(staged).length() != size || await _hash(staged) != sha) {
      throw const FormatException('Daf asset checksum mismatch');
    }
    await validate(staged);
    if (cancelled()) return DafDataUpdateResult.cancelled;
    var published = false;
    final idle = await TalmudDafRepository.replaceWhenIdle(path, () async {
      phase?.call(DafDataUpdatePhase.applying);
      published = await publishFileAtomically(
        target: DesktopSaveTarget(path: path, overwriteApproved: true),
        isCancelled: cancelled,
        producer: (temporary) async {
          await File(staged).copy(temporary);
        },
      );
    });
    if (!idle) return DafDataUpdateResult.inUse;
    if (!published) return DafDataUpdateResult.cancelled;
    TalmudDafAvailability.invalidate();
    // Post-publication cleanup must not turn a successful install into failure.
    try {
      await File(staged).delete();
    } on FileSystemException {
      /* retry next check */
    }
    return DafDataUpdateResult.updated;
  }

  static Future<String> _hash(String path) =>
      Isolate.run(() => sha256OfFileFast(path));

  static Future<void> validateDatabase(String path) async {
    await Isolate.run(() {
      final db = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        final rows = db.select('PRAGMA integrity_check');
        if (rows.length != 1 ||
            rows.single.values.single != 'ok' ||
            db.select('PRAGMA foreign_key_check').isNotEmpty) {
          throw const FormatException('Invalid daf SQLite database');
        }
      } finally {
        db.close();
      }
    });
    // The reader checks supported schema/version and every tract's page count.
    final source = await TalmudDafRepository.open(path);
    source.close();
  }
}
