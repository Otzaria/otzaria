import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/app.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_runtime.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

import '../navigation/small_screens/small_screens_fixture.dart';
import '../test_helpers/memory_cache_provider.dart';

class _Registry extends Fake implements PluginRegistryRepository {
  @override
  Future<bool> getIsEnabled(String pluginId) async => true;
  @override
  Future<bool?> getPermission(String pluginId, String permission) async => true;
}

class _Runtime extends Fake implements PluginRuntime {
  final themes = <Map<String, dynamic>>[];
  @override
  bool get freezesWhenSuspended => false;
  @override
  Future<bool> setSuspended(
    bool value, {
    required bool Function() isCurrent,
    required bool Function() isShown,
  }) async => true;
  @override
  Future<void> cancelPendingSuspend() async {}
  @override
  Future<void> unload() async {}
  @override
  Future<void> evaluate(String source) async {
    if (!source.contains("CustomEvent('theme.changed'")) return;
    final start = source.indexOf('detail: ') + 'detail: '.length;
    themes.add(
      jsonDecode(source.substring(start, source.lastIndexOf(' }')))
          as Map<String, dynamic>,
    );
  }
}

void main() {
  testWidgets('אירוע הגופן שומר צפיפות תוסף לפי קנה המידה העדכני', (
    tester,
  ) async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    final repository = SettingsRepository();
    await repository.updateOfflineMode(true);
    final settings = SettingsBloc(
      repository: repository,
      initialSettings: repository.readSettings(),
    );
    addTearDown(settings.close);
    const size = Size(800, 900);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final wrap = smallScreenProviders(
      tester,
      screen: SmallScreen.home,
      size: size,
    );
    await tester.pumpWidget(
      wrap(
        BlocProvider<SettingsBloc>.value(value: settings, child: const App()),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    final dispatcher = PluginRuntimeDispatcher.instance;
    const pluginId = 'interface.scale.probe';
    final runtime = _Runtime();
    dispatcher.repositoryForTesting = _Registry();
    dispatcher.invalidatePlugin(pluginId);
    dispatcher.registerRuntime(pluginId, runtime);
    addTearDown(() {
      dispatcher.unregisterController(pluginId);
      dispatcher.invalidatePlugin(pluginId);
      dispatcher.repositoryForTesting = PluginRegistryRepository();
      dispatcher.resetVisibilityForTesting();
    });

    settings.add(const UpdateInterfaceScalePercent(150));
    await settle();
    expect((runtime.themes.last['density'] as Map)['compact'], isTrue);
    runtime.themes.clear();
    settings.add(const UpdateFontSize(31));
    await settle();
    expect(runtime.themes, hasLength(1));
    expect((runtime.themes.single['density'] as Map)['compact'], isTrue);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
