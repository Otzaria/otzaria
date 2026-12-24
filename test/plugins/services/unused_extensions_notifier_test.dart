import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/bloc/plugin_updates_cubit.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_store_trust.dart';
import 'package:otzaria/plugins/services/plugin_trust_store.dart';
import 'package:otzaria/plugins/services/plugin_update_check_service.dart';
import 'package:otzaria/plugins/services/unused_extensions_notifier.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';

import '../../test_helpers/plugin_usage_harness.dart';
import 'plugin_trust_token_test_support.dart';

class _PluginBloc extends Cubit<PluginSystemState> implements PluginSystemBloc {
  _PluginBloc(super.state);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SettingsBloc extends Cubit<SettingsState> implements SettingsBloc {
  _SettingsBloc() : super(SettingsState.initial());
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _delay = UnusedExtensionsNotifier.showDelay;

void main() {
  late PluginUsageHarness h;
  late _PluginBloc plugins;
  late _SettingsBloc settings;
  late PluginTrustStore trustStore;
  late PluginUpdatesCubit updates;
  late List<http.Request> requests;
  late Future<http.Response> Function() respond;
  late List<List<String>> shown;
  late int managed;
  late bool canShow;
  late bool storeBuilt;
  UnusedExtensionsChoice? choice;
  UnusedExtensionsNotifier? notifier;

  http.Response storeResponse([
    List<Map<String, Object?>> entries = const [],
  ]) => http.Response(jsonEncode({'updates': entries}), 200);

  setUp(() {
    h = PluginUsageHarness();
    settings = _SettingsBloc();
    requests = [];
    respond = () async => storeResponse();
    storeBuilt = false;
    shown = [];
    managed = 0;
    canShow = true;
    choice = UnusedExtensionsChoice.later;
  });

  tearDown(() => notifier?.dispose());

  // בתוך ה-zone של הבדיקה: future שנוצר ב-setUp אינו מתקדם ב-pump.
  void buildStore() {
    storeBuilt = true;
    trustStore = PluginTrustStore(
      reader: () => null,
      writer: (_) async {},
      publicKey: testTrustPublicKey,
      // ב-testWidgets אין isolate אמיתי.
      verifier: (tokens, key) async =>
          PluginTrustStore.verifyInline(tokens, key),
    );
    updates = PluginUpdatesCubit(
      service: PluginUpdateCheckService(
        client: MockClient((request) {
          requests.add(request);
          return respond();
        }),
        updatesAllowedReader: () => true,
      ),
      appVersionLoader: () async => '1.0.0',
      clock: () => h.now,
      trustStore: trustStore,
    );
  }

  Future<void> start(
    WidgetTester tester, {
    Future<UnusedExtensionsChoice?> Function(List<InstalledPlugin>)? show,
  }) async {
    if (!storeBuilt) buildStore();
    plugins = _PluginBloc(PluginSystemLoaded(h.plugins));
    notifier = UnusedExtensionsNotifier(
      plugins: plugins,
      updates: updates,
      settings: settings,
      tracker: h.tracker,
      loadTrust: () async {},
      canShow: () => canShow,
      show:
          show ??
          (due) async {
            shown.add([for (final plugin in due) plugin.pluginId]);
            return choice;
          },
      onManage: () => managed++,
    );
    unawaited(notifier!.start());
    await tester.pump();
  }

  testWidgets('בלי הרחבה מועמדת אין טיימר ואין פנייה לרשת', (tester) async {
    h.useAppFor(5);
    await start(tester);
    await tester.pump(const Duration(hours: 1));
    expect(shown, isEmpty);
    expect(requests, isEmpty);
  });

  testWidgets('הודעה מרוכזת אחת לכל ההרחבות, לא מיד בעלייה', (tester) async {
    h.plugins = [usagePlugin('a'), usagePlugin('b')];
    h.useAppFor(31);
    await start(tester);
    await tester.pump(_delay - const Duration(seconds: 1));
    expect(shown, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(shown, [
      ['a', 'b'],
    ]);
    expect(requests, hasLength(1));
  });

  testWidgets('"הזכר לי מאוחר יותר": לא בהפעלה הבאה, רק אחרי 30 ימי שימוש', (
    tester,
  ) async {
    h.useAppFor(31);
    await start(tester);
    await tester.pump(_delay);
    await tester.pump();
    expect(shown, hasLength(1));

    notifier!.dispose();
    h.restartApp();
    h.sync();
    await start(tester);
    await tester.pump(const Duration(hours: 1));
    expect(shown, hasLength(1));

    h.useAppFor(30);
    plugins.emit(PluginSystemLoaded(List.of(h.plugins)));
    await tester.pump();
    await tester.pump(_delay);
    await tester.pump();
    expect(shown, hasLength(2));
  });

  testWidgets('סגירת אוצריא כשההודעה פתוחה אינה מחזירה אותה', (tester) async {
    h.useAppFor(31);
    await start(
      tester,
      show: (due) => Completer<UnusedExtensionsChoice?>().future,
    );
    await tester.pump(_delay);
    await tester.pump();
    h.restartApp();
    h.sync();
    expect(h.due, isEmpty);
  });

  testWidgets('"אל תציג שוב" משתיק רק את ההרחבות שהוצגו', (tester) async {
    h.useAppFor(31);
    choice = UnusedExtensionsChoice.never;
    await start(tester);
    await tester.pump(_delay);
    await tester.pump();
    h.plugins = [...h.plugins, usagePlugin('other')];
    h.useAppFor(40);
    expect(h.due, ['other']);
    expect(managed, 0);
  });

  testWidgets('"ניהול הרחבות" פותח את הניהול ואינו משתיק', (tester) async {
    h.useAppFor(31);
    choice = UnusedExtensionsChoice.manage;
    await start(tester);
    await tester.pump(_delay);
    await tester.pump();
    expect(managed, 1);
    h.useAppFor(30);
    expect(h.due, ['ext']);
  });

  testWidgets('הכיבוי בהגדרות עוצר את ההודעה, והפעלה מחזירה אותה', (
    tester,
  ) async {
    h.useAppFor(31);
    settings.emit(settings.state.copyWith(unusedExtensionsNotice: false));
    await start(tester);
    await tester.pump(const Duration(hours: 1));
    expect(shown, isEmpty);
    expect(requests, isEmpty);
    settings.emit(settings.state.copyWith(unusedExtensionsNotice: true));
    await tester.pump();
    await tester.pump(_delay);
    await tester.pump();
    expect(shown, hasLength(1));
  });

  testWidgets('כיבוי בזמן ההמתנה מבטל את ההודעה', (tester) async {
    h.useAppFor(31);
    await start(tester);
    settings.emit(settings.state.copyWith(unusedExtensionsNotice: false));
    await tester.pump(_delay);
    await tester.pump();
    expect(shown, isEmpty);
  });

  testWidgets('דיאלוג אחר על המסך דוחה את ההודעה בלי לבזבז אותה', (
    tester,
  ) async {
    h.useAppFor(31);
    canShow = false;
    await start(tester);
    await tester.pump(_delay);
    await tester.pump();
    expect(shown, isEmpty);
    expect(h.due, ['ext']);
    canShow = true;
    await tester.pump(UnusedExtensionsNotifier.busyRetryDelay);
    await tester.pump();
    expect(shown, hasLength(1));
  });

  testWidgets('הסיווג לא אושר מול החנות: אין הודעה והמועד נשמר', (
    tester,
  ) async {
    h.useAppFor(31);
    respond = () async => http.Response('busy', 503);
    await start(tester);
    await tester.pump(_delay);
    await tester.pump();
    expect(shown, isEmpty);
    expect(h.due, ['ext']);
  });

  testWidgets('הרחבה שאומתה בינתיים יוצאת, והשאר בהודעה', (tester) async {
    h.plugins = [usagePlugin('now.verified'), usagePlugin('ext')];
    h.useAppFor(31);
    final sha = testSha('archive');
    buildStore();
    await trustStore.recordInstall(
      'now.verified',
      PluginArtifact(version: '1.0.0', sha256: sha),
      installPath: '/plugins/now.verified',
    );
    respond = () async => storeResponse([
      {
        'uid': 'now.verified',
        'hasUpdate': false,
        'trustToken': signTestTrustToken(
          uid: 'now.verified',
          version: '1.0.0',
          sha256: sha,
          isVerified: true,
          iat: 5,
        ),
      },
    ]);
    await start(tester);
    await tester.pump(_delay);
    await tester.pump();
    expect(shown, [
      ['ext'],
    ]);
  });

  testWidgets('גרסה מאומתת בחנות בלי רישום של ההתקנה: אין הודעה', (
    tester,
  ) async {
    h.useAppFor(31);
    respond = () async => storeResponse([
      {
        'uid': 'ext',
        'hasUpdate': false,
        'trustToken': signTestTrustToken(
          uid: 'ext',
          version: '1.0.0',
          sha256: testSha('archive'),
          isVerified: true,
          iat: 5,
        ),
      },
    ]);
    await start(tester);
    await tester.pump(_delay);
    await tester.pump();
    expect(shown, isEmpty);
    await tester.pump(_delay);
    expect(shown, isEmpty);
  });

  testWidgets('הרחבה שהושבתה או שנעשה בה שימוש לפני ההצגה אינה מוצגת', (
    tester,
  ) async {
    h.useAppFor(31);
    await start(tester);
    h.tracker.recordUse('ext');
    await tester.pump(_delay);
    await tester.pump();
    expect(shown, isEmpty);
    expect(requests, isEmpty);
  });

  testWidgets('חזרה לאוצריא ביום חדש סופרת אותו ומעירה את ההודעה', (
    tester,
  ) async {
    h.useAppFor(30);
    await start(tester);
    await tester.pump(_delay);
    expect(shown, isEmpty);
    h.nextDay();
    notifier!.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump(_delay);
    await tester.pump();
    expect(shown, hasLength(1));
  });

  testWidgets('תוסף מאומת אינו נרשם לפני שהאמון נטען', (tester) async {
    final loaded = Completer<void>();
    buildStore();
    plugins = _PluginBloc(PluginSystemLoaded(h.plugins));
    notifier = UnusedExtensionsNotifier(
      plugins: plugins,
      updates: updates,
      settings: settings,
      tracker: h.tracker,
      loadTrust: () => loaded.future,
      canShow: () => true,
      show: (_) async => null,
      onManage: () {},
    );
    unawaited(notifier!.start());
    await tester.pump();
    expect(h.raw, isNull);
    loaded.complete();
    await tester.pump();
    expect(h.raw, isNotNull);
  });

  testWidgets('אחרי סגירת החלון אין הודעה', (tester) async {
    h.useAppFor(31);
    await start(tester);
    notifier!.dispose();
    await tester.pump(_delay);
    expect(shown, isEmpty);
    expect(requests, isEmpty);
  });
}
