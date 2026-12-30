import 'dart:async';

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/reports/report_operation_lock.dart';
import 'package:otzaria/reports/report_queue_flush.dart';
import 'package:otzaria/reports/repository/report_draft_store.dart';
import 'package:otzaria/reports/repository/sent_report_history.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:http/http.dart' as http;
import 'package:otzaria/app_report/models/app_report_draft.dart';
import 'package:otzaria/core/http_client_registry.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/services/offline_report_script_builder.dart';
import 'package:otzaria/services/sent_reports_counter.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

export 'package:otzaria/services/offline_report_script_builder.dart'
    show OfflineSendScript, OfflineSendScriptTarget;

enum AppReportDeliveryStatus { sent, queued, failed }

/// סיבת כשל קבוע במסירה.
enum AppReportFailureReason {
  /// מצב לא-מקוון והתור האוטומטי כבוי בהגדרות.
  offlineQueueDisabled,

  /// השרת דחה את התוכן (400/413/422) — אין טעם לנסות שוב.
  rejected,

  /// הדיווח דורש את המכסות המורחבות, שהשרת עדיין אינו מקבל.
  serverUpgradeRequired,

  /// השרת החזיק תוכן אחר באותו מזהה גם אחרי החלפת המזהה.
  idConflict,
}

/// תוצאת שליחת דיווח על התוכנה.
class AppReportDeliveryResult {
  const AppReportDeliveryResult({
    required this.status,
    required this.report,
    this.failureReason,
    this.httpStatus,
    this.rejectedField,
  });

  final AppReportDeliveryStatus status;

  /// הרשומה כפי שנשמרה (עם מזהה חדש אחרי 409, ומספר ה-issue אחרי שליחה).
  final AppReport report;
  final AppReportFailureReason? failureReason;
  final int? httpStatus;

  /// שם השדה שהשרת דחה ב-422, אם החזיר.
  final String? rejectedField;

  bool get isSent => status == AppReportDeliveryStatus.sent;
  bool get isQueued => status == AppReportDeliveryStatus.queued;

  int? get issueNumber => report.issueNumber;

  /// נוסף כתגובה ל-issue פתוח עם אותה חתימה.
  bool get merged => report.merged;

  /// נשמר בשרת, ה-issue ייפתח מאוחר יותר.
  bool get issuePending => report.issuePending;
}

/// שליחת דיווחים על התוכנה לאתר, שפותח מהם issue ב-GitHub.
///
/// אותו דפוס כמו דיווחי הספרים והתוספים: כשל זמני (429/5xx/רשת) או מצב
/// לא-מקוון שומרים בתור עם ניסיון חוזר; 400/413/422 הם דחייה קבועה.
class AppReportService {
  AppReportService({
    http.Client? client,
    PendingReportStore? reportStore,
    SentReportsCounter? sentCounter,
    DateTime Function()? clock,
  }) : _client = client ?? _shared,
       _reports = reportStore ?? PendingReportStore.instance,
       _sentHistory = SentReportHistory(
         store: reportStore,
         counter: sentCounter,
         boxName: queueBoxName,
         kind: sentKind,
         idField: 'reportId',
         limit: maxSentReportsToKeep,
         fromJson: AppReport.fromJson,
       ),
       _clock = clock ?? DateTime.now;

  static final Uri endpoint = Uri.parse('https://otzaria.org/api/app-reports');

  static final Uri statusEndpoint = Uri.parse('$endpoint/status');

  static const String queueBoxName = 'app_reports_queue';
  static const String pendingReportsKey = 'pending_reports';
  static const String legacyPendingKind = pendingKind;
  static const String sentReportsKey = 'sent_reports';
  static const String pendingKind = '$queueBoxName/$pendingReportsKey';
  static const String currentPendingKind = kAppReportsPendingKindV2;
  static const String sentKind = '$queueBoxName/$sentReportsKey';

  /// טיוטה אחת של הטופס הידני; לא בתור, ולכן לא נשלחת אוטומטית.
  static const String draftKind = '$queueBoxName/draft';
  static const int maxSentReportsToKeep = 100;
  static const Duration timeout = Duration(seconds: 10);

