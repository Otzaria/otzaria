import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/cache_database_holder.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/tabs/models/resolving_tab.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:otzaria/utils/file/page_converter.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';
import 'package:path/path.dart' as p;

import '../helpers/memory_settings_cache.dart';

class _TractateWithToc extends TextBook {
  _TractateWithToc(Category category)
    : super(title: 'ברכות', category: category, categoryId: 1, fileType: 'txt');

  @override
  Future<List<TocEntry>> get tableOfContents async => [
    TocEntry(text: 'דף ב.', index: 10),
    TocEntry(text: 'דף ב:', index: 20),
    TocEntry(text: 'דף ג.', index: 30),
  ];
}

Link _link({String title = 'בראשית', int index = 43, BookSource? source}) =>
    Link(
      heRef: 'מיקום הקישור',
      index1: 1,
      path2: title,
      index2: index,
      connectionType: 'מקור',
      targetCategoryId: 1,
      targetFileType: 'txt',
      targetSource: source ?? BookSource.official,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    temporary = await Directory.systemTemp.createTemp('link_selection_');
    final oldRoot = AppPaths.cachedDataRootPath;
    AppPaths.debugOverrideDataRootPath(temporary.path);
    await Settings.setValue(
      SettingsRepository.keyDatabasesPath,
      p.join(temporary.path, 'databases'),
    );
    DataRepository.instance.library = Future.value(Library(categories: []));
    addTearDown(() async => temporary.delete(recursive: true));
    addTearDown(() => AppPaths.debugOverrideDataRootPath(oldRoot));
    addTearDown(() => CacheDatabaseHolder.instance.close());
    addTearDown(() => DataRepository.instance.invalidateLibraryCache());
    addTearDown(() => pdfAnchorsReaderForTesting = null);
  });

  for (final pageShape in [false, true]) {
    for (final linkIndex in [1, 43]) {
      test('יעד שורה $linkIndex ממתין לבחירה, צורת הדף=$pageShape', () async {
        await PageShapeSettingsManager.saveViewModePreference(
          'בראשית',
          pageShape,
        );
        final tab =
            await buildLinkTargetTab(_link(index: linkIndex)) as TextBookTab;
        addTearDown(tab.dispose);

        expect(tab.index, linkIndex - 1);
        expect(tab.linkSelectedLine, linkIndex - 1);
        expect(tab.toJson()['showPageShapeView'], pageShape);
        expect(tab.toJson().containsKey('linkSelectedLine'), isFalse);
      });
    }
  }

  test('כרטיסיות נפרדות שומרות בחירת יעד עצמאית עד להצגתן', () async {
    final first = await buildLinkTargetTab(_link()) as TextBookTab;
    final background = await buildLinkTargetTab(_link(index: 8)) as TextBookTab;
    addTearDown(first.dispose);
    addTearDown(background.dispose);

    first.updateLinkSelection(2);

    expect(first.linkSelectedLine, 2);
    expect(background.linkSelectedLine, 7);
    expect(background.index, 7);
  });

  test(
    'קישור למסד מצורף שומר את המקור ואת בחירת השורה גם בהעדפת PDF',
    () async {
      await Settings.setValue(
        SettingsRepository.keyTalmudBavliOpenFormat,
        'pdf',
      );
      final source = BookSource.attached('personal-library');
      final tab =
          await buildLinkTargetTab(_link(source: source)) as TextBookTab;
      addTearDown(tab.dispose);

      expect(tab.book.source, source);
      expect(tab.linkSelectedLine, 42);
    },
  );

  for (final hasMapping in [false, true]) {
    test(
      'יעד בבלי: בחירה בטקסט החלופי ומיפוי PDF נשמרים, מיפוי=$hasMapping',
      () async {
        final category = Category(
          title: 'תלמוד בבלי',
          description: '',
          shortDescription: '',
          order: 0,
          subCategories: [],
          books: [],
          parent: null,
        );
        final text = _TractateWithToc(category);
        final pdf = PdfBook(
          title: text.title,
          path: p.join(temporary.path, 'berakhot.pdf'),
          category: category,
        );
        category.books.addAll([text, pdf]);
        DataRepository.instance.library = Future.value(
          Library(categories: [category]),
        );
        await Settings.setValue(
          SettingsRepository.keyTalmudBavliOpenFormat,
          'pdf',
        );
        pdfAnchorsReaderForTesting = (_) async => hasMapping
            ? [
                (page: 1, ref: 'דף ב.'),
                (page: 2, ref: 'דף ב'),
                (page: 3, ref: 'דף ג.'),
              ]
            : [];

        final loading = await buildLinkTargetTab(
          _link(title: text.title, index: 21),
        ) as ResolvingTab;
        addTearDown(loading.dispose);
        expect((loading.fallbackTab as TextBookTab).linkSelectedLine, 20);

        final resolved = await loading.ensureResolved();
        addTearDown(resolved.dispose);
        expect(resolved.dedupeKey, loading.dedupeKey);
        if (hasMapping) {
          expect(resolved, isA<PdfBookTab>());
          expect((resolved as PdfBookTab).pageNumber, 2);
          expect(resolved.requiresStableLayout, isTrue);
        } else {
          expect(resolved, isA<TextBookTab>());
          expect((resolved as TextBookTab).index, 20);
          expect(resolved.linkSelectedLine, 20);
          expect(identical(resolved, loading.fallbackTab), isFalse);
        }
      },
    );
  }
}
