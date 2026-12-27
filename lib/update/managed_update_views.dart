part of 'my_update_widget.dart';

class ManagedUpdateScope extends InheritedWidget {
  const ManagedUpdateScope({
    super.key,
    required this.latestVersion,
    required this.appVersion,
    required this.status,
    required this.changelog,
    this.awaitingClose = false,
    required this.checkForUpdate,
    required this.startUpdate,
    required this.launchInstaller,
    required this.dismissUpdate,
    required super.child,
  });

  final String? latestVersion;
  final String appVersion;
  final UpdatStatus status;
  final String? changelog;

  /// ההתקנה החלה והתהליך עוד חי — ראה `_awaitingCloseForUpdate`.
  final bool awaitingClose;
  final Future<UpdatStatus?> Function() checkForUpdate;
  final VoidCallback startUpdate;
  final Future<void> Function() launchInstaller;
  final VoidCallback dismissUpdate;

  static ManagedUpdateScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<ManagedUpdateScope>();
  }

  @override
  bool updateShouldNotify(ManagedUpdateScope oldWidget) {
    return latestVersion != oldWidget.latestVersion ||
        appVersion != oldWidget.appVersion ||
        status != oldWidget.status ||
        changelog != oldWidget.changelog ||
        awaitingClose != oldWidget.awaitingClose;
  }
}

class ManagedUpdateTitleBarIndicator extends StatelessWidget {
  const ManagedUpdateTitleBarIndicator({super.key});

  @override
  Widget build(BuildContext context) {
    final update = ManagedUpdateScope.maybeOf(context);
    if (update == null) return const SizedBox.shrink();

    void openDialog() {
      hebrewDefaultDialog(
        context: context,
        latestVersion: update.latestVersion,
        appVersion: update.appVersion,
        status: update.status,
        changelog: update.changelog,
        checkForUpdate: update.checkForUpdate,
        openDialog: () {},
        startUpdate: update.startUpdate,
        launchInstaller: update.launchInstaller,
        dismissUpdate: update.dismissUpdate,
      );
    }

    return hebrewFlatChip(
      context: context,
      awaitingClose: update.awaitingClose,
      latestVersion: update.latestVersion,
      appVersion: update.appVersion,
      status: update.status,
      checkForUpdate: update.checkForUpdate,
      openDialog: openDialog,
      startUpdate: update.startUpdate,
      launchInstaller: update.launchInstaller,
      dismissUpdate: update.dismissUpdate,
    );
  }
}

/// מוריד את קובץ העדכון מ-[url] אל [file] (ומחלץ zip מחוץ ל-macOS).
///
/// אין חסם על משך ההורדה הכולל — הורדה איטית שמתקדמת אינה נכשלת. הכשל הוא
/// רק על חיבור שלא נענה תוך [connectTimeout] או על זרם שלא הזרים בייטים
/// במשך [stallTimeout]; בשני המקרים החיבור נסגר ולא נשאר תלוי.
///
/// הכתיבה היא לקובץ זמני ששמו מוחלף רק אחרי שהגודל אומת מול [expectedSize]:
/// הורדה שנקטעה לא תיראה כקובץ שלם בניסיון הבא.
@visibleForTesting
Future<File> downloadReleaseFile(
  File file,
  String url,
  String appName, {
  Duration connectTimeout = _kDownloadConnectTimeout,
  Duration stallTimeout = _kDownloadStallTimeout,
  int? expectedSize,
  Future<void> Function(File downloaded)? verify,
}) async {
  final client = http.Client();
  final partial = File('${file.path}.part');
  IOSink? sink;
  try {
    final request = http.Request('GET', Uri.parse(url));
    final response = await client.send(request).timeout(connectTimeout);
    if (response.statusCode != 200) {
      throw Exception('Download failed with status ${response.statusCode}');
    }

    await file.parent.create(recursive: true);
    sink = partial.openWrite();

    await for (final chunk in response.stream.timeout(stallTimeout)) {
      sink.add(chunk);
    }
    await sink.flush();
    await sink.close();
    sink = null;

    final downloaded = await partial.length();
    if (expectedSize != null &&
        expectedSize > 0 &&
        downloaded != expectedSize) {
      throw Exception(
        'Download is $downloaded bytes but $expectedSize were expected',
      );
    }
    // החתימה נבדקת על הקובץ החלקי, לפני שהוא מקבל את שמו הסופי או נפרס: כשל כאן
    // זורק, וה-finally מוחק את השארית. אין נתיב שמדלג על הבדיקה כשיש verify.
    if (verify != null) await verify(partial);
    if (await file.exists()) await file.delete();
    await partial.rename(file.path);

    // ב-macOS אין לחלץ את ה-zip ב-Dart: חבילת archive אינה משמרת symlinks
    // והרשאות הפעלה שבתוך ה-bundle. סקריפט העדכון מחלץ בעצמו עם ditto.
    if (file.path.toLowerCase().endsWith('.zip') && !Platform.isMacOS) {
      // הקובץ שייפרס מגובב שוב ברגע האחרון (אותו קובץ, אחרי שהשם הסופי ניתן לו): שינוי בין
      // האימות לפריסה נתפס כאן, והקובץ נמחק ולא נפרס.
      if (verify != null) {
        try {
          await verify(file);
        } catch (_) {
          if (await file.exists()) await file.delete();
          rethrow;
        }
      }
      final outDir = Directory(p.join(p.dirname(file.path), appName));
      if (outDir.existsSync()) {
        outDir.deleteSync(recursive: true);
      }
      outDir.createSync(recursive: true);
      await extractArchiveFileToDisk(
        file.absolute.path,
        outDir.absolute.path,
      );
    }

    return file;
  } finally {
    await sink?.close();
    client.close();
    if (partial.existsSync()) {
      try {
        partial.deleteSync();
      } catch (_) {
        // שארית ב-temp אינה מצדיקה כישלון נוסף על זה שכבר נזרק.
      }
    }
  }
}
