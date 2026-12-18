import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:otzaria/indexing/bloc/indexing_bloc.dart';
import 'package:otzaria/indexing/bloc/indexing_event.dart';
import 'package:otzaria/indexing/bloc/indexing_state.dart';
import 'package:otzaria/indexing/indexing_resource_mode_listener.dart';
import 'package:otzaria/indexing/models/indexing_resource_policy.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

import '../test_helpers/memory_cache_provider.dart';

class _MockIndexingBloc extends MockBloc<IndexingEvent, IndexingState>
    implements IndexingBloc {}

/// issue #7735: לחצן "מצב חסכוני" בחלונית האינדוקס (וגם בחירה בהגדרות)
/// שולח UpdateIndexingResourceMode ל-SettingsBloc. ה-IndexingBloc צריך לדעת
/// על הבחירה מיד, כדי שהלחצן יסומן לפני שהמנוע מוחלף בגבול הספר הבא.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SettingsBloc settingsBloc;
  late _MockIndexingBloc indexingBloc;

  setUpAll(() => registerFallbackValue(PauseIndexing()));

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    settingsBloc = SettingsBloc(repository: SettingsRepository());
    indexingBloc = _MockIndexingBloc();
  });

  tearDown(() async {
    await settingsBloc.close();
  });

  Future<void> pumpListener(WidgetTester tester, IndexingState state) async {
    whenListen(
      indexingBloc,
      const Stream<IndexingState>.empty(),
      initialState: state,
    );
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<IndexingBloc>.value(value: indexingBloc),
        ],
        child: MultiBlocListener(
          listeners: [indexingResourceModeListener()],
          child: const SizedBox(),
        ),
      ),
    );
  }

  Future<void> choose(WidgetTester tester, IndexingResourceMode mode) async {
    await tester.runAsync(() async {
      final changed = settingsBloc.stream.firstWhere(
        (s) => s.indexingResourceMode == mode,
      );
      settingsBloc.add(UpdateIndexingResourceMode(mode));
      await changed;
    });
    await tester.pump();
  }

  testWidgets('כל שינוי במשאבי האינדוקס מגיע ל-IndexingBloc', (tester) async {
    await pumpListener(
      tester,
      const IndexingInProgress(
        booksProcessed: 3,
        totalBooks: 10,
        isCreatingIndex: true,
      ),
    );

    await choose(tester, IndexingResourceMode.economy);
    await choose(tester, IndexingResourceMode.normal);
    await choose(tester, IndexingResourceMode.automatic);
    verify(() => indexingBloc.add(IndexingResourceModeChanged())).called(3);
    verifyNever(() => indexingBloc.add(any(that: isA<SetEconomyIndexing>())));
  });
}
