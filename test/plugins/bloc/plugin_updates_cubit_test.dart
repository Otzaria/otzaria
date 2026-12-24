import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/plugins/bloc/plugin_updates_cubit.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/services/plugin_trust_store.dart';
import 'package:otzaria/plugins/services/plugin_update_check_service.dart';

import '../services/plugin_trust_token_test_support.dart';
import '../services/plugin_update_check_service_test.dart' show buildPlugin;

void main() {
  final plugins = [buildPlugin(pluginId: 'org.a', version: '1.0.0')];

  String updateBody() => jsonEncode({
    'updates': [
      {
        'uid': 'org.a',
        'hasUpdate': true,
        'version': '2.0.0',
        'downloadUrl': '/api/plugins/abc@2.0.0/download',
      },
    ],
  });

  /// קוביט עם שירות מדומה, שעון נשלט ומונה קריאות רשת.
  ({
    PluginUpdatesCubit cubit,
    List<http.Request> requests,
    void Function(Duration) advance,
  })
  build({Future<http.Response> Function(http.Request)? handler}) {
    final requests = <http.Request>[];
    var now = DateTime(2026, 8, 23, 10);
    final cubit = PluginUpdatesCubit(
      service: PluginUpdateCheckService(
        client: MockClient((request) {
          requests.add(request);
          return (handler ?? (_) async => http.Response(updateBody(), 200))(
            request,
          );
        }),
        updatesAllowedReader: () => true,
      ),
      appVersionLoader: () async => '0.9.97',
      clock: () => now,
      trustStore: PluginTrustStore(reader: () => null, writer: (_) async {}),
    );
    return (
      cubit: cubit,
      requests: requests,
      advance: (d) => now = now.add(d),
    );
  }

  test(
    'iOS default loader sends the hotfix release version to the plugin store',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      PackageInfo.setMockInitialValues(
        appName: 'Otzaria',
        packageName: 'otzaria',
        version: '0.9.9801',
        buildNumber: '99801',
        buildSignature: '',
      );
      final requests = <http.Request>[];
      final cubit = PluginUpdatesCubit(
        service: PluginUpdateCheckService(
          client: MockClient((request) async {
            requests.add(request);
            return http.Response(updateBody(), 200);
          }),
          updatesAllowedReader: () => true,
        ),
        trustStore: PluginTrustStore(reader: () => null, writer: (_) async {}),
      );
      addTearDown(cubit.close);
      await cubit.ensureChecked(plugins);
      expect(requests.single.url.queryParameters['appVersion'], '0.9.98.1');
      expect(cubit.state.updateFor('org.a'), isNotNull);
    },
  );

  test('בדיקה מוצלחת ממלאת את המצב', () async {
    final h = build();
    await h.cubit.ensureChecked(plugins);
    expect(h.cubit.state.updateFor('org.a')!.version, '2.0.0');
    expect(h.requests.length, 1);
    await h.cubit.close();
  });

  test('בתוך חלון ה-TTL אין קריאה נוספת; אחריו — יש', () async {
    final h = build();
    await h.cubit.ensureChecked(plugins);
    await h.cubit.ensureChecked(plugins);
    expect(h.requests.length, 1);

    h.advance(PluginUpdatesCubit.checkTtl + const Duration(minutes: 1));
    await h.cubit.ensureChecked(plugins);
    expect(h.requests.length, 2);
    await h.cubit.close();
  });

  test('אחרי כשל ממתינים retryTtl קצר ולא TTL מלא', () async {
    var fail = true;
    final h = build(
      handler: (_) async =>
          fail ? http.Response('busy', 503) : http.Response(updateBody(), 200),
    );
    await h.cubit.ensureChecked(plugins);
    expect(h.cubit.state.updates, isEmpty);

    // עדיין בתוך חלון הניסיון החוזר — אין קריאה
    h.advance(const Duration(minutes: 5));
    await h.cubit.ensureChecked(plugins);
    expect(h.requests.length, 1);

    fail = false;
    h.advance(PluginUpdatesCubit.retryTtl);
    await h.cubit.ensureChecked(plugins);
    expect(h.requests.length, 2);
    expect(h.cubit.state.updateFor('org.a'), isNotNull);
    await h.cubit.close();
  });

  test('קריאות מקבילות מתלכדות לקריאת רשת אחת', () async {
    final gate = Completer<void>();
    final h = build(
      handler: (_) async {
        await gate.future;
        return http.Response(updateBody(), 200);
      },
    );
    final first = h.cubit.ensureChecked(plugins);
    final second = h.cubit.ensureChecked(plugins);
    gate.complete();
    await Future.wait([first, second]);
    expect(h.requests.length, 1);
    await h.cubit.close();
  });

  test('dismiss מסתיר את התוסף גם אחרי בדיקה חדשה', () async {
    final h = build();
    await h.cubit.ensureChecked(plugins);
    h.cubit.dismiss('org.a');
    expect(h.cubit.state.updates, isEmpty);

    h.advance(PluginUpdatesCubit.checkTtl + const Duration(minutes: 1));
    await h.cubit.ensureChecked(plugins);
    expect(h.requests.length, 2);
    expect(h.cubit.state.updates, isEmpty);
    await h.cubit.close();
  });

  test('הסיווג מאושר רק אחרי בדיקה מוצלחת של ההתקנה הנוכחית', () async {
    var fail = true;
    final h = build(
      handler: (_) async => fail
          ? http.Response('busy', 503)
          : http.Response(jsonEncode({'updates': <Object>[]}), 200),
    );
    addTearDown(h.cubit.close);
    expect(h.cubit.isTrustConfirmed(plugins.single), isFalse);
    await h.cubit.ensureChecked(plugins);
    expect(h.cubit.isTrustConfirmed(plugins.single), isFalse);
    fail = false;
    h.advance(PluginUpdatesCubit.retryTtl);
    await h.cubit.ensureChecked(plugins);
    expect(h.cubit.isTrustConfirmed(plugins.single), isTrue);
    expect(
      h.cubit.isTrustConfirmed(
        buildPlugin(pluginId: 'org.a', version: '2.0.0'),
      ),
      isFalse,
    );
    expect(h.cubit.isTrustConfirmed(buildPlugin(pluginId: 'org.b')), isFalse);
  });

  group('אמון החנות', () {
    final sha = testSha('org.a 1.0.0');
    final artifact = PluginArtifact(version: '1.0.0', sha256: sha);

    String token({
      String version = '1.0.0',
      String? archiveSha,
      bool isVerified = true,
      bool aiTorahContent = false,
      required int iat,
    }) => signTestTrustToken(
      uid: 'org.a',
      version: version,
      sha256: archiveSha ?? sha,
      isVerified: isVerified,
      aiTorahContent: aiTorahContent,
      iat: iat,
    );

    String trustBody(List<Map<String, Object?>> entries) =>
        jsonEncode({'updates': entries});

    String? saved;

    Future<
      ({
        PluginUpdatesCubit cubit,
        PluginTrustStore store,
        List<http.Request> requests,
      })
    >
    buildTrust({
      required Future<http.Response> Function(http.Request) handler,
      String? installedToken,
      bool recordArtifact = true,
    }) async {
      final requests = <http.Request>[];
      final store = PluginTrustStore(
        reader: () => null,
        writer: (_) async {},
        publicKey: testTrustPublicKey,
      );
      if (recordArtifact) {
        await store.recordInstall(
          'org.a',
          artifact,
          installPath: plugins.single.installPath,
          sidecarToken: installedToken,
        );
      }
      final cubit = PluginUpdatesCubit(
        service: PluginUpdateCheckService(
          client: MockClient((request) {
            requests.add(request);
            return handler(request);
          }),
          updatesAllowedReader: () => true,
        ),
        appVersionLoader: () async => '0.9.97',
        clock: () => DateTime.utc(2026, 8, 23, 10),
        trustStore: store,
      );
      return (cubit: cubit, store: store, requests: requests);
    }

    PluginTrustMark markOf(
      ({PluginUpdatesCubit cubit, PluginTrustStore store, List requests}) h,
    ) => h.cubit.state.trustMarkFor(plugins.single);

    test('אסימון תקף ותואם לארכיון המותקן → סימון', () async {
      final h = await buildTrust(
        handler: (_) async => http.Response(
          trustBody([
            {
              'uid': 'org.a',
              'hasUpdate': false,
              'trustToken': token(aiTorahContent: true, iat: 500),
              'isVerified': true,
            },
          ]),
          200,
        ),
      );
      addTearDown(h.cubit.close);
      await h.cubit.ensureChecked(plugins);
      // ה-payload קובע; הבוליאנים הגלויים בתשובה אינם משמשים.
      expect(markOf(h), PluginTrustMark.verified);
      expect(h.store.latestIatOf('org.a'), 500);
    });

    test('בוליאנים בלי אסימון (שרת ישן) → אין סימון', () async {
      final h = await buildTrust(
        handler: (_) async => http.Response(
          trustBody([
            {'uid': 'org.a', 'hasUpdate': false, 'isVerified': true},
          ]),
          200,
        ),
      );
      addTearDown(h.cubit.close);
      await h.cubit.ensureChecked(plugins);
      expect(markOf(h), PluginTrustMark.none);
    });

    test('ZIP ידני אחר באותו מזהה → אין ירוק גם בבדיקה מקוונת', () async {
      final h = await buildTrust(
        handler: (_) async => http.Response(
          trustBody([
            {
              'uid': 'org.a',
              'trustToken': token(archiveSha: testSha('official'), iat: 5),
            },
          ]),
          200,
        ),
      );
      addTearDown(h.cubit.close);
      await h.cubit.ensureChecked(plugins);
      expect(markOf(h), PluginTrustMark.none);
    });

    test('הסימון השמור זמין מיד וכשל רשת אינו משנה אותו', () async {
      final h = await buildTrust(
        handler: (_) async => http.Response('busy', 503),
        installedToken: token(
          isVerified: false,
          aiTorahContent: true,
          iat: 1,
        ),
      );
      addTearDown(h.cubit.close);
      expect(markOf(h), PluginTrustMark.aiUnverified);
      await h.cubit.ensureChecked(plugins);
      expect(markOf(h), PluginTrustMark.aiUnverified);
    });

    test('תוסף שנבדק ונעדר מהתשובה מאבד את הסימון', () async {
      final h = await buildTrust(
        handler: (_) async => http.Response(trustBody(const []), 200),
        installedToken: token(iat: 10),
      );
      addTearDown(h.cubit.close);
      expect(markOf(h), PluginTrustMark.verified);
      await h.cubit.ensureChecked(plugins);
      expect(markOf(h), PluginTrustMark.none);
      expect(h.store.isAbsentFromStore('org.a'), isTrue);

      // אסימון לוואי ישן אינו מחזיר את הסימון; רק חדש מה-iat האחרון.
      await h.store.recordInstall(
        'org.a',
        artifact,
        installPath: plugins.single.installPath,
        sidecarToken: token(iat: 10),
      );
      await pumpEventQueue();
      expect(markOf(h), PluginTrustMark.none);
    });

    test('אסימון ישן מתשובה שמורה אינו מחזיר ירוק אחרי ביטול', () async {
      final h = await buildTrust(
        handler: (_) async => http.Response(
          trustBody([
            {'uid': 'org.a', 'trustToken': token(iat: 100)},
          ]),
          200,
        ),
        installedToken: token(isVerified: false, iat: 900),
      );
      addTearDown(h.cubit.close);
      await h.cubit.ensureChecked(plugins);
      expect(markOf(h), PluginTrustMark.none);
      expect(h.store.latestIatOf('org.a'), 900);
    });

    test('התקנה עם אסימון לוואי מעדכנת את הסימון בלי בדיקה', () async {
      final h = await buildTrust(
        handler: (_) async => http.Response('busy', 503),
        recordArtifact: false,
      );
      addTearDown(h.cubit.close);
      expect(markOf(h), PluginTrustMark.none);

      await h.store.recordInstall(
        'org.a',
        artifact,
        installPath: plugins.single.installPath,
        sidecarToken: token(iat: 200),
      );
      await pumpEventQueue();
      expect(markOf(h), PluginTrustMark.verified);
      expect(h.requests, isEmpty);
    });

    test('התקנה ישנה או משוחזרת (בלי ארכיון רשום) → אין סימון', () async {
      final h = await buildTrust(
        handler: (_) async => http.Response(
          trustBody([
            {'uid': 'org.a', 'trustToken': token(iat: 5)},
          ]),
          200,
        ),
        recordArtifact: false,
      );
      addTearDown(h.cubit.close);
      await h.cubit.ensureChecked(plugins);
      expect(markOf(h), PluginTrustMark.none);
    });

    test('הסימון תקף רק לגרסה שהותקנה', () async {
      final h = await buildTrust(
        handler: (_) async => http.Response('{}', 200),
        installedToken: token(iat: 1),
      );
      addTearDown(h.cubit.close);
      expect(
        h.cubit.state.trustMarkFor(
          buildPlugin(pluginId: 'org.a', version: '1.0.1'),
        ),
        PluginTrustMark.none,
      );
    });

    test('תוסף פיתוח אינו מאומת גם כשמזההו מאומת בחנות', () async {
      final h = await buildTrust(
        handler: (_) async => http.Response('{}', 200),
        installedToken: token(iat: 1),
      );
      addTearDown(h.cubit.close);
      expect(
        h.cubit.state.trustMarkFor(
          buildPlugin(pluginId: 'org.a', sourceType: 'development'),
        ),
        PluginTrustMark.none,
      );
    });

    test('אסימון היעד נמסר עם העדכון', () async {
      final target = token(version: '2.0.0', archiveSha: testSha('2'), iat: 7);
      final h = await buildTrust(
        handler: (_) async => http.Response(
          trustBody([
            {
              'uid': 'org.a',
              'hasUpdate': true,
              'version': '2.0.0',
              'downloadUrl': '/api/plugins/abc@2.0.0/download',
              'trustToken': token(iat: 7),
              'targetTrustToken': target,
            },
          ]),
          200,
        ),
      );
      addTearDown(h.cubit.close);
      await h.cubit.ensureChecked(plugins);
      expect(h.cubit.state.updateFor('org.a')!.targetTrustToken, target);
      expect(markOf(h), PluginTrustMark.verified);
    });

    test('תשובה לגרסה שכבר הוחלפה אינה מוחקת את האסימון החדש', () async {
      final h = await buildTrust(
        handler: (_) async => http.Response(trustBody(const []), 200),
        installedToken: token(iat: 4),
      );
      addTearDown(h.cubit.close);
      // הרשימה שנשלחה לבדיקה עדיין מכילה את הגרסה הקודמת.
      await h.cubit.ensureChecked([
        buildPlugin(pluginId: 'org.a', version: '0.9.0'),
      ]);
      expect(markOf(h), PluginTrustMark.verified);
      expect(h.store.isAbsentFromStore('org.a'), isFalse);
    });

    test('סימון שמור נטען אחרי יצירת הקוביט, מחוץ לבנייה', () async {
      final seed = PluginTrustStore(
        reader: () => null,
        writer: (json) async => saved = json,
        publicKey: testTrustPublicKey,
      );
      await seed.recordInstall(
        'org.a',
        artifact,
        installPath: plugins.single.installPath,
        sidecarToken: token(iat: 3),
      );
      final store = PluginTrustStore(
        reader: () => saved,
        writer: (_) async {},
        publicKey: testTrustPublicKey,
      );
      final cubit = PluginUpdatesCubit(
        service: PluginUpdateCheckService(
          client: MockClient((_) async => http.Response('busy', 503)),
          updatesAllowedReader: () => true,
        ),
        trustStore: store,
      );
      addTearDown(cubit.close);
      expect(cubit.state.trustMarkFor(plugins.single), PluginTrustMark.none);
      await store.load();
      await pumpEventQueue();
      expect(
        cubit.state.trustMarkFor(plugins.single),
        PluginTrustMark.verified,
      );
      // מאגר ההתקנות כבר מצביע על החלפה, אך רשומת האמון עדיין קודמת לה.
      final replacement = plugins.single.copyWith(installPath: '/replacement');
      expect(cubit.state.trustMarkFor(replacement), PluginTrustMark.none);
    });

    test('תוסף חדש שטרם נבדק מקדים את הבדיקה הבאה', () async {
      final h = await buildTrust(
        handler: (_) async => http.Response(trustBody(const []), 200),
      );
      addTearDown(h.cubit.close);
      await h.cubit.ensureChecked(plugins);
      await h.cubit.ensureChecked(plugins);
      expect(h.requests.length, 1);

      final withNew = [...plugins, buildPlugin(pluginId: 'org.new')];
      await h.cubit.ensureChecked(withNew);
      expect(h.requests.length, 2);
      await h.cubit.ensureChecked(withNew);
      expect(h.requests.length, 2);
    });

    test('החלפה באותה גרסה מאפשרת לבדוק את ההתקנה החדשה בתוך ה-TTL', () async {
      final h = await buildTrust(
        handler: (_) async => http.Response(trustBody(const []), 200),
      );
      addTearDown(h.cubit.close);
      await h.cubit.ensureChecked(plugins);
      final replacement = plugins.single.copyWith(installPath: '/replacement');
      await h.cubit.ensureChecked([replacement]);
      await h.cubit.ensureChecked([replacement]);
      expect(h.requests.length, 2);
    });

    test('אחרי כשל, תוסף חדש אינו עוקף את המתנת הניסיון החוזר', () async {
      final h = await buildTrust(
        handler: (_) async => http.Response('busy', 503),
      );
      addTearDown(h.cubit.close);
      await h.cubit.ensureChecked(plugins);
      await h.cubit.ensureChecked([
        ...plugins,
        buildPlugin(pluginId: 'org.new'),
      ]);
      expect(h.requests.length, 1);
    });
  });
}
