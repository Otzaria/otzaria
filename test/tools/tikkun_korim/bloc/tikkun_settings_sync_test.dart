/// הגדרות שמופיעות גם במסך ההגדרות וגם בכלי: שינוי במקום אחד אינו נדרס בשני.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tools/tikkun_korim/bloc/tikkun_korim_bloc.dart';
import 'package:otzaria/tools/tikkun_korim/repository/tikkun_contracts.dart';
import 'package:otzaria/tools/tikkun_korim/repository/tikkun_korim_repository.dart';
import 'package:otzaria/tools/tikkun_korim/settings/tikkun_settings.dart';

import 'package:otzaria/tools/tikkun_korim/view/widgets/tikkun_settings_panel.dart';

import '../../../test_helpers/notifying_cache_provider.dart';
import '../support/tikkun_fakes.dart';

Future<TikkunKorimBloc> _openTool() async {
  final data = FakeTikkunDataSource();
  final bloc = TikkunKorimBloc(
    data: data,
    repository: TikkunKorimRepository(
      engine: FakeTikkunEngine(),
      data: data,
      textLoader: FakeTikkunTextLoader(),
      computeRunner: syncComputeRunner,
    ),
    widthModelOf: (_) => fakeWidths,
    measureRoofs: (_) async {},
    upcomingParasha: (_, {required inIsrael}) => 'נח',
  );
  addTearDown(bloc.close);
  final loaded = bloc.stream.firstWhere((state) => !state.isLoading);
  bloc.add(const TikkunStarted());
  await loaded;
  return bloc;
}

Future<void> _zoom(TikkunKorimBloc bloc, double zoom) async {
  bloc.add(TikkunSettingsUpdated(bloc.state.settings.copyWith(zoom: zoom)));
  await pumpEventQueue();
}

void main() {
  const store = TikkunSettingsStore();
  late NotifyingCacheProvider cache;

  setUp(() async {
    cache = NotifyingCacheProvider();
    await Settings.init(cacheProvider: cache);
  });

  test('זום בכלי פתוח אינו מחזיר הגדרות ששונו במסך ההגדרות', () async {
    await Settings.setValue(TikkunSettingsKeys.nusachLand, 'israel');
    final bloc = await _openTool();

    await Settings.setValue(TikkunSettingsKeys.nusach, 'sephard');
    await Settings.setValue(TikkunSettingsKeys.nusachLand, 'diaspora');
    await Settings.setValue(TikkunSettingsKeys.hideDivineName, true);
    await Settings.setValue(TikkunSettingsKeys.startupMode, 'lastPosition');
    await Settings.setValue(TikkunSettingsKeys.vavKetia, 'yod');
    await _zoom(bloc, 1.5);

    final stored = store.load();
    expect(stored.zoom, 1.5);
    expect(stored.nusach, 'sephard');
    expect(stored.nusachLand, 'diaspora');
    expect(stored.hideDivineName, isTrue);
    expect(stored.startupMode, 'lastPosition');
    expect(stored.vavKetia.id, 'yod');
  });

  test('שינוי במסך ההגדרות מופיע מיד בכלי הפתוח', () async {
    final bloc = await _openTool();
    await Settings.setValue(TikkunSettingsKeys.nusach, 'sephard');
    await Settings.setValue(TikkunSettingsKeys.hideDivineName, true);
    await pumpEventQueue();
    expect(bloc.state.settings.nusach, 'sephard');
    expect(bloc.state.settings.hideDivineName, isTrue);
  });

  test('נוסח שהשתנה בהגדרות טוען מחדש את ההפטרה המוצגת', () async {
    final bloc = await _openTool();
    bloc.add(const TikkunSectionChanged(TikkunSection.haftarot));
    await pumpEventQueue();
    final loadingAgain = bloc.stream.firstWhere((state) => state.isLoading);
    await Settings.setValue(TikkunSettingsKeys.nusach, 'sephard');
    await loadingAgain.timeout(const Duration(seconds: 5));
    await pumpEventQueue();
    expect(bloc.state.isLoading, isFalse);
  });

  test('עיר שהשתנתה בלוח מעדכנת מנהג שנגזר ממנה', () async {
    final bloc = await _openTool();
    expect(bloc.state.settings.nusachLand, 'israel');
    await Settings.setValue(SettingsRepository.keySelectedCity, 'לונדון');
    await pumpEventQueue();
    expect(bloc.state.settings.nusachLand, 'diaspora');
    expect(Settings.getValue<String>(TikkunSettingsKeys.nusachLand), isNull);
  });

  test('שינוי בכלי כותב רק את ההגדרה ששונתה', () async {
    final bloc = await _openTool();
    cache.written.clear();
    await _zoom(bloc, 1.5);
    expect(cache.written, [TikkunSettingsKeys.zoom]);
  });

  test('שני חלונות: כל אחד משנה הגדרה אחרת ושתיהן נשמרות', () async {
    final first = await _openTool();
    final second = await _openTool();
    first.add(
      TikkunSettingsUpdated(first.state.settings.copyWith(nusach: 'sephard')),
    );
    second.add(
      TikkunSettingsUpdated(second.state.settings.copyWith(hideStam: true)),
    );
    await pumpEventQueue();
    for (final settings in [
      store.load(),
      first.state.settings,
      second.state.settings,
    ]) {
      expect(settings.nusach, 'sephard');
      expect(settings.hideStam, isTrue);
    }
  });

  testWidgets('לחיצה בחלונית ישנה שומרת רק את הבחירה החדשה', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(700, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final bloc = await _openTool();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TikkunSettingsPanel(
              settings: bloc.state.settings,
              onChanged: (change) =>
                  bloc.add(TikkunSettingsUpdated.change(change)),
            ),
          ),
        ),
      ),
    );

    await Settings.setValue(TikkunSettingsKeys.nusach, 'sephard');
    await tester.pump();
    expect(bloc.state.settings.nusach, 'sephard');

    await tester.tap(find.text('הצגת טור המנוקד'));
    await tester.tap(find.text('קווי הפרדה בין השורות'));
    await tester.pumpAndSettle();

    expect(store.load().nusach, 'sephard');
    expect(store.load().hideNikud, isTrue);
    expect(store.load().hideRowBorders, isTrue);
  });

  test('סגירת הכלי מפסיקה להאזין להגדרות', () async {
    final bloc = await _openTool();
    await bloc.close();
    await Settings.setValue(TikkunSettingsKeys.nusach, 'sephard');
    await pumpEventQueue();
    expect(bloc.state.settings.nusach, 'ashkenaz');
  });
}