  /// צילומי מסך ו-minidump הם מגה-בתים רבים; בחיבור איטי 10 שניות לא מספיקות.
  static const Duration timeoutWithImages = Duration(minutes: 2);
  static const int _maxQueuedFlushPerRun = 20;

  static final _flush = ReportQueueFlush();
  static final _withReportLock = ReportOperationLock().run;

  static final http.Client _shared = _createClient();

  static http.Client _createClient() {
    final client = http.Client();
    HttpClientRegistry.register(client.close);
    return client;
  }

  final http.Client _client;
  final PendingReportStore _reports;
  final SentReportHistory<AppReport> _sentHistory;
  final DateTime Function() _clock;

  /// עוצר את השליחה האוטומטית וממתין לשליחה שבאמצע (שחזור מגיבוי).
  static Future<void> suspendAutomaticFlush() => _flush.suspend();

  bool get _queueWhenOfflineEnabled =>
      Settings.getValue<bool>(
        SettingsRepository.keyQueueErrorReportsWhenOffline,
      ) ??
      true;

  bool get _isOfflineMode =>
      Settings.getValue<bool>(SettingsRepository.keyOfflineMode) ?? false;

  /// שולח דיווח; בכשל זמני או במצב לא-מקוון שומר אותו בתור.
  Future<AppReportDeliveryResult> send(AppReport report) =>
      _withReportLock(report.reportId, () => _send(report));

  Future<AppReportDeliveryResult> _send(AppReport report) async {
    final alreadySent = await _sentHistory.find(report.reportId);
    if (alreadySent != null) {
      await _deletePendingReport(report.reportId);
      return AppReportDeliveryResult(
        status: AppReportDeliveryStatus.sent,
        report: alreadySent,
      );
    }
    final invalidField = report.validate();
    if (invalidField != null) {
      return AppReportDeliveryResult(
        status: AppReportDeliveryStatus.failed,
        report: report,
        failureReason: AppReportFailureReason.rejected,
        rejectedField: invalidField,
      );
    }
    if (_isOfflineMode) {
      if (!_queueWhenOfflineEnabled) {
        return AppReportDeliveryResult(
          status: AppReportDeliveryStatus.failed,
          report: report,
          failureReason: AppReportFailureReason.offlineQueueDisabled,
        );
      }
      final queued = await _enqueueIfNeeded(report);
      return AppReportDeliveryResult(
        status: AppReportDeliveryStatus.queued,
        report: queued,
      );
    }

    var (current, attempt) = await _trySendDroppingRejectedMinidump(report);
    // 409: התוכן הזה לא נקלט תחת המזהה — הגשה חדשה במזהה חדש.
    if (attempt.kind == _AttemptKind.idConflict) {
      (current, attempt) = await _trySendDroppingRejectedMinidump(
        current.copyWith(reportId: AppReport.generateReportId()),
      );
    }

    switch (attempt.kind) {
      case _AttemptKind.success:
        final sent = _sentRecord(current, attempt);
        await _saveSentReport(sent);
        _flush.runInBackground(flushPendingReports);
        return AppReportDeliveryResult(
          status: AppReportDeliveryStatus.sent,
          report: sent,
          httpStatus: attempt.httpStatus,
        );
      case _AttemptKind.permanent:
      case _AttemptKind.idConflict:
        return AppReportDeliveryResult(
          status: AppReportDeliveryStatus.failed,
          report: current,
          failureReason: attempt.kind == _AttemptKind.idConflict
              ? AppReportFailureReason.idConflict
              : current.schema >= 2 && attempt.rejectedField == 'schema'
              ? AppReportFailureReason.serverUpgradeRequired
              : AppReportFailureReason.rejected,
          httpStatus: attempt.httpStatus,
          rejectedField: attempt.rejectedField,
        );
      case _AttemptKind.transient:
        final queued = await _enqueueIfNeeded(current);
        return AppReportDeliveryResult(
          status: AppReportDeliveryStatus.queued,
          report: queued,
          httpStatus: attempt.httpStatus,
        );
    }
  }

