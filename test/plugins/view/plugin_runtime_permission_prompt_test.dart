import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/plugins/models/installed_plugin.dart';
import 'package:otzaria/plugins/models/plugin_manifest.dart';
import 'package:otzaria/plugins/models/plugin_permission_labels.dart';
import 'package:otzaria/plugins/models/plugin_valid_permissions.dart';
import 'package:otzaria/plugins/view/plugin_runtime_permission_prompt.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

class _FakeSettingsRepository extends Fake implements SettingsRepository {
  @override
  bool hasProtectedModePassword() => true;
}

final _plugin = InstalledPlugin(
  pluginId: 'p1',
  name: 'מחשבון',
  version: '1.0.0',
  installPath: '/tmp/p1',
  entrypointPath: 'index.html',
  enabled: true,
  pinned: false,
  manifest: PluginManifest.fromJson({
    'id': 'p1',
    'name': 'מחשבון',
    'version': '1.0.0',
    'entrypoint': 'index.html',
    'permissions': [pluginClipboardReadPermission],
  }),
  installedAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

void main() {
  Future<BuildContext> host(
    WidgetTester tester, {
    bool protectedMode = false,
    ValueNotifier<bool>? openerVisible,
  }) async {
    final settings = _MockSettingsBloc();
    whenListen(
      settings,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(
        protectedModeEnabled: protectedMode,
      ),
    );
    addTearDown(settings.close);
    const opener = Text('מקור');
    await tester.pumpWidget(
      RepositoryProvider<SettingsRepository>.value(
        value: _FakeSettingsRepository(),
        child: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: MaterialApp(
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: openerVisible == null
                    ? opener
                    : ValueListenableBuilder(
                        valueListenable: openerVisible,
                        builder: (_, visible, _) =>
                            visible ? opener : const SizedBox.shrink(),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
    return tester.element(find.text('מקור'));
  }

  group('דיאלוג בקשת הרשאה בזמן השימוש (issue #6988)', () {
    testWidgets('בלי הקשר — אין דיאלוג, והבקשה נדחית', (tester) async {
      expect(
        await askPluginRuntimePermission(
          null,
          _plugin,
          pluginClipboardReadPermission,
        ),
        isFalse,
      );
    });

    testWidgets('מצב סייפר עם סיסמה חוסם הענקה מתוך התוסף', (tester) async {
      final context = await host(tester, protectedMode: true);
      final pending = askPluginRuntimePermission(
        context,
        _plugin,
        pluginClipboardReadPermission,
      );
      await tester.pumpAndSettle();

      expect(find.text('התוסף מחשבון מבקש הרשאה'), findsNothing);
      expect(await pending, isFalse);
    });

    testWidgets('אישור אחרי הסרת הדף היוזם אינו מעניק הרשאה', (tester) async {
      final openerVisible = ValueNotifier(true);
      addTearDown(openerVisible.dispose);
      final context = await host(tester, openerVisible: openerVisible);
      final pending = askPluginRuntimePermission(
        context,
        _plugin,
        pluginClipboardReadPermission,
      );
      await tester.pumpAndSettle();

      openerVisible.value = false;
      await tester.pumpAndSettle();
      expect(context.mounted, isFalse);
      await tester.tap(find.text('אשר'));
      await tester.pumpAndSettle();
      expect(await pending, isFalse);
    });

    for (final (answer, expected) in [('אשר', true), ('לא עכשיו', false)]) {
      testWidgets('"$answer" מחזיר $expected', (tester) async {
        final context = await host(tester);
        bool? result;
        final pending = askPluginRuntimePermission(
          context,
          _plugin,
          pluginClipboardReadPermission,
        ).then((value) => result = value);
        await tester.pumpAndSettle();

        expect(find.text('התוסף מחשבון מבקש הרשאה'), findsOneWidget);
        final label = getPermissionInfo(
          pluginClipboardReadPermission,
          manifest: _plugin.manifest,
        ).label;
        expect(find.textContaining('"$label"'), findsOneWidget);

        await tester.tap(find.text(answer));
        await tester.pumpAndSettle();
        await pending;
        expect(result, expected);
      });
    }

    testWidgets('סגירה בלי תשובה נחשבת "לא"', (tester) async {
      final context = await host(tester);
      bool? result;
      final pending = askPluginRuntimePermission(
        context,
        _plugin,
        pluginClipboardReadPermission,
      ).then((value) => result = value);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await pending;
      expect(result, isFalse);
    });
  });
}
