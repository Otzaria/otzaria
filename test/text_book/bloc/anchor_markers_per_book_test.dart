import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/core/app_paths.dart';
import 'package:otzaria/data/data_providers/file_system_data_provider.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/per_book_display_settings.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/text_display/view/text_display_bar_button.dart';

import '../../test_helpers/memory_cache_provider.dart';

class _FakeTextBookRepository extends TextBookRepository {
  _FakeTextBookRepository({this.beforeToc, this.continuousReading})
    : super(fileSystem: FileSystemData.instance);

  final Future<void> Function()? beforeToc;
  final Future<bool> Function()? continuousReading;

  @override
  Future<BookContentRange?> getBookContentRange(
    TextBook book, {
    required int startLine,
    required int endLine,
    int? maxChars,
    bool budgetFromEnd = false,
  }) async => const BookContentRange(
    startLine: 0,
    endLine: 0,
    totalLines: 1,
    lines: ['שורה'],
  );

  @override
  Future<List<TocEntry>> getTableOfContents(TextBook book) async {
    await beforeToc?.call();
    return const [];
  }

  @override
  Future<bool> supportsContinuousReadingMode(TextBook book) async =>
      await continuousReading?.call() ?? false;

  @override
  Future<({List<CommentatorInfo> commentators, Set<String> rare})>
  getCommentatorsDetailed(TextBook book) async =>
      (commentators: const <CommentatorInfo>[], rare: const <String>{});

  @override
  Future<Map<String, BookSource>> getExternalCommentatorSources(
    TextBook book,
  ) async => const {};

  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => const [];
}

class _FakeSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _FakeSettingsBloc() : super(SettingsState.initial());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// רושם את בקשות השינוי של הפאנל במקום לבצע אותן — כתיבת קבצים אמיתית
/// אינה מתקדמת בזמן המדומה של testWidgets. הנתיב עצמו נבדק בבדיקות ה-bloc.
class _RecordingTextBookBloc extends TextBookBloc {
  _RecordingTextBookBloc(TextBook book)
    : super(
        repository: _FakeTextBookRepository(),
        initialState: TextBookInitial.named(book, 0, true, const []),
      );

  final patches = <ApplyDisplayPatch>[];

  @override
  void add(TextBookEvent event) {
    if (event is ApplyDisplayPatch) {
      patches.add(event);
    } else {
      super.add(event);
    }
  }
}

TextBookLoaded _seed(TextBook book) => TextBookLoaded(
  book: book,
  content: const ['שורה'],
  fontSize: 20,
  showLeftPane: true,
  showSplitView: false,
  showPageShapeView: false,
  activeCommentators: const [],
  commentatorGroups: const [],
  availableCommentators: const [],
  links: const [],
  linksByLine: const {},
  tableOfContents: const [],
  removeNikud: false,
  visibleIndices: const [0],
  searchText: '',
);

TextBookBloc _bloc(TextBook book, {_FakeTextBookRepository? repository}) =>
    TextBookBloc(
      repository: repository ?? _FakeTextBookRepository(),
      initialState: TextBookInitial.named(book, 0, true, const []),
    );

/// פתיחה מחדש של [book]: bloc חדש ו-LoadContent, כמו פתיחת הספר בכרטיסייה.
Future<TextBookLoaded> _reopen(TextBook book) async {
  final bloc = _bloc(book);
  final loaded = bloc.stream.firstWhere((s) => s is TextBookLoaded);
  bloc.add(
    const LoadContent(
      fontSize: 20,
      showSplitView: false,
      removeNikud: false,
      loadCommentators: false,
    ),
  );
  await loaded.timeout(const Duration(seconds: 5));
  // הציונים השמורים נקראים במקביל לתוכן, וייתכן שיגיעו מיד אחרי הטעינה.
  await PerBookSettings.settle();
  await Future<void>.delayed(const Duration(milliseconds: 50));
  final state = bloc.state as TextBookLoaded;
  await bloc.close();
  return state;
}

