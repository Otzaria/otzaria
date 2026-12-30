import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/core/http_client_registry.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/reports/report_operation_lock.dart';
import 'package:otzaria/reports/report_queue_flush.dart';
import 'package:otzaria/reports/repository/sent_report_history.dart';
import 'package:otzaria/services/offline_report_script_builder.dart';
import 'package:otzaria/services/sent_reports_counter.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/update/app_release_version.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// תוצאת מסירה של דיווח תוסף: נשלח עכשיו או נשמר בתור לשליחה מאוחרת.
/// [queuedImagesUnconfirmed]: השרת ענה, אך לא אישר שכל התמונות נשמרו, ולכן
/// הדיווח נשאר בתור עם התמונות.
enum PluginReportDeliveryStatus { sent, queued, queuedImagesUnconfirmed }

/// דיווח בתור כפי שהוא מוצג ברשימה: בלי התמונות, עם מספרן.
typedef PluginReportSummary = ({PluginReportRecord record, int imageCount});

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
    @visibleForTesting Duration Function(int bodyBytes)? uploadTimeout,
  }) : _client = client ?? _shared,
       _uploadTimeout = uploadTimeout ?? PluginReportService.uploadTimeout,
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

  /// זמן ההעלאה לדיווח עם תמונות, לפי גודלו: מספיק גם בקצב של 64KB לשנייה.
  @visibleForTesting
  static Duration uploadTimeout(int bodyBytes) {
    final seconds = bodyBytes ~/ (64 * 1024);
    return Duration(seconds: seconds > 120 ? seconds : 120);
  }

  static const int _maxQueuedFlushPerRun = 20;

  /// דיווח עם תמונות שנדחה, לא אושר או לא הועלה בזמן נשאר בתור; השליחה
  /// האוטומטית ממתינה לפני העלאה חוזרת שלו, במקום להעלות מגה-בתים כל חמש דקות.
  static const Duration _imagesRetryDelay = Duration(hours: 1);
  static final Map<String, DateTime> _heldUntil = {};

  /// מזהים שחודשו בהרצה זו. הם אינם מתחדשים שוב, כדי ששרת שמשמיט תמונות תמיד
  /// לא יקבל עותק נוסף בכל ניסיון.
  static final Set<String> _renewedIds = {};

  /// סוגי הדיווח המוכרים לשרת; ערך לא מוכר מתורגם ל-'other'.
  static const Set<String> reportTypes = {'bug', 'crash', 'content', 'other'};

  /// אורך מרבי לשדה הפירוט; טקסט ארוך יותר נחתך לפני השליחה.
  static const int maxDetailsLength = 5000;

  static final _flush = ReportQueueFlush();
  static final _withReportLock = ReportOperationLock().run;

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
  final Duration Function(int bodyBytes) _uploadTimeout;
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

    if (record.images.isNotEmpty) return _submitThroughQueue(record);

    final attempt = await _trySend(record);
    switch (attempt.kind) {
      case _AttemptKind.success:
        await _saveSentReport(record);
        _flushInBackground();
        return PluginReportDeliveryStatus.sent;
      case _AttemptKind.rejected:
        throw Exception(attempt.message);
      case _AttemptKind.unconfirmed:
      case _AttemptKind.transient:
      case _AttemptKind.slowUpload:
        await _enqueueIfNeeded(record);
        return PluginReportDeliveryStatus.queued;
    }
  }

  /// דיווח עם תמונות נשמר בתור לפני ההעלאה, שעלולה להימשך דקות: סגירת התוכנה
  /// באמצע לא תאבד אותו.
  Future<PluginReportDeliveryStatus> _submitThroughQueue(
    PluginReportRecord record,
  ) => _withReportLock(record.reportId, () async {
    await _enqueueIfNeeded(record);
    final rowId = (await _rowIdsOf(record.reportId)).firstOrNull;
    final attempt = rowId == null
        ? null
        : await _deliverQueued(rowId, record.reportId, keepRejected: false);
    return _statusOf(attempt, record.reportId);
  });

  /// שולח דיווח שמור מהתור. הוא נשאר שם עד שהשרת מאשר את קליטתו; הנעילה
  /// מונעת שליחה כפולה במקביל ל-flush.
  Future<PluginReportDeliveryStatus> submitPendingReport(
    String reportId,
  ) async {
    if (_isOfflineMode) {
      if (!_queueWhenOfflineEnabled) {
        throw Exception('offline and report queue is disabled');
      }
      return PluginReportDeliveryStatus.queued;
    }
    return _withReportLock(reportId, () async {
      final rowId = (await _rowIdsOf(reportId)).firstOrNull;
      return _statusOf(
        rowId == null ? null : await _deliverQueued(rowId, reportId),
        reportId,
      );
    });
  }

  /// [attempt] ריק כשהדיווח כבר לא היה בתור.
  Future<PluginReportDeliveryStatus> _statusOf(
    _SendAttempt? attempt,
    String reportId,
  ) async {
    switch (attempt?.kind) {
      case _AttemptKind.success:
        _flushInBackground();
        return PluginReportDeliveryStatus.sent;
      case _AttemptKind.transient:
      case _AttemptKind.slowUpload:
        return PluginReportDeliveryStatus.queued;
      case _AttemptKind.unconfirmed:
        return PluginReportDeliveryStatus.queuedImagesUnconfirmed;
      case _AttemptKind.rejected:
        throw Exception(attempt!.message);
      case null:
        if (await _sentHistory.contains(reportId)) {
          return PluginReportDeliveryStatus.sent;
        }
        throw Exception('report is no longer queued');
    }
  }

  Future<int> getPendingReportsCount() =>
      _reports.countByKind(pendingKind, additionalKind: pendingKindV2);

  /// הדיווחים שבתור, בלי לטעון את התמונות שלהם.
  Future<List<PluginReportSummary>> getPendingReportSummaries() async => [
    for (final (:row, :count) in await _reports.listWithoutArray(
      pendingKind,
      'images',
      additionalKind: pendingKindV2,
    ))
      (record: _decode(row), imageCount: count),
  ];

  /// דיווח אחד מהתור, עם התמונות; null כשכבר נשלח או הוסר.
  Future<PluginReportRecord?> findPendingReport(String reportId) async {
    final row = await _rowOf(reportId);
    return row == null ? null : _decode(row);
  }

  /// היסטוריית הנשלחים מוצגת מהחדש לישן, ולכן הפוכה לסדר ההוספה.
  Future<List<PluginReportRecord>> getSentReports() => _sentHistory.list();

  /// כל הדיווחים שנשלחו אי-פעם — לא רק אלה שנשארו בהיסטוריה.
  Future<int> getSentReportsTotal() => _sentHistory.total();

  Future<bool> deletePendingReport(String reportId) async =>
      await _reports.deleteIds(
        await _rowIdsOf(reportId),
        expectedPayloadId: reportId,
        idField: 'reportId',
      ) >
      0;

  /// מעדכן סוג ופירוט של דיווח בתור. שינוי בתוכן מקבל `reportId` חדש: השרת
  /// מסנן מזהה שכבר נקלט, והגרסה המתוקנת הייתה נבלעת כשליחה כפולה.
  /// מחזיר false כשהדיווח כבר לא בתור, ולכן השינוי לא נשמר.
  Future<bool> updatePendingReport(
    String reportId, {
    required String reportType,
    required String details,
    List<AppReportImage>? images,
  }) async {
    final row = await _rowOf(reportId);
    if (row == null) return false;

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
      return true;
    }

    final updated = current.copyWith(
      reportId: generateReportId(),
      reportType: type,
      details: text,
      images: newImages,
    );
    return _replaceQueued(row.id, reportId, updated);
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

  Future<PendingReport?> _rowOf(String reportId) => _reports.findByPayloadId(
    pendingKind,
    reportId,
    idField: 'reportId',
    additionalKind: pendingKindV2,
  );

  /// פעולה על שורה מותנית במזהה שנקרא ממנה: עריכה בזמן העלאה מחליפה את המזהה,
  /// ותשובה לגרסה הקודמת אסור שתיגע בגרסה הערוכה.
  Future<bool> _replaceQueued(
    int rowId,
    String expectedReportId,
    PluginReportRecord updated,
  ) => _reports.updatePayload(
    rowId,
    updated,
    kind: _kindFor(updated),
    expectedPayloadId: expectedReportId,
    idField: 'reportId',
  );

  Future<void> _removeQueued(int rowId, String expectedReportId) =>
      _reports.deleteIds(
        [rowId],
        expectedPayloadId: expectedReportId,
        idField: 'reportId',
      );

  // הבתים נבדקים לפי זהות, כמו ב-AppReportImage.
  static bool _sameImages(
    List<AppReportImage> a,
    List<AppReportImage> b,
  ) =>
      a.length == b.length &&
      Iterable.generate(a.length).every((i) => a[i] == b[i]);

  /// מנסה לשלוח את הדיווחים השמורים; עוצר בכשל זמני ראשון, ומסיר מהתור
  /// דיווחים בלי תמונות שנדחו סופית. מחזיר את מספר הדיווחים שנשלחו.
  /// [automatic]: מדלג על דיווחים שממתינים לפי [_imagesRetryDelay].
  Future<int> flushPendingReports({bool automatic = false}) async {
    if (_isOfflineMode) return 0;

    return _flush.run(() async {
      var sentCount = 0;
      var attempts = 0;
      var cursor = 0;
      String? imagesKind = pendingKindV2;
      while (attempts < _maxQueuedFlushPerRun) {
        final rowIds = await _reports.listRowIds(
          pendingKind,
          additionalKind: imagesKind,
          afterId: cursor,
          limit: _maxQueuedFlushPerRun - attempts,
        );
        if (rowIds.isEmpty) break;
        // שורה אחת בכל פעם: תמונות הן מגה-בתים, ועשרים כאלה בזיכרון הן יותר מדי.
        for (final rowId in rowIds) {
          cursor = rowId;
          final reportId = await _reports.stringFieldForRow(
            pendingKind,
            rowId,
            'reportId',
            additionalKind: pendingKindV2,
          );
          if (reportId == null || (automatic && _isHeld(reportId))) continue;
          attempts++;
          final attempt = await _withReportLock(
            reportId,
            () => _deliverQueued(rowId, reportId),
          );
          if (attempt?.kind == _AttemptKind.success) sentCount++;
          if (attempt?.kind == _AttemptKind.transient) return sentCount;
          if (attempt?.kind == _AttemptKind.slowUpload) {
            // גם שאר התמונות היו ממתינות עד תום הזמן; ממשיכים בלעדיהן.
            imagesKind = null;
            break;
          }
        }
      }
      return sentCount;
    });
  }

  void _flushInBackground() =>
      _flush.runInBackground(() => flushPendingReports(automatic: true));

  static bool _isHeld(String reportId) =>
      _heldUntil[reportId]?.isAfter(DateTime.now()) ?? false;

  /// שולח שורה מהתור ומעדכן אותה לפי התשובה; רץ תחת הנעילה של [reportId].
  /// null כשהשורה כבר אינה מחזיקה את הדיווח הזה. [keepRejected]: דיווח עם
  /// תמונות שנדחה נשאר בתור, כדי שהמשתמש יוכל לערוך אותו.
  Future<_SendAttempt?> _deliverQueued(
    int rowId,
    String reportId, {
    bool keepRejected = true,
  }) async {
    final row = await _reports.findByRowId(
      pendingKind,
      rowId,
      additionalKind: pendingKindV2,
    );
    if (row == null) return null;
    final record = _decode(row);
    if (record.reportId != reportId) return null;
    // נקלט, והתוכנה נסגרה לפני שהשורה הוסרה.
    if (await _sentHistory.contains(reportId)) {
      await _removeQueued(rowId, reportId);
      return const _SendAttempt(_AttemptKind.success);
    }

    final attempt = await _trySend(record);
    if (!attempt.storedWithoutAllImages || _renewedIds.contains(reportId)) {
      return _settle(rowId, record, attempt, keepRejected: keepRejected);
    }
    // המזהה תפוס בשרת ברשומה בלי כל התמונות, וכל ניסיון נוסף בו ייענה כך.
    // המזהה החדש ננעל לפני שהוא נכתב, כדי ש-flush מקביל לא יעלה אותו שוב.
    final renewed = record.copyWith(reportId: generateReportId());
    return _withReportLock(renewed.reportId, () async {
      if (!await _replaceQueued(rowId, reportId, renewed)) return attempt;
      _renewedIds.add(renewed.reportId);
      return _settle(
        rowId,
        renewed,
        await _trySend(renewed),
        keepRejected: keepRejected,
      );
    });
  }

  /// מעדכן את השורה של [record] לפי תשובת השרת.
  Future<_SendAttempt> _settle(
    int rowId,
    PluginReportRecord record,
    _SendAttempt attempt, {
    required bool keepRejected,
  }) async {
    _heldUntil.remove(record.reportId);
    switch (attempt.kind) {
      case _AttemptKind.success:
        await _saveSentReport(record);
        await _removeQueued(rowId, record.reportId);
      case _AttemptKind.rejected when record.images.isEmpty || !keepRejected:
        debugPrint(
          'Plugin report permanently failed and was removed from queue: '
          '${record.reportId}',
        );
        await _removeQueued(rowId, record.reportId);
      case _AttemptKind.rejected:
      case _AttemptKind.unconfirmed:
      case _AttemptKind.slowUpload:
        _heldUntil[record.reportId] = DateTime.now().add(_imagesRetryDelay);
      case _AttemptKind.transient:
        break;
    }
    return attempt;
  }

  Future<void> startAutomaticFlush() async {
    _flush.start(() => flushPendingReports(automatic: true));
  }

  /// הדיווחים השמורים לסקריפט השליחה ממחשב מחובר.
  OfflineReportBatch offlineSendBatch(List<PluginReportRecord> records) =>
      _offlineBatch(records);

  static OfflineReportBatch _offlineBatch(List<PluginReportRecord> records) {
    return OfflineReportBatch(
      endpoint: endpoint.toString(),
      payloads: records.map((record) => record.toApiPayload()).toList(),
      ids: records.map((record) => record.reportId).toList(),
      labels: [
        for (final record in records)
          (
            title: record.pluginName,
            detail: ReportMessages.offlineScriptPluginReport,
          ),
      ],
      confirmsImages: true,
    );
  }

  /// כמו [offlineSendBatch], ישירות מהתור ודיווח אחד בכל פעם.
  OfflineReportQueue get offlineSendQueue => OfflineReportQueue(
    store: _reports,
    kind: pendingKind,
    additionalKind: pendingKindV2,
    header: _offlineBatch(const []),
    batchOf: _offlineBatchOf,
    isReadable: _canReadForExport,
    scanWithout: const ['images'],
  );

  static bool _canReadForExport(PendingReport row) {
    _decode(row);
    return true;
  }

  static OfflineReportBatch _offlineBatchOf(PendingReport row) =>
      _offlineBatch([_decode(row)]);

  Future<void> _enqueueIfNeeded(PluginReportRecord record) async {
    if ((await _rowIdsOf(record.reportId)).isNotEmpty) {
      return;
    }

    await _reports.add(_kindFor(record), record);
  }

  Future<void> _saveSentReport(PluginReportRecord record) =>
      _sentHistory.save(record.reportId, record.withoutImages().toJson());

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

  Future<_SendAttempt> _trySend(PluginReportRecord record) async {
    final hasImages = record.images.isNotEmpty;
    if (hasImages && !_imagesWithinLimits(record.images)) {
      return const _SendAttempt(
        _AttemptKind.rejected,
        message: 'report images exceed limits',
      );
    }
    final abort = Completer<void>();
    try {
      final request =
          http.AbortableRequest('POST', endpoint, abortTrigger: abort.future)
            ..headers['Content-Type'] = 'application/json; charset=utf-8'
            ..bodyBytes = await _encodeBody(record);
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(
            hasImages ? _uploadTimeout(request.bodyBytes.length) : _timeout,
          );

      final reply = ReportServerResponse(
        response.statusCode,
        hasImages ? ReportServerResponse.decodeBody(response.bodyBytes) : null,
      );
      switch (reply.kind) {
        case ReportResponseKind.accepted
            when !hasImages || reply.confirmsImages(record.images.length):
          return const _SendAttempt(_AttemptKind.success);
        case ReportResponseKind.accepted:
          return _SendAttempt(
            _AttemptKind.unconfirmed,
            storedWithoutAllImages:
                reply.success && reply.duplicate && reply.storedImages != null,
          );
        // בלי תמונות תור התוספים מנסה שוב גם על 413; עם תמונות הגודל קבוע.
        case ReportResponseKind.rejected
            when hasImages ||
                response.statusCode != HttpStatus.requestEntityTooLarge:
          return _SendAttempt(
            _AttemptKind.rejected,
            message: 'report rejected: HTTP ${response.statusCode}',
          );
        default:
          return const _SendAttempt(_AttemptKind.transient);
      }
    } on SocketException catch (e) {
      debugPrint('Plugin report network error: $e');
      return const _SendAttempt(_AttemptKind.transient);
    } on http.ClientException catch (e) {
      debugPrint('Plugin report client error: $e');
      return const _SendAttempt(_AttemptKind.transient);
    } on TimeoutException {
      // בלי ביטול ההעלאה נמשכת ברקע, והשרת עלול לקלוט דיווח שנחשב כאן ככשל.
      abort.complete();
      return _SendAttempt(
        hasImages ? _AttemptKind.slowUpload : _AttemptKind.transient,
      );
    } catch (e) {
      debugPrint('Plugin report unexpected error: $e');
      return const _SendAttempt(_AttemptKind.transient);
    }
  }
}

/// [unconfirmed]: תשובת 2xx שאינה מאשרת שכל התמונות נשמרו. [slowUpload]:
/// העלאת תמונות שלא הסתיימה בזמן; דיווחים קטנים עוד יכולים להישלח.
enum _AttemptKind { success, unconfirmed, transient, slowUpload, rejected }

class _SendAttempt {
  const _SendAttempt(
    this.kind, {
    this.message = '',
    this.storedWithoutAllImages = false,
  });

  final _AttemptKind kind;
  final String message;

  /// השרת דיווח על כפילות של רשומה קיימת שחסרות בה תמונות.
  final bool storedWithoutAllImages;
}
