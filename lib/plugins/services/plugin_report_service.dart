import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/core/http_client_registry.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/reports/report_queue_flush.dart';
import 'package:otzaria/reports/repository/sent_report_history.dart';
import 'package:otzaria/services/offline_report_script_builder.dart';
import 'package:otzaria/services/sent_reports_counter.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/update/app_release_version.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// תוצאת מסירה של דיווח תוסף: נשלח עכשיו או נשמר בתור לשליחה מאוחרת.
/// [sentWithoutImages]: הדיווח נקלט, אך השרת לא אישר את התמונות (שרת ישן).
enum PluginReportDeliveryStatus { sent, sentWithoutImages, queued }

/// שליחת דיווח משתמש על תוסף לאתר אוצריא, שמאתר את מפתח התוסף ומעביר לו.
///
/// באותו דפוס של דיווחי הטעויות בספרים: כשל זמני או מצב לא-מקוון שומרים
/// את הדיווח בתור המשותף לכל החלונות עם ניסיון חוזר אוטומטי; דחייה קבועה של
/// השרת (400/422) נזרקת לתוסף ואינה נכנסת לתור.
class PluginReportService {
  PluginReportService({
    http.Client? client,
    PendingReportStore? reportStore,
    SentReportsCounter? sentCounter,
  }) : _client = client ?? _shared,
       _reports = reportStore ?? PendingReportStore.instance,
       _sentHistory = SentReportHistory(
         store: reportStore,
         counter: sentCounter,
         boxName: queueBoxName,
         kind: sentKind,
         idField: 'reportId',
         limit: maxSentReportsToKeep,
         fromJson: PluginReportRecord.fromJson,
       );

  static final Uri endpoint = Uri.parse(
    'https://otzaria.org/api/plugin-reports',
  );

  static const String queueBoxName = 'plugin_reports_queue';
  static const String pendingReportsKey = 'pending_reports';
  static const String sentReportsKey = 'sent_reports';
  static const int maxSentReportsToKeep = 100;
  static const Duration _timeout = Duration(seconds: 10);

  /// תמונות הן מגה-בתים רבים; בחיבור איטי 10 שניות לא מספיקות.
  static const Duration _timeoutWithImages = Duration(minutes: 2);
  static const int _maxQueuedFlushPerRun = 20;

  /// סוגי הדיווח המוכרים לשרת; ערך לא מוכר מתורגם ל-'other'.
  static const Set<String> reportTypes = {'bug', 'crash', 'content', 'other'};

  /// אורך מרבי לשדה הפירוט; טקסט ארוך יותר נחתך לפני השליחה.
  static const int maxDetailsLength = 5000;

  static final _flush = ReportQueueFlush();

  /// עוצר את השליחה האוטומטית וממתין לשליחה שבאמצע, כדי שכתיבה חיצונית לתור
  /// (שחזור מגיבוי) לא תדרוס אותה. `startAutomaticFlush` מפעיל מחדש בעלייה.
  static Future<void> suspendAutomaticFlush() => _flush.suspend();

  /// סוגי התור במסד המשותף — זהים למפתחות שהמיגרציה מ-Hive יצרה.
  static const String pendingKind = '$queueBoxName/$pendingReportsKey';
  static const String sentKind = '$queueBoxName/$sentReportsKey';

  /// דיווחים עם תמונות; מופרדים מ-[pendingKind] כדי שמעדכן אופליין ישן לא יאסוף
  /// אותם ויסמן אותם כנשלחו בלי התמונות.
  static const String pendingKindV2 = kPluginReportsPendingKindV2;

  static String _kindFor(PluginReportRecord record) =>
      record.images.isEmpty ? pendingKind : pendingKindV2;

  final http.Client _client;
  final PendingReportStore _reports;
  final SentReportHistory<PluginReportRecord> _sentHistory;

  static final http.Client _shared = _createClient();

  static http.Client _createClient() {
    final client = http.Client();
    HttpClientRegistry.register(client.close);
    return client;
  }

  static String generateReportId() => generateReportUuid();

  static String normalizeReportType(String? raw) {
    final value = raw?.trim().toLowerCase() ?? '';
    return reportTypes.contains(value) ? value : 'other';
  }

