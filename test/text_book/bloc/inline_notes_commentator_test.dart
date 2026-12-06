import 'dart:async';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/text_book/models/book_notes.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/utils/ui/commentary_pane_policy.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _FakeTextBookRepository extends TextBookRepository {
  _FakeTextBookRepository() : super(fileSystem: FileSystemData.instance);
}

TextBookLoaded _seed({
  required TextBook book,
  required List<String> content,
  List<String> activeCommentators = const [],
  List<String> availableCommentators = const [],
}) {
  return TextBookLoaded(
    book: book,
    content: content,
    fontSize: 20,
    showLeftPane: true,
    showSplitView: false,
    activeCommentators: activeCommentators,
    commentatorGroups: const [],
    availableCommentators: availableCommentators,
    links: const [],
    linksByLine: const {},
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    searchText: '',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TextBookBloc bloc;
  late TextBook book;
  late Directory tempDataRoot;

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
    // הפניית כתיבת ההגדרות הפר-ספריות לתיקיית temp במקום ל-AppData האמיתי,
    // כדי שהשמירה (fire-and-forget) בבחירת מפרשים לא תזהם נתוני משתמש.
    tempDataRoot = await Directory.systemTemp.createTemp('otzaria_test_');
    AppPaths.debugOverrideDataRootPath(tempDataRoot.path);
  });

  tearDownAll(() async {
    // חייב לקדום להסרת ה-override: שמירה תלויה עדיין מחזיקה את הקובץ פתוח
    // (המחיקה נכשלת ב-Windows) ותפתור את הנתיב מחדש אל AppData האמיתי.
    await PerBookSettings.settle();
    AppPaths.debugOverrideDataRootPath(null);
    if (await tempDataRoot.exists()) {
      await tempDataRoot.delete(recursive: true);
    }
  });

  setUp(() {
    book = TextBook(title: 'ספר בדיקה');
    bloc = TextBookBloc(
      repository: _FakeTextBookRepository(),
      initialState: TextBookInitial.named(book, 0, true, const []),
    );
  });

  tearDown(() async {
    await bloc.close();
  });

  blocTest<TextBookBloc, TextBookState>(
    'ApplyFullBookContent מוסיף את "הערות" ל-availableCommentators כשיש <i class="footnote"> בתוכן המלא',
    build: () => bloc,
    seed: () => _seed(
      book: book,
      content: const ['preview ללא הערות'],
    ),
    act: (bloc) => bloc.add(
      const ApplyFullBookContent(
        bookTitle: 'ספר בדיקה',
        content: [
          'שורה רגילה',
          'שורה<sup class="footnote-marker">א</sup><i class="footnote">תוכן</i>',
        ],
      ),
    ),
    expect: () => [
      isA<TextBookLoaded>()
          .having(
            (state) => state.availableCommentators,
            'availableCommentators',
            contains(kNotesCommentatorTitle),
          )
          .having(
            (state) => state.activeCommentators,
            'activeCommentators (auto-selected)',
            const [kNotesCommentatorTitle],
          ),
    ],
  );

  blocTest<TextBookBloc, TextBookState>(
    'רשימת מפרשים מאוחרת שומרת הערות inline ומכבדת בחירה ריקה משוחזרת',
    build: () => bloc,
    seed: () => _seed(book: book, content: const ['preview']),
    act: (bloc) async {
      bloc.add(
        const ApplyFullBookContent(
          bookTitle: 'ספר בדיקה',
          content: ['שורה<sup>א</sup><i class="footnote">הערה</i>'],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      bloc.add(
        const UpdateAvailableCommentators(['רש"י'], [], restoredSelection: []),
      );
    },
    verify: (bloc) {
      final state = bloc.state as TextBookLoaded;
      expect(state.availableCommentatorsForAutoOpen, [
        'רש"י',
        kNotesCommentatorTitle,
      ]);
      expect(state.activeCommentators, isEmpty);
    },
  );

  blocTest<TextBookBloc, TextBookState>(
    'ApplyBookContentRange מוסיף את "הערות" כשהערה inline מופיעה רק בהמשך הספר (מחוץ לחלון הראשוני)',
    build: () => bloc,
    seed: () => _seed(
      book: book,
      // חלון ראשוני: שורות 0..2 ללא הערות
      content: const [
        'שורה ראשונה',
        'שורה שנייה',
        'שורה שלישית',
      ],
    ),
    act: (bloc) => bloc.add(
      const ApplyBookContentRange(
        bookTitle: 'ספר בדיקה',
        startLine: 100,
        totalLines: 200,
        lines: [
          'שורה רחוקה<sup class="footnote-marker">א</sup>'
              '<i class="footnote">הערה רחוקה</i>',
        ],
      ),
    ),
    expect: () => [
      isA<TextBookLoaded>()
          .having(
            (state) => state.availableCommentators,
            'availableCommentators',
            contains(kNotesCommentatorTitle),
          )
          .having(
            (state) => state.activeCommentators,
            'activeCommentators (auto-selected)',
            const [kNotesCommentatorTitle],
          ),
    ],
  );

  blocTest<TextBookBloc, TextBookState>(
    'ApplyFullBookContent ללא הערות inline לא מוסיף את "הערות"',
    build: () => bloc,
    seed: () => _seed(
      book: book,
      content: const ['preview'],
    ),
    act: (bloc) => bloc.add(
      const ApplyFullBookContent(
        bookTitle: 'ספר בדיקה',
        content: ['שורה רגילה ללא הערות', 'גם זו'],
      ),
    ),
    expect: () => [
      isA<TextBookLoaded>().having(
        (state) => state.availableCommentators,
        'availableCommentators',
        isNot(contains(kNotesCommentatorTitle)),
      ),
    ],
  );

  blocTest<TextBookBloc, TextBookState>(
    'כשיש כבר מפרש פעיל אחר, "הערות" מתווסף ל-available אך לא דורס את activeCommentators',
    build: () => bloc,
    seed: () => _seed(
      book: book,
      content: const ['preview'],
      availableCommentators: const ['רש"י'],
      activeCommentators: const ['רש"י'],
    ),
    act: (bloc) => bloc.add(
      const ApplyFullBookContent(
        bookTitle: 'ספר בדיקה',
        content: [
          'שורה<sup class="footnote-marker">א</sup><i class="footnote">תוכן</i>',
        ],
      ),
    ),
    expect: () => [
      isA<TextBookLoaded>()
          .having(
            (state) => state.availableCommentators,
            'availableCommentators כולל הערות',
            containsAll(<String>['רש"י', kNotesCommentatorTitle]),
          )
          .having(
            (state) => state.activeCommentators,
            'activeCommentators ללא שינוי',
            const ['רש"י'],
          ),
    ],
  );

  blocTest<TextBookBloc, TextBookState>(
    'הערחבה שנייה לא מכפילה את "הערות" אם כבר נוסף',
    build: () => bloc,
    seed: () => _seed(
      book: book,
      content: const [
        'שורה<sup>1</sup><i class="footnote">קיים</i>',
      ],
      availableCommentators: const [kNotesCommentatorTitle],
      activeCommentators: const [kNotesCommentatorTitle],
    ),
    act: (bloc) => bloc.add(
      const ApplyBookContentRange(
        bookTitle: 'ספר בדיקה',
        startLine: 50,
        totalLines: 100,
        lines: [
          'עוד<sup>2</sup><i class="footnote">חדש</i>',
        ],
      ),
    ),
    expect: () => [
      isA<TextBookLoaded>().having(
        (state) => state.availableCommentators
            .where((c) => c == kNotesCommentatorTitle)
            .length,
        'count of הערות in availableCommentators',
        1,
      ),
    ],
  );

  // P1 regression: אחרי שהמשתמש מרוקן את הבחירה במכוון, גלילה/הרחבת תוכן
  // לא צריכה להחזיר את 'הערות' אוטומטית — גם אם 'הערות' עוד לא ב-available.
  blocTest<TextBookBloc, TextBookState>(
    'P1: אחרי UpdateCommentators ריק (clear מפורש), הרחבת תוכן עם הערות מוסיפה ל-available אך לא לבחירה הפעילה',
    build: () => bloc,
    seed: () => _seed(
      book: book,
      content: const ['preview ללא הערות'],
      availableCommentators: const ['רש"י'],
      activeCommentators: const ['רש"י'],
    ),
    act: (bloc) async {
      // המשתמש מרוקן ידנית את הבחירה
      bloc.add(const UpdateCommentators([]));
      await Future<void>.delayed(Duration.zero);
      // עכשיו תוכן עם הערות נכנס דרך הרחבת טווח
      bloc.add(
        const ApplyBookContentRange(
          bookTitle: 'ספר בדיקה',
          startLine: 100,
          totalLines: 200,
          lines: [
            'שורה<sup class="footnote-marker">א</sup>'
                '<i class="footnote">תוכן</i>',
          ],
        ),
      );
    },
    verify: (bloc) {
      final state = bloc.state as TextBookLoaded;
      expect(
        state.availableCommentators,
        contains(kNotesCommentatorTitle),
        reason: 'הערות צריך להתווסף ל-available גם אחרי clear מפורש',
      );
      expect(
        state.activeCommentators,
        isEmpty,
        reason: 'בחירת המשתמש הריקה צריכה להישמר ולא להידרס',
      );
    },
  );

  // P2 efficiency: scanOnly נמדד עקיף — שורה עם הערה ב-state.content
  // (שהוכנסה כ-seed) לא תפעיל גילוי 'הערות' אם הרחבה הבאה היא ללא הערות.
  // שעון: אם היה סורק את כל ה-content, היה מגלה את ההערה בשורה 0.
  blocTest<TextBookBloc, TextBookState>(
    'P2: הרחבת טווח ללא הערות לא סורקת את כל ה-content הקיים (scanOnly)',
    build: () => bloc,
    seed: () => _seed(
      book: book,
      // הערה קיימת מ-seed, אבל לא נסרקה אף פעם דרך handler.
      content: const ['<sup>1</sup><i class="footnote">סוד</i>'],
    ),
    act: (bloc) => bloc.add(
      const ApplyBookContentRange(
        bookTitle: 'ספר בדיקה',
        startLine: 50,
        totalLines: 100,
        lines: ['שורה רחוקה ללא הערות'],
      ),
    ),
    expect: () => [
      isA<TextBookLoaded>().having(
        (state) => state.availableCommentators,
        'הערות לא נוסף כי השורות החדשות נקיות',
        isNot(contains(kNotesCommentatorTitle)),
      ),
    ],
  );

  // P2: ApplyFullBookContent ללא הערות → לאחר מכן הרחבות שמכניסות הערות
  // נמנעות מסריקה (full-scan flag).
  blocTest<TextBookBloc, TextBookState>(
    'P2: אחרי ApplyFullBookContent נקי, הרחבות עתידיות לא סורקות (flag)',
    build: () => bloc,
    seed: () => _seed(
      book: book,
      content: const ['preview'],
    ),
    act: (bloc) async {
      bloc.add(
        const ApplyFullBookContent(
          bookTitle: 'ספר בדיקה',
          content: ['שורה א', 'שורה ב', 'שורה ג'],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      // הערה מוכנסת בהרחבה — אבל full-scan flag חוסם.
      // (במציאות לא צפויה הרחבה כזו אחרי full content, אבל הטסט מוודא
      // את ההתנהגות של ה-flag.)
      bloc.add(
        const ApplyBookContentRange(
          bookTitle: 'ספר בדיקה',
          startLine: 10,
          totalLines: 20,
          lines: ['חדש<sup>1</sup><i class="footnote">תוכן</i>'],
        ),
      );
    },
    skip: 1, // ApplyFullBookContent emit
    expect: () => [
      isA<TextBookLoaded>().having(
        (state) => state.availableCommentators,
        'הערות לא נוסף אחרי שה-full-scan flag נדלק',
        isNot(contains(kNotesCommentatorTitle)),
      ),
    ],
  );

  blocTest<TextBookBloc, TextBookState>(
    'P3a: הדגלים נדלקים אחרי UpdateCommentators + ApplyFullBookContent',
    build: () => bloc,
    seed: () => _seed(book: book, content: const ['preview']),
    act: (bloc) async {
      bloc.add(const UpdateCommentators(['רש"י']));
      await Future<void>.delayed(Duration.zero);
      bloc.add(
        const ApplyFullBookContent(
          bookTitle: 'ספר בדיקה',
          content: ['שורה רגילה'],
        ),
      );
    },
    verify: (bloc) {
      expect((bloc.state as TextBookLoaded).hasExplicitCommentators, isTrue);
      expect(bloc.inlineNotesFullScanDoneForTesting, isTrue);
    },
  );

  blocTest<TextBookBloc, TextBookState>(
    'P3b: טעינת ספר חדש מאפסת את מצב בחירת המפרשים וסריקת ההערות',
    build: () => bloc,
    seed: () => _seed(book: book, content: const ['preview']),
    act: (bloc) async {
      // מדליקים את הדגלים בזרימה רגילה
      bloc.add(const UpdateCommentators(['רש"י']));
      await Future<void>.delayed(Duration.zero);
      bloc.add(
        const ApplyFullBookContent(
          bookTitle: 'ספר בדיקה',
          content: ['שורה רגילה'],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final nextBook = TextBook(title: 'ספר אחר');
      bloc.emit(_seed(book: nextBook, content: const ['preview']));
      bloc.resetInlineNotesStateForNewBook();
    },
    verify: (bloc) {
      expect((bloc.state as TextBookLoaded).hasExplicitCommentators, isFalse);
      expect(bloc.inlineNotesFullScanDoneForTesting, isFalse);
    },
  );

  // ── בחירה אוטומטית (ברירת מחדל) ושחזור בחירה שמורה ──────────────────────
  group('UpdateCommentators auto/restore guards', () {
    blocTest<TextBookBloc, TextBookState>(
      'בחירת ברירת מחדל (isUserAction:false) מוחלת כשאין מפרשים פעילים',
      build: () => bloc,
      seed: () => _seed(book: book, content: const ['preview']),
      act: (bloc) => bloc.add(
        const UpdateCommentators(['רש"י', 'תוספות'], isUserAction: false),
      ),
      verify: (bloc) {
        expect((bloc.state as TextBookLoaded).activeCommentators, [
          'רש"י',
          'תוספות',
        ]);
        // בחירה אוטומטית אינה מסמנת שהמשתמש נגע בבחירה.
        expect((bloc.state as TextBookLoaded).hasExplicitCommentators, isFalse);
      },
    );

    blocTest<TextBookBloc, TextBookState>(
      'בחירת ברירת מחדל גוברת על אוטו-בחירת הערות (ספר עם הערות)',
      build: () => bloc,
      seed: () => _seed(
        book: book,
        content: const ['preview'],
        activeCommentators: const [kNotesCommentatorTitle],
      ),
      act: (bloc) => bloc.add(
        const UpdateCommentators(['רש"י', 'רד"ק'], isUserAction: false),
      ),
      verify: (bloc) {
        expect((bloc.state as TextBookLoaded).activeCommentators, [
          'רש"י',
          'רד"ק',
        ]);
      },
    );

    blocTest<TextBookBloc, TextBookState>(
      'שחזור בחירה שמורה (isRestore) גובר על בחירה אוטומטית קיימת (כגון הערות)',
      build: () => bloc,
      seed: () => _seed(
        book: book,
        content: const ['preview'],
        activeCommentators: const [kNotesCommentatorTitle],
      ),
      act: (bloc) => bloc.add(
        const UpdateCommentators(
          ['רש"י'],
          isUserAction: false,
          isRestore: true,
        ),
      ),
      verify: (bloc) {
        expect((bloc.state as TextBookLoaded).activeCommentators, ['רש"י']);
      },
    );

    blocTest<TextBookBloc, TextBookState>(
      'שחזור בחירה ריקה מנקה גם בחירה אוטומטית קיימת',
      build: () => bloc,
      seed: () => _seed(
        book: book,
        content: const ['preview'],
        activeCommentators: const [kNotesCommentatorTitle],
      ),
      act: (bloc) => bloc.add(
        const UpdateCommentators([], isUserAction: false, isRestore: true),
      ),
      verify: (bloc) {
        expect((bloc.state as TextBookLoaded).activeCommentators, isEmpty);
      },
    );

    blocTest<TextBookBloc, TextBookState>(
      'אחרי בחירה ידנית, שחזור/אוטומט מאוחרים אינם דורסים',
      build: () => bloc,
      seed: () => _seed(book: book, content: const ['preview']),
      act: (bloc) async {
        bloc.add(const UpdateCommentators(['רש"י'])); // בחירת משתמש
        await Future<void>.delayed(Duration.zero);
        bloc.add(
          const UpdateCommentators(
            ['רמב"ן'],
            isUserAction: false,
            isRestore: true,
          ),
        );
      },
      verify: (bloc) {
        expect((bloc.state as TextBookLoaded).activeCommentators, ['רש"י']);
        expect((bloc.state as TextBookLoaded).hasExplicitCommentators, isTrue);
      },
    );
  });

  group('ספר מהמסד — גוף ההערות בטבלת line_note ולא בשורות', () {
    final dbNotes = (BookNotesBuilder()..add(1, 0, 'א', 'תוכן')).build();
    const strippedContent = [
      'שורה רגילה',
      'שורה<sup class="footnote-marker">א</sup> המשך',
    ];

    blocTest<TextBookBloc, TextBookState>(
      'ApplyFullBookContent מוסיף את "הערות" גם בלי <i class="footnote">',
      build: () => bloc,
      seed: () => _seed(
        book: book,
        content: const ['preview'],
      ).copyWith(bookNotes: dbNotes),
      act: (bloc) => bloc.add(
        const ApplyFullBookContent(
          bookTitle: 'ספר בדיקה',
          content: strippedContent,
        ),
      ),
      expect: () => [
        isA<TextBookLoaded>()
            .having(
              (state) => state.availableCommentators,
              'availableCommentators',
              contains(kNotesCommentatorTitle),
            )
            .having(
              (state) => state.activeCommentators,
              'activeCommentators',
              const [kNotesCommentatorTitle],
            ),
      ],
    );

    blocTest<TextBookBloc, TextBookState>(
      'UpdateAvailableCommentators אחרי סריקה מלאה לא מפיל את "הערות"',
      build: () => bloc,
      seed: () => _seed(
        book: book,
        content: const ['preview'],
      ).copyWith(bookNotes: dbNotes),
      act: (bloc) async {
        bloc.add(
          const ApplyFullBookContent(
            bookTitle: 'ספר בדיקה',
            content: strippedContent,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        bloc.add(const UpdateAvailableCommentators(['רש"י'], []));
      },
      skip: 1,
      expect: () => [
        isA<TextBookLoaded>().having(
          (state) => state.availableCommentators,
          'availableCommentators',
          containsAll(['רש"י', kNotesCommentatorTitle]),
        ),
      ],
    );

    test(
      'LoadContent — ההערות נטענות במקביל ו"הערות" זמין כבר ב-emit הראשון',
      () async {
        final loaded = Completer<BookNotes>();
        final notesBloc = TextBookBloc(
          repository: _ContentRepository(strippedContent),
          bookNotesLoader: (_) => loaded.future,
          protectionLoader: (_) async => BookProtection.none,
          initialState: TextBookInitial.named(book, 0, false, const []),
        );
        addTearDown(notesBloc.close);
        final first = notesBloc.stream.firstWhere((s) => s is TextBookLoaded);
        notesBloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(notesBloc.state, isNot(isA<TextBookLoaded>()));
        loaded.complete(dbNotes);
        final state = await first as TextBookLoaded;
        expect(state.bookNotes, same(dbNotes));
        expect(state.availableCommentators, contains(kNotesCommentatorTitle));
      },
    );

    test('החלטת הפתיחה ממתינה לשחזור בחירה ריקה בספר עם הערות', () async {
      final notesBook = TextBook(title: 'ספר עם הערות ובחירה ריקה');
      await TextBookPerBookSettings.mutate(
        notesBook,
        (_) => TextBookPerBookSettings(activeCommentators: const []),
      );
      final notesBloc = TextBookBloc(
        repository: _ContentRepository(strippedContent),
        bookNotesLoader: (_) async => dbNotes,
        protectionLoader: (_) async => BookProtection.none,
        initialState: TextBookInitial.named(notesBook, 0, false, const []),
      );
      addTearDown(notesBloc.close);
      final firstAvailable = notesBloc.stream
          .where((state) => state is TextBookLoaded && state.commentatorsLoaded)
          .cast<TextBookLoaded>()
          .first;
      notesBloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: true,
          removeNikud: false,
        ),
      );

      final state = await firstAvailable;
      expect(state.availableCommentators, contains(kNotesCommentatorTitle));
      expect(
        shouldAutoOpenCommentaryPane(
          settingEnabled: true,
          isSupportedMode: true,
          selectedCommentators: state.activeCommentators,
          availableCommentators: state.availableCommentators,
          alreadyAutoOpened: false,
          paneAlreadyOpen: false,
        ),
        isFalse,
      );
      expect(state.activeCommentators, isEmpty);
      expect(state.hasExplicitCommentators, isTrue);
    });

    test(
      'LoadContent — כשל בטעינת ההערות מכשיל את פתיחת הספר (TextBookError)',
      () async {
        final failed = Completer<BookNotes>();
        final notesBloc = TextBookBloc(
          repository: _ContentRepository(strippedContent),
          bookNotesLoader: (_) => failed.future,
          protectionLoader: (_) async => BookProtection.none,
          initialState: TextBookInitial.named(book, 0, false, const []),
        );
        addTearDown(notesBloc.close);
        final error = notesBloc.stream.firstWhere(
          (s) => s is TextBookError || s is TextBookLoaded,
        );
        notesBloc.add(
          const LoadContent(
            fontSize: 20,
            showSplitView: false,
            removeNikud: false,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        failed.completeError(StateError('גוף שאינו מתפענח'));
        expect(await error, isA<TextBookError>());
      },
    );
  });
}

/// ספר מקומי קצר בלי מפרשים — מספיק למסלול LoadContent.
class _ContentRepository extends TextBookRepository {
  _ContentRepository(this.lines) : super(fileSystem: FileSystemData.instance);

  final List<String> lines;

  @override
  Future<String> getBookContent(TextBook book) async => lines.join('\n');

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async => BookContentRange(
    startLine: 0,
    endLine: lines.length - 1,
    totalLines: lines.length,
    lines: lines,
  );

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async => const [];

  @override
  Future<({List<String> all, Set<String> rare, Set<String> unresolved})>
  getCommentatorsWithRarity(TextBook book) async => (
    all: const <String>[],
    rare: const <String>{},
    unresolved: const <String>{},
  );
}
