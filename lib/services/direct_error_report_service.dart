import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/reports/report_queue_flush.dart';
import 'package:otzaria/reports/repository/sent_report_history.dart';
import 'package:otzaria/services/offline_report_script_builder.dart';
import 'package:otzaria/services/sent_reports_counter.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

export 'package:otzaria/services/offline_report_script_builder.dart'
    show OfflineSendScript, OfflineSendScriptTarget;

enum DirectReportDeliveryStatus {
  sent,
  queued,
  failed,
}

class DirectReportDeliveryResult {
  final DirectReportDeliveryStatus status;
  final String message;

  /// השרת קלט את הדיווח אך לא שלח מייל, כי תוכן זהה כבר נשלח בעבר.
  final bool isDuplicate;

  /// אתר ישן קלט הצעת תיקון כטקסט חופשי בלבד (חסר `correction_supported`).
  final bool correctionNotSupported;

  /// 409: השרת מחזיק תוכן אחר תחת אותו `report_id`.
  final bool isIdConflict;

  const DirectReportDeliveryResult._({
    required this.status,
    required this.message,
    this.isDuplicate = false,
    this.correctionNotSupported = false,
    this.isIdConflict = false,
  });

  factory DirectReportDeliveryResult.sent(
    String message, {
    bool isDuplicate = false,
    bool correctionNotSupported = false,
  }) {
    return DirectReportDeliveryResult._(
      status: DirectReportDeliveryStatus.sent,
      message: message,
      isDuplicate: isDuplicate,
      correctionNotSupported: correctionNotSupported,
    );
  }

  factory DirectReportDeliveryResult.queued(String message) {
    return DirectReportDeliveryResult._(
      status: DirectReportDeliveryStatus.queued,
      message: message,
    );
  }

  factory DirectReportDeliveryResult.failed(
    String message, {
    bool isIdConflict = false,
  }) {
    return DirectReportDeliveryResult._(
      status: DirectReportDeliveryStatus.failed,
      message: message,
      isIdConflict: isIdConflict,
    );
  }

  bool get isSent => status == DirectReportDeliveryStatus.sent;

  bool get isQueued => status == DirectReportDeliveryStatus.queued;
}

typedef DirectReportQueueSnapshot = ({
  List<DirectErrorReport> reports,
  int unreadableCount,
});

class DirectErrorReportService {
  static const String _endpoint = 'https://otzaria.org/api/reportingerrors';
  static const String queueBoxName = 'error_reports_queue';
  static const String pendingReportsKey = 'pending_reports';
  static const String sentReportsKey = 'sent_reports';
  static const int maxSentReportsToKeep = 100;
  static const Duration _timeout = Duration(seconds: 10);
  static const int _maxQueuedFlushPerRun = 20;
  static const String _otzariaDirectReportTarget = 'אוצריא';
  static const String _sefariaDirectReportTarget = 'ספריא';

  static final _flush = ReportQueueFlush();
  static final _linkDeliveries = Expando<Map<String, _LinkDelivery>>();

  /// עוצר את השליחה האוטומטית וממתין לשליחה שבאמצע, כדי שכתיבה חיצונית לתור
  /// (שחזור מגיבוי) לא תדרוס אותה. `startAutomaticFlush` מפעיל מחדש בעלייה.
  static Future<void> suspendAutomaticFlush() => _flush.suspend();

  /// סוגי התור במסד המשותף — זהים למפתחות שהמיגרציה מ-Hive יצרה.
  static const String pendingKind = '$queueBoxName/$pendingReportsKey';
  static const String linkTargetsPendingKind = kLinkTargetsPendingKind;

  /// Unknown structured kinds must not be restored into an older collector's
  /// free-text path. This also protects a payload with a missing kind.
  static String pendingKindForPayload(Map<String, dynamic> payload) {
    return needsProtectedDirectReportQueue(payload)
        ? linkTargetsPendingKind
        : pendingKind;
  }

  static const String sentKind = '$queueBoxName/$sentReportsKey';

  final http.Client _client;
  final PendingReportStore _reports;
  final SentReportHistory<DirectErrorReport> _sentHistory;