  bool get _queueWhenOfflineEnabled =>
      Settings.getValue<bool>(
        SettingsRepository.keyQueueErrorReportsWhenOffline,
      ) ??
      true;

  bool get _isOfflineMode =>
      Settings.getValue<bool>(SettingsRepository.keyOfflineMode) ?? false;

  /// בונה רשומת דיווח מוכנה לשליחה: נרמול סוג, חיתוך פירוט וזיהוי הגרסה.
  Future<PluginReportRecord> buildRecord({
    required String pluginUid,
    required String pluginName,
    required String pluginVersion,
    required String details,
    String? reportType,
    String? reporterEmail,
    List<AppReportImage> images = const [],
  }) async {
    final trimmedDetails = details.trim();
    if (trimmedDetails.isEmpty) {
      throw Exception('details required');
    }

    String? appVersion;
    try {
      appVersion = appReleaseVersion(await PackageInfo.fromPlatform());
    } catch (_) {}

    final email = reporterEmail?.trim() ?? '';
    return PluginReportRecord(
      reportId: generateReportId(),
      pluginUid: pluginUid,
      pluginName: pluginName,
      pluginVersion: pluginVersion,
      reportType: normalizeReportType(reportType),
      details: trimmedDetails.length > maxDetailsLength
          ? trimmedDetails.substring(0, maxDetailsLength)
          : trimmedDetails,
      reporterEmail: email.isEmpty ? null : email,
      appVersion: appVersion,
      platform: Platform.operatingSystem,
      createdAt: DateTime.now(),
      images: images,
    );
  }

  /// שולח דיווח או שומר אותו בתור. זורק על דחייה קבועה של השרת,
  /// ועל מצב לא-מקוון כשהתור האוטומטי כבוי בהגדרות.
  Future<PluginReportDeliveryStatus> submitReport(
    PluginReportRecord record,
  ) async {
    if (_isOfflineMode) {
      if (!_queueWhenOfflineEnabled) {
        throw Exception('offline and report queue is disabled');
      }
      await _enqueueIfNeeded(record);
      return PluginReportDeliveryStatus.queued;
    }

    final attemptResult = await _trySend(record);
    if (attemptResult.isSuccess) {
      await _saveSentReport(record);
      _flush.runInBackground(flushPendingReports);
      return attemptResult.imagesDropped
          ? PluginReportDeliveryStatus.sentWithoutImages
          : PluginReportDeliveryStatus.sent;
    }

    if (attemptResult.isPermanentFailure) {
      throw Exception(attemptResult.message);
    }

    await _enqueueIfNeeded(record);
    return PluginReportDeliveryStatus.queued;
  }

  /// שולח דיווח שמור מהתור. הרשומה מוסרת מהתור לפני השליחה — אחרת
  /// ה-flush שההצלחה מפעילה עלול לטעון את התור לפניה ולשלוח אותה שוב.
  Future<PluginReportDeliveryStatus> submitPendingReport(
    PluginReportRecord record,
  ) async {
    if (_isOfflineMode && !_queueWhenOfflineEnabled) {
      throw Exception('offline and report queue is disabled');
    }
    await deletePendingReport(record.reportId);
    // כשל זמני מחזיר את הרשומה לתור בתוך submitReport.
    return submitReport(record);
  }

  Future<int> getPendingReportsCount() =>
      _reports.countByKind(pendingKind, additionalKind: pendingKindV2);

  Future<List<PluginReportRecord>> getPendingReports() async {
    return (await _reports.listByKind(
      pendingKind,
      additionalKind: pendingKindV2,
    )).map(_decode).toList();
  }

  /// היסטוריית הנשלחים מוצגת מהחדש לישן, ולכן הפוכה לסדר ההוספה.
  Future<List<PluginReportRecord>> getSentReports() => _sentHistory.list();

  /// כל הדיווחים שנשלחו אי-פעם — לא רק אלה שנשארו בהיסטוריה.
  Future<int> getSentReportsTotal() => _sentHistory.total();

  Future<void> deletePendingReport(String reportId) async {
    await _reports.deleteIds(await _rowIdsOf(reportId));
  }