  /// Keeps the queued copy until delivery or a replacement queue entry succeeds.
  Future<AppReportDeliveryResult> submitPendingReport(AppReport report) =>
      _withReportLock(report.reportId, () async {
        final result = await _send(report);
        if (result.status == AppReportDeliveryStatus.sent ||
            (result.status == AppReportDeliveryStatus.queued &&
                result.report.reportId != report.reportId)) {
          await _deletePendingReport(report.reportId);
        }
        return result;
      });

  /// מעביר דיווח מהתור להיסטוריה בלי לשלוח — כשנשלח בדרך אחרת (סקריפט).
  Future<void> markPendingReportAsSent(AppReport report) =>
      _withReportLock(report.reportId, () async {
        await _saveSentReport(
          report.withoutAttachments().copyWith(sentAt: _clock()),
        );
        await _deletePendingReport(report.reportId);
      });

  /// שומר דיווח בתור בלי לנסות לשלוח.
  Future<AppReport> queueReport(AppReport report) =>
      _withReportLock(report.reportId, () => _enqueueIfNeeded(report));

  Future<int> getPendingReportsCount() => _reports.countByKind(
    pendingKind,
    additionalKind: currentPendingKind,
  );

  Future<List<AppReport>> getPendingReports() async {
    return (await _reports.listByKind(
      pendingKind,
      additionalKind: currentPendingKind,
    )).map(_decode).toList();
  }

  /// היסטוריית הנשלחים, מהחדש לישן.
  Future<List<AppReport>> getSentReports() => _sentHistory.list();

  /// משלים מהשרת קישורים ל-issues ותוצאות בדיקה בהיסטוריית הנשלחים.
  /// כשל רשת משאיר את ההיסטוריה כמו שהיא.
  Future<void> refreshSentReportIssues() async {
    if (_isOfflineMode) return;
    // גם מי שאינו ממתין: בדיקה שהסתיימה בלי issue יכולה להיפתח מחדש בשרת.
    final ids = [
      for (final report in await _sentHistory.list())
        if (report.issueUrl?.isEmpty ?? true) report.reportId,
    ];
    if (ids.isEmpty) return;
    for (final status in await _fetchIssueStatuses(ids)) {
      if (status
          case {
            'reportId': final String reportId,
            'issuePending': final bool issuePending,
          }
          when ids.contains(reportId)) {
        final url = status['issueUrl'];
        final number = status['issueNumber'];
        final issueUrl = url is String && url.isNotEmpty ? url : null;
        final reviewed = issueUrl == null && !issuePending;
        await _withReportLock(reportId, () async {
          final current = await _sentHistory.find(reportId);
          // רענון מקביל כבר שמר קישור: התשובה הזו עלולה להיות ישנה ממנו.
          if (current == null ||
              (current.issueUrl?.isNotEmpty ?? false) ||
              (issueUrl == null &&
                  current.issuePending == issuePending &&
                  current.reviewedWithoutIssue == reviewed)) {
            return;
          }
          await _sentHistory.update(
            reportId,
            current
                .copyWith(
                  issueUrl: issueUrl,
                  issueNumber: number is int ? number : null,
                  merged: status['merged'] == true,
                  issuePending: issuePending,
                  reviewedWithoutIssue: reviewed,
                )
                .toJson(),
          );
        });
      }
    }
  }

  Future<List<Object?>> _fetchIssueStatuses(List<String> reportIds) async {
    try {
      final response = await _client
          .post(
            statusEndpoint,
            headers: const {
              'Content-Type': 'application/json; charset=utf-8',
              'Accept': 'application/json',
            },
            body: jsonEncode({'reportIds': reportIds}),
          )
          .timeout(timeout);
      if (response.statusCode != HttpStatus.ok) return const [];
      final reports = ReportServerResponse.decodeBody(
        response.bodyBytes,
      )?['reports'];
      return reports is List ? reports : const [];
    } catch (e) {
      debugPrint('App report status refresh failed: $e');
      return const [];
    }
  }

  /// כל הדיווחים שנשלחו אי-פעם — לא רק אלה שנשארו בהיסטוריה.
  Future<int> getSentReportsTotal() => _sentHistory.total();

  ReportDraftSession? _draftSession;
  AppReportDraft? _lastDraft;
  ReportDraftStore get draftStore =>
      ReportDraftStore.forDatabase(_reports.database);