Finder _switchOf(String title) {
  final row = find
      .ancestor(of: find.text(title).first, matching: find.byType(Row))
      .first;
  return find.descendant(of: row, matching: find.byType(Switch));
}

/// #7663: כיבוי אותיות הציון מהסרגל נשמר לפתיחה הבאה של אותו ספר, גם כש"שמירת
/// התאמות לכל ספר בנפרד" כבויה. שאר שדות הפאנל נשארים לכרטיסייה בלבד.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDataRoot;
  final book = TextBook(title: 'משנה ברכות');
  final otherBook = TextBook(title: 'משנה פאה');

  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  setUp(() async {
    tempDataRoot = await Directory.systemTemp.createTemp('markers_7663_');
    AppPaths.debugOverrideDataRootPath(tempDataRoot.path);
    await Settings.setValue<bool>(
      SettingsRepository.keyEnablePerBookSettings,
      false,
    );
  });

  tearDown(() async {
    await PerBookSettings.settle();
    AppPaths.debugOverrideDataRootPath(null);
    if (await tempDataRoot.exists()) await tempDataRoot.delete(recursive: true);
  });

  test('הדלקה חוזרת מוחקת את העקיפה, וההגדרה הכללית חלה שוב', () async {
    var bloc = _bloc(book);
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    bloc.emit(_seed(book));
    for (final value in [MarkVisibility.hide, MarkVisibility.show]) {
      bloc.add(
        ApplyDisplayPatch(
          target: TextTarget.body,
          patch: TextDisplayPatch(anchorMarkers: value),
          persistToBook: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await PerBookSettings.settle();
    }
    await bloc.close();
    expect(await TextBookPerBookSettings.load(book), isNull);
    expect((await _reopen(book)).bodyDisplayProfile.showAnchorMarkers, isTrue);
  });

  test('"איפוס" מוחק גם את הכיבוי השמור', () async {
    final bloc = _bloc(book);
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    bloc.emit(_seed(book));
    bloc.add(
      const ApplyDisplayPatch(
        target: TextTarget.body,
        patch: TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
        persistToBook: true,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    await PerBookSettings.settle();
    bloc.add(const ClearDisplayOverrides());
    await Future<void>.delayed(Duration.zero);
    await PerBookSettings.settle();
    await bloc.close();
    expect((await _reopen(book)).bodyDisplayProfile.showAnchorMarkers, isTrue);
  });

  test('ציונים שכובו בכרטיסייה נשמרים לספר בלבד', () async {
    final bloc = _bloc(book);
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    bloc.emit(_seed(book));
    bloc.add(
      const ApplyDisplayPatch(
        target: TextTarget.body,
        patch: TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
        persistToBook: true,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    await PerBookSettings.settle();
    await bloc.close();

    expect((await _reopen(book)).bodyDisplayProfile.showAnchorMarkers, isFalse);
    expect(
      (await _reopen(otherBook)).bodyDisplayProfile.showAnchorMarkers,
      isTrue,
    );
  });

  test(
    'קריאה מאוחרת של הציונים אינה מחזירה כיבוי אחרי "איפוס" (issue #7663)',
    () async {
      await persistPerBookDisplayPatch(
        book: book,
        isTanach: false,
        policy: TextDisplayPolicy.empty,
        slot: TextDisplaySlot.root,
        patch: const TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
      );
      // מחזיק את תור הקובץ כדי שקריאת הציונים תסתיים רק אחרי הטעינה.
      final release = Completer<void>();
      final held = PerBookSettings.runLockedForKey(
        PerBookSettings.bookKey(book),
        () => release.future,
      );
      final bloc = _bloc(book);
      final loaded = bloc.stream.firstWhere((s) => s is TextBookLoaded);
      bloc.add(
        const LoadContent(
          fontSize: 20,
          showSplitView: false,
          removeNikud: false,
          loadCommentators: false,
        ),
      );
      await loaded.timeout(const Duration(seconds: 5));
      bloc.add(const ClearDisplayOverrides());
      await Future<void>.delayed(Duration.zero);
      release.complete();
      await held;
      await PerBookSettings.settle();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final state = bloc.state as TextBookLoaded;
      await bloc.close();
      expect(state.bodyDisplayProfile.showAnchorMarkers, isTrue);
      expect(await TextBookPerBookSettings.load(book), isNull);
    },
  );

  test(
    'שמירת הציונים בלי הגדרות לפי ספר משמרת ניקוד שמור (issue #7663)',
    () async {
      const nikudHidden = TextDisplayPatch(nikud: MarkVisibility.hide);
      await TextBookPerBookSettings.mutate(
        book,
        (_) => TextBookPerBookSettings(
          displayLayer: TextDisplayLayer({TextDisplaySlot.root: nikudHidden}),
        ),
      );
      // הניקוד המוסתר שווה ברגע השמירה לברירת המחדל הכללית.
      final policy = TextDisplayPolicy(
        general: TextDisplayLayer({TextDisplaySlot.root: nikudHidden}),
        tanach: TextDisplayLayer.empty,
      );
      await persistPerBookDisplayPatch(
        book: book,
        isTanach: false,
        policy: policy,
        slot: TextDisplaySlot.root,
        patch: const TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
      );
      final saved = await TextBookPerBookSettings.load(book);
      expect(
        saved?.effectiveDisplayLayer.patchFor(TextDisplaySlot.root),
        const TextDisplayPatch(
          nikud: MarkVisibility.hide,
          anchorMarkers: MarkVisibility.hide,
        ),
      );
    },
  );

  const anchorMarkersOff = TextDisplayPatch(anchorMarkers: MarkVisibility.hide);
  Future<void> saveHiddenMarkers() => persistPerBookDisplayPatch(
    book: book,
    isTanach: false,
    policy: TextDisplayPolicy.empty,
    slot: TextDisplaySlot.root,
    patch: anchorMarkersOff,
  );

  Future<TextBookLoaded> openWithDelayedPreferenceRead(
    Future<void> Function(TextBookBloc) afterLoad,
  ) async {
    final release = Completer<void>();
    final held = PerBookSettings.runLockedForKey(
      PerBookSettings.bookKey(book),
      () => release.future,
    );
    final bloc = _bloc(book);
    addTearDown(bloc.close);
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    final loaded = bloc.stream.firstWhere((s) => s is TextBookLoaded);
    bloc.add(
      const LoadContent(
        fontSize: 20,
        showSplitView: false,
        removeNikud: false,
        loadCommentators: false,
      ),
    );
    await loaded;
    await afterLoad(bloc);
    release.complete();
    await held;
    await PerBookSettings.settle();
    await Future<void>.delayed(Duration.zero);
    return bloc.state as TextBookLoaded;
  }

  test('קריאת ציונים מאוחרת מוחלת גם אחרי העשרת מזהה הספר', () async {
    await saveHiddenMarkers();
    final state = await openWithDelayedPreferenceRead((bloc) async {
      final enriched = bloc.stream.firstWhere(
        (s) => s is TextBookLoaded && s.book.id == 42,
      );
      bloc.add(UpdateResolvedBookId(bookTitle: book.title, resolvedId: 42));
      await enriched;
    });
    expect(state.bodyDisplayProfile.showAnchorMarkers, isFalse);
  });

  test('עריכת ציוני המפרשים בזמן קריאה אינה פוסלת את ציוני גוף הספר', () async {
    await saveHiddenMarkers();
    await persistPerBookDisplayPatch(
      book: book,
      isTanach: false,
      policy: TextDisplayPolicy.empty,
      slot: TextDisplaySlot.commentaryDisplay,
      patch: const TextDisplayPatch(anchorMarkers: MarkVisibility.show),
    );
    final state = await openWithDelayedPreferenceRead((bloc) async {
      for (final visibility in [MarkVisibility.hide, MarkVisibility.show]) {
        final edited = bloc.stream.firstWhere(
          (s) =>
              s is TextBookLoaded &&
              s.displayProfile(target: TextTarget.commentary).anchorMarkers ==
                  visibility,
        );
        bloc.add(
          ApplyDisplayPatch(
            target: TextTarget.commentary,
            patch: TextDisplayPatch(anchorMarkers: visibility),
            persistToBook: true,
          ),
        );
        await edited;
      }
    });
    expect(state.bodyDisplayProfile.showAnchorMarkers, isFalse);
    expect(
      state.displayProfile(target: TextTarget.commentary).showAnchorMarkers,
      isTrue,
    );
    expect(
      state.bookDisplayLayer
          .patchFor(TextDisplaySlot.commentaryDisplay)
          .anchorMarkers,
      isNull,
    );
  });

  test('איפוס בזמן טעינה חוזרת גובר על שכבות התצוגה שנקראו לפניה', () async {
    await saveHiddenMarkers();
    final reached = Completer<void>();
    final release = Completer<bool>();
    final bloc = _bloc(
      book,
      repository: _FakeTextBookRepository(
        beforeToc: PerBookSettings.settle,
        continuousReading: () {
          reached.complete();
          return release.future;
        },
      ),
    );
    addTearDown(bloc.close);
    addTearDown(() {
      if (!release.isCompleted) release.complete(false);
    });
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    bloc.emit(
      _seed(book).copyWith(
        displayOverrides: TextDisplayLayer({
          TextDisplaySlot.root: anchorMarkersOff,
        }),
      ),
    );
    bloc.add(
      const LoadContent(
        fontSize: 23,
        showSplitView: false,
        removeNikud: false,
        preserveState: true,
        loadCommentators: false,
      ),
    );
    await reached.future;
    final reset = bloc.stream.firstWhere(
      (s) => s is TextBookLoaded && s.displayOverrides.isEmpty,
    );
    bloc.add(const ClearDisplayOverrides());
    await reset;
    final reloaded = bloc.stream.firstWhere(
      (s) => s is TextBookLoaded && s.fontSize == 23,
    );
    release.complete(false);
    final state = (await reloaded) as TextBookLoaded;
    expect(state.displayOverrides.isEmpty, isTrue);
    expect(state.bookDisplayLayer.isEmpty, isTrue);
    expect(state.bodyDisplayProfile.showAnchorMarkers, isTrue);
  });

  /// פותח את פאנל הסרגל ומחליף את המתג [title]; מחזיר את הבקשה שנשלחה.
  Future<ApplyDisplayPatch> toggleInPanel(
    WidgetTester tester,
    String title,
  ) async {
    final bloc = _RecordingTextBookBloc(book);
    final settings = _FakeSettingsBloc();
    addTearDown(bloc.close);
    addTearDown(settings.close);
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    bloc.emit(_seed(book));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MultiBlocProvider(
              providers: [
                BlocProvider<TextBookBloc>.value(value: bloc),
                BlocProvider<SettingsBloc>.value(value: settings),
              ],
              child: const TextBookDisplayPanel(targets: [TextTarget.body]),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(_switchOf(title));
    await tester.pumpAndSettle();
    return bloc.patches.single;
  }

  testWidgets('כיבוי הציונים מהסרגל נשלח לשמירה בספר גם בלי הגדרות לפי ספר', (
    tester,
  ) async {
    final request = await toggleInPanel(tester, 'ציוני המפרשים');
    expect(
      request.patch,
      const TextDisplayPatch(anchorMarkers: MarkVisibility.hide),
    );
    expect(request.persistToBook, isTrue);
    expect(
      find.text(
        'השינויים חלים על כרטיסייה זו בלבד; ציוני המפרשים נשמרים לספר',
      ),
      findsOneWidget,
    );
  });

  testWidgets('ניקוד מהסרגל עדיין חל על הכרטיסייה בלבד', (tester) async {
    final request = await toggleInPanel(tester, 'ניקוד');
    expect(request.patch.anchorMarkers, isNull);
    expect(request.persistToBook, isFalse);
  });
}