  /// מעדכן סוג ופירוט של דיווח בתור. שינוי בתוכן מקבל `reportId` חדש: השרת
  /// מסנן מזהה שכבר נקלט, והגרסה המתוקנת הייתה נבלעת כשליחה כפולה.
  Future<void> updatePendingReport(
    String reportId, {
    required String reportType,
    required String details,
    List<AppReportImage>? images,
  }) async {
    final row = await _reports.findByPayloadId(
      pendingKind,
      reportId,
      idField: 'reportId',
      additionalKind: pendingKindV2,
    );
    if (row == null) return;

    final current = _decode(row);
    final type = normalizeReportType(reportType);
    final trimmed = details.trim();
    final text = trimmed.length > maxDetailsLength
        ? trimmed.substring(0, maxDetailsLength)
        : trimmed;
    if (text.isEmpty) {
      throw Exception('details required');
    }
    final newImages = images ?? current.images;
    if (type == current.reportType &&
        text == current.details &&
        _sameImages(newImages, current.images)) {
      return;
    }

    final updated = current.copyWith(
      reportId: generateReportId(),
      reportType: type,
      details: text,
      images: newImages,
    );
    await _reports.updatePayload(
      row.id,
      updated.toJson(),
      kind: _kindFor(updated),
    );
  }

  Future<void> clearPendingReports() async {
    await _reports.deleteAllOfKind(pendingKind, additionalKind: pendingKindV2);
  }

  Future<void> deleteSentReport(String reportId) =>
      _sentHistory.delete(reportId);

  Future<void> clearSentReports() => _sentHistory.clear();

  static PluginReportRecord _decode(PendingReport row) =>
      PluginReportRecord.fromJson(row.payload);

  Future<List<int>> _rowIdsOf(String reportId) => _reports.idsWhere(
    pendingKind,
    'reportId',
    reportId,
    additionalKind: pendingKindV2,
  );

  // הבתים נבדקים לפי זהות, כמו ב-AppReportImage.
  static bool _sameImages(
    List<AppReportImage> a,
    List<AppReportImage> b,
  ) =>
      a.length == b.length &&
      Iterable.generate(a.length).every((i) => a[i] == b[i]);

  /// מנסה לשלוח את הדיווחים השמורים; עוצר בכשל זמני ראשון, ומסיר מהתור
  /// דיווחים שנדחו סופית. מחזיר את מספר הדיווחים שנשלחו.
  Future<int> flushPendingReports() async {
    if (_isOfflineMode) return 0;

    return _flush.run(() async {
      // שורה אחת בכל פעם: תמונות הן מגה-בתים, ועשרים כאלה בזיכרון הן יותר מדי.
      final rowIds = await _reports.listRowIds(
        pendingKind,
        additionalKind: pendingKindV2,
        afterId: 0,
        limit: _maxQueuedFlushPerRun,
      );
      var sentCount = 0;

      for (final rowId in rowIds) {
        final row = await _reports.findByRowId(
          pendingKind,
          rowId,
          additionalKind: pendingKindV2,
        );
        if (row == null) continue;
        final record = _decode(row);
        final attemptResult = await _trySend(record);

        if (attemptResult.isSuccess) {
          await _reports.deleteIds([row.id]);
          await _saveSentReport(record);
          sentCount++;
          continue;
        }

        if (attemptResult.isPermanentFailure) {
          debugPrint(
            'Plugin report permanently failed and was removed from queue: '
            '${record.reportId}',
          );
          await _reports.deleteIds([row.id]);
          continue;
        }

        break;
      }

      return sentCount;
    });
  }

  Future<void> startAutomaticFlush() async {
    _flush.start(flushPendingReports);
  }

  /// הדיווחים השמורים לסקריפט השליחה ממחשב מחובר.
  OfflineReportBatch offlineSendBatch(List<PluginReportRecord> records) {
    return OfflineReportBatch(
      endpoint: endpoint.toString(),
      // התמונות נכללות בגוף, ולכן הקובץ גדול לפי [imagesBytes].
      payloads: records.map((record) => record.toApiPayload()).toList(),
      ids: records.map((record) => record.reportId).toList(),
      idField: 'reportId',
    );
  }

  Future<void> _enqueueIfNeeded(PluginReportRecord record) async {
    if ((await _rowIdsOf(record.reportId)).isNotEmpty) {
      return;
    }

    await _reports.add(_kindFor(record), record.toJson());
  }