  /// Moves the old manual draft out of the outgoing-queue storage once. The
  /// deterministic ID makes migration safe if interrupted before legacy delete.
  Future<void> migrateLegacyDraft() async {
    for (final legacy in await _reports.listByKind(draftKind)) {
      final draft = AppReportDraft.fromJson(legacy.payload);
      if (draft == null) continue;
      final id = 'legacy-app-${legacy.id}';
      if (await draftStore.read(id) == null) {
        try {
          await draftStore.write(
            id: id,
            kind: ReportDraftStore.appKind,
            title: draft.title,
            payload: draft.toJson(includeAttachments: false),
            attachments: draft.attachmentsJson(),
            revision: 0,
          );
        } on ReportDraftConflict {
          // Another window completed the same deterministic migration.
        }
      }
      await _reports.deleteIds([legacy.id]);
    }
  }

  /// טיוטות שהתוכן שלהן נשלח עכשיו, לפי מזהה. השליחה מוחקת אותן בסופה, ולכן
  /// טופס אחר לא מאמץ אותן בינתיים (issue #7022).
  static final Map<String, Future<void>> _draftsInDelivery = {};

  /// הטיוטה תפוסה עד קריאה לפונקציית השחרור, גם אם [delivery] כבר הסתיים.
  VoidCallback holdDraftDuring(Future<void> delivery) {
    final id = _draftSession!.id;
    _draftsInDelivery[id] = delivery;
    return () {
      if (identical(_draftsInDelivery[id], delivery)) {
        _draftsInDelivery.remove(id);
      }
    };
  }

  Future<AppReportDraft?> loadDraft({String? draftId}) async {
    await migrateLegacyDraft();
    final id =
        draftId ??
        (await draftStore.list(kind: ReportDraftStore.appKind))
            .where((row) => !_draftsInDelivery.containsKey(row.id))
            .firstOrNull
            ?.id;
    ReportDraftRecord? row;
    if (id != null) {
      while (true) {
        final delivery = _draftsInDelivery[id];
        if (delivery != null) {
          if (draftId == null) break;
          await delivery;
          // עדיין תפוסה אם נדרשת השלמה מקומית בטופס השולח.
          if (identical(_draftsInDelivery[id], delivery)) {
            throw const ReportDraftConflict();
          }
          continue;
        }
        final fetched = await draftStore.read(id);
        if (_draftsInDelivery.containsKey(id)) continue;
        row = fetched;
        break;
      }
    }
    if (draftId != null && row == null) throw const ReportDraftConflict();
    _draftSession = ReportDraftSession(
      store: draftStore,
      id: row?.id ?? AppReport.generateReportId(),
      revision: row?.revision ?? 0,
    );
    _lastDraft = row == null
        ? null
        : AppReportDraft.fromJson({...row.payload, ...row.attachments});
    if (row != null && _lastDraft == null) {
      throw const FormatException(
        'The saved report draft could not be decoded.',
      );
    }
    return _lastDraft;
  }

  Future<void> saveDraft(AppReportDraft draft) async {
    final session = _draftSession ??= ReportDraftSession(
      store: draftStore,
      id: AppReport.generateReportId(),
    );
    final previous = _lastDraft;
    final attachmentsChanged =
        previous == null ||
        !identical(previous.images, draft.images) ||
        !identical(previous.diagnostics, draft.diagnostics) ||
        previous.errorLog != draft.errorLog ||
        !identical(previous.minidump, draft.minidump);
    await session.save(
      kind: ReportDraftStore.appKind,
      title: draft.title,
      payload: draft.toJson(includeAttachments: false),
      attachments: attachmentsChanged ? draft.attachmentsJson() : null,
    );
    _lastDraft = draft;
  }

  Future<void> deleteDraft() async {
    await _draftSession?.finish(preserveNewerRevision: true);
    _lastDraft = null;
    // A new edit after an explicit discard gets a new identity.
    _draftSession = null;
  }

  Future<void> deletePendingReport(String reportId) =>
      _withReportLock(reportId, () => _deletePendingReport(reportId));

  Future<void> _deletePendingReport(String reportId) async =>
      _reports.deleteIds(
        await _reports.idsWhere(
          pendingKind,
          'reportId',
          reportId,
          additionalKind: currentPendingKind,
        ),
      );

