import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';

import '../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async => Settings.init(cacheProvider: MemoryCacheProvider()));

  test('absent or unsupported values retain the existing order', () async {
    expect(
      SettingsRepository().readSettings()['bookSortOrder'],
      BookSortOrder.catalog,
    );
    await Settings.setValue(SettingsRepository.keyBookSortOrder, 'future-mode');
    expect(
      SettingsRepository().readSettings()['bookSortOrder'],
      BookSortOrder.catalog,
    );
  });

  test(
    'every explicit order survives a new repository and is backed up',
    () async {
      for (final order in BookSortOrder.values) {
        await SettingsRepository().updateBookSortOrder(order);
        expect(SettingsRepository().readSettings()['bookSortOrder'], order);
      }
      expect(
        SettingsRepository.allKeys,
        contains(SettingsRepository.keyBookSortOrder),
      );
    },
  );

  test('the bloc persists chronology and can restore catalog order', () async {
    final bloc = SettingsBloc(repository: SettingsRepository());
    addTearDown(bloc.close);
    for (final order in [BookSortOrder.chronological, BookSortOrder.catalog]) {
      final changed = bloc.stream.firstWhere(
        (state) => state.bookSortOrder == order,
      );
      bloc.add(UpdateBookSortOrder(order));
      await changed;
      expect(SettingsRepository().readSettings()['bookSortOrder'], order);
    }
  });
}
