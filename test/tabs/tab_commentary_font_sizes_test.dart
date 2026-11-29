import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/tabs/models/commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_commentators_tab.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/models/tab_commentary_font_sizes.dart';
import 'package:otzaria/tabs/models/text_tab.dart';

import '../test_helpers/memory_cache_provider.dart';

OpenedTab _newTab(String kind) {
  TextBookTab text() => TextBookTab(
    book: TextBook(id: 7, title: 'אותו ספר', categoryId: 2),
    index: 0,
  );
  PdfBookTab pdf() => PdfBookTab(
    book: PdfBook(title: 'אותה סריקה', path: '/same.pdf'),
    pageNumber: 1,
  );
  return switch (kind) {
    'text' => text(),
    'pdf' => pdf(),
    'text commentaries' => CommentatorsTab(
      sourceTab: text(),
      disposeSourceTabOnDispose: true,
    ),
    'pdf commentaries' => PdfCommentatorsTab(
      sourceTab: pdf(),
      disposeSourceTabOnDispose: true,
    ),
    _ => throw ArgumentError.value(kind),
  };
}

T _own<T extends OpenedTab>(T tab) {
  addTearDown(tab.dispose);
  return tab;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  test('regular and page-shape defaults remain separate', () {
    final sizes = TabCommentaryFontSizes();
    addTearDown(sizes.dispose);

    expect(sizes.regularSize(22), 22);
    expect(sizes.pageShapeSize(16), 16);
    sizes.setRegular(30, inheritedSize: 22);
    expect(sizes.regularSize(24), 30);
    expect(sizes.pageShapeSize(16), 16);
    sizes.setPageShape(18, inheritedSize: 16);
    expect(sizes.regularSize(24), 30);
    expect(sizes.pageShapeSize(20), 18);
  });

  test('selecting the default restores inheritance for that size only', () {
    final sizes = TabCommentaryFontSizes();
    addTearDown(sizes.dispose);
    sizes.setRegular(30, inheritedSize: 22);
    sizes.setPageShape(18, inheritedSize: 16);

    sizes.setRegular(22, inheritedSize: 22);
    expect(sizes.regular, isNull);
    expect(sizes.regularSize(24), 24);
    expect(sizes.pageShapeSize(20), 18);

    sizes.setPageShape(16, inheritedSize: 16);
    expect(sizes.toJson(), isNull);
    expect(sizes.pageShapeSize(20), 20);
  });

  test('a malformed saved size cannot replace a valid default', () {
    final sizes = TabCommentaryFontSizes();
    addTearDown(sizes.dispose);
    for (final invalid in [null, '30', -1, 0, 9, 41, double.infinity]) {
      sizes.restore({'regular': invalid, 'pageShape': invalid});
      expect(sizes.regularSize(22), 22);
      expect(sizes.pageShapeSize(16), 16);
    }
    sizes.restore({'regular': 30, 'pageShape': 18.0});
    expect(sizes.toJson(), {'regular': 30.0, 'pageShape': 18.0});
    sizes.restore('legacy or invalid data');
    expect(sizes.toJson(), isNull);
  });

  for (final kind in [
    'text',
    'pdf',
    'text commentaries',
    'pdf commentaries',
  ]) {
    test('$kind: two tabs of the same book have independent sizes', () {
      final first = _own(_newTab(kind));
      final second = _own(_newTab(kind));
      var firstChanges = 0;
      var secondChanges = 0;
      first.commentaryFontSizes.addListener(() => firstChanges++);
      second.commentaryFontSizes.addListener(() => secondChanges++);

      first.commentaryFontSizes.setRegular(30, inheritedSize: 22);
      expect(first.commentaryFontSizes.regularSize(22), 30);
      expect(second.commentaryFontSizes.regularSize(22), 22);
      expect(firstChanges, 1);
      expect(secondChanges, 0);
      second.commentaryFontSizes.setRegular(26, inheritedSize: 22);
      expect(first.commentaryFontSizes.regularSize(22), 30);
      expect(second.commentaryFontSizes.regularSize(22), 26);
      expect(firstChanges, 1);
      expect(secondChanges, 1);
    });

    test('$kind: cloning copies values and keeps independent ownership', () {
      final original = _own(_newTab(kind));
      original.commentaryFontSizes.setRegular(30, inheritedSize: 22);
      original.commentaryFontSizes.setPageShape(18, inheritedSize: 16);
      final clone = _own(original.clone());

      expect(
        clone.commentaryFontSizes,
        isNot(same(original.commentaryFontSizes)),
      );
      expect(clone.commentaryFontSizes.toJson(), {
        'regular': 30.0,
        'pageShape': 18.0,
      });
      clone.commentaryFontSizes.setRegular(26, inheritedSize: 22);
      clone.commentaryFontSizes.setPageShape(20, inheritedSize: 16);
      expect(original.commentaryFontSizes.toJson(), {
        'regular': 30.0,
        'pageShape': 18.0,
      });
    });

    test('$kind: transfer and saved-tab restore retain their own values', () {
      final original = _own(_newTab(kind));
      original.commentaryFontSizes.setRegular(30, inheritedSize: 22);
      original.commentaryFontSizes.setPageShape(18, inheritedSize: 16);
      final saved = _own(OpenedTab.fromJson(original.toJson()));
      final transferred = _own(OpenedTab.fromJson(original.toTransferJson()));

      for (final restored in [saved, transferred]) {
        expect(
          restored.commentaryFontSizes,
          isNot(same(original.commentaryFontSizes)),
        );
        expect(restored.commentaryFontSizes.toJson(), {
          'regular': 30.0,
          'pageShape': 18.0,
        });
        restored.commentaryFontSizes.setRegular(26, inheritedSize: 22);
      }
      expect(original.commentaryFontSizes.regularSize(22), 30);
    });

    test('$kind: old saved tabs continue to inherit defaults', () {
      final original = _own(_newTab(kind));
      final json = original.toJson()..remove('commentaryFontSizes');
      final restored = _own(OpenedTab.fromJson(json));
      expect(restored.commentaryFontSizes.toJson(), isNull);
      expect(restored.commentaryFontSizes.regularSize(22), 22);
      expect(restored.commentaryFontSizes.pageShapeSize(16), 16);
    });
  }
}
