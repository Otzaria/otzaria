import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:otzaria/tzurat_hadaf/repository/fixed_page_preferences.dart';
import 'package:otzaria/tzurat_hadaf/repository/talmud_daf_availability.dart';

import '../../helpers/memory_settings_cache.dart';

TextBook _book({BookSource source = BookSource.official}) => TextBook(
  title: 'ברכות',
  categoryPath: 'תלמוד בבלי/סדר זרעים',
  categoryId: 12,
  source: source,
);

TextBookInitial _initial(TextBookTab tab) => tab.bloc.state as TextBookInitial;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  setUp(() async => Settings.init(cacheProvider: MemorySettingsCache()));

  test(
    'legacy preference remains columns and prevents automatic migration',
    () async {
      await PageShapeSettingsManager.saveViewModePreference('ברכות', true);
      final tab = TextBookTab(book: _book(), index: 4);
      addTearDown(tab.dispose);
      expect(_initial(tab).showPageShapeView, isTrue);
      expect(_initial(tab).showFixedPageView, isFalse);
      expect(_initial(tab).resolveFixedPageDefault, isFalse);
    },
  );

  test(
    'only a new book without preferences requests the installed-data default',
    () async {
      final fresh = TextBookTab(book: _book(), index: 4);
      addTearDown(fresh.dispose);
      expect(_initial(fresh).resolveFixedPageDefault, isTrue);
      await FixedPagePreferences.save(_book(), false);
      final explicitText = TextBookTab(book: _book(), index: 4);
      addTearDown(explicitText.dispose);
      expect(_initial(explicitText).showFixedPageView, isFalse);
      expect(_initial(explicitText).resolveFixedPageDefault, isFalse);
    },
  );

  test(
    'legacy JSON stays columns even when the new preference is enabled',
    () async {
      await FixedPagePreferences.save(_book(), true);
      final tab = TextBookTab.fromJson({
        'book': _book().toJson(),
        'initalIndex': 4,
        'showPageShapeView': true,
        'commentators': <String>[],
      });
      addTearDown(tab.dispose);
      expect(_initial(tab).showPageShapeView, isTrue);
      expect(_initial(tab).showFixedPageView, isFalse);
      expect(_initial(tab).resolveFixedPageDefault, isFalse);
    },
  );

  test('fixed mode round-trips separately and retains its legacy fallback', () {
    final original = TextBookTab(
      book: _book(),
      index: 4,
      showPageShapeView: true,
      showFixedPageView: true,
    );
    addTearDown(original.dispose);
    final saved = original.toJson();
    expect(saved['showPageShapeView'], isTrue);
    expect(saved['showFixedPageView'], isTrue);
    final restored = TextBookTab.fromJson(saved);
    addTearDown(restored.dispose);
    expect(_initial(restored).showFixedPageView, isTrue);
    expect(_initial(restored).showPageShapeView, isFalse);
    final legacy = TextBookTab.fromJson({...saved, 'showFixedPageView': false});
    addTearDown(legacy.dispose);
    expect(_initial(legacy).showPageShapeView, isTrue);
  });

  test(
    'personal and attached books cannot inherit the official fixed reader',
    () async {
      await FixedPagePreferences.save(_book(), true);
      for (final source in [
        BookSource.user,
        BookSource.attached('my-library'),
      ]) {
        final book = _book(source: source);
        expect(FixedPagePreferences.get(book), isNull);
        expect(TalmudDafAvailability.supports(book), isFalse);
        final tab = TextBookTab(book: book, index: 0, showFixedPageView: true);
        addTearDown(tab.dispose);
        expect(_initial(tab).showFixedPageView, isFalse);
      }
    },
  );
}
