import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/services/direct_error_report_service.dart';
import 'package:otzaria/services/sent_reports_counter.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

import '../test_helpers/link_target_report_fixture.dart';
import '../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late UserStateDatabase database;
  late PendingReportStore store;
  final clients = <http.Client>[];

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('link-report-service-');
    database = UserStateDatabase.openAt('${directory.path}/state.db');
    store = PendingReportStore(database: database);
    await Settings.init(cacheProvider: MemoryCacheProvider());
    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false);
    await Settings.setValue<bool>(
      SettingsRepository.keyQueueErrorReportsWhenOffline,
      true,
    );
  });
  tearDown(() async {
    await DirectErrorReportService.suspendAutomaticFlush();
    for (final client in clients) {
      client.close();
    }
    clients.clear();
    database.close();
    await directory.delete(recursive: true);
  });

  DirectErrorReportService service(
    Future<http.Response> Function(http.Request) send,
  ) {
    final client = MockClient(send);
    clients.add(client);
    return DirectErrorReportService(
      client: client,
      reportStore: store,
      sentCounter: SentReportsCounter.inMemory(),
    );
  }

  test(
    'link target from Sefaria is acknowledged as Otzaria and preserves source',
    () async {
      var requests = 0;
      final report = buildLinkTargetReport();
      final sender = service((request) async {
        requests++;
        expect(jsonDecode(request.body), report.toApiPayload());
        return http.Response('{"link_target_supported":true}', 200);
      });
      final result = await sender.submitReport(report);
      expect(result.isSent, isTrue);
      expect(result.message, ReportMessages.sentToOtzaria);
      expect(requests, 1);
      final sent = (await sender.getSentReports()).single;
      expect(sent.sourceFolder, 'sefaria');
      expect(sent.linkTarget, report.linkTarget);
      expect(sent.serverAcceptedLinkTarget, isTrue);
      expect((await sender.submitReport(report)).isDuplicate, isTrue);
      expect(requests, 1);
      expect(await sender.getSentReportsTotal(), 1);
    },
  );

  for (final response in <(int, String)>[
    (200, '{}'),
    (200, '{"link_target_supported":false}'),
    (200, '{"link_target_supported":"true"}'),
    (200, '{"link_target_supported":1}'),
    (400, '{"error":"invalid_report_kind"}'),
  ]) {
    test(
      'unsupported server ${response.$1} ${response.$2} preserves a manual retry',
      () async {
        var requests = 0;
        final report = buildLinkTargetReport();
        final sender = service((request) async {
          requests++;
          expect(jsonDecode(request.body)['report_kind'], 'link_target');
          return http.Response(response.$2, response.$1);
        });
        final result = await sender.submitReport(report);
        expect(result.isSent, isFalse);
        expect(result.isQueued, isFalse);
        expect(result.message, ReportMessages.linkTargetNotSupported);
        expect(requests, 1, reason: 'No retry or free-text fallback');
        expect(await sender.getSentReportsTotal(), 0);
        expect(await sender.getSentReports(), isEmpty);
        final pending = (await sender.getPendingReports()).single;
        expect(pending.queueType, DirectErrorReportQueueType.manual);
        expect(pending.rejectionReason, ReportMessages.linkTargetNotSupported);
        expect(pending.contentDigest, report.contentDigest);
        expect(await sender.flushPendingReports(onlyAutomaticRetry: true), 0);
        expect(requests, 1);
      },
    );
  }

  test(
    'offline handoff protects link reports from the released collector query',
    () async {
      await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
      final sender = service(
        (_) async => throw StateError('Offline must not send'),
      );
      final report = buildLinkTargetReport();
      expect((await sender.submitReport(report)).isQueued, isTrue);
      expect(
        await store.listByKind(DirectErrorReportService.pendingKind),
        isEmpty,
        reason: 'The legacy collector selects only this exact kind',
      );
      final protected = (await store.listByKind(kLinkTargetsPendingKind))
          .single;
      expect(protected.payload['reportKind'], 'link_target');
      expect(await sender.getPendingReportsCount(), 1);
      expect(
        (await sender.getPendingReports()).single.contentDigest,
        report.contentDigest,
      );
      final updated = report.copyWith(
        linkTarget: LinkTargetReportData(
          context: report.linkTarget!.context,
          proposedTarget: 'יעד מתוקן',
        ),
      );
      await sender.updatePendingReport(updated);
      final edited = (await sender.getPendingReports()).single;
      expect(edited.id, isNot(report.id));
      expect(edited.linkTarget!.proposedTarget, 'יעד מתוקן');
      expect(
        await store.listByKind(DirectErrorReportService.pendingKind),
        isEmpty,
      );
      await sender.deletePendingReport(edited.id);
      expect(await sender.getPendingReportsCount(), 0);
    },
  );

  test('manual marking records no structured server acknowledgement', () async {
    final report = buildLinkTargetReport();
    final sender = service(
      (_) async => throw StateError('Manual marking must not send'),
    );
    await sender.queueReport(report);
    await sender.markPendingReportAsSent(report);
    expect(await sender.getPendingReportsCount(), 0);
    final sent = (await sender.getSentReports()).single;
    expect(sent.linkTarget, report.linkTarget);
    expect(sent.serverAcceptedLinkTarget, isFalse);
  });

  test('queue flush and manual send share one link submission', () async {
    final started = Completer<void>();
    final reply = Completer<http.Response>();
    final report = buildLinkTargetReport();
    var requests = 0;
    final sender = service((request) {
      expect(jsonDecode(request.body), report.toApiPayload());
      if (++requests == 1) started.complete();
      return reply.future;
    });
    await sender.queueReport(report);
    final flush = sender.flushPendingReports();
    await started.future;
    final manual = sender.submitPendingReport(report);
    await Future<void>.delayed(Duration.zero);
    reply.complete(http.Response('{"link_target_supported":true}', 200));
    final manualResult = await manual;
    expect(manualResult.isSent, isTrue);
    expect(manualResult.isDuplicate, isTrue);
    expect(await flush, 1);
    expect(requests, 1);
    expect(await sender.getPendingReports(), isEmpty);
    expect(await sender.getSentReportsTotal(), 1);
  });

  test('an ACK preserves an edit made during a queue flush', () async {
    final requestStarted = Completer<void>();
    final response = Completer<http.Response>();
    final original = buildLinkTargetReport();
    final sender = service((request) {
      expect(jsonDecode(request.body), original.toApiPayload());
      requestStarted.complete();
      return response.future;
    });
    await sender.queueReport(original);
    final flush = sender.flushPendingReports();
    await requestStarted.future;
    final edited = original.copyWith(
      linkTarget: LinkTargetReportData(
        context: original.linkTarget!.context,
        proposedTarget: 'יעד ערוך בזמן השליחה',
      ),
    );
    await sender.updatePendingReport(edited);
    response.complete(http.Response('{"link_target_supported":true}', 200));
    expect(await flush, 1);
    expect(
      (await sender.getSentReports()).single.linkTarget,
      original.linkTarget,
    );
    final pending = (await sender.getPendingReports()).single;
    expect(pending.id, isNot(original.id));
    expect(pending.linkTarget, edited.linkTarget);
  });

  test(
    'transient retry and conflict keep exact data in the protected kind',
    () async {
      var status = 503;
      final requests = <Map<String, dynamic>>[];
      final sender = service((request) async {
        requests.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(
          status == 200 ? '{"link_target_supported":true}' : '{}',
          status,
        );
      });
      final report = buildLinkTargetReport();
      expect((await sender.submitReport(report)).isQueued, isTrue);
      status = 409;
      await sender.flushPendingReports(onlyAutomaticRetry: true);
      final conflict = (await sender.getPendingReports()).single;
      expect(conflict.queueType, DirectErrorReportQueueType.manual);
      expect(conflict.id, isNot(report.id));
      expect(conflict.contentDigest, report.contentDigest);
      expect(
        await store.listByKind(DirectErrorReportService.pendingKind),
        isEmpty,
      );
      status = 200;
      expect((await sender.submitPendingReport(conflict)).isSent, isTrue);
      expect(await sender.getPendingReportsCount(), 0);
      expect(
        (await sender.getSentReports()).single.contentDigest,
        report.contentDigest,
      );
      for (final request in requests) {
        expect(request['link_context'], report.linkTarget!.context);
        expect(request['source_folder'], 'sefaria');
        expect(request['report_kind'], 'link_target');
      }
    },
  );

  test(
    'a rejected automatic report stays editable and succeeds on explicit retry',
    () async {
      var supported = false;
      final sender = service(
        (_) async => http.Response(
          supported ? '{"link_target_supported":true}' : '{}',
          200,
        ),
      );
      final report = buildLinkTargetReport();
      await sender.queueReport(
        report,
        queueType: DirectErrorReportQueueType.automaticRetry,
      );
      expect(await sender.flushPendingReports(onlyAutomaticRetry: true), 0);
      final rejected = (await sender.getPendingReports()).single;
      expect(rejected.queueType, DirectErrorReportQueueType.manual);
      expect(rejected.rejectionReason, isNotNull);
      supported = true;
      expect(await sender.flushPendingReports(onlyAutomaticRetry: true), 0);
      expect((await sender.submitPendingReport(rejected)).isSent, isTrue);
      expect((await sender.getSentReports()).single.rejectionReason, isNull);
      expect(await sender.getPendingReportsCount(), 0);
    },
  );

  test(
    'unknown queued kinds remain intact and are never decoded as free text',
    () async {
      final raw = buildLinkTargetReport().toJson()
        ..['reportKind'] = 'future_kind';
      await store.add(kLinkTargetsPendingKind, raw);
      var requests = 0;
      final sender = service((_) async {
        requests++;
        return http.Response('{}', 200);
      });
      expect(await sender.flushPendingReports(), 0);
      expect(requests, 0);
      expect(
        (await store.listByKind(kLinkTargetsPendingKind)).single.payload,
        raw,
      );
      expect(() => DirectErrorReport.fromJson(raw), throwsArgumentError);
    },
  );
  test(
    'an unreadable row does not hide a valid pending or sent report',
    () async {
      final raw = buildLinkTargetReport(id: 'unknown').toJson()
        ..['reportKind'] = 'future_kind';
      await store.add(kLinkTargetsPendingKind, raw);
      final report = buildLinkTargetReport(id: 'valid');
      final sender = service(
        (_) async => http.Response('{"link_target_supported":true}', 200),
      );
      await sender.queueReport(report);
      final snapshot = await sender.getPendingReportsSnapshot();
      expect(snapshot.unreadableCount, 1);
      expect(snapshot.reports, [report]);
      expect(await sender.getPendingReports(), [report]);
      await store.add(DirectErrorReportService.sentKind, raw);
      await store.add(DirectErrorReportService.sentKind, report.toJson());
      final history = await sender.getSentReportsSnapshot();
      expect(history.unreadableCount, 1);
      expect(history.reports, [report]);
      expect(
        (await store.listByKind(kLinkTargetsPendingKind)).first.payload,
        raw,
      );
    },
  );

  test('a full page of unknown automatic reports cannot starve the next valid report', () async {
    final preserved = <Map<String, dynamic>>[];
    for (var index = 0; index < 20; index++) {
      final raw = buildLinkTargetReport(id: 'unknown-$index').toJson()
        ..['reportKind'] = 'future_kind'
        ..['queueType'] = 'automaticRetry';
      preserved.add(raw);
      await store.add(kLinkTargetsPendingKind, raw);
    }
    var requests = 0;
    final sender = service((_) async {
      requests++;
      return http.Response('{"link_target_supported":true}', 200);
    });
    final report = buildLinkTargetReport(id: 'after-unknowns');
    await sender.queueReport(
      report,
      queueType: DirectErrorReportQueueType.automaticRetry,
    );
    expect(await sender.flushPendingReports(onlyAutomaticRetry: true), 0);
    expect(requests, 0);
    expect(await sender.flushPendingReports(onlyAutomaticRetry: true), 1);
    expect(requests, 1);
    expect(
      (await store.listByKind(kLinkTargetsPendingKind)).map((r) => r.payload),
      preserved,
    );
  });

  test('permanent link rejection tells the user that the editable proposal is preserved', () async {
    final sender = service(
      (_) async => http.Response('{"error":"invalid_link_context"}', 422),
    );
    final report = buildLinkTargetReport();
    final result = await sender.submitReport(report);
    expect(result.message, ReportMessages.reportRejectedPreserved);
    expect(
      (await sender.getPendingReports()).single.rejectionReason,
      result.message,
    );
    expect(await sender.getSentReportsTotal(), 0);
  });

  DirectErrorReport problemReport(String problem, {String? target}) {
    final report = buildLinkTargetReport();
    return report.copyWith(
      linkTarget: LinkTargetReportData(
        context: report.linkTarget!.context,
        proposedTarget: target,
        linkProblem: problem,
      ),
    );
  }

  // חוזה §2.6.1: סוג בעיה נשלח כשדה, ונקלט רק עם link_problem_supported.
  test(
    'a link problem is sent as a field and acknowledged by the new server',
    () async {
      final bodies = <Map<String, dynamic>>[];
      final sender = service((request) async {
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(
          '{"link_target_supported":true,"link_problem_supported":true}',
          200,
        );
      });
      final report = problemReport(LinkTargetReportData.notALink);
      final result = await sender.submitReport(report);
      expect(result.isSent, isTrue);
      expect(bodies.single['link_problem'], 'not_a_link');
      expect(bodies.single.containsKey('proposed_target'), isFalse);
      expect(bodies.single['content_digest'], report.contentDigest);
      expect(
        (await sender.getSentReports()).single.linkTarget,
        report.linkTarget,
      );
    },
  );

  test(
    'a link problem is never marked sent without the problem acknowledgement',
    () async {
      final sender = service(
        (_) async => http.Response('{"link_target_supported":true}', 200),
      );
      final result = await sender.submitReport(
        problemReport(LinkTargetReportData.wrongTarget),
      );
      expect(result.isSent, isFalse);
      expect(result.message, ReportMessages.linkTargetNotSupported);
      expect(await sender.getSentReportsTotal(), 0);
    },
  );

  // שרת ישן דוחה את השדה (נמדד על master של האתר): הדיווח נשלח שוב כדיווח
  // יעד רגיל עם תיאור קבוע, ונשמר בהיסטוריה עם הסוג שהמשתמש בחר.
  for (final (problem, target, error, expected) in [
    (
      LinkTargetReportData.notALink,
      null,
      'proposed_target_required',
      ReportMessages.linkProblemNotALink,
    ),
    (
      LinkTargetReportData.wrongTarget,
      null,
      'proposed_target_required',
      ReportMessages.linkProblemWrongTarget,
    ),
    (
      LinkTargetReportData.wrongTarget,
      'ברכות ב ע״ב',
      'digest_mismatch',
      'ברכות ב ע״ב',
    ),
  ]) {
    test('an old server gets "$problem" as a fixed target ($error)', () async {
      final bodies = <Map<String, dynamic>>[];
      final sender = service((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        bodies.add(body);
        if (body.containsKey('link_problem')) {
          return http.Response('{"success":false,"error":"$error"}', 400);
        }
        return http.Response('{"link_target_supported":true}', 200);
      });
      final report = problemReport(problem, target: target);
      final result = await sender.submitReport(report);
      expect(result.isSent, isTrue);
      expect(bodies, hasLength(2));
      expect(bodies.last['proposed_target'], expected);
      expect(bodies.last.containsKey('link_problem'), isFalse);
      expect(bodies.last['report_id'], bodies.first['report_id']);
      final legacy = DirectErrorReport.fromJson({
        ...report.toJson(),
        'linkTarget': {
          'link_context': report.linkTarget!.context,
          'proposed_target': expected,
        },
      });
      expect(bodies.last['content_digest'], legacy.contentDigest);
      expect(
        (await sender.getSentReports()).single.linkTarget!.linkProblem,
        problem,
      );
    });
  }

  // "קישור חסר כאן" (#7372) מול שרת שאינו מכיר missing_link: אין לו צורה
  // ישנה, ולכן אין שליחה חוזרת; הדיווח נשאר בתור עם סיבת הדחייה.
  for (final (target, error) in [
    (null, 'proposed_target_required'),
    ('ברכות ב ע״א', 'digest_mismatch'),
    ('ברכות ב ע״א', 'invalid_link_problem'),
  ]) {
    test(
      'an old server keeps a missing link report pending ($error)',
      () async {
        var requests = 0;
        final sender = service((_) async {
          requests++;
          return http.Response('{"success":false,"error":"$error"}', 400);
        });
        // הקשר של קישור חסר: רק שדות המקור, בלי יעד (חוזה §2.6.1).
        final report = buildLinkTargetReport();
        const sourceKeys = {
          'version',
          'line_index_base',
          'sourceBook',
          'sourceLines',
          'sourceReference',
          'sourceText',
          'readerReference',
        };
        final result = await sender.submitReport(
          report.copyWith(
            linkTarget: LinkTargetReportData(
              context: {
                for (final key in sourceKeys)
                  key: report.linkTarget!.context[key],
                'selectedText': 'ברכות',
              },
              proposedTarget: target,
              linkProblem: LinkTargetReportData.missingLink,
            ),
          ),
        );
        expect(result.isSent, isFalse);
        expect(requests, 1);
        expect(result.message, ReportMessages.reportRejectedPreserved);
        final pending = (await sender.getPendingReports()).single;
        expect(
          pending.linkTarget!.linkProblem,
          LinkTargetReportData.missingLink,
        );
        expect(pending.linkTarget!.proposedTarget, target);
        expect(pending.rejectionReason, ReportMessages.reportRejectedPreserved);
        expect(await sender.getSentReportsTotal(), 0);
      },
    );
  }

  test(
    'other rejections of a link problem are not retried as a fixed target',
    () async {
      var requests = 0;
      final sender = service((_) async {
        requests++;
        return http.Response(
          '{"success":false,"error":"invalid_link_context"}',
          400,
        );
      });
      final result = await sender.submitReport(
        problemReport(LinkTargetReportData.notALink),
      );
      expect(result.isSent, isFalse);
      expect(requests, 1);
      expect(result.message, ReportMessages.reportRejectedPreserved);
    },
  );
}