  Future<void> deleteSentReport(String reportId) =>
      _withReportLock(reportId, () => _sentHistory.delete(reportId));

  Future<void> clearPendingReports() async {
    await _reports.deleteAllOfKind(
      pendingKind,
      additionalKind: currentPendingKind,
    );
  }

  Future<void> clearSentReports() => _sentHistory.clear();

  /// מעדכן דיווח בתור לפי [AppReport.reportId]. תוכן ששונה מקבל מזהה חדש,
  /// כי ייתכן שהגרסה הקודמת כבר נקלטה והשרת היה דוחה אותה ב-409.
  Future<AppReport?> updatePendingReport(AppReport report) =>
      _withReportLock(report.reportId, () => _updatePendingReport(report));

  Future<AppReport?> _updatePendingReport(AppReport report) async {
    final row = await _reports.findByPayloadId(
      pendingKind,
      report.reportId,
      idField: 'reportId',
      additionalKind: currentPendingKind,
    );
    if (row == null) return null;
    final edited = await _compatibleQueue(
      report.forEditedTransport(),
    );
    final invalidField = edited.validate();
    if (invalidField != null) {
      throw FormatException('Report is not ready for transport: $invalidField');
    }
    final previous = _decode(row);
    final changed =
        jsonEncode(_contentOf(previous)) != jsonEncode(_contentOf(edited));
    final updated = changed
        ? edited.copyWith(reportId: AppReport.generateReportId())
        : edited;
    await _reports.updatePayload(
      row.id,
      updated.toJson(),
      kind: pendingKindFor(updated.schema),
    );
    return updated;
  }

  /// שולח מנה מהתור בסבב מתמשך; עוצר בכשל זמני ושומר דחיות לעריכה.
  /// מחזיר את מספר הדיווחים שנשלחו, בלי להיתקע על הדחויים הראשונים.
  Future<int> flushPendingReports() async {
    if (_isOfflineMode) return 0;

    return _flush.run(() async {
      final cursor = await _reports.readFlushCursor(pendingKind);
      var rowIds = await _reports.listRowIds(
        pendingKind,
        additionalKind: currentPendingKind,
        afterId: cursor,
        limit: _maxQueuedFlushPerRun,
      );
      if (rowIds.isEmpty && cursor > 0) {
        rowIds = await _reports.listRowIds(
          pendingKind,
          additionalKind: currentPendingKind,
          afterId: 0,
          limit: _maxQueuedFlushPerRun,
        );
      }
      var sentCount = 0;
      for (final rowId in rowIds) {
        final reportId = await _reports.stringFieldForRow(
          pendingKind,
          rowId,
          'reportId',
          additionalKind: currentPendingKind,
        );
        if (reportId == null) {
          // A deleted or unidentifiable row cannot block the rest of the queue.
          // Unidentifiable data stays stored for inspection or explicit removal.
          await _reports.writeFlushCursor(pendingKind, rowId);
          continue;
        }
        final shouldStop = await _withReportLock(reportId, () async {
          final currentRow = await _reports.findByRowId(
            pendingKind,
            rowId,
            additionalKind: currentPendingKind,
          );
          if (currentRow == null) return false;
          final queued = _decode(currentRow);
          // An edit may have replaced its identity while this lock was pending.
          // Leave that new report for a later page under its own identity lock.
          if (queued.reportId != reportId) return false;
          if (await _sentHistory.find(queued.reportId) != null) {
            await _reports.deleteIds([currentRow.id]);
            return false;
          }
          final (report, attempt) = await _trySendDroppingRejectedMinidump(
            queued,
          );
          switch (attempt.kind) {
            case _AttemptKind.success:
              await _saveSentReport(_sentRecord(report, attempt));
              await _reports.deleteIds([currentRow.id]);
              sentCount++;
              return false;
            case _AttemptKind.idConflict:
              await _reports.updatePayload(
                currentRow.id,
                report
                    .copyWith(reportId: AppReport.generateReportId())
                    .toJson(),
                kind: pendingKindFor(report.schema),
              );
              return false;
            case _AttemptKind.permanent:
              debugPrint(
                'App report rejected, kept for editing: ${report.reportId}',
              );
              return false;
            case _AttemptKind.transient:
              if (queued.schema != report.schema ||
                  (queued.minidump != null && report.minidump == null)) {
                await _reports.updatePayload(
                  currentRow.id,
                  report.toJson(),
                  kind: pendingKindFor(report.schema),
                );
              }
              return true;
          }
        });
        if (shouldStop) return sentCount;
        await _reports.writeFlushCursor(pendingKind, rowId);
      }
      return sentCount;
    });
  }

