import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/engine/settings_wrapper.dart';

import '../../helpers/memory_settings_cache.dart';

void main() {
  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  SettingsBloc newBloc(
    SettingsRepository repository, {
    Stream<String>? externalChanges,
  }) {
    final bloc = SettingsBloc(
      repository: repository,
      initialSettings: repository.readSettings(),
      externalChanges: externalChanges,
      ensureFontLoaded: (_) async {},
    );
    addTearDown(bloc.close);
    return bloc;
  }

  test('an existing installation keeps the original qamats by default', () {
    final repository = SettingsRepository();
    expect(SettingsState.initial().copyQamatsQatanAsQamats, isFalse);
    expect(repository.readSettings()['copyQamatsQatanAsQamats'], isFalse);
    expect(newBloc(repository).state.copyQamatsQatanAsQamats, isFalse);
    expect(
      Settings.containsKey(SettingsRepository.keyCopyQamatsQatanAsQamats),
      isFalse,
    );
  });

  for (final value in [true, false]) {
    test(
      'the explicit preference $value survives a new repository and Bloc',
      () async {
        final repository = SettingsRepository();
        await repository.updateCopyQamatsQatanAsQamats(!value);
        await repository.updateCopyQamatsQatanAsQamats(value);
        final reloaded = SettingsRepository();
        expect(reloaded.readSettings()['copyQamatsQatanAsQamats'], value);
        expect(newBloc(reloaded).state.copyQamatsQatanAsQamats, value);
        expect(
          SettingsRepository.allKeys,
          contains(SettingsRepository.keyCopyQamatsQatanAsQamats),
        );
      },
    );
  }

  test(
    'copyWith and equality retain the preference independently of display',
    () {
      final original = SettingsState.initial();
      final enabled = original.copyWith(copyQamatsQatanAsQamats: true);
      expect(enabled, isNot(original));
      expect(enabled.copyWith(fontSize: 24).copyQamatsQatanAsQamats, isTrue);
      expect(enabled.copyWith(copyQamatsQatanAsQamats: false), original);
      expect(enabled.textDisplayPolicy, original.textDisplayPolicy);
    },
  );

  test('the event persists before publishing the enabled state', () async {
    final repository = SettingsRepository();
    final bloc = newBloc(repository);
    final enabled = bloc.stream.firstWhere((s) => s.copyQamatsQatanAsQamats);
    bloc.add(const UpdateCopyQamatsQatanAsQamats(true));
    await enabled;
    expect(repository.readSettings()['copyQamatsQatanAsQamats'], isTrue);
    expect(newBloc(SettingsRepository()).state.copyQamatsQatanAsQamats, isTrue);
  });

  test('a later toggle cannot overtake a delayed earlier write', () async {
    final gate = _DelayedQamatsSettings();
    final repository = SettingsRepository(settings: gate);
    final bloc = newBloc(repository);
    final published = <bool>[];
    final completed = Completer<void>();
    final subscription = bloc.stream.listen((state) {
      published.add(state.copyQamatsQatanAsQamats);
      if (published.length == 2) completed.complete();
    });
    addTearDown(subscription.cancel);
    try {
      bloc
        ..add(const UpdateCopyQamatsQatanAsQamats(true))
        ..add(const UpdateCopyQamatsQatanAsQamats(false));
      await gate.started.future;
      await pumpEventQueue();
      expect(gate.writes, [true]);
      expect(bloc.state.copyQamatsQatanAsQamats, isFalse);
      expect(repository.readSettings()['copyQamatsQatanAsQamats'], isFalse);
      gate.release.complete();
      await completed.future;
      expect(gate.writes, [true, false]);
      expect(published, [true, false]);
      expect(repository.readSettings()['copyQamatsQatanAsQamats'], isFalse);
    } finally {
      if (!gate.release.isCompleted) gate.release.complete();
      await pumpEventQueue();
    }
  });

  test('an external settings update refreshes the live preference', () async {
    final changes = StreamController<String>.broadcast();
    addTearDown(changes.close);
    final repository = SettingsRepository();
    final bloc = newBloc(repository, externalChanges: changes.stream);
    final changed = bloc.stream.firstWhere((s) => s.copyQamatsQatanAsQamats);
    await Settings.setValue<bool>(
      SettingsRepository.keyCopyQamatsQatanAsQamats,
      true,
    );
    changes.add(SettingsRepository.keyCopyQamatsQatanAsQamats);
    await changed;
    expect(bloc.state.copyQamatsQatanAsQamats, isTrue);
  });
}

class _DelayedQamatsSettings extends SettingsWrapper {
  final started = Completer<void>();
  final release = Completer<void>();
  final writes = <bool>[];

  @override
  Future<void> setValue<T>(String key, T value) async {
    if (key == SettingsRepository.keyCopyQamatsQatanAsQamats) {
      writes.add(value as bool);
      if (writes.length == 1) {
        started.complete();
        await release.future;
      }
    }
    await super.setValue<T>(key, value);
  }
}