  DirectErrorReportService({
    http.Client? client,
    PendingReportStore? reportStore,
    SentReportsCounter? sentCounter,
  }) : _client = client ?? http.Client(),
       _reports = reportStore ?? PendingReportStore.instance,
       _sentHistory = SentReportHistory(
         store: reportStore,
         counter: sentCounter,
         boxName: queueBoxName,
         kind: sentKind,
         idField: 'id',
         limit: maxSentReportsToKeep,
         fromJson: DirectErrorReport.fromJson,
         rejectionField: 'rejectionReason',
       );

  /// לקריאה לפני onWindowClose במופע הארוך-טווח (של `startAutomaticFlush`):
  /// ב-Windows admin install ניקוי socket handles ביציאה תוקע לכמה שניות.
  Future<void> closeHttpClient() async {
    _client.close();
  }

  String get senderEmail =>
      (Settings.getValue<String>(
                SettingsRepository.keyErrorReportSenderEmail,
              ) ??
              '')
          .trim();

  bool get queueWhenOfflineEnabled =>
      Settings.getValue<bool>(
        SettingsRepository.keyQueueErrorReportsWhenOffline,
      ) ??
      true;

  bool get _isOfflineMode =>
      Settings.getValue<bool>(SettingsRepository.keyOfflineMode) ?? false;

  Future<void> saveSenderEmail(String email) async {
    await Settings.setValue(
      SettingsRepository.keyErrorReportSenderEmail,
      email.trim(),
    );
  }

  Future<void> clearSenderEmail() async {
    await Settings.setValue(SettingsRepository.keyErrorReportSenderEmail, '');
  }

  Future<void> setQueueWhenOfflineEnabled(bool value) async {
    await Settings.setValue(
      SettingsRepository.keyQueueErrorReportsWhenOffline,
      value,
    );
  }

  /// מצב הדיווח: `queued`, `sent`, `rejected` או `unknown`, שאינו סופי:
  /// במעבר מהתור להיסטוריה הדיווח עשוי להיעדר רגע משתי הרשימות.
  Future<String> lookupReportStatus(String reportId) async {
    final sent = await _rowOf(sentKind, reportId);
    // ניסיון נוסף עשוי להישאר בתור אחרי שכבר נרשמה מסירה.
    if (sent != null && sent.payload['rejectionReason'] == null) return 'sent';
    if (await _rowOf(pendingKind, reportId) != null) return 'queued';
    return sent == null ? 'unknown' : 'rejected';
  }

  Future<int> getPendingReportsCount() => _reports.countByKind(
    pendingKind,
    additionalKind: linkTargetsPendingKind,
  );

  Future<List<DirectErrorReport>> getPendingReports() async =>
      (await getPendingReportsSnapshot()).reports;

  Future<DirectReportQueueSnapshot> getPendingReportsSnapshot() async =>
      _decodeReports(
        await _reports.listByKind(
          pendingKind,
          additionalKind: linkTargetsPendingKind,
        ),
      );

  static DirectReportQueueSnapshot _decodeReports(
    Iterable<PendingReport> rows,
  ) {
    final reports = <DirectErrorReport>[];
    var unreadableCount = 0;
    for (final row in rows) {
      final report = _tryDecode(row);
      if (report == null) {
        unreadableCount++;
      } else {
        reports.add(report);
      }
    }
    return (reports: reports, unreadableCount: unreadableCount);
  }