  /// מפעיל שליחה מיידית ואחת לחמש דקות. קריאה חוזרת אינה יוצרת טיימר נוסף.
  Future<void> startAutomaticFlush() async {
    _flush.start(flushPendingReports);
  }

  /// הדיווחים השמורים לסקריפט השליחה ממחשב מחובר.
  OfflineReportBatch offlineSendBatch(List<AppReport> reports) =>
      _offlineBatch(reports);

  static OfflineReportBatch _offlineBatch(List<AppReport> reports) {
    return OfflineReportBatch(
      endpoint: endpoint.toString(),
      payloads: reports
          .map((r) => r.forCompatibleTransport().toApiPayload())
          .toList(),
      ids: reports.map((r) => r.reportId).toList(),
      labels: [
        for (final r in reports)
          (title: r.title, detail: ReportMessages.offlineScriptAppReport),
      ],
    );
  }

  /// כמו [offlineSendBatch], ישירות מהתור ודיווח אחד בכל פעם.
  OfflineReportQueue get offlineSendQueue => OfflineReportQueue(
    store: _reports,
    kind: pendingKind,
    additionalKind: currentPendingKind,
    header: _offlineBatch(const []),
    batchOf: _offlineBatchOf,
    isReadable: _canReadForExport,
    scanWithout: const ['images', 'minidump'],
  );

  static bool _canReadForExport(PendingReport row) {
    _decode(row);
    return true;
  }

  static OfflineReportBatch _offlineBatchOf(PendingReport row) =>
      _offlineBatch([_decode(row)]);

  static AppReport _decode(PendingReport row) =>
      AppReport.fromJson(row.payload);

  static Map<String, dynamic> _contentOf(AppReport report) {
    final payload = report.toApiPayload()
      ..remove('reportId')
      ..remove('createdAt');
    return payload;
  }

  static String pendingKindFor(int schema) =>
      schema == 1 ? pendingKind : currentPendingKind;

  Future<AppReport> _enqueueIfNeeded(AppReport report) async {
    final invalidField = report.validate();
    if (invalidField != null) {
      throw FormatException('Report is not ready for transport: $invalidField');
    }
    final existing = await _reports.findByPayloadId(
      pendingKind,
      report.reportId,
      idField: 'reportId',
      additionalKind: currentPendingKind,
    );
    if (existing != null) return _decode(existing);
    final compatible = await _compatibleQueue(report);
    if (await _sentHistory.contains(report.reportId)) {
      return compatible;
    }
    await _reports.add(
      pendingKindFor(compatible.schema),
      compatible.toJson(),
    );
    return compatible;
  }

  AppReport _sentRecord(AppReport report, _Attempt attempt) {
    return report.withoutAttachments().copyWith(
      issueNumber: attempt.issueNumber,
      issueUrl: attempt.issueUrl,
      merged: attempt.merged,
      duplicate: attempt.duplicate,
      issuePending: attempt.issuePending,
      sentAt: _clock(),
    );
  }

  Future<void> _saveSentReport(AppReport report) =>
      _sentHistory.save(report.reportId, report.toJson());

  /// תאימות לדיווחי schema 1 ישנים בלבד. schema 2 נשמר בשלמותו גם בדחייה.
  Future<(AppReport, _Attempt)> _trySendDroppingRejectedMinidump(
    AppReport report,
  ) async {
    final current = await _compatibleTransport(report);
    final attempt = await _trySend(current);
    final dumpRejected =
        attempt.kind == _AttemptKind.permanent &&
        (attempt.rejectedField == 'attachments.minidump' ||
            attempt.httpStatus == HttpStatus.requestEntityTooLarge);
    if (report.schema >= 2 || report.minidump == null || !dumpRejected) {
      // Keep the canonical report across retries so a schema 1 wire request
      // cannot enable legacy dump removal after a failure or identity conflict.
      return (report, attempt);
    }
    final withoutDump = current.copyWith(minidump: null);
    return (withoutDump, await _trySend(withoutDump));
  }

