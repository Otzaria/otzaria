part of 'external_catalog_repository.dart';

extension _ExternalCatalogRelease on ExternalCatalogRepository {
  Future<ExternalCatalogReleaseInfo> _fetchLatestReleaseInfo(
    Future<void> abortTrigger,
  ) async {
    final response = await getAbortable(
      _httpClient,
      Uri.parse(ExternalCatalogRepository.releaseApiUrl),
      headers: const {
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
      },
      abortTrigger: abortTrigger,
    ).timeout(callerTimeout(_httpClient, apiTimeout));

    if (response.statusCode != 200) {
      throw Exception(
        'שגיאה בקבלת רליס הקטלוגים האחרון: ${response.statusCode}',
      );
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw Exception('מבנה תשובת GitHub של קטלוג הספרים אינו תקין');
    }

    final databaseAsset = ExternalCatalogRepository.parseLatestDatabaseAsset(
      decoded,
    );
    if (databaseAsset == null) {
      throw Exception('לא נמצא קובץ DB של הקטלוגים בשחרור האחרון');
    }

    return ExternalCatalogReleaseInfo(
      tagName: decoded['tag_name']?.toString() ?? '',
      databaseAsset: databaseAsset,
      versionAsset: ExternalCatalogRepository.parseLatestVersionAsset(decoded),
    );
  }

  Future<void> _downloadAssetToFile(
    ExternalCatalogReleaseAsset asset,
    String outputPath,
    bool Function()? isCancelled,
    void Function(int received, int? total)? onProgress,
    VoidCallback? onWaitingForWifi,
  ) => runDownload(
    _httpClient,
    () =>
        PatchDownloader(
          decompress: (_) async => null,
          httpClient: _BoundedCatalogClient(
            createDownloadClient(_httpClient),
            maxDownloadBytes,
          ),
          connectTimeout: callerTimeout(_httpClient, apiTimeout),
          stallTimeout: callerTimeout(_httpClient, downloadTimeout),
          networkRetryDelays: retryDelays(
            _httpClient,
            PatchDownloader.defaultNetworkRetryDelays,
          ),
        ).downloadToFile(
          url: asset.downloadUrl,
          destPath: outputPath,
          expectedSize: asset.size,
          expectedSha256: asset.sha256,
          resumeToken:
              '${asset.downloadUrl}|${asset.revision}|${asset.size}|${asset.sha256}',
          isCancelled: isCancelled,
          onProgress: onProgress,
        ),
    checkCancelled: () {
      if (isCancelled?.call() ?? false) throw const PatchDownloadCancelled();
    },
    onWaiting: onWaitingForWifi,
  );

  Future<String> _downloadTextAsset(
    String downloadUrl,
    Future<void> abortTrigger,
  ) async {
    final response = await getAbortable(
      _httpClient,
      Uri.parse(downloadUrl),
      abortTrigger: abortTrigger,
    ).timeout(callerTimeout(_httpClient, apiTimeout));
    if (response.statusCode != 200) {
      throw Exception(
        'שגיאה בהורדת קובץ הגרסה של הקטלוגים: ${response.statusCode}',
      );
    }
    return utf8.decode(response.bodyBytes);
  }

  /// גרסת הקטלוג שב-release האחרון, בלי api.github.com: התג מההפניה של
  /// github.com, וקובץ הגרסה מכתובת ההורדה הקבועה שלו. `null` בכל כשל, וגם
  /// ממקור מקומי (כונן) — אז נשאלת ה-API כרגיל.
  Future<int?> _latestVersionViaRedirect(Future<void> abortTrigger) async {
    final tag = await tryLatestStableTagViaRedirect(
      owner: 'Otzaria',
      repository: 'otzar-HB_catalog',
      client: _httpClient,
      timeout: callerTimeout(_httpClient, apiTimeout),
      abortTrigger: abortTrigger,
    );
    if (tag == null) return null;
    try {
      return ExternalCatalogRepository.parseVersionText(
        await _downloadTextAsset(
          'https://github.com/Otzaria/otzar-HB_catalog/releases/download/'
          '${Uri.encodeComponent(tag)}/'
          '${DatabaseConstants.externalCatalogVersionFileName}',
          abortTrigger,
        ),
      );
    } on http.RequestAbortedException {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  Future<int> _fetchReleaseVersion(
    ExternalCatalogReleaseInfo release,
    Future<void> abortTrigger,
  ) async {
    final versionAsset = release.versionAsset;
    if (versionAsset == null) {
      throw Exception(
        'לא נמצא ${DatabaseConstants.externalCatalogVersionFileName} בשחרור ${release.tagName}',
      );
    }

    final versionText = await _downloadTextAsset(
      versionAsset.downloadUrl,
      abortTrigger,
    );
    final version = ExternalCatalogRepository.parseVersionText(versionText);
    if (version == null) {
      throw Exception(
        'לא ניתן לקרוא את גרסת הקטלוג מתוך ${versionAsset.fileName}',
      );
    }

    return version;
  }
}