  Future<void> _saveSentReport(PluginReportRecord record) =>
      _sentHistory.save(record.reportId, record.withoutImages().toJson());

  /// סך בתי התמונות בדיווחים, להערכת גודל סקריפט שליחה (לפני base64).
  static int imagesBytes(Iterable<PluginReportRecord> records) => records.fold(
    0,
    (sum, record) =>
        sum +
        record.images.fold<int>(
          0,
          (inner, image) => inner + image.bytes.length,
        ),
  );

  /// התמונות עומדות במכסות החוזה (מספר, גודל לתמונה וסך הכול).
  static bool _imagesWithinLimits(List<AppReportImage> images) =>
      images.length <= AppReportImage.maxCount &&
      images.every((image) => image.bytes.length <= AppReportImage.maxBytes) &&
      images.fold<int>(0, (sum, image) => sum + image.bytes.length) <=
          AppReportImage.maxTotalBytes;

  // קידוד תמונות מקפיא את החלון; סטטי כדי שהסגירה לא תלכוד את `this`.
  static Future<Uint8List> _encodeBody(PluginReportRecord record) {
    Uint8List encode() => utf8.encode(jsonEncode(record.toApiPayload()));
    return record.images.isEmpty ? Future.value(encode()) : Isolate.run(encode);
  }

  Future<_SendAttemptResult> _trySend(PluginReportRecord record) async {
    final hasImages = record.images.isNotEmpty;
    if (hasImages && !_imagesWithinLimits(record.images)) {
      return const _SendAttemptResult.permanentFailure(
        'report images exceed limits',
      );
    }
    try {
      final request = http.Request('POST', endpoint)
        ..headers['Content-Type'] = 'application/json; charset=utf-8'
        ..bodyBytes = await _encodeBody(record);
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(hasImages ? _timeoutWithImages : _timeout);

      switch (ReportServerResponse(response.statusCode, null).kind) {
        case ReportResponseKind.accepted:
          // שרת ישן מתעלם משדה לא מוכר ומוחק את התמונות בלי לספר.
          final body = ReportServerResponse.decodeBody(response.bodyBytes);
          final stored = body?['images'];
          return _SendAttemptResult.success(
            imagesDropped:
                hasImages && !(stored is int && stored >= record.images.length),
          );
        // בלי תמונות תור התוספים מנסה שוב גם על 413; עם תמונות הגודל קבוע.
        case ReportResponseKind.rejected
            when hasImages ||
                response.statusCode != HttpStatus.requestEntityTooLarge:
          return _SendAttemptResult.permanentFailure(
            'report rejected: HTTP ${response.statusCode}',
          );
        default:
          break;
      }

      return _SendAttemptResult.transientFailure(
        'server error: HTTP ${response.statusCode}',
      );
    } on SocketException catch (e) {
      debugPrint('Plugin report network error: $e');
      return const _SendAttemptResult.transientFailure('no internet');
    } on http.ClientException catch (e) {
      debugPrint('Plugin report client error: $e');
      return const _SendAttemptResult.transientFailure('send failed');
    } on TimeoutException {
      return const _SendAttemptResult.transientFailure('server timeout');
    } catch (e) {
      debugPrint('Plugin report unexpected error: $e');
      return const _SendAttemptResult.transientFailure(
        'unexpected send error',
      );
    }
  }
}

class _SendAttemptResult {
  final bool isSuccess;
  final String message;
  final bool isPermanentFailure;

  /// נשלחו תמונות והשרת לא אישר אותן.
  final bool imagesDropped;

  const _SendAttemptResult._({
    required this.isSuccess,
    required this.message,
    required this.isPermanentFailure,
    this.imagesDropped = false,
  });

  const _SendAttemptResult.success({bool imagesDropped = false})
    : this._(
        isSuccess: true,
        message: '',
        isPermanentFailure: false,
        imagesDropped: imagesDropped,
      );

  const _SendAttemptResult.transientFailure(String message)
    : this._(isSuccess: false, message: message, isPermanentFailure: false);

  const _SendAttemptResult.permanentFailure(String message)
    : this._(isSuccess: false, message: message, isPermanentFailure: true);
}
