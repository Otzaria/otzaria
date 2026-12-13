import 'dart:io';

import 'package:otzaria/book_common/utils/commentators_menu.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/data_providers/user_books_database_holder.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/text_book/utils/commentators_context_menu.dart';
import 'package:otzaria/user_content_import/models/user_import_models.dart';
import 'package:otzaria/user_content_import/repository/user_content_repository.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:path/path.dart' as path;

import '../../test_helpers/memory_cache_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  const groups = [
    CommentatorGroup(title: 'ראשונים', commentators: ['רש"י', 'רמב"ן']),
    CommentatorGroup(title: 'אחרונים', commentators: ['מלבי"ם']),
  ];
  const available = ['רש"י', 'רמב"ן', 'מלבי"ם'];

  List<String> labelsOf(List<AppContextMenuEntry> entries) => [
    for (final entry in entries)
      if (!entry.isDivider) entry.label!,
  ];

  AppContextMenuEntry entryNamed(
    List<AppContextMenuEntry> entries,
    String label,
  ) => entries.firstWhere((e) => !e.isDivider && e.label == label);

  List<AppContextMenuEntry> build({
    List<String> active = const [],
    List<String> availableCommentators = available,
    bool linksLoading = false,
    void Function(List<String> commentators, {required bool isAdding})?
    onChange,
    void Function()? onOpenPane,
    void Function()? onSelectMultiple,
  }) => buildCommentatorsContextMenuChildren(
    getActiveCommentators: () => active,
    availableCommentators: availableCommentators,
    commentatorGroups: groups,
    onCommentatorsChanged: onChange ?? (_, {required isAdding}) {},
    onOpenPane: onOpenPane,
    onSelectMultiple: onSelectMultiple,
    linksLoading: linksLoading,
  );

  group('הצצה בריחוף על מפרש (#2965)', () {
    Link previewLink(int index2) => Link(
      heRef: 'א',
      index1: 1,
      path2: 'רש"י.txt',
      index2: index2,
      connectionType: 'commentary',
    );

    List<AppContextMenuEntry> buildWithPreview(
      Map<String, List<Link>> previews, {
      List<String> active = const [],
      void Function(List<String>, {required bool isAdding})? onChange,
    }) => buildCommentatorsContextMenuChildren(
      getActiveCommentators: () => active,
      availableCommentators: available,
      commentatorGroups: groups,
      onCommentatorsChanged: onChange ?? (_, {required isAdding}) {},
      previewLinksByCommentator: previews,
    );

    test('רק מפרש עם קטעים מקבל חלונית ריחוף', () {
      final entries = buildWithPreview({
        'רש"י': [previewLink(1)],
      });

      expect(entryNamed(entries, 'רש"י').hoverPreviewBuilder, isNotNull);
      expect(entryNamed(entries, 'רמב"ן').hoverPreviewBuilder, isNull);
    });

    test('בלי קטעים התפריט זהה לקודם', () {
      final entries = buildWithPreview(const {});

      expect(
        entries.every((entry) => entry.hoverPreviewBuilder == null),
        isTrue,
      );
    });

    test('לחיצה ממשיכה להוסיף את המפרש לבחירה הנוכחית', () {
      var active = ['מלבי"ם'];
      final entries = buildWithPreview(
        {
          'רש"י': [previewLink(1)],
        },
        onChange: (updated, {required isAdding}) => active = updated,
        active: active,
      );

      entryNamed(entries, 'רש"י').onTap!();

      expect(active, unorderedEquals(['מלבי"ם', 'רש"י']));
    });
  });

  group('בחירה בלעדית (#6183)', () {
    test('מחליפה את הבחירה ושולחת אותו מפרש לפתיחה ולגלילה', () {
      var active = ['משנה ברורה', 'ביאור הלכה', 'טורי זהב'];
      final picked = <String>[];
      final entries = buildCommentatorsContextMenuChildren(
        getActiveCommentators: () => active,
        availableCommentators: const ['משנה ברורה', 'ביאור הלכה'],
        commentatorGroups: const [],
        onCommentatorsChanged: (updated, {required isAdding}) {
          expect(isAdding, isTrue);
          active = updated;
        },
        onCommentatorPicked: picked.add,
      );
      final only = entryNamed(entries, 'הצג רק מפרש אחד (נשמר לספר)');
      expect(only.children!.map((e) => e.label), ['משנה ברורה', 'ביאור הלכה']);
      // בחירה שהתעדכנה אחרי פתיחת התפריט אינה נשארת במסלול הבלעדי.
      active.add('מפרש שנטען מאוחר');
      only.children!.first.onTap!();
      expect(active, ['משנה ברורה']);
      expect(picked, ['משנה ברורה']);
      entryNamed(entries, 'ביאור הלכה').onTap!();
      expect(active, ['משנה ברורה', 'ביאור הלכה']);
    });

    test('סימון בלעדי רק לבחירה יחידה וללא שמות כפולים', () {
      final entries = build(
        active: const ['רש"י'],
        availableCommentators: const ['רש"י', 'רש"י', 'רמב"ן'],
      );
      final choices = entryNamed(
        entries,
        'הצג רק מפרש אחד (נשמר לספר)',
      ).children!;
      expect(choices.map((e) => e.label), ['רש"י', 'רמב"ן']);
      expect(choices.map((e) => e.isSelected), [true, false]);
      final multiple = build(active: const ['רש"י', 'רמב"ן']);
      expect(
        entryNamed(
          multiple,
          'הצג רק מפרש אחד (נשמר לספר)',
        ).children!.every((e) => !e.isSelected),
        isTrue,
      );
    });

    test('orders exclusive choices like the grouped context menu', () {
      final entries = buildCommentatorsContextMenuChildren(
        getActiveCommentators: () => const [],
        availableCommentators: const ['Ungrouped', 'Later', 'Earlier', 'Later'],
        commentatorGroups: const [
          CommentatorGroup(
            title: 'Era',
            commentators: ['Later', 'Earlier', 'Unavailable'],
            deathYears: {'Earlier': 1000, 'Later': 1200, 'Unavailable': 900},
          ),
        ],
        onCommentatorsChanged: (_, {required isAdding}) {},
        sortOrder: BookSortOrder.chronological,
      );

      final only = entryNamed(entries, 'הצג רק מפרש אחד (נשמר לספר)');
      expect(labelsOf(only.children!), ['Earlier', 'Later', 'Ungrouped']);
    });

    test('טעינה אינה מציעה רשימה ישנה או בחירה ריקה', () {
      final entries = build(
        availableCommentators: const [],
        linksLoading: true,
      );
      expect(labelsOf(entries), ['טוען מפרשים…']);
      expect(entries.single.enabled, isFalse);
    });
  });

  group('buildCommentatorsContextMenuChildren', () {
    test('uses the given label for showing all commentators', () {
      final entries = buildCommentatorsContextMenuChildren(
        getActiveCommentators: () => const [],
        availableCommentators: available,
        commentatorGroups: groups,
        onCommentatorsChanged: (_, {required isAdding}) {},
        showAllLabel: 'הצג את כל המפרשים',
      );
      expect(labelsOf(entries).first, 'הצג את כל המפרשים');
    });

    test('can keep the pane entries when there are no commentators', () {
      List<AppContextMenuEntry> withoutCommentators({required bool keep}) =>
          buildCommentatorsContextMenuChildren(
            getActiveCommentators: () => const [],
            availableCommentators: const [],
            commentatorGroups: groups,
            onCommentatorsChanged: (_, {required isAdding}) {},
            onOpenPane: () {},
            onSelectMultiple: () {},
            keepPaneEntriesWithoutCommentators: keep,
          );
      expect(withoutCommentators(keep: false), isEmpty);
      expect(labelsOf(withoutCommentators(keep: true)), [
        'פתח את חלונית המפרשים',
        'בחר מפרשים מרובים',
      ]);
    });

    test('lists commentators outside every group at the end', () {
      final entries = buildCommentatorsContextMenuChildren(
        getActiveCommentators: () => const [],
        availableCommentators: const ['רש"י', 'פירוש חדש'],
        commentatorGroups: groups,
        onCommentatorsChanged: (_, {required isAdding}) {},
      );
      expect(labelsOf(entries).last, 'פירוש חדש');
      expect(entries[entries.length - 2].isDivider, isTrue);
    });

    test('lists all commentators while the groups are not loaded', () {
      final entries = buildCommentatorsContextMenuChildren(
        getActiveCommentators: () => const [],
        availableCommentators: available,
        commentatorGroups: const [],
        onCommentatorsChanged: (_, {required isAdding}) {},
      );
      expect(labelsOf(entries), [
        'הצג את כל המפרשים על פסקה זו',
        'הצג רק מפרש אחד (נשמר לספר)',
        ...available,
      ]);
    });

    test('מציג את כל הקבוצות והמפרשים בסדר הדורות', () {
      expect(labelsOf(build()), [
        'הצג את כל המפרשים על פסקה זו',
        'הצג רק מפרש אחד (נשמר לספר)',
        'הצג את כל ראשונים',
        'רש"י',
        'רמב"ן',
        'הצג את כל אחרונים',
        'מלבי"ם',
      ]);
    });

    test('פריטי פתיחת החלונית מוצגים רק כשסופקו callbacks', () {
      expect(
        labelsOf(build()).contains('פתח את חלונית המפרשים'),
        isFalse,
      );

      final labels = labelsOf(
        build(onOpenPane: () {}, onSelectMultiple: () {}),
      );
      expect(labels.first, 'פתח את חלונית המפרשים');
      expect(labels[1], 'בחר מפרשים מרובים');
    });

    test('סימון בחירה משקף את המפרשים הפעילים', () {
      final entries = build(active: const ['רש"י']);
      expect(entryNamed(entries, 'רש"י').isSelected, isTrue);
      expect(entryNamed(entries, 'רמב"ן').isSelected, isFalse);
      expect(entryNamed(entries, 'הצג את כל ראשונים').isSelected, isFalse);
      expect(
        entryNamed(entries, 'הצג את כל המפרשים על פסקה זו').isSelected,
        isFalse,
      );
    });

    test('כשכל המפרשים פעילים — "הצג את כל המפרשים" מסומן ומכבה את הבחירה', () {
      List<String>? updated;
      bool? adding;
      final entries = build(
        active: available,
        onChange: (commentators, {required isAdding}) {
          updated = commentators;
          adding = isAdding;
        },
      );

      final showAll = entryNamed(entries, 'הצג את כל המפרשים על פסקה זו');
      expect(showAll.isSelected, isTrue);
      showAll.onTap!();
      expect(updated, isEmpty);
      expect(adding, isFalse);
    });

    test('"הצג את כל המפרשים" מוסיף את מפרשי הפסקה ושומר את השאר', () {
      List<String>? updated;
      bool? adding;
      final entries = build(
        active: const ['אבן עזרא', 'רש"י'],
        onChange: (commentators, {required isAdding}) {
          updated = commentators;
          adding = isAdding;
        },
      );

      entryNamed(entries, 'הצג את כל המפרשים על פסקה זו').onTap!();
      expect(updated, ['אבן עזרא', 'רש"י', 'רמב"ן', 'מלבי"ם']);
      expect(adding, isTrue);
    });

    test('ביטול "הצג את כל המפרשים" מסיר רק את מפרשי הפסקה', () {
      List<String>? updated;
      bool? adding;
      final entries = build(
        active: const ['אבן עזרא', ...available],
        onChange: (commentators, {required isAdding}) {
          updated = commentators;
          adding = isAdding;
        },
      );

      entryNamed(entries, 'הצג את כל המפרשים על פסקה זו').onTap!();
      expect(updated, ['אבן עזרא']);
      expect(adding, isFalse);
    });

    test('לחיצה על מפרש כבוי מוסיפה אותו ומסמנת הוספה', () {
      List<String>? updated;
      bool? adding;
      final entries = build(
        active: const ['רש"י'],
        onChange: (commentators, {required isAdding}) {
          updated = commentators;
          adding = isAdding;
        },
      );

      entryNamed(entries, 'רמב"ן').onTap!();
      expect(updated, ['רש"י', 'רמב"ן']);
      expect(adding, isTrue);
    });

    test(
      'לחיצה על מפרש פעיל אינה מסירה אותו ומסומנת כהוספה (פתיחת חלונית)',
      () {
        List<String>? updated;
        bool? adding;
        final entries = build(
          active: const ['רש"י', 'רמב"ן'],
          onChange: (commentators, {required isAdding}) {
            updated = commentators;
            adding = isAdding;
          },
        );

        entryNamed(entries, 'רש"י').onTap!();
        expect(updated, ['רש"י', 'רמב"ן']);
        expect(adding, isTrue);
      },
    );

    test('מפרשים, קבוצות ו"הצג הכול" משאירים את התפריט פתוח', () {
      final entries = build();

      for (final label in [
        'רש"י',
        'הצג את כל ראשונים',
        'הצג את כל המפרשים על פסקה זו',
      ]) {
        expect(entryNamed(entries, label).keepOpen, isTrue, reason: label);
      }
      expect(
        entryNamed(entries, 'הצג רק מפרש אחד (נשמר לספר)').keepOpen,
        isFalse,
      );
    });

    test('בחירה ברצף: הלחיצה הבאה נשענת על הבחירה שנרשמה בלחיצה הקודמת', () {
      final selection = CommentatorsMenuSelection(() => const <String>[]);
      final changes = <List<String>>[];
      List<AppContextMenuEntry> rebuild() =>
          buildCommentatorsContextMenuChildren(
            getActiveCommentators: () => selection.current,
            availableCommentators: available,
            commentatorGroups: groups,
            onCommentatorsChanged: (commentators, {required isAdding}) {
              selection.record(commentators);
              changes.add(commentators);
            },
          );

      entryNamed(rebuild(), 'רש"י').onTap!();
      entryNamed(rebuild(), 'מלבי"ם').onTap!();

      expect(changes, [
        ['רש"י'],
        ['רש"י', 'מלבי"ם'],
      ]);
      expect(entryNamed(rebuild(), 'רש"י').isSelected, isTrue);
      expect(entryNamed(rebuild(), 'מלבי"ם').isSelected, isTrue);
      expect(entryNamed(rebuild(), 'רמב"ן').isSelected, isFalse);
    });

    test('מפרש בודד שנבחר מדווח לגלילה; קבוצה ו"הצג הכול" — לא (#4798)', () {
      final picked = <String>[];
      final entries = buildCommentatorsContextMenuChildren(
        getActiveCommentators: () => const ['רש"י'],
        availableCommentators: available,
        commentatorGroups: groups,
        onCommentatorsChanged: (_, {required isAdding}) {},
        onCommentatorPicked: picked.add,
      );

      entryNamed(entries, 'רמב"ן').onTap!();
      entryNamed(entries, 'רש"י').onTap!();
      entryNamed(entries, 'הצג את כל ראשונים').onTap!();
      entryNamed(entries, 'הצג את כל המפרשים על פסקה זו').onTap!();
      expect(picked, ['רמב"ן', 'רש"י']);
    });

    test('לחיצה על קבוצה פעילה מסירה את כל מפרשיה בלבד', () {
      List<String>? updated;
      bool? adding;
      final entries = build(
        active: const ['רש"י', 'רמב"ן', 'מלבי"ם'],
        onChange: (commentators, {required isAdding}) {
          updated = commentators;
          adding = isAdding;
        },
      );

      entryNamed(entries, 'הצג את כל ראשונים').onTap!();
      expect(updated, ['מלבי"ם']);
      expect(adding, isFalse);
    });

    test('קבוצה ריקה אינה יוצרת כותרת קבוצה', () {
      final entries = buildCommentatorsContextMenuChildren(
        getActiveCommentators: () => const [],
        availableCommentators: const ['רש"י'],
        commentatorGroups: const [
          CommentatorGroup(title: 'אחרונים', commentators: ['מלבי"ם']),
        ],
        onCommentatorsChanged: (_, {required isAdding}) {},
      );
      expect(labelsOf(entries), [
        'הצג את כל המפרשים על פסקה זו',
        'הצג רק מפרש אחד (נשמר לספר)',
        'רש"י',
      ]);
      expect(entries.where((e) => e.isDivider), hasLength(1));
    });

    test('הקבוצות מסוננות למפרשי הפסקה בלבד, וקבוצה שהתרוקנה נעלמת', () {
      final entries = build(availableCommentators: const ['רמב"ן']);
      expect(labelsOf(entries), [
        'הצג את כל המפרשים על פסקה זו',
        'הצג רק מפרש אחד (נשמר לספר)',
        'הצג את כל ראשונים',
        'רמב"ן',
      ]);
    });

    test('"הצג את כל [קבוצה]" מוסיף ומסיר רק את מפרשי הפסקה מהקבוצה', () {
      List<String>? updated;
      final entries = build(
        availableCommentators: const ['רמב"ן'],
        active: const ['רש"י'],
        onChange: (commentators, {required isAdding}) => updated = commentators,
      );
      entryNamed(entries, 'הצג את כל ראשונים').onTap!();
      expect(updated, ['רש"י', 'רמב"ן']);
    });

    test('בלי מפרשים לפסקה — תת-התפריט ריק (issue #1413)', () {
      final entries = build(
        availableCommentators: const [],
        onOpenPane: () {},
        onSelectMultiple: () {},
      );
      expect(entries, isEmpty);
      expect(hasEnabledAppContextMenuEntries(entries), isFalse);
    });

    test('בזמן טעינת הקישורים מוצג פריט "טוען" מושבת', () {
      final entries = build(
        availableCommentators: const [],
        linksLoading: true,
        onOpenPane: () {},
        onSelectMultiple: () {},
      );
      expect(labelsOf(entries), ['טוען מפרשים…']);
      expect(entries.single.enabled, isFalse);
      expect(hasEnabledAppContextMenuEntries(entries), isFalse);
    });
  });

  group('paragraphCommentators', () {
    Link commentaryLink(int line, String path) => Link(
      heRef: '',
      index1: line,
      path2: path,
      index2: 1,
      connectionType: 'commentary',
    );

    test('מחזיר רק מפרשים עם קישור-מפרש על הפסקה, בסדר הרשימה הכללית', () {
      final result = paragraphCommentators(
        availableCommentators: const ['רש"י', 'רמב"ן', 'מלבי"ם'],
        content: const ['א', 'ב'],
        paragraphIndex: 1,
        linksByLine: {
          1: [commentaryLink(1, r'מפרשים\רש"י.txt')],
          2: [
            commentaryLink(2, r'מפרשים\מלבי"ם.txt'),
            commentaryLink(2, r'מפרשים\רמב"ן.txt'),
            Link(
              heRef: '',
              index1: 2,
              path2: r'תנ"ך\בראשית.txt',
              index2: 1,
              connectionType: 'reference',
            ),
          ],
        },
      );
      expect(result, ['רמב"ן', 'מלבי"ם']);
    });

    test('שאילת הטווח מציגה גם מפרש שאינו פעיל בתפריט', () {
      final onParagraph = paragraphCommentators(
        availableCommentators: const ['רש"י', 'רמב"ן'],
        content: const ['פסקה'],
        paragraphIndex: 0,
        linksByLine: {
          1: [commentaryLink(1, 'רש"י')],
        },
        queriedCommentators: const ['רש"י', 'רמב"ן'],
      );
      final entries = build(
        active: const ['רש"י'],
        availableCommentators: onParagraph,
      );

      expect(entryNamed(entries, 'רש"י').isSelected, isTrue);
      expect(entryNamed(entries, 'רמב"ן').isSelected, isFalse);
    });

    test('"הערות" נכלל רק כשיש הערות inline בפסקה', () {
      const available = ['רש"י', kNotesCommentatorTitle];
      const content = [
        'בלי הערות',
        'עם <sup>1</sup><i class="footnote">הערה</i>',
      ];
      expect(
        paragraphCommentators(
          availableCommentators: available,
          content: content,
          paragraphIndex: 0,
          linksByLine: const {},
        ),
        isEmpty,
      );
      expect(
        paragraphCommentators(
          availableCommentators: available,
          content: content,
          paragraphIndex: 1,
          linksByLine: const {},
        ),
        [kNotesCommentatorTitle],
      );
    });
  });

  group('ParagraphCommentatorsCache — קישורי משתמש', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp(
        'otzaria-paragraph-commentators-',
      );
      await UserBooksDatabaseHolder.instance.close();
      AppPaths.debugOverrideDataRootPath(tempDir.path);
      await Settings.setValue<String>(
        SettingsRepository.keyDatabasesPath,
        path.join(tempDir.path, 'databases'),
      );
    });

    tearDown(() async {
      await UserBooksDatabaseHolder.instance.close();
      await Settings.setValue<String>(SettingsRepository.keyDatabasesPath, '');
      AppPaths.debugOverrideDataRootPath(null);
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('שאילת הטווח כוללת מפרש משתמש שאינו פעיל', () async {
      final userBooksRepository =
          await UserBooksDatabaseHolder.instance.repository;
      final raw = await userBooksRepository.database.database;
      raw.execute('PRAGMA foreign_keys = OFF');
      raw.execute(
        'INSERT INTO book (categoryId, sourceId, title) VALUES (1, 1, ?)',
        ['מפרש אישי'],
      );
      await UserContentRepository(userBooksRepository.database).upsertUserLink(
        const UserLinkRecord(
          sourceTitle: 'ספר בסיס',
          sourceIsUserBook: false,
          sourceLineIndex: 0,
          targetTitle: 'מפרש אישי',
          targetIsUserBook: true,
          targetLineIndex: 0,
          connectionType: 'COMMENTARY',
        ),
      );
      final cache = ParagraphCommentatorsCache();
      addTearDown(cache.dispose);
      final repository = TextBookRepository(fileSystem: FileSystemData());
      final book = TextBook(title: 'ספר בסיס');

      await cache.prefetch(
        repository: repository,
        book: book,
        paragraphIndex: 0,
      );

      expect(cache.value(book, 0), ['מפרש אישי']);
    });

    test('שאילת הטווח שומרת את קישורי הפסקה שאינם מפרשים', () async {
      final userBooksRepository =
          await UserBooksDatabaseHolder.instance.repository;
      final raw = await userBooksRepository.database.database;
      raw.execute('PRAGMA foreign_keys = OFF');
      raw.execute(
        'INSERT INTO book (categoryId, sourceId, title) VALUES (1, 1, ?)',
        ['ספר מקושר'],
      );
      await UserContentRepository(userBooksRepository.database).upsertUserLink(
        const UserLinkRecord(
          sourceTitle: 'ספר בסיס',
          sourceIsUserBook: false,
          sourceLineIndex: 0,
          targetTitle: 'ספר מקושר',
          targetIsUserBook: true,
          targetLineIndex: 0,
          connectionType: 'REFERENCE',
        ),
      );
      final cache = ParagraphCommentatorsCache();
      addTearDown(cache.dispose);
      final book = TextBook(title: 'ספר בסיס');

      await cache.prefetch(
        repository: TextBookRepository(fileSystem: FileSystemData()),
        book: book,
        paragraphIndex: 0,
      );

      expect(cache.value(book, 0), isEmpty);
      expect(
        cache.referenceLinks(book, 0)?.map((link) => link.connectionType),
        ['REFERENCE'],
      );
    });
  });

  group('paragraphReferenceLinks — איחוד לפי הכתובת המוצגת (#6596)', () {
    Link talmudLink(
      String tractate,
      String heRef,
      int index2, {
      int? index2End,
      String type = 'other',
    }) => Link(
      heRef: heRef,
      index1: 111,
      path2: tractate,
      index2: index2,
      index2End: index2End,
      heRefEnd: index2End == null ? null : '$tractate, מו., מ',
      connectionType: type,
      targetBookId: tractate.length,
    );

    test('קישור אחר וקישור מזוהה בטקסט לאותו מקום — פריט אחד, הטווח', () {
      final other = talmudLink('סוכה', 'סוכה, מו., א', 1184);
      final linker = talmudLink(
        'סוכה',
        'סוכה, מו., א',
        1184,
        index2End: 1196,
        type: 'linker',
      );

      final links = paragraphReferenceLinks(
        linksByLine: {
          111: [other, linker],
        },
        paragraphIndex: 110,
      );

      expect(links, [linker]);
    });

    test('שתי שורות באותו דף — פריט אחד, שנפתח בשורה הראשונה', () {
      final first = talmudLink('מנחות', 'מנחות, לו., א', 1319);
      final later = talmudLink('מנחות', 'מנחות, לו., ו', 1324);
      final otherPage = talmudLink('מנחות', 'מנחות, לו:, א', 1340);

      final links = paragraphReferenceLinks(
        linksByLine: {
          111: [later],
        },
        queriedLinks: [otherPage, first, later],
        paragraphIndex: 110,
      );

      expect(links, [first, otherPage]);
    });

    test('דפים שונים או ספרים שונים נשארים פריטים נפרדים', () {
      final a = talmudLink('מנחות', 'מנחות, לו., א', 1319);
      final b = talmudLink('מנחות', 'מנחות, לו:, א', 1340);
      final c = talmudLink('סוכה', 'סוכה, מו., א', 1184);

      final links = paragraphReferenceLinks(
        linksByLine: {
          111: [a, b, c],
        },
        paragraphIndex: 110,
      );

      expect(links.toSet(), {a, b, c});
    });

    test('יעד בלי heRef (שם הספר בלבד) — כל שורה נשארת פריט נפרד', () {
      final a = talmudLink('ספר מצורף', 'ספר מצורף', 5);
      final b = talmudLink('ספר מצורף', 'ספר מצורף', 40);

      final links = paragraphReferenceLinks(
        linksByLine: {
          111: [a, b],
        },
        paragraphIndex: 110,
      );

      expect(links.toSet(), {a, b});
    });

    test('כתובת חסרה ב-JSON, ריקה או רווחים אינה מאחדת שורות', () {
      for (final ref in [null, '', '  ']) {
        Link at(int index) => Link.fromJson({
          'heRef_2': ref,
          'line_index_1': 111,
          'line_index_2': index,
          'path_2': 'מנחות',
        });
        final first = at(5);
        final second = at(40);
        expect(
          paragraphReferenceLinks(
            linksByLine: {
              111: [first, second],
            },
            paragraphIndex: 110,
          ),
          [first, second],
        );
      }
    });

    test('נתיבים ומהדורות שונים עם אותה כותרת נשארים פריטים נפרדים', () {
      Link edition(String path, String type) => Link(
        heRef: 'מנחות, לו., א',
        index1: 111,
        path2: path,
        index2: 1319,
        connectionType: 'other',
        targetFileType: type,
      );
      final links = [
        edition('א/מנחות', 'txt'),
        edition('ב/מנחות', 'txt'),
        edition('א/מנחות', 'pdf'),
      ];
      expect(
        paragraphReferenceLinks(
          linksByLine: {111: links},
          paragraphIndex: 110,
        ),
        unorderedEquals(links),
      );
    });

    test('בשורה וטווח זהים נשמר הקישור עם עוגן', () {
      final other = talmudLink('סוכה', 'סוכה, מו., א', 1184);
      final linker = Link(
        heRef: other.heRef,
        index1: 111,
        path2: other.path2,
        index2: other.index2,
        connectionType: 'linker',
        targetBookId: other.targetBookId,
        anchorStart: 1,
        anchorEnd: 6,
      );
      expect(
        paragraphReferenceLinks(
          linksByLine: {
            111: [other, linker],
          },
          paragraphIndex: 110,
        ),
        [linker],
      );
    });

    test('אותה כתובת בספרייה אחרת נשארת פריט נפרד', () {
      final official = talmudLink('סוכה', 'סוכה, מו., א', 1184);
      Link from(BookSource source) => Link(
        heRef: 'סוכה, מו., א',
        index1: 111,
        path2: 'סוכה',
        index2: 1184,
        connectionType: 'other',
        targetBookId: 4,
        targetSource: source,
      );
      final distinct = [
        official,
        from(BookSource.user),
        from(BookSource.attached('first')),
        from(BookSource.attached('second')),
      ];
      final links = paragraphReferenceLinks(
        linksByLine: {111: distinct},
        paragraphIndex: 110,
      );

      expect(links, unorderedEquals(distinct));
    });
  });

  group('מדיניות הצגת פריטי הפתיחה', () {
    test('פתיחת החלונית דורשת מפרשים נבחרים ולשונית מפרשים לא פעילה', () {
      expect(
        shouldShowOpenCommentatorsPaneEntry(
          hasSelectedCommentators: true,
          showCommentaryAsExpansionTiles: false,
          isCommentatorsTabActive: false,
        ),
        isTrue,
      );
      expect(
        shouldShowOpenCommentatorsPaneEntry(
          hasSelectedCommentators: false,
          showCommentaryAsExpansionTiles: false,
          isCommentatorsTabActive: false,
        ),
        isFalse,
      );
      expect(
        shouldShowOpenCommentatorsPaneEntry(
          hasSelectedCommentators: true,
          showCommentaryAsExpansionTiles: false,
          isCommentatorsTabActive: true,
        ),
        isFalse,
      );
    });

    test('"בחר מפרשים מרובים" מוצג גם בלי מפרשים נבחרים', () {
      expect(
        shouldShowSelectCommentatorsEntry(
          hasOpenCommentatorsPaneWithFilterCallback: true,
          isCommentatorsTabActive: false,
        ),
        isTrue,
      );
      expect(
        shouldShowSelectCommentatorsEntry(
          hasOpenCommentatorsPaneWithFilterCallback: true,
          isCommentatorsTabActive: true,
        ),
        isFalse,
      );
      expect(
        shouldShowSelectCommentatorsEntry(
          hasOpenCommentatorsPaneWithFilterCallback: false,
          isCommentatorsTabActive: false,
        ),
        isFalse,
      );
    });
  });
}
