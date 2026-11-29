import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/text_book/utils/per_book_display_settings.dart';
import 'package:otzaria/text_display/text_display_exports.dart';

import '../../helpers/memory_settings_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUp(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
    root = await Directory.systemTemp.createTemp('commentary-opening');
    AppPaths.debugOverrideDataRootPath(root.path);
  });

  tearDown(() async {
    await PerBookSettings.settle();
    AppPaths.debugOverrideDataRootPath(null);
    await root.delete(recursive: true);
  });

  for (final override in [true, false]) {
    test('טקסט ו-PDF שומרים override=$override ב-JSON וב-copyWith', () {
      final json = {'defaultCommentaryOpen': override};
      expect(
        TextBookPerBookSettings.fromJson(json).copyWith(fontSize: 24).toJson(),
        containsPair('defaultCommentaryOpen', override),
      );
      expect(
        PdfBookPerBookSettings.fromJson(json).copyWith(zoom: 1.5).toJson(),
        containsPair('defaultCommentaryOpen', override),
      );
    });
  }

  test('קבצים ישנים וירושה אינם מקבעים את ברירת המחדל', () {
    expect(TextBookPerBookSettings.fromJson({}).defaultCommentaryOpen, isNull);
    expect(PdfBookPerBookSettings.fromJson({}).defaultCommentaryOpen, isNull);
    expect(
      TextBookPerBookSettings(defaultCommentaryOpen: false)
          .copyWith(clearDefaultCommentaryOpen: true)
          .toJson(),
      isEmpty,
    );
    expect(
      PdfBookPerBookSettings(defaultCommentaryOpen: true)
          .copyWith(clearDefaultCommentaryOpen: true)
          .toJson(),
      isEmpty,
    );
  });

  for (final book in [
    TextBook(title: 'ספר', categoryId: 1),
    PdfBook(title: 'ספר', path: '/library/book.pdf'),
  ]) {
    test('${book.runtimeType}: ירושה מסירה רק את השדה ושומרת בחירות', () async {
      final key = PerBookSettings.bookKey(book);
      final original = {
        'activeCommentators': ['רש״י'],
        'commentatorsTabSelection': <String>[],
        'fontSize': 27.0,
        'zoom': 1.7,
        'layoutMode': PdfLayoutMode.bookView.name,
      };
      await PerBookSettings.saveSettings(key, original);
      await PerBookSettings.setDefaultCommentaryOpen(book, false);
      expect(await PerBookSettings.loadDefaultCommentaryOpen(book), isFalse);
      await PerBookSettings.setDefaultCommentaryOpen(book, null);
      expect(await PerBookSettings.loadDefaultCommentaryOpen(book), isNull);
      expect(await PerBookSettings.loadSettings(key), original);
    });
  }

  test('ההעדפה נפרדת לפי מקור, קטגוריה, נוסח ונתיב PDF', () async {
    final books = <Book>[
      TextBook(title: 'ספר', categoryId: 1),
      TextBook(title: 'ספר', categoryId: 2),
      TextBook(title: 'ספר', categoryId: 1, source: BookSource.user),
      TextBook(title: 'ספר', categoryId: 1, source: BookSource.attached('one')),
      TextBook(title: 'ספר', categoryId: 1, versionTitle: 'נוסח אחר'),
      PdfBook(title: 'ספר', path: '/a/book.pdf'),
      PdfBook(title: 'ספר', path: '/b/book.pdf'),
    ];
    await PerBookSettings.setDefaultCommentaryOpen(books.first, true);
    for (final book in books.skip(1)) {
      expect(await PerBookSettings.loadDefaultCommentaryOpen(book), isNull);
      await PerBookSettings.setDefaultCommentaryOpen(book, false);
    }
    expect(
      await PerBookSettings.loadDefaultCommentaryOpen(books.first),
      isTrue,
    );
    for (final book in books.skip(1)) {
      expect(await PerBookSettings.loadDefaultCommentaryOpen(book), isFalse);
    }
  });

  test('ניקוי מול ברירת המחדל אינו מוחק בחירה מפורשת', () async {
    final book = TextBook(title: 'ספר');
    await PerBookSettings.setDefaultCommentaryOpen(book, false);
    await PerBookSettings.cleanupRedundantSettings(
      defaultFontSize: 20,
      defaultRemoveNikud: false,
      defaultShowSplitView: true,
    );
    expect(await PerBookSettings.loadDefaultCommentaryOpen(book), isFalse);
    await Settings.setValue<bool>('key-default-commentary-open', true);
    expect(await PerBookSettings.loadDefaultCommentaryOpen(book), isFalse);
  });

  test('שמירות מקבילות של טקסט משמרות גופן, בחירה ופתיחה', () async {
    final book = TextBook(title: 'ספר');
    await Future.wait([
      PerBookSettings.setDefaultCommentaryOpen(book, false),
      TextBookPerBookSettings.mutate(
        book,
        (existing) => (existing ?? TextBookPerBookSettings()).copyWith(
          fontSize: 26,
          activeCommentators: ['רש״י'],
        ),
      ),
    ]);
    final saved = await TextBookPerBookSettings.load(book);
    expect(saved?.defaultCommentaryOpen, isFalse);
    expect(saved?.fontSize, 26);
    expect(saved?.activeCommentators, ['רש״י']);
    await TextBookPerBookSettings.clearActiveCommentators(book);
    expect(
      (await TextBookPerBookSettings.load(book))?.defaultCommentaryOpen,
      isFalse,
    );
  });

  test('שמירת שכבת תצוגת טקסט שומרת את ברירת המחדל לחלונית', () async {
    final book = TextBook(title: 'ספר');
    await Settings.setValue<bool>(
      SettingsRepository.keyEnablePerBookSettings,
      true,
    );
    await PerBookSettings.setDefaultCommentaryOpen(book, false);
    await persistPerBookDisplayPatch(
      book: book,
      isTanach: false,
      policy: SettingsRepository().loadTextDisplayPolicy(),
      slot: const TextDisplaySlot(
        target: TextTarget.body,
        view: TextView.regular,
        channel: TextChannel.display,
      ),
      patch: const TextDisplayPatch(nikud: MarkVisibility.hide),
    );
    expect(await PerBookSettings.loadDefaultCommentaryOpen(book), isFalse);
  });

  test('PDF שומר פתיחה אחרי זום, פריסה וניקוי שתי בחירות המפרשים', () async {
    final book = PdfBook(title: 'ספר', path: '/book.pdf');
    await Future.wait([
      PerBookSettings.setDefaultCommentaryOpen(book, true),
      PdfBookPerBookSettings(
        zoom: 1.8,
        layoutMode: PdfLayoutMode.bookView,
        activeCommentators: ['רש״י'],
        commentatorsTabSelection: ['תוספות'],
      ).save(book),
    ]);
    await PdfBookPerBookSettings.clearActiveCommentators(book);
    await PdfBookPerBookSettings.clearCommentatorsTabSelection(book, [
      'תוספות',
    ]);
    final saved = await PdfBookPerBookSettings.load(book);
    expect(saved?.defaultCommentaryOpen, isTrue);
    expect(saved?.zoom, 1.8);
    expect(saved?.layoutMode, PdfLayoutMode.bookView);
    expect(saved?.activeCommentators, isNull);
    expect(saved?.commentatorsTabSelection, isNull);
  });

  test('איפוס הגדרות הספר מחזיר לירושה', () async {
    final book = TextBook(title: 'ספר');
    await PerBookSettings.setDefaultCommentaryOpen(book, true);
    await TextBookPerBookSettings.delete(book);
    expect(await PerBookSettings.loadDefaultCommentaryOpen(book), isNull);
  });
}