  static DirectErrorReport? _tryDecode(PendingReport row) {
    try {
      return _decode(row);
    } on ArgumentError {
      return null;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  /// Unknown records stay on disk; a future client may understand them.
  /// The snapshot exposes their count instead of hiding the entire history.
  Future<DirectReportQueueSnapshot> getSentReportsSnapshot() async =>
      _decodeReports((await _reports.listByKind(sentKind)).reversed);

  Future<List<DirectErrorReport>> getSentReports() async =>
      (await getSentReportsSnapshot()).reports;

  Future<void> deleteSentReport(String reportId) =>
      _sentHistory.delete(reportId);

  /// כל הדיווחים שנשלחו אי-פעם — לא רק אלה שנשארו בהיסטוריה.
  Future<int> getSentReportsTotal() => _sentHistory.total();

  Future<void> clearSentReports() => _sentHistory.clear();

  /// מעדכן דיווח בתור. תוכן ששונה מקבל `report_id` חדש: ייתכן שהגרסה הקודמת
  /// כבר נקלטה בשרת, ואותו מזהה עם תוכן אחר נדחה שם ב-409.
  Future<void> updatePendingReport(DirectErrorReport report) async {
    final row = await _rowOf(pendingKind, report.id);
    if (row == null) {
      return;
    }

    final previous = _tryDecode(row);
    if (previous == null) return;
    final previousDigest = _digestOrNull(previous);
    final contentChanged =
        previousDigest == null || previousDigest != _digestOrNull(report);
    final updated = contentChanged
        ? report.withId(DirectErrorReport.generateId(report.id))
        : report;
    await _reports.updatePayload(
      row.id,
      updated.toJson(),
      kind: pendingKindForPayload(updated.toJson()),
      expectedPayloadId: report.id,
    );
  }

  /// 409 = התוכן הזה לא נקלט; שליחתו מחדש היא הגשה חדשה, ולכן במזהה חדש (§2.3).
  /// ידני — כדי שלא יישלח שוב אוטומטית (409 הוא כשל קבוע, §2.4).
  static DirectErrorReport _withNewIdAfterConflict(DirectErrorReport report) =>
      report
          .withId(DirectErrorReport.generateId(report.id))
          .copyWith(queueType: DirectErrorReportQueueType.manual);

  /// null לדיווח שאינו ניתן לסריאליזציה קנונית (surrogate בודד).
  static String? _digestOrNull(DirectErrorReport report) {
    try {
      return report.contentDigest;
    } on ArgumentError {
      return null;
    }
  }

  Future<void> deletePendingReport(String reportId) async {
    await _reports.deleteIds(
      await _reports.idsWhere(
        pendingKind,
        'id',
        reportId,
        additionalKind: linkTargetsPendingKind,
      ),
      expectedPayloadId: reportId,
    );
  }

  static DirectErrorReport _decode(PendingReport row) =>
      DirectErrorReport.fromJson(row.payload);

  Future<PendingReport?> _rowOf(String kind, String reportId) =>
      _reports.findByPayloadId(
        kind,
        reportId,
        additionalKind: kind == pendingKind ? linkTargetsPendingKind : null,
      );

  /// מסמן דיווח מהתור כנשלח ידנית: מעביר אותו להיסטוריית הנשלחים
  /// ומסיר אותו מהתור, מבלי לפנות לשרת.
  Future<void> markPendingReportAsSent(DirectErrorReport report) async {
    if (report.isLinkTarget) {
      await _linkDeliveries[_reports.database]?[report.id]?.result;
      final stored = await _rowOf(sentKind, report.id);
      if (stored?.payload['serverAcceptedLinkTarget'] == true) {
        await deletePendingReport(report.id);
        return;
      }
    }
    await _saveSentReport(report.copyWith(serverAcceptedLinkTarget: false));
    await deletePendingReport(report.id);
  }

  Future<void> queueReport(
    DirectErrorReport report, {
    DirectErrorReportQueueType queueType = DirectErrorReportQueueType.manual,
  }) async {
    final conflict = await _enqueueIfNeeded(report, queueType: queueType);
    if (conflict != null) throw StateError(conflict.message);
  }

  Future<void> clearPendingReports() async {
    await _reports.deleteAllOfKind(
      pendingKind,
      additionalKind: linkTargetsPendingKind,
    );
  }

  Future<DirectReportDeliveryResult> submitPendingReport(
    DirectErrorReport report,
  ) async {
    final result = await submitReport(report);
    if (result.isSent) {
      await deletePendingReport(report.id);
    } else if (result.isIdConflict) {
      final row = await _rowOf(pendingKind, report.id);
      final queued = row == null ? null : _tryDecode(row);
      if (row != null &&
          queued != null &&
          queued.contentDigest == report.contentDigest) {
        final retry = _withNewIdAfterConflict(queued).toJson();
        await _reports.updatePayload(
          row.id,
          retry,
          kind: pendingKindForPayload(retry),
          expectedPayloadId: report.id,
        );
      }
      return DirectReportDeliveryResult.failed(
        ReportMessages.pendingReportIdConflict,
        isIdConflict: true,
      );
    }
    return result;
  }

  /// הדיווחים השמורים לסקריפט השליחה ממחשב מחובר.
  OfflineReportBatch offlineSendBatch(List<DirectErrorReport> reports) =>
      _offlineBatch(reports);

  static OfflineReportBatch _offlineBatch(List<DirectErrorReport> reports) {
    // דיווח פסול היה נדחה בשרת ממילא; הוא נשאר בתור לעריכה ולא מפיל את הייצוא.
    final sendable = reports.where((r) => _digestOrNull(r) != null).toList();
    return OfflineReportBatch(
      endpoint: _endpoint,
      payloads: sendable.map((report) => report.toApiPayload()).toList(),
      ids: sendable.map((report) => report.id).toList(),
      labels: [
        for (final report in sendable)
          (title: report.bookTitle, detail: report.currentRef),
      ],
    );
  }

  /// כמו [offlineSendBatch], ישירות מהתור ודיווח אחד בכל פעם.
  OfflineReportQueue get offlineSendQueue => OfflineReportQueue(
    store: _reports,
    kind: pendingKind,
    additionalKind: linkTargetsPendingKind,
    header: _offlineBatch(const []),
    batchOf: _offlineBatchOf,
    isReadable: _canReadForExport,
  );

  static bool _canReadForExport(PendingReport row) {
    final report = _tryDecode(row);
    return report != null && _digestOrNull(report) != null;
  }

  static OfflineReportBatch _offlineBatchOf(PendingReport row) =>
      _offlineBatch([?_tryDecode(row)]);

  Future<DirectReportDeliveryResult> submitReport(
    DirectErrorReport report, {
    bool allowQueue = true,
  }) async {
    final directReportTargetLabel = _resolveDirectReportTargetLabel(report);
    final existing = await _rowOf(pendingKind, report.id);
    final queued = existing == null ? null : _tryDecode(existing);
    if (existing != null &&
        (queued == null || _digestOrNull(queued) != _digestOrNull(report))) {
      return DirectReportDeliveryResult.failed(
        ReportMessages.reportIdConflict,
        isIdConflict: true,
      );
    }

    if (_isOfflineMode) {
      if (!allowQueue || !queueWhenOfflineEnabled) {
        return DirectReportDeliveryResult.failed(
          ReportMessages.offlineQueueDisabled,
        );
      }

      final conflict = await _enqueueIfNeeded(
        report,
        queueType: DirectErrorReportQueueType.automaticRetry,
      );
      if (conflict != null) return conflict;
      return DirectReportDeliveryResult.queued(
        ReportMessages.queuedOffline(directReportTargetLabel),
      );
    }

    final attemptResult = await _deliver(report);
    if (attemptResult.isSuccess) {
      final sentRecord = _sentRecord(report, attemptResult);
      if (!report.isLinkTarget ||
          (existing == null && !attemptResult.isDuplicate)) {
        _flush.runInBackground(
          () => flushPendingReports(onlyAutomaticRetry: true),
        );
      }
      if (sentRecord.serverAcceptedCorrection == false) {
        return DirectReportDeliveryResult.sent(
          ReportMessages.correctionNotSupportedByServer(
            directReportTargetLabel,
          ),
          isDuplicate: attemptResult.isDuplicate,
          correctionNotSupported: true,
        );
      }
      if (attemptResult.isDuplicate) {
        return DirectReportDeliveryResult.sent(
          ReportMessages.duplicateReport(directReportTargetLabel),
          isDuplicate: true,
        );
      }
      if (_isSefariaReport(report)) {
        return DirectReportDeliveryResult.sent(ReportMessages.sentToSefaria);
      }

      return DirectReportDeliveryResult.sent(ReportMessages.sentToOtzaria);
    }

    if (attemptResult.isPermanentFailure) {
      if (report.isLinkTarget && !attemptResult.isIdConflict) {
        await _preserveRejectedLinkReport(
          report,
          attemptResult.message,
          row: existing,
        );
      }
      return DirectReportDeliveryResult.failed(
        attemptResult.message,
        isIdConflict: attemptResult.isIdConflict,
      );
    }

    if (!allowQueue) {
      return DirectReportDeliveryResult.failed(attemptResult.message);
    }
    final conflict = await _enqueueIfNeeded(
      report,
      queueType: DirectErrorReportQueueType.automaticRetry,
    );
    if (conflict != null) return conflict;
    return DirectReportDeliveryResult.queued(
      ReportMessages.queuedAfterFailure(directReportTargetLabel),
    );
  }

  bool _isSefariaReport(DirectErrorReport report) {
    // הכלה ולא התאמה מדויקת: זהה לניתוב המייל בשרת (getEmailRecipients).
    return !report.isLinkTarget &&
        report.sourceFolder.trim().toLowerCase().contains('sefaria');
  }

  String _resolveDirectReportTargetLabel(DirectErrorReport report) {
    return _isSefariaReport(report)
        ? _sefariaDirectReportTarget
        : _otzariaDirectReportTarget;
  }

  Future<int> flushPendingReports({
    bool onlyAutomaticRetry = false,
  }) async {
    if (_isOfflineMode) return 0;

    return _flush.run(() async {
      final cursorKey =
          '$pendingKind/${onlyAutomaticRetry ? 'automatic' : 'all'}';
      final cursor = await _reports.readFlushCursor(cursorKey);
      Future<List<PendingReport>> page(int afterId) => _reports.listByKind(
        pendingKind,
        additionalKind: linkTargetsPendingKind,
        whereField: onlyAutomaticRetry ? 'queueType' : null,
        equals: DirectErrorReportQueueType.automaticRetry.name,
        afterId: afterId,
        limit: _maxQueuedFlushPerRun,
      );
      var rowsToAttempt = await page(cursor);
      if (rowsToAttempt.isEmpty && cursor > 0) rowsToAttempt = await page(0);
      var sentCount = 0;
      for (final row in rowsToAttempt) {
        final report = _tryDecode(row);
        if (report == null) {
          // Advance without changing unknown data. A full page of future kinds
          // must not starve the valid report on the next page indefinitely.
          await _reports.writeFlushCursor(cursorKey, row.id);
          continue;
        }
        final attemptResult = await _deliver(report);
        if (attemptResult.isSuccess) {
          await _reports.deleteIds([row.id], expectedPayloadId: report.id);
          sentCount++;
        } else if (attemptResult.isIdConflict) {
          await _reports.updatePayload(
            row.id,
            _withNewIdAfterConflict(report).toJson(),
            kind: pendingKindForPayload(report.toJson()),
            expectedPayloadId: report.id,
          );
        } else if (attemptResult.isPermanentFailure) {
          if (report.isLinkTarget) {
            await _preserveRejectedLinkReport(
              report,
              attemptResult.message,
              row: row,
            );
          } else {
            await _saveSentReport(
              report.copyWith(rejectionReason: attemptResult.message),
              countAsSent: false,
            );
            await _reports.deleteIds([row.id], expectedPayloadId: report.id);
          }
        } else {
          // A transient failure retains this position for the next attempt.
          break;
        }
        await _reports.writeFlushCursor(cursorKey, row.id);
      }

      return sentCount;
    });
  }

  Future<void> startAutomaticFlush() async {
    _flush.start(() => flushPendingReports(onlyAutomaticRetry: true));
  }

  /// הכתובת נשמרת בהגדרה המשותפת גם לדיווח על התוכנה, ולכן נבדקת באותו כלל.
  static bool isValidSenderEmail(String email) => AppReport.isValidEmail(email);

  Future<DirectReportDeliveryResult?> _enqueueIfNeeded(
    DirectErrorReport report, {
    required DirectErrorReportQueueType queueType,
  }) async {
    final existing = await _rowOf(pendingKind, report.id);
    final stored =
        existing?.payload ??
        await _reports.addIfAbsent(
          pendingKindForPayload(report.toJson()),
          report.copyWith(queueType: queueType).toJson(),
        );
    if (_digestOrNull(DirectErrorReport.fromJson(stored)) !=
        _digestOrNull(report)) {
      return DirectReportDeliveryResult.failed(
        ReportMessages.reportIdConflict,
        isIdConflict: true,
      );
    }
    return null;
  }

  /// A link proposal remains editable after a server upgrade is required.
  /// Only an explicit retry may send it again; automatic flushes skip manual.
  Future<void> _preserveRejectedLinkReport(
    DirectErrorReport report,
    String reason, {
    PendingReport? row,
  }) async {
    final preserved = report.copyWith(
      queueType: DirectErrorReportQueueType.manual,
      rejectionReason: reason,
    );
    if (row == null) {
      await _reports.addIfAbsent(linkTargetsPendingKind, preserved.toJson());
    } else {
      await _reports.updatePayload(
        row.id,
        preserved.toJson(),
        kind: linkTargetsPendingKind,
        expectedPayloadId: report.id,
      );
    }
  }

  Future<_SendAttemptResult> _deliver(DirectErrorReport report) {
    if (!report.isLinkTarget) return _sendAndRecord(report);
    final digest = _digestOrNull(report);
    if (digest == null) return _trySend(report);
    final active = _linkDeliveries[_reports.database] ??= {};
    final current = active[report.id];
    if (current != null) {
      return current.digest == digest
          ? current.result.then(
              (attempt) => attempt.isSuccess
                  ? const _SendAttemptResult.success(isDuplicate: true)
                  : attempt,
            )
          : Future.value(
              _SendAttemptResult.permanentFailure(
                ReportMessages.reportIdConflict,
                isIdConflict: true,
              ),
            );
    }
    final result = _sendAndRecord(report).whenComplete(
      () => active.remove(report.id),
    );
    active[report.id] = (digest: digest, result: result);
    return result;
  }

  Future<_SendAttemptResult> _sendAndRecord(DirectErrorReport report) async {
    if (report.isLinkTarget) {
      final row = await _rowOf(sentKind, report.id);
      final sent = row == null ? null : _tryDecode(row);
      if (sent?.serverAcceptedLinkTarget == true &&
          _digestOrNull(sent!) == _digestOrNull(report)) {
        return _SendAttemptResult.success(isDuplicate: true);
      }
    }
    final attempt = await _trySend(report);
    if (attempt.isSuccess) await _saveSentReport(_sentRecord(report, attempt));
    return attempt;
  }

  Future<void> _saveSentReport(
    DirectErrorReport report, {
    bool countAsSent = true,
  }) => _sentHistory.save(report.id, report.toJson(), countAsSent: countAsSent);

  /// הרשומה להיסטוריית הנשלחים: הצעת תיקון מסומנת אם השרת תמך בה.
  DirectErrorReport _sentRecord(
    DirectErrorReport report,
    _SendAttemptResult attemptResult,
  ) {
    if (report.isLinkTarget) {
      return report.copyWith(
        serverAcceptedLinkTarget: true,
        clearRejectionReason: true,
      );
    }
    if (!report.isTextCorrection) {
      return report.copyWith(clearRejectionReason: true);
    }
    return report.copyWith(
      serverAcceptedCorrection: attemptResult.correctionSupported,
      clearRejectionReason: true,
    );
  }

  /// "זה לא קישור" / "קישור לא נכון" כדיווח יעד רגיל, לשרת שלא מכיר את השדה.
  static DirectErrorReport? _legacyLinkProblemReport(
    DirectErrorReport report,
    ReportServerResponse reply,
  ) {
    final link = report.linkTarget;
    if (link == null ||
        !const {
          'proposed_target_required',
          'digest_mismatch',
        }.contains(reply.body?['error'])) {
      return null;
    }
    final typed = link.proposedTarget?.trim().isNotEmpty == true
        ? link.proposedTarget
        : null;
    final target = switch (link.linkProblem) {
      LinkTargetReportData.notALink => ReportMessages.linkProblemNotALink,
      LinkTargetReportData.wrongTarget =>
        typed ?? ReportMessages.linkProblemWrongTarget,
      _ => null,
    };
    if (target == null) return null;
    return report.copyWith(
      linkTarget: LinkTargetReportData(
        context: link.context,
        proposedTarget: target,
      ),
    );
  }

  Future<_SendAttemptResult> _trySend(DirectErrorReport report) async {
    final String body;
    try {
      body = report.apiBody;
    } on ArgumentError catch (e) {
      // טקסט שאינו ניתן לסריאליזציה קנונית (surrogate בודד) — לא ישתפר בניסיון חוזר.
      debugPrint('Direct report payload invalid: $e');
      return _SendAttemptResult.permanentFailure(ReportMessages.sendFailed);
    }

    if (utf8.encode(body).length > DirectErrorReport.maxApiBodyBytes) {
      return _SendAttemptResult.permanentFailure(
        ReportMessages.bodyTooLarge(DirectErrorReport.maxApiBodyBytes ~/ 1024),
      );
    }

    try {
      final response = await _client
          .post(
            Uri.parse(_endpoint),
            headers: const {
              'Content-Type': 'application/json; charset=utf-8',
              'Accept': 'application/json',
            },
            body: body,
          )
          .timeout(_timeout);

      final reply = ReportServerResponse(
        response.statusCode,
        ReportServerResponse.decodeBody(response.bodyBytes),
      );
      switch (reply.kind) {
        // חוזה §2.4: רק 200 הוא קליטה.
        case ReportResponseKind.accepted
            when response.statusCode == HttpStatus.ok:
          if (report.isLinkTarget &&
              (!reply.linkTargetSupported ||
                  (report.linkTarget!.linkProblem !=
                          LinkTargetReportData.target &&
                      !reply.linkProblemSupported))) {
            return _SendAttemptResult.permanentFailure(
              ReportMessages.linkTargetNotSupported,
            );
          }
          return _SendAttemptResult.success(
            isDuplicate: reply.duplicate,
            // היעדר correction_supported = אתר ישן שאינו מכיר הצעת תיקון.
            correctionSupported: reply.body?['correction_supported'] == true,
          );
        case ReportResponseKind.idConflict:
          return _SendAttemptResult.permanentFailure(
            ReportMessages.reportIdConflict,
            isIdConflict: true,
          );
        case ReportResponseKind.rejected:
          // שרת שאינו מכיר link_problem (חוזה §2.6.1) דוחה אותו; אז נשלח
          // הדיווח הישן עם תיאור קבוע בשדה היעד.
          if (_legacyLinkProblemReport(report, reply) case final legacy?) {
            return await _trySend(legacy);
          }
          if (report.isLinkTarget &&
              (reply.rejectedField == 'report_kind' ||
                  reply.body?['error'] == 'invalid_report_kind' ||
                  reply.body?['error'] == 'invalid_kind')) {
            return _SendAttemptResult.permanentFailure(
              ReportMessages.linkTargetNotSupported,
            );
          }
          return _SendAttemptResult.permanentFailure(
            report.isLinkTarget
                ? ReportMessages.reportRejectedPreserved
                : ReportMessages.serverPermanentFailure(response.statusCode),
          );
        default:
          break;
      }

      return _SendAttemptResult.transientFailure(
        ReportMessages.serverTransientFailure(response.statusCode),
      );
    } on SocketException catch (e) {
      debugPrint('Direct report network error: $e');
      return _SendAttemptResult.transientFailure(ReportMessages.noInternet);
    } on http.ClientException catch (e) {
      debugPrint('Direct report client error: $e');
      return _SendAttemptResult.transientFailure(ReportMessages.sendFailed);
    } on TimeoutException {
      return _SendAttemptResult.transientFailure(ReportMessages.serverTimeout);
    } catch (e) {
      debugPrint('Direct report unexpected error: $e');
      return _SendAttemptResult.transientFailure(
        ReportMessages.unexpectedSendError,
      );
    }
  }
}

typedef _LinkDelivery = ({
  String digest,
  Future<_SendAttemptResult> result,
});

class _SendAttemptResult {
  final bool isSuccess;
  final String message;
  final _SendAttemptFailureType? failureType;
  final bool isDuplicate;
  final bool correctionSupported;
  final bool isIdConflict;

  const _SendAttemptResult._({
    required this.isSuccess,
    required this.message,
    this.failureType,
    this.isDuplicate = false,
    this.correctionSupported = false,
    this.isIdConflict = false,
  });

  const _SendAttemptResult.success({
    bool isDuplicate = false,
    bool correctionSupported = false,
  }) : this._(
         isSuccess: true,
         message: '',
         failureType: null,
         isDuplicate: isDuplicate,
         correctionSupported: correctionSupported,
       );

  bool get isPermanentFailure =>
      !isSuccess && failureType == _SendAttemptFailureType.permanent;

  factory _SendAttemptResult.transientFailure(String message) {
    return _SendAttemptResult._(
      isSuccess: false,
      message: message,
      failureType: _SendAttemptFailureType.transient,
    );
  }

  factory _SendAttemptResult.permanentFailure(
    String message, {
    bool isIdConflict = false,
  }) {
    return _SendAttemptResult._(
      isSuccess: false,
      message: message,
      failureType: _SendAttemptFailureType.permanent,
      isIdConflict: isIdConflict,
    );
  }
}

enum _SendAttemptFailureType {
  transient,
  permanent,
}
