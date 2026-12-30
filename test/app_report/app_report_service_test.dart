import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/services/offline_report_script_builder.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/app_report/models/app_report_draft.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/core/user_state/user_state_database.dart';
import 'package:otzaria/services/sent_reports_counter.dart';
import 'package:otzaria/reports/repository/report_draft_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

import '../test_helpers/memory_cache_provider.dart';

AppReport _report({String? id, String title = 'באג'}) => AppReport(
  reportId: id ?? AppReport.generateReportId(),
  type: AppReportType.bug,
  trigger: AppReportTrigger.manual,
  title: title,
  description: 'תיאור',
  reporterEmail: 'a@b.com',
  appVersion: '0.9.98',
  platform: 'windows',
  createdAt: DateTime.utc(2026, 9, 17),
  diagnostics: const {'x': 1},
  errorLog: 'log',
);

http.Response _json(int status, Map<String, dynamic> body) => http.Response(
  jsonEncode(body),
  status,
  headers: const {'content-type': 'application/json'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  late Directory tmp;
  late UserStateDatabase db;
  late PendingReportStore store;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('otzaria_app_reports_');
    db = UserStateDatabase.openAt(
      '${tmp.path}${Platform.pathSeparator}user_state.db',
    );
    store = PendingReportStore(database: db);
    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, false);
    await Settings.setValue<bool>(
      SettingsRepository.keyQueueErrorReportsWhenOffline,
      true,
    );
  });

  tearDown(() async {
    await AppReportService.suspendAutomaticFlush();
    db.close();
    tmp.deleteSync(recursive: true);
  });

  AppReportService build(MockClient client) => AppReportService(
    client: client,
    reportStore: store,
    sentCounter: SentReportsCounter.inMemory(),
  );

  test('טיוטה: נשמרת אחת, נטענת עם התמונות, ולא נכנסת לתור', () async {
    final service = build(MockClient((_) async => _json(500, {})));
    final image = AppReportImage(
      bytes: Uint8List.fromList([1, 2, 3]),
      fileName: 'shot.png',
      mimeType: 'image/png',
    );
    await service.saveDraft(
      const AppReportDraft(
        type: AppReportType.bug,
        title: 'ראשונה',
        description: '',
        steps: '',
        email: '',
      ),
    );
    final draft = AppReportDraft(
      type: AppReportType.suggestion,
      title: 'שנייה',
      description: 'תיאור',
      steps: 'שלב',
      email: 'a@b.com',
      includeDiagnostics: false,
      images: [image],
    );
    await service.saveDraft(draft);

    final loaded = (await service.loadDraft())!;
    expect(loaded.title, 'שנייה');
    expect(loaded.type, AppReportType.suggestion);
    expect(loaded.steps, 'שלב');
    expect(loaded.includeDiagnostics, isFalse);
    expect(loaded.images.single.fileName, 'shot.png');
    expect(loaded.images.single.bytes, [1, 2, 3]);
    expect(await store.countByKind(AppReportService.draftKind), 0);
    expect(await ReportDraftStore.forDatabase(db).list(), hasLength(1));
    expect(await service.getPendingReportsCount(), 0);
    expect(await service.flushPendingReports(), 0);

    await service.deleteDraft();
    expect(await service.loadDraft(), isNull);
  });

  AppReportDraft draft(String title) => AppReportDraft(
    type: AppReportType.bug,
    title: title,
    description: '',
    steps: '',
    email: '',
  );

  test('independent new forms create separate local drafts', () async {
    final first = build(MockClient((_) async => _json(500, {})));
    final secondDb = UserStateDatabase.openAt('${tmp.path}/user_state.db');
    addTearDown(secondDb.close);
    final second = AppReportService(
      reportStore: PendingReportStore(database: secondDb),
    );
    await Future.wait([
      first.saveDraft(draft('first')),
      second.saveDraft(draft('second')),
    ]);
    expect(await store.countByKind(AppReportService.draftKind), 0);
    expect(
      (await ReportDraftStore.forDatabase(db).list()).map((r) => r.title),
      unorderedEquals(['first', 'second']),
    );
  });

  test('כשל בהחלפת טיוטה משמר את הטיוטה הקודמת', () async {
    final service = build(MockClient((_) async => _json(500, {})));
    await service.saveDraft(draft('קודמת'));
    final connection = await db.database;
    connection.execute("""
      CREATE TRIGGER reject_draft BEFORE UPDATE ON report_drafts
      BEGIN SELECT RAISE(ABORT, 'simulated insert failure'); END
    """);

    await expectLater(service.saveDraft(draft('חדשה')), throwsA(anything));

    expect((await service.loadDraft())?.title, 'קודמת');
    expect(await store.countByKind(AppReportService.draftKind), 0);
    expect(await ReportDraftStore.forDatabase(db).list(), hasLength(1));
  });

  test(
    'a malformed existing draft cannot be treated as an empty new form',
    () async {
      final service = build(MockClient((_) async => _json(500, {})));
      final drafts = ReportDraftStore.forDatabase(db);
      await drafts.write(
        id: 'malformed',
        kind: ReportDraftStore.appKind,
        title: 'saved work',
        payload: {'title': 42, 'description': 'keep this text'},
        revision: 0,
      );
      await expectLater(
        service.loadDraft(draftId: 'malformed'),
        throwsFormatException,
      );
      expect(
        (await drafts.read('malformed'))!.payload['description'],
        'keep this text',
      );
    },
  );

  for (final status in [413, 422]) {
    test(
      'schema2 $status preserves rejected dump and diagnostics in the pending report',
      () async {
        final bodies = <Map<String, dynamic>>[];
        final service = build(
          MockClient((request) async {
            bodies.add(
              jsonDecode(utf8.decode(request.bodyBytes))
                  as Map<String, dynamic>,
            );
            return _json(status, {'field': 'attachments.minidump'});
          }),
        );
        final report = _report().copyWith(
          minidump: AppReportMinidump(
            gzipBytes: Uint8List.fromList(
              gzip.encode(utf8.encode('MDMP diagnostic payload')),
            ),
            fileName: 'diagnostic.dmp',
          ),
        );
        await service.queueReport(report);
        expect(await service.flushPendingReports(), 0);
        expect(bodies, hasLength(1));
        expect(bodies.single, report.forCompatibleTransport().toApiPayload());
        final retained = (await service.getPendingReports()).single;
        expect(retained.toJson(), report.toJson());
        expect(retained.minidump, isNotNull);
        expect(await service.getSentReports(), isEmpty);
      },
    );
  }

  test('200: נשלח, שדות ה-issue נשמרים בהיסטוריה בלי צרופות', () async {
    Map<String, dynamic>? sentBody;
    final service = build(
      MockClient((request) async {
        expect(request.url, AppReportService.endpoint);
        sentBody = jsonDecode(utf8.decode(request.bodyBytes));
        return _json(200, {
          'success': true,
          'issueNumber': 55,
          'issueUrl': 'https://github.com/Otzaria/otzaria/issues/55',
          'duplicate': false,
          'merged': true,
          'issuePending': false,
        });
      }),
    );
    final report = _report();
    final result = await service.send(report);
    await pumpEventQueue();

    expect(result.isSent, isTrue);
    expect(result.issueNumber, 55);
    expect(result.merged, isTrue);
    expect(sentBody!['reportId'], report.reportId);
    expect(sentBody!['attachments'], {
      'diagnostics': {'x': 1},
      'errorLog': 'log',
    });

    final sent = await service.getSentReports();
    expect(sent, hasLength(1));
    expect(sent.single.issueUrl, contains('/55'));
    expect(sent.single.diagnostics, isNull);
    expect(sent.single.sentAt, isNotNull);
    expect(await service.getPendingReportsCount(), 0);
    expect(await service.getSentReportsTotal(), 1);
  });

  group('רענון קישורי issue (issue #8134)', () {
    late Map<String, dynamic> status;
    late int statusCode;
    late List<List<dynamic>> asked;

    AppReportService service() => build(
      MockClient((request) async {
        if (request.url == AppReportService.statusEndpoint) {
          asked.add((jsonDecode(request.body) as Map)['reportIds'] as List);
          return _json(statusCode, status);
        }
        return _json(200, {'success': true, 'issuePending': true});
      }),
    );

    setUp(() {
      asked = [];
      statusCode = 200;
      status = {
        'reports': [
          {
            'reportId': 'a',
            'issuePending': false,
            'issueNumber': 8132,
            'issueUrl': 'https://github.com/Otzaria/otzaria/issues/8132',
            'merged': false,
          },
          {
            'reportId': 'b',
            'issuePending': false,
            'issueNumber': null,
            'issueUrl': null,
            'merged': false,
          },
          {'reportId': 'זר', 'issuePending': false},
        ],
      };
    });

    Future<AppReportService> withSent() async {
      final s = service();
      for (final id in ['a', 'b', 'c']) {
        await s.send(_report(id: id, title: id));
      }
      return s;
    }

    test('מוסיף קישור במקום, ולא שואל שוב על מי שכבר קיבל', () async {
      final s = await withSent();

      await s.refreshSentReportIssues();

      final sent = await s.getSentReports();
      expect(sent.map((r) => r.reportId), ['c', 'b', 'a']);
      expect(sent[2].issueNumber, 8132);
      expect(sent[2].issueUrl, endsWith('/8132'));
      expect(sent[2].title, 'a');
      expect(sent.map((r) => r.issuePending), [true, false, false]);
      expect(sent.map((r) => r.reviewedWithoutIssue), [false, true, false]);
      expect(await s.getSentReportsTotal(), 3);

      await s.refreshSentReportIssues();
      expect(asked.last, unorderedEquals(['b', 'c']));
    });

    test('תוצאת בדיקה נשמרת לקריאה לא מקוונת אחרי כשל ותשובה חלקית', () async {
      final s = await withSent();
      await s.refreshSentReportIssues();

      statusCode = 404;
      await s.refreshSentReportIssues();
      statusCode = 200;
      status = {'reports': []};
      await s.refreshSentReportIssues();

      await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
      final sentByAnotherService = await service().getSentReports();
      expect(sentByAnotherService[1].toJson()['reviewedWithoutIssue'], isTrue);
      expect(sentByAnotherService[0].toJson()['reviewedWithoutIssue'], isNull);
    });

    test('תשובה ישנה לא מוחקת קישור שרענון מקביל שמר', () async {
      final s = await withSent();
      final asking = Completer<void>();
      final stale = Completer<http.Response>();
      final slow = build(
        MockClient((_) {
          asking.complete();
          return stale.future;
        }),
      );
      final slowRefresh = slow.refreshSentReportIssues();
      await asking.future;
      await s.refreshSentReportIssues();
      stale.complete(
        _json(200, {
          'reports': [
            {'reportId': 'a', 'issuePending': true},
          ],
        }),
      );
      await slowRefresh;

      final a = (await s.getSentReports()).last;
      expect(a.issueUrl, endsWith('/8132'));
      expect(a.issuePending, isFalse);
    });

    test('בדיקה שנפתחה מחדש חוזרת להמתנה', () async {
      final s = await withSent();
      await s.refreshSentReportIssues();
      status = {
        'reports': [
          {'reportId': 'b', 'issuePending': true},
        ],
      };

      await s.refreshSentReportIssues();
      final reopened = (await s.getSentReports())[1];
      expect(reopened.issuePending, isTrue);
      expect(reopened.reviewedWithoutIssue, isFalse);
    });

    test('שרת בלי הנתיב או תשובה פגומה לא משנים את ההיסטוריה', () async {
      final s = await withSent();
      statusCode = 404;
      await s.refreshSentReportIssues();
      statusCode = 200;
      status = {'reports': 'x'};
      await s.refreshSentReportIssues();
      expect((await s.getSentReports()).every((r) => r.issuePending), isTrue);
    });

    test('מצב לא מקוון לא פונה לשרת', () async {
      final s = await withSent();
      await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
      await s.refreshSentReportIssues();
      expect(asked, isEmpty);
    });
  });

  test('200 עם issuePending נחשב נשלח ולא נכנס לתור', () async {
    final service = build(
      MockClient(
        (_) async => _json(200, {
          'success': true,
          'issueNumber': null,
          'issueUrl': null,
          'issuePending': true,
        }),
      ),
    );
    final result = await service.send(_report());
    await pumpEventQueue();
    expect(result.isSent, isTrue);
    expect(result.issuePending, isTrue);
    expect(result.issueNumber, isNull);
    expect(await service.getPendingReportsCount(), 0);
  });

  test('409: מזהה חדש וניסיון חוזר', () async {
    final ids = <String>[];
    final service = build(
      MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        ids.add(body['reportId'] as String);
        if (ids.length == 1) return _json(409, {'error': 'reportId conflict'});
        return _json(200, {'success': true, 'issueNumber': 1});
      }),
    );
    final report = _report();
    final result = await service.send(report);
    await pumpEventQueue();
    expect(ids, hasLength(2));
    expect(ids.first, report.reportId);
    expect(ids.last, isNot(report.reportId));
    expect(result.isSent, isTrue);
    expect(result.report.reportId, ids.last);
  });

  for (final status in [413, 422]) {
    test(
      'lossless schema1 HTTP never drops a new dump after $status',
      () async {
        final bodies = <Map<String, dynamic>>[];
        final service = build(
          MockClient((request) async {
            bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
            return _json(status, {'field': 'attachments.minidump'});
          }),
        );
        final report = _report().copyWith(
          minidump: AppReportMinidump(
            gzipBytes: Uint8List.fromList(
              gzip.encode(ascii.encode('MDMP-new-dump')),
            ),
            fileName: 'new.dmp',
          ),
        );

        final result = await service.send(report);
        expect(result.status, AppReportDeliveryStatus.failed);
        expect(bodies, [report.forCompatibleTransport().toApiPayload()]);
        expect(bodies.single['schema'], 1);
        expect(result.report.toJson(), report.toJson());
        expect(await service.getPendingReports(), isEmpty);

        final queued = await service.queueReport(result.report);
        expect(queued.schema, 2);
        expect(await store.countByKind(AppReportService.legacyPendingKind), 0);
        expect(await store.countByKind(AppReportService.currentPendingKind), 1);
        db.close();
        final reloaded = (await service.getPendingReports()).single;
        expect(reloaded.toJson(), report.toJson());
        expect(await service.flushPendingReports(), 0);
        expect(bodies, hasLength(2));
        expect(bodies.last, bodies.first);
        expect(
          (await service.getPendingReports()).single.toJson(),
          report.toJson(),
        );
      },
    );
  }

  test('טיוטה ישנה עם includeMinidump=true נפתחת בלי צירוף ה-dump', () async {
    final service = build(MockClient((_) async => _json(500, {})));
    final dump = AppReportMinidump(
      gzipBytes: Uint8List.fromList(gzip.encode(ascii.encode('MDMP-old'))),
      fileName: 'old.dmp',
    );
    // הפורמט הקודם שמר את ברירת המחדל true גם בלי בחירה של המשתמש.
    final legacy = AppReportDraft(
      type: AppReportType.crash,
      title: 'קריסה',
      description: 'תיאור',
      steps: '',
      email: '',
      minidump: dump,
    );
    await ReportDraftStore.forDatabase(db).write(
      id: 'old-draft',
      kind: ReportDraftStore.appKind,
      title: legacy.title,
      payload: {...legacy.toJson(includeAttachments: false)}
        ..['includeMinidump'] = true,
      attachments: legacy.attachmentsJson(),
      revision: 0,
    );

    final loaded = (await service.loadDraft())!;
    expect(loaded.minidump?.fileName, 'old.dmp');
    expect(loaded.includeMinidump, isFalse);

    // בחירה מפורשת בפורמט החדש נשמרת.
    await service.saveDraft(
      AppReportDraft(
        type: loaded.type,
        title: loaded.title,
        description: loaded.description,
        steps: loaded.steps,
        email: loaded.email,
        minidump: loaded.minidump,
        includeMinidump: true,
      ),
    );
    expect((await service.loadDraft())!.includeMinidump, isTrue);
  });

  test('409 then413 retains canonical schema2 and the complete dump', () async {
    final bodies = <Map<String, dynamic>>[];
    final service = build(
      MockClient((request) async {
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return _json(bodies.length == 1 ? 409 : 413, {});
      }),
    );
    final report = _report().copyWith(
      minidump: AppReportMinidump(
        gzipBytes: Uint8List.fromList(
          gzip.encode(ascii.encode('MDMP-409-dump')),
        ),
        fileName: 'conflict.dmp',
      ),
    );
    final result = await service.send(report);
    expect(result.status, AppReportDeliveryStatus.failed);
    expect(bodies, hasLength(2));
    expect(bodies.map((body) => body['schema']), [1, 1]);
    expect(bodies.last['reportId'], isNot(report.reportId));
    expect(bodies.last['attachments'], bodies.first['attachments']);
    expect(result.report.schema, 2);
    expect(result.report.minidump!.toJson(), report.minidump!.toJson());
    expect(
      result.report.toJson()..remove('reportId'),
      report.toJson()..remove('reportId'),
    );
  });

  test(
    'old-server schema rejection cannot truncate or downgrade a large report',
    () async {
      final bodies = <Map<String, dynamic>>[];
      final service = build(
        MockClient((request) async {
          bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return _json(422, {'field': 'schema', 'error': 'unsupported'});
        }),
      );
      final report = _report().copyWith(errorLog: 'א' * 125001);
      final result = await service.send(report);
      expect(
        result.failureReason,
        AppReportFailureReason.serverUpgradeRequired,
      );
      expect(result.report.toJson(), report.toJson());
      expect(bodies, [report.toApiPayload()]);
      expect(await service.getPendingReports(), isEmpty);
      expect(
        (await service.queueReport(result.report)).toJson(),
        report.toJson(),
      );
      expect(await service.flushPendingReports(), 0);
      expect(bodies, [report.toApiPayload(), report.toApiPayload()]);
      expect(
        (await service.getPendingReports()).single.toJson(),
        report.toJson(),
      );
    },
  );

  test(
    'direct transient and intentional queue return the persisted contract',
    () async {
      final service = build(MockClient((_) async => http.Response('', 503)));
      final report = _report();
      final result = await service.send(report);
      expect(result.isQueued, isTrue);
      expect(result.report.schema, 1);
      expect(
        result.report.toJson(),
        (await service.getPendingReports()).single.toJson(),
      );
      expect((await service.queueReport(_report())).schema, 1);
      final withDump = _report().copyWith(
        minidump: AppReportMinidump(
          gzipBytes: Uint8List.fromList(
            gzip.encode(ascii.encode('MDMP-offline')),
          ),
          fileName: 'offline.dmp',
        ),
      );
      final dumpResult = await service.send(withDump);
      expect(dumpResult.isQueued, isTrue);
      expect(dumpResult.report.toJson(), withDump.toJson());
      expect(await store.countByKind(AppReportService.currentPendingKind), 1);
    },
  );

  for (final target in OfflineSendScriptTarget.values) {
    test(
      'script $target preserves new and legacy dumps with lossless bodies',
      () {
        final service = build(MockClient((_) async => http.Response('', 503)));
        final current = _report().copyWith(
          minidump: AppReportMinidump(
            gzipBytes: Uint8List.fromList(
              gzip.encode(ascii.encode('MDMP-export')),
            ),
            fileName: 'export.dmp',
          ),
        );
        final legacy = current.copyWith(schema: 1, reportId: 'legacy-export');
        final script = buildOfflineReportScript(
          target: target,
          batches: [
            service.offlineSendBatch([
              current,
              legacy,
            ]),
          ],
        );
        final bodies = const LineSplitter()
            .convert(script.content)
            .where((line) => line.startsWith('{"schema":'))
            .map(jsonDecode)
            .toList();
        expect(bodies, [
          current.forCompatibleTransport().toApiPayload(),
          legacy.toApiPayload(),
        ]);
        expect(
          (bodies.first['attachments'] as Map)['minidump'],
          current.minidump!.toJson(),
        );
        expect(
          (bodies.last['attachments'] as Map)['minidump'],
          legacy.minidump!.toJson(),
        );
      },
    );
  }

  group('minidump שנדחה נשלח שוב בלעדיו (issue #1978)', () {
    final withDump = _report().copyWith(
      schema: 1,
      minidump: AppReportMinidump(
        gzipBytes: Uint8List.fromList(gzip.encode(utf8.encode('MDMP...'))),
        fileName: 'a.dmp',
      ),
    );

    for (final (status, field) in [
      (422, 'attachments.minidump'),
      (413, null),
    ]) {
      test('$status', () async {
        final bodies = <Map<String, dynamic>>[];
        final service = build(
          MockClient((request) async {
            final body = jsonDecode(utf8.decode(request.bodyBytes));
            bodies.add(body as Map<String, dynamic>);
            final attachments = body['attachments'] as Map;
            if (attachments.containsKey('minidump')) {
              return _json(status, {'error': 'x', 'field': ?field});
            }
            return _json(200, {'success': true, 'issueNumber': 7});
          }),
        );
        final result = await service.send(withDump);
        expect(result.isSent, isTrue);
        expect(bodies, hasLength(2));
        expect((bodies.first['attachments'] as Map)['minidump'], isNotNull);
        expect(bodies.last['reportId'], bodies.first['reportId']);
        expect((bodies.last['attachments'] as Map)['diagnostics'], isNotNull);
      });
    }

    for (final (status, field) in [
      (422, 'attachments.minidump'),
      (413, null),
    ]) {
      test('flush: $status ואז כשל זמני שומרים את הסרת ה-dump', () async {
        final bodies = <Map<String, dynamic>>[];
        final service = build(
          MockClient((request) async {
            final body = jsonDecode(
              utf8.decode(request.bodyBytes),
            ) as Map<String, dynamic>;
            bodies.add(body);
            if ((body['attachments'] as Map).containsKey('minidump')) {
              return _json(status, {'error': 'x', 'field': ?field});
            }
            return _json(503, {'error': 'temporary'});
          }),
        );
        await service.queueReport(withDump);
        final original = (await store.listByKind(
          AppReportService.pendingKind,
        )).single;

        expect(await service.flushPendingReports(), 0);
        expect(await service.flushPendingReports(), 0);
        expect(
          bodies.map(
            (body) => (body['attachments'] as Map).containsKey('minidump'),
          ),
          [true, false, false],
        );
        expect(
          bodies.map((body) => body['reportId']),
          everyElement(withDump.reportId),
        );
        final pending = (await store.listByKind(
          AppReportService.pendingKind,
        )).single;
        expect(pending.id, original.id);
        expect(pending.createdAt, original.createdAt);
        expect(pending.payload, withDump.copyWith(minidump: null).toJson());
        expect(await service.getSentReports(), isEmpty);
        expect(await service.getSentReportsTotal(), 0);
      });
    }

    for (final fallbackStatus in [200, 400, 409]) {
      test('flush: הסרת dump וניסיון המשך $fallbackStatus', () async {
        final bodies = <Map<String, dynamic>>[];
        final service = build(
          MockClient((request) async {
            final body = jsonDecode(
              utf8.decode(request.bodyBytes),
            ) as Map<String, dynamic>;
            bodies.add(body);
            return (body['attachments'] as Map).containsKey('minidump')
                ? _json(422, {'field': 'attachments.minidump'})
                : _json(fallbackStatus, {'success': true, 'issueNumber': 7});
          }),
        );
        await service.queueReport(withDump);

        expect(
          await service.flushPendingReports(),
          fallbackStatus == 200 ? 1 : 0,
        );
        expect(bodies, hasLength(2));
        expect(bodies.last, withDump.copyWith(minidump: null).toApiPayload());
        final pending = await service.getPendingReports();
        final sent = await service.getSentReports();
        if (fallbackStatus == 409) {
          expect(pending, hasLength(1));
          expect(pending.single.reportId, isNot(withDump.reportId));
          expect(pending.single.minidump, isNull);
        } else if (fallbackStatus == 400) {
          expect(pending, hasLength(1));
          expect(pending.single.reportId, withDump.reportId);
        } else {
          expect(pending, isEmpty);
        }
        if (fallbackStatus == 200) {
          expect(sent.single.reportId, withDump.reportId);
          expect(sent.single.issueNumber, 7);
          expect(sent.single.minidump, isNull);
          expect(sent.single.diagnostics, isNull);
          expect(await service.getSentReportsTotal(), 1);
        } else {
          expect(sent, isEmpty);
          expect(await service.getSentReportsTotal(), 0);
        }
      });
    }

    test('flush: כשל זמני בלי דחיית dump שומר את כל המטען', () async {
      final service = build(MockClient((_) async => http.Response('', 503)));
      await service.queueReport(withDump);
      expect(await service.flushPendingReports(), 0);
      expect(
        (await service.getPendingReports()).single.toJson(),
        withDump.toJson(),
      );
    });

    test('422 על שדה אחר — דחייה רגילה, בלי ניסיון נוסף', () async {
      var calls = 0;
      final service = build(
        MockClient((_) async {
          calls++;
          return _json(422, {'error': 'x', 'field': 'reporterEmail'});
        }),
      );
      final result = await service.send(withDump);
      expect(result.status, AppReportDeliveryStatus.failed);
      expect(calls, 1);
    });

    test('ה-dump לא נשמר בהיסטוריה', () async {
      final service = build(
        MockClient((_) async => _json(200, {'success': true})),
      );
      await service.send(withDump);
      final sent = await service.getSentReports();
      expect(sent.single.minidump, isNull);
    });
  });

  test('422: דחייה קבועה, לא נכנס לתור', () async {
    final service = build(
      MockClient(
        (_) async => _json(422, {'error': 'invalid', 'field': 'reporterEmail'}),
      ),
    );
    final result = await service.send(_report());
    expect(result.status, AppReportDeliveryStatus.failed);
    expect(result.failureReason, AppReportFailureReason.rejected);
    expect(result.rejectedField, 'reporterEmail');
    expect(result.httpStatus, 422);
    expect(await service.getPendingReportsCount(), 0);
  });

  test('429 נשמר בתור', () async {
    final service = build(MockClient((_) async => http.Response('', 429)));
    final result = await service.send(_report());
    expect(result.isQueued, isTrue);
    expect(await service.getPendingReportsCount(), 1);
    // הרשומה בתור שומרת את הצרופות לשליחה חוזרת.
    expect((await service.getPendingReports()).single.errorLog, 'log');
  });

  test('timeout נשמר בתור', () async {
    final service = build(
      MockClient((_) async => throw TimeoutException('slow')),
    );
    final result = await service.send(_report());
    expect(result.isQueued, isTrue);
    expect(await service.getPendingReportsCount(), 1);
  });

  test('מצב לא-מקוון: נשמר בתור בלי פנייה לשרת; תור כבוי = כשל', () async {
    await Settings.setValue<bool>(SettingsRepository.keyOfflineMode, true);
    var calls = 0;
    final service = build(
      MockClient((_) async {
        calls++;
        return _json(200, {'success': true});
      }),
    );
    expect((await service.send(_report())).isQueued, isTrue);
    expect(calls, 0);

    await Settings.setValue<bool>(
      SettingsRepository.keyQueueErrorReportsWhenOffline,
      false,
    );
    final failed = await service.send(_report());
    expect(failed.failureReason, AppReportFailureReason.offlineQueueDisabled);
    expect(await service.getPendingReportsCount(), 1);
  });

  test(
    'flush: שולח, שומר נדחים לעריכה, מחליף מזהה ב-409 ועוצר בכשל זמני',
    () async {
      final a = _report(title: 'a');
      final rejected = _report(title: 'rejected');
      final conflict = _report(title: 'conflict');
      final transient = _report(title: 'transient');
      final after = _report(title: 'after');

      final seen = <String>[];
      final service = build(
        MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final title = body['title'] as String;
          seen.add(title);
          return switch (title) {
            'a' => _json(200, {'success': true, 'issueNumber': 9}),
            'rejected' => _json(400, {'error': 'bad'}),
            'conflict' => _json(409, {'error': 'reportId conflict'}),
            'transient' => http.Response('', 503),
            _ => _json(200, {'success': true}),
          };
        }),
      );
      for (final r in [a, rejected, conflict, transient, after]) {
        await service.queueReport(r);
      }

      final sentCount = await service.flushPendingReports();
      expect(sentCount, 1);
      expect(seen, ['a', 'rejected', 'conflict', 'transient']);

      final pending = await service.getPendingReports();
      expect(pending.map((r) => r.title), [
        'rejected',
        'conflict',
        'transient',
        'after',
      ]);
      expect(
        pending.singleWhere((r) => r.title == 'conflict').reportId,
        isNot(conflict.reportId),
      );
      expect(
        pending.singleWhere((r) => r.title == 'rejected').reportId,
        rejected.reportId,
      );
      expect((await service.getSentReports()).single.issueNumber, 9);
    },
  );

  test('updatePendingReport: תוכן ששונה מקבל מזהה חדש', () async {
    final service = build(MockClient((_) async => http.Response('', 500)));
    final report = _report();
    await service.queueReport(report);

    final same = await service.updatePendingReport(report);
    expect(same!.reportId, report.reportId);

    final changed = await service.updatePendingReport(
      report.copyWith(description: 'אחר'),
    );
    expect(changed!.reportId, isNot(report.reportId));
    expect((await service.getPendingReports()).single.description, 'אחר');
  });

  test('עריכת דיווח ישן עם dump של 12 MiB נשמרת ונשלחת בלי אובדן', () async {
    final bodies = <Map<String, dynamic>>[];
    final service = build(
      MockClient((request) async {
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return _json(200, {'issueNumber': 42});
      }),
    );
    final raw = Uint8List(12 * 1024 * 1024)
      ..setRange(0, 4, ascii.encode('MDMP'));
    final original = _report().copyWith(
      schema: 1,
      minidump: AppReportMinidump(
        gzipBytes: Uint8List.fromList(gzip.encode(raw)),
        fileName: 'legacy-crash.dmp',
      ),
    );
    expect(original.validate(), isNull);
    await store.add(AppReportService.legacyPendingKind, original.toJson());
    final updated = (await service.updatePendingReport(
      original.copyWith(title: 'כותרת מתוקנת'),
    ))!;
    expect(updated.schema, 1);
    expect(updated.reportId, isNot(original.reportId));
    expect(updated.minidump!.toJson(), original.minidump!.toJson());
    await expectLater(
      service.updatePendingReport(
        updated.copyWith(
          images: [
            AppReportImage(
              bytes: Uint8List(8 * 1024 * 1024),
              fileName: 'new-image.png',
              mimeType: 'image/png',
            ),
          ],
        ),
      ),
      throwsA(isA<FormatException>()),
    );
    final queued = (await service.getPendingReports()).single;
    expect(queued.toJson(), updated.toJson());
    final script = buildOfflineReportScript(
      target: OfflineSendScriptTarget.unix,
      batches: [
        service.offlineSendBatch([
          queued,
        ]),
      ],
    );
    expect(script.content, contains(jsonEncode(updated.toApiPayload())));
    expect(await service.flushPendingReports(), 1);
    expect(bodies.single, updated.toApiPayload());
    expect((await service.getSentReports()).single.minidump, isNull);
  });

  for (final bytes in [
    8 * 1024 * 1024,
    10 * 1024 * 1024,
    10 * 1024 * 1024 + 1,
  ]) {
    test(
      'explicit legacy edit adopts v2 attachment limits: $bytes bytes',
      () async {
        var requests = 0;
        final service = build(
          MockClient((_) async {
            requests++;
            return http.Response('', 500);
          }),
        );
        final original = _report().copyWith(schema: 1);
        await store.add(AppReportService.legacyPendingKind, original.toJson());
        final imageBytes = Uint8List(bytes);
        imageBytes[0] = 7;
        imageBytes[bytes - 1] = 9;
        final edited = original.copyWith(
          images: [
            AppReportImage(
              bytes: imageBytes,
              fileName: 'edited.png',
              mimeType: 'image/png',
            ),
          ],
        );
        expect(edited.schema, 1);

        if (bytes > AppReportImage.maxBytes) {
          await expectLater(
            service.updatePendingReport(edited),
            throwsA(isA<FormatException>()),
          );
          final unchanged = (await service.getPendingReports()).single;
          expect(unchanged.reportId, original.reportId);
          expect(unchanged.schema, 1);
          expect(unchanged.images, isEmpty);
        } else {
          final saved = (await service.updatePendingReport(edited))!;
          expect(saved.schema, AppReport.schemaVersion);
          expect(saved.reportId, isNot(original.reportId));
          final restored = (await service.getPendingReports()).single;
          expect(restored.schema, AppReport.schemaVersion);
          expect(restored.reportId, saved.reportId);
          expect(restored.images.single.bytes.length, bytes);
          expect(restored.images.single.bytes.first, 7);
          expect(restored.images.single.bytes.last, 9);
        }
        expect(
          await store.countByKind(AppReportService.legacyPendingKind),
          bytes > AppReportImage.maxBytes ? 1 : 0,
        );
        expect(
          await store.countByKind(AppReportService.currentPendingKind),
          bytes > AppReportImage.maxBytes ? 0 : 1,
        );
        expect(requests, 0);
      },
    );
  }

  test(
    'markPendingReportAsSent: עובר להיסטוריה בלי פנייה לשרת (#1766)',
    () async {
      var requests = 0;
      final service = build(
        MockClient((_) async {
          requests++;
          return http.Response('', 500);
        }),
      );
      final report = _report();
      await service.queueReport(report);

      await service.markPendingReportAsSent(report);

      expect(requests, 0);
      expect(await service.getPendingReportsCount(), 0);
      final sent = (await service.getSentReports()).single;
      expect(sent.reportId, report.reportId);
      expect(sent.sentAt, isNotNull);
      expect(sent.diagnostics, isNull);
      expect(await service.getSentReportsTotal(), 1);
    },
  );

  test('סימון כנשלח ממתין לסיום שליחה ידנית לפני שמחזיר אותה לתור', () async {
    final requestStarted = Completer<void>();
    final response = Completer<http.Response>();
    final report = _report();
    final sender = build(
      MockClient((_) {
        requestStarted.complete();
        return response.future;
      }),
    );
    final marker = build(
      MockClient((_) async => fail('הסימון לא אמור לשלוח בקשת רשת')),
    );
    await sender.queueReport(report);

    final submission = sender.submitPendingReport(report);
    await requestStarted.future;
    var marked = false;
    final marking = marker.markPendingReportAsSent(report).then((_) {
      marked = true;
    });
    expect(marked, isFalse);

    response.complete(http.Response('', 503));
    expect((await submission).isQueued, isTrue);
    await marking;

    expect(await sender.getPendingReportsCount(), 0);
    final sent = (await sender.getSentReports()).single;
    expect(sent.reportId, report.reportId);
    expect(sent.diagnostics, isNull);
  });

  test('סימון כנשלח ממתין גם לשליחת flush שכבר התחילה', () async {
    final requestStarted = Completer<void>();
    final response = Completer<http.Response>();
    final report = _report();
    final sender = build(
      MockClient((_) {
        requestStarted.complete();
        return response.future;
      }),
    );
    final marker = build(
      MockClient((_) async => fail('הסימון לא אמור לשלוח בקשת רשת')),
    );
    await sender.queueReport(report);

    final flushing = sender.flushPendingReports();
    await requestStarted.future;
    var marked = false;
    final marking = marker.markPendingReportAsSent(report).then((_) {
      marked = true;
    });
    expect(marked, isFalse);

    response.complete(http.Response('', 503));
    expect(await flushing, 0);
    await marking;

    expect(await sender.getPendingReportsCount(), 0);
    expect((await sender.getSentReports()).single.reportId, report.reportId);
  });

  test('flush מסיר כפילות pending שכבר קיימת בהיסטוריה בלי לשלוח', () async {
    var requests = 0;
    final service = build(
      MockClient((_) async {
        requests++;
        return http.Response('', 503);
      }),
    );
    final report = _report();
    await service.markPendingReportAsSent(report);
    await store.add(AppReportService.pendingKind, report.toJson());

    expect(await service.flushPendingReports(), 0);
    expect(requests, 0);
    expect(await service.getPendingReportsCount(), 0);
    expect((await service.getSentReports()).single.reportId, report.reportId);
  });

  test('צילומי מסך: נשלחים, נשמרים בתור בכשל, ונמחקים מההיסטוריה', () async {
    final image = AppReportImage(
      bytes: Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 9]),
      fileName: 'screenshot-1.png',
      mimeType: 'image/png',
    );
    final report = _report().copyWith(images: [image]);

    final offline = build(MockClient((_) async => http.Response('', 503)));
    expect((await offline.send(report)).isQueued, isTrue);
    final queued = (await offline.getPendingReports()).single;
    expect(queued.images.single.bytes, image.bytes);
    await offline.clearPendingReports();

    Map<String, dynamic>? sentBody;
    final online = build(
      MockClient((request) async {
        sentBody = jsonDecode(utf8.decode(request.bodyBytes));
        return _json(200, {'success': true, 'issueNumber': 7});
      }),
    );
    expect((await online.send(report)).isSent, isTrue);
    await pumpEventQueue();
    final images = (sentBody!['attachments'] as Map)['images'] as List;
    expect(images.single['data'], base64Encode(image.bytes));
    final sent = (await online.getSentReports()).single;
    expect(sent.images, isEmpty);
    expect(sent.toJson().containsKey('images'), isFalse);
  });

  test(
    'גוף הבקשה (כולל צילומי מסך) מקודד מחוץ ל-UI isolate (issue #2008)',
    () async {
      Map<String, dynamic>? sentBody;
      final service = build(
        MockClient((request) async {
          sentBody = jsonDecode(utf8.decode(request.bodyBytes));
          return _json(200, {'issueNumber': 1});
        }),
      );
      final report = _report().copyWith(
        diagnostics: {'probe': const _EncodingIsolateProbe()},
        images: [
          AppReportImage(
            bytes: Uint8List.fromList([1, 2, 3]),
            fileName: 'screenshot.png',
            mimeType: 'image/png',
          ),
        ],
      );

      expect((await service.send(report)).isSent, isTrue);
      final attachments = sentBody!['attachments'] as Map;
      expect(attachments['images'], hasLength(1));
      expect(
        (attachments['diagnostics'] as Map)['probe'],
        allOf(isNotNull, isNot(Isolate.current.debugName)),
      );
    },
  );
}

class _EncodingIsolateProbe {
  const _EncodingIsolateProbe();

  String? toJson() => Isolate.current.debugName;
}
