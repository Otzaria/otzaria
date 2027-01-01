import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/shortcuts/current_window_search_activator.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState>
    implements SettingsBloc {}

void main() {
  setUp(() {
    ShortcutHelper.isMacForTesting = false;
    addTearDown(() => ShortcutHelper.isMacForTesting = null);
  });

  /// המקשים שמפעילים "חפש בחלון" כשאלה הקיצורים השמורים, או null.
  Future<String?> searchKeys(
    WidgetTester tester,
    Map<String, String> shortcuts,
  ) async {
    final settings = _MockSettingsBloc();
    whenListen(
      settings,
      const Stream<SettingsState>.empty(),
      initialState: SettingsState.initial().copyWith(shortcuts: shortcuts),
    );
    ShortcutActivator? activator;
    await tester.pumpWidget(
      BlocProvider<SettingsBloc>.value(
        key: UniqueKey(),
        value: settings,
        child: Builder(
          builder: (context) {
            activator = currentWindowSearchActivator(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    return activator?.debugDescribeKeys();
  }

  String keysOf(String combo) =>
      ShortcutHelper.activatorFromShortcut(combo)!.debugDescribeKeys();

  testWidgets('קיצור שהוסר אינו חוזר לברירת המחדל במסכי הכלים', (tester) async {
    const search = ShortcutValidator.currentWindowSearchKey;
    expect(await searchKeys(tester, const {}), keysOf('ctrl+f'));
    expect(
      await searchKeys(tester, const {search: 'ctrl+j'}),
      keysOf('ctrl+j'),
    );
    expect(await searchKeys(tester, const {search: ''}), isNull);
  });
}