  Future<_Attempt> _trySend(AppReport report) async {
    final invalidField = report.validate();
    if (invalidField != null) {
      return _Attempt(_AttemptKind.permanent, rejectedField: invalidField);
    }
    final Uint8List body;
    try {
      body = await _encodeBody(report);
    } catch (e) {
      debugPrint('App report payload invalid: $e');
      return const _Attempt(_AttemptKind.permanent);
    }
    if (body.length > AppReport.maxRequestBytes) {
      return const _Attempt(
        _AttemptKind.permanent,
        httpStatus: HttpStatus.requestEntityTooLarge,
      );
    }

    try {
      // לא דרך post(): הוא עוטף רשימה ב-cast ומעתיק את הגוף בית-בית.
      final request = http.Request('POST', endpoint)
        ..headers.addAll(const {
          'Content-Type': 'application/json; charset=utf-8',
          'Accept': 'application/json',
        })
        ..bodyBytes = body;
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(
            report.images.isEmpty &&
                    report.minidump == null &&
                    report.otherAttachmentBytes <= AppReport.maxBodyBytes
                ? timeout
                : timeoutWithImages,
          );
      final status = response.statusCode;
      final reply = ReportServerResponse(
        status,
        ReportServerResponse.decodeBody(response.bodyBytes),
      );
      final decoded = reply.body;

      switch (reply.kind) {
        case ReportResponseKind.accepted:
          final issueNumber = decoded?['issueNumber'];
          final issueUrl = decoded?['issueUrl'];
          return _Attempt(
            _AttemptKind.success,
            httpStatus: status,
            issueNumber: issueNumber is int ? issueNumber : null,
            issueUrl: issueUrl is String ? issueUrl : null,
            merged: decoded?['merged'] == true,
            duplicate: reply.duplicate,
            issuePending: decoded?['issuePending'] == true,
          );
        case ReportResponseKind.idConflict:
          return _Attempt(_AttemptKind.idConflict, httpStatus: status);
        case ReportResponseKind.rejected:
          return _Attempt(
            _AttemptKind.permanent,
            httpStatus: status,
            rejectedField: reply.rejectedField,
          );
        case ReportResponseKind.closedForShabbat:
        case ReportResponseKind.transient:
          break;
      }
      return _Attempt(_AttemptKind.transient, httpStatus: status);
    } on TimeoutException {
      return const _Attempt(_AttemptKind.transient);
    } catch (e) {
      // SocketException / ClientException ודומיהם — כשל רשת זמני.
      debugPrint('App report send error: $e');
      return const _Attempt(_AttemptKind.transient);
    }
  }

  // צילומי מסך מקפיאים את החלון בקידוד; סטטית כדי שהסגירה לא תלכוד את `this`.
  static Future<Uint8List> _encodeBody(AppReport report) =>
      Isolate.run(() => utf8.encode(jsonEncode(report.toApiPayload())));

  static Future<AppReport> _compatibleTransport(AppReport report) =>
      Isolate.run(report.forCompatibleTransport);

  static Future<AppReport> _compatibleQueue(AppReport report) => Isolate.run(
    () {
      // Old updaters may drop rejected dumps from schema 1 reports. New reports
      // with a dump stay protected even when direct schema 1 is lossless.
      if (report.schema == AppReport.schemaVersion && report.minidump != null) {
        return report;
      }
      return report.forCompatibleTransport();
    },
  );
}

enum _AttemptKind { success, transient, permanent, idConflict }

class _Attempt {
  const _Attempt(
    this.kind, {
    this.httpStatus,
    this.rejectedField,
    this.issueNumber,
    this.issueUrl,
    this.merged = false,
    this.duplicate = false,
    this.issuePending = false,
  });

  final _AttemptKind kind;
  final int? httpStatus;
  final String? rejectedField;
  final int? issueNumber;
  final String? issueUrl;
  final bool merged;
  final bool duplicate;
  final bool issuePending;
}
