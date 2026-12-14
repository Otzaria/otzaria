import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:otzaria/tzurat_hadaf/models/talmud_daf_ref.dart';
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
    const page = TalmudDafRef('כרך ב', 'עמוד 12');
    original.reportFixedPage(page);
    original.lines.reportExternalLine(10);
    final saved = original.toJson();
    expect(saved['showPageShapeView'], isTrue);
    expect(saved['showFixedPageView'], isTrue);
    final restored = TextBookTab.fromJson(saved);
    addTearDown(restored.dispose);
    expect(_initial(restored).showFixedPageView, isTrue);
    expect(_initial(restored).showPageShapeView, isTrue);
    expect(restored.fixedPage, page);
    expect(restored.readingAnchor.line, 10);
    final clone = restored.clone() as TextBookTab;
    addTearDown(clone.dispose);
    expect(clone.fixedPage, page);
    expect(clone.readingAnchor.line, 10);
    restored.lines.scrollToLineOnNextAttach(20);
    expect(restored.fixedPage, isNull);
    expect(restored.toJson().containsKey('fixedPage'), isFalse);
    expect(restored.readingAnchor.line, 20);
    // העמוד האחרון נשמר בעוגן; צורת הדף משתמשת בו רק אם הוא מכיל את השורה.
    final reopened = TextBookTab.fromJson(restored.toJson());
    addTearDown(reopened.dispose);
    expect(TalmudDafRef.fromViewHint(reopened.readingAnchor.viewHint), page);
    expect(reopened.readingAnchor.line, 20);
    final malformed = TextBookTab.fromJson({
      ...saved,
      'fixedPage': {'tract': 2, 'stem': 'עמוד 12'},
    });
    addTearDown(malformed.dispose);
    expect(malformed.fixedPage, isNull);
    expect(malformed.readingAnchor.line, 10);
    final legacy = TextBookTab.fromJson({...saved, 'showFixedPageView': false});
    addTearDown(legacy.dispose);
    expect(_initial(legacy).showPageShapeView, isTrue);
    expect(legacy.fixedPage, isNull);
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

  test(
    'a book opened without its category keeps its fixed-page choice',
    () async {
      await FixedPagePreferences.save(_book(), true);
      final tab = TextBookTab(
        book: TextBook(
          title: 'ברכות',
          categoryPath: 'תלמוד בבלי/סדר זרעים',
          source: BookSource.official,
        ),
        index: 4,
      );
      addTearDown(tab.dispose);
      expect(_initial(tab).showFixedPageView, isTrue);
    },
  );
}
