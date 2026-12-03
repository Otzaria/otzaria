import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/bloc/history_event.dart';
import 'package:otzaria/history/bloc/history_state.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/personal_notes/repository/personal_notes_repository.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_adapter.dart';
import 'package:otzaria/plugins/bridge/plugin_bridge_handler.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/search/search_repository.dart';
import 'package:otzaria/settings/dialogs/safer_mode_password_dialog.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _MockCalendarCubit extends Mock implements CalendarCubit {}

class _MockWorkspaceBloc extends Mock implements WorkspaceBloc {}

class _MockSearchRepository extends Mock implements SearchRepository {}

class _MockPersonalNotesRepository extends Mock
    implements PersonalNotesRepository {}

class _MockBookOpenCoordinator extends Mock implements BookOpenCoordinator {}

class _MockPluginRegistryRepository extends Mock
    implements PluginRegistryRepository {}

class _FakeSettingsRepository extends Fake implements SettingsRepository {
  _FakeSettingsRepository({this.password = '1234'});

  final String password;

  @override
  bool hasProtectedModePassword() => true;

  @override
  bool verifyProtectedModePassword(String value) => value == password;
}

class _Tabs extends Cubit<TabsState> implements TabsBloc {
  _Tabs() : super(TabsState.initial());
  @override
  void add(TabsEvent event) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Nav extends Cubit<NavigationState> implements NavigationBloc {
  _Nav() : super(const NavigationState(currentScreen: Screen.reading));
  @override
  void add(NavigationEvent event) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _History extends Cubit<HistoryState> implements HistoryBloc {
  _History() : super(HistoryInitial());
  @override
  void add(HistoryEvent event) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Settings extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _Settings(super.initialState) {
    on<SettingsEvent>((event, emit) {});
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

InstalledPlugin _plugin() => InstalledPlugin(
  pluginId: 'test.plugin',
  name: 'Test Plugin',
  version: '1.0.0',
  installPath: '/',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: true,
  manifest: PluginManifest(
    schemaVersion: 1,
    id: 'test.plugin',
    name: 'Test Plugin',
    version: '1.0.0',
    description: '',
    author: '',
    homepage: '',
    entrypoint: 'index.html',
    minAppVersion: '0.9.99',
    sdkVersion: '1.x',
    permissions: const [],
    networkEnabled: false,
    networkAllowlist: const [],
    toolTabTitle: 'בדיקה',
    toolTabOrder: 1,
    defaultPinned: true,
    publishedDataTypes: const [],
  ),
  installedAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

Matcher _throwsError(String code) => throwsA(
  isA<Exception>().having((e) => e.toString(), 'message', contains(code)),
);

PluginBridgeAdapter _adapter({
  BuildContext? windowContext,
  bool Function()? isSaferModeActive,
  Future<bool> Function({String? title, String? hint})? verifySaferMode,
}) => PluginBridgeAdapter(
  _plugin(),
  instanceId: 'tab-1',
  dependencies: PluginBridgeDependencies(
    windowContext: windowContext,
    historyBloc: _History(),
    tabsBloc: _Tabs(),
    navigationBloc: _Nav(),
    calendarCubit: _MockCalendarCubit(),
    workspaceBloc: _MockWorkspaceBloc(),
    searchRepository: _MockSearchRepository(),
    personalNotesRepository: _MockPersonalNotesRepository(),
    bookOpenCoordinator: _MockBookOpenCoordinator(),
    themePayloadBuilder: () => <String, dynamic>{},
    showConfirmDialog: ({required title, required content}) async => true,
    showWarningDialog: ({
      required title,
      required content,
      required subtitle,
    }) async => true,
    isSaferModeActive: isSaferModeActive,
    verifySaferMode: verifySaferMode,
  ),
  pluginRepository: _MockPluginRegistryRepository(),
);

void main() {
  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  test('אינן דורשות הרשאת manifest', () {
    expect(
      PluginBridgeHandler.methodPermissions['ui.isSaferModeActive'],
      PluginBridgeHandler.noManifestPermission,
    );
    expect(
      PluginBridgeHandler.methodPermissions['ui.verifySaferMode'],
      PluginBridgeHandler.noManifestPermission,
    );
  });

  group('ui.isSaferModeActive', () {
    test('מחזיר active לפי מצב הסייפר', () async {
      final inactive = _adapter(isSaferModeActive: () => false);
      expect(await inactive.execute('ui', 'isSaferModeActive', const {}), {
        'active': false,
      });

      final active = _adapter(isSaferModeActive: () => true);
      expect(await active.execute('ui', 'isSaferModeActive', const {}), {
        'active': true,
      });
    });
  });

  group('ui.verifySaferMode', () {
    test('כשמצב סייפר כבוי מאשר מיד בלי להציג דיאלוג', () async {
      var promptCalled = false;
      final adapter = _adapter(
        isSaferModeActive: () => false,
        verifySaferMode: ({String? title, String? hint}) async {
          promptCalled = true;
          return false;
        },
      );

      final result = await adapter.execute('ui', 'verifySaferMode', {
        'title': 'הגדרות',
        'hint': 'הזן סיסמה',
      });

      expect(result, {'verified': true, 'active': false});
      expect(promptCalled, isFalse);
    });

    test(
      'כשמצב סייפר פעיל מעביר כותרת והסבר מנורמלים ומחזיר את תוצאת האימות',
      () async {
        String? seenTitle;
        String? seenHint;
        final adapter = _adapter(
          isSaferModeActive: () => true,
          verifySaferMode: ({String? title, String? hint}) async {
            seenTitle = title;
            seenHint = hint;
            return true;
          },
        );

        final result = await adapter.execute('ui', 'verifySaferMode', {
          'title': '  כותרת\nבשורה  ',
          'hint': '  שורה ראשונה\r\nשורה שנייה  ',
        });

        expect(result, {'verified': true, 'active': true});
        expect(seenTitle, 'כותרת בשורה');
        expect(seenHint, 'שורה ראשונה\nשורה שנייה');
      },
    );

    test('חותך כותרת והסבר ארוכים מדי ומאפס מחרוזות ריקות', () async {
      String? seenTitle;
      String? seenHint;
      final adapter = _adapter(
        isSaferModeActive: () => true,
        verifySaferMode: ({String? title, String? hint}) async {
          seenTitle = title;
          seenHint = hint;
          return false;
        },
      );

      await adapter.execute('ui', 'verifySaferMode', {
        'title': '   ',
        'hint': 'א' * 500,
      });
      expect(seenTitle, isNull);
      expect(seenHint?.runes.length, 400);

      await adapter.execute('ui', 'verifySaferMode', {
        'title': 'ב' * 200,
        'hint': '',
      });
      expect(seenTitle?.runes.length, 120);
      expect(seenHint, isNull);
    });

    test('דוחה פרמטרים שאינם מחרוזות', () async {
      final adapter = _adapter(isSaferModeActive: () => true);

      await expectLater(
        () => adapter.execute('ui', 'verifySaferMode', {'title': 42}),
        _throwsError('error.invalid_params'),
      );
      await expectLater(
        () => adapter.execute('ui', 'verifySaferMode', {'hint': true}),
        _throwsError('error.invalid_params'),
      );
    });

    test('כשמצב סייפר פעיל ואין חלון זמין נסגר ב-fail-closed', () async {
      final adapter = _adapter(isSaferModeActive: () => true);
      final result = await adapter.execute('ui', 'verifySaferMode', const {});
      expect(result, {'verified': false, 'active': true});
    });

    testWidgets(
      'מציג SaferModePasswordDialog עם כותרת והסבר מותאמים ומאמת סיסמה',
      (
        tester,
      ) async {
        late BuildContext capturedContext;
        final settingsBloc = _Settings(
          SettingsState.initial().copyWith(protectedModeEnabled: true),
        );
        final repository = _FakeSettingsRepository(password: '4321');
        addTearDown(settingsBloc.close);

        await tester.pumpWidget(
          MaterialApp(
            home: RepositoryProvider<SettingsRepository>.value(
              value: repository,
              child: BlocProvider<SettingsBloc>.value(
                value: settingsBloc,
                child: Builder(
                  builder: (context) {
                    capturedContext = context;
                    return const Scaffold(body: SizedBox.shrink());
                  },
                ),
              ),
            ),
          ),
        );

        final adapter = _adapter(windowContext: capturedContext);

        expect(await adapter.execute('ui', 'isSaferModeActive', const {}), {
          'active': true,
        });

        // ניסיון ראשון — ביטול
        final cancelledFuture = adapter.execute('ui', 'verifySaferMode', {
          'title': 'פתיחת הגדרות תוסף',
          'hint': 'הזן סיסמת סייפר כדי לפתוח את הגדרות התוסף',
        });
        await tester.pumpAndSettle();

        expect(find.byType(SaferModePasswordDialog), findsOneWidget);
        expect(find.text('פתיחת הגדרות תוסף'), findsOneWidget);
        expect(
          find.text('הזן סיסמת סייפר כדי לפתוח את הגדרות התוסף'),
          findsOneWidget,
        );

        await tester.tap(find.text('ביטול'));
        await tester.pumpAndSettle();
        expect(await cancelledFuture, {'verified': false, 'active': true});

        // ניסיון שני — סיסמה נכונה
        final verifiedFuture = adapter.execute('ui', 'verifySaferMode', {
          'title': 'פתיחת הגדרות תוסף',
        });
        await tester.pumpAndSettle();

        expect(find.byType(SaferModePasswordDialog), findsOneWidget);
        expect(find.text('פתיחת הגדרות תוסף'), findsOneWidget);

        await tester.enterText(find.byType(RtlTextField), '4321');
        await tester.tap(find.text('אישור'));
        await tester.pumpAndSettle();

        expect(await verifiedFuture, {'verified': true, 'active': true});
      },
    );
  });
}
