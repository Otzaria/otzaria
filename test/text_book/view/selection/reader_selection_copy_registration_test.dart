import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/data/repository/text_book_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_state.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_event.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/services/reader_selection_copy_service.dart';
import 'package:otzaria/text_book/view/combined_view/combined_book_screen.dart';
import 'package:otzaria/text_book/view/page_shape/simple_text_viewer.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';

import '../../../test_helpers/memory_cache_provider.dart';
import '../../../test_helpers/stub_navigation_bloc.dart';
import '../../../test_helpers/stub_settings_bloc.dart';
import '../../../test_helpers/stub_tabs_bloc.dart';

class _Book extends TextBook {
  _Book() : super(title: 'מקור הבחירה');

  @override
  Future<List<TocEntry>> get tableOfContents async => const [];
}

class _Repository implements TextBookRepository {
  @override
  Future<List<Link>> getBookLinksInRange(
    TextBook book, {
    required int startIndex,
    required int endIndex,
    Iterable<String>? targetBookTitles,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Reader extends Bloc<TextBookEvent, TextBookState>
    implements TextBookBloc {
  _Reader(super.initialState) {
    on<TextBookEvent>((event, emit) {});
  }

  @override
  final TextBookRepository repository = _Repository();
  Future<void>? closing;

  @override
  Future<void> close() => closing = super.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Notes extends Bloc<PersonalNotesEvent, PersonalNotesState>
    implements PersonalNotesBloc {
  _Notes() : super(const PersonalNotesState.initial()) {
    on<PersonalNotesEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<T> _finish<T>(WidgetTester tester, Future<T> operation) async {
  var done = false;
  late T result;
  Object? failure;
  StackTrace? failureStack;
  operation.then<void>(
    (value) {
      result = value;
      done = true;
    },
    onError: (Object error, StackTrace stack) {
      failure = error;
      failureStack = stack;
      done = true;
    },
  );
  for (var attempt = 0; attempt < 100 && !done; attempt++) {
    await tester.pump(Duration.zero);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
  expect(
    done,
    isTrue,
    reason: 'The actual copy or owner closure must complete.',
  );
  if (failure != null) Error.throwWithStackTrace(failure!, failureStack!);
  return result;
}

class _Harness {
  _Harness({
    required this.pageShape,
    int lineCount = 3,
    bool protected = false,
    List<String>? sourceLines,
    bool continuous = false,
  }) {
    content =
        sourceLines ??
        List.generate(
          lineCount,
          (i) => i == 0
              ? '<b>FIRST unique source</b>'
              : '<b>line$i other text</b>',
        );
    reader = _Reader(
      TextBookLoaded(
        book: book,
        content: content,
        fontSize: 18,
        showLeftPane: false,
        showSplitView: false,
        showPageShapeView: pageShape,
        activeCommentators: const [],
        commentatorGroups: const [],
        availableCommentators: const [],
        links: const [],
        visibleLinks: const [],
        linksByLine: const {},
        tableOfContents: const [],
        visibleIndices: List.generate(content.length, (i) => i),
        searchText: '',
        supportsContinuousReadingMode: continuous,
        continuousReadingMode: continuous,
        protection: protected
            ? const BookProtection(level: 1)
            : BookProtection.none,
      ),
    );
    tab = TextBookTab(book: book, index: 0, blocOverride: reader);
    tabs = StubTabsBloc(TabsState(tabs: [tab], currentTabIndex: 0));
  }

  final bool pageShape;
  final book = _Book();
  late final List<String> content;
  late final _Reader reader;
  late final TextBookTab tab;
  late final StubTabsBloc tabs;
  final navigation = StubNavigationBloc();
  final notes = _Notes();
  final settings = StubSettingsBloc(
    SettingsState.initial().copyWith(copyWithHeaders: 'none'),
  );
  bool closed = false;

  ReaderSelectionCopyRegistration? get registration =>
      ReaderSelectionCopyRegistry.instance.readerFor(
        tab,
        pageShape
            ? ReaderSelectionCopySurface.pageShape
            : ReaderSelectionCopySurface.regular,
      );

  Future<void> mount(WidgetTester tester, {bool excluded = false}) async {
    tester.view.physicalSize = Size(900, content.length > 3 ? 5000 : 700);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('en'), Locale('he')],
        home: MultiBlocProvider(
          providers: [
            BlocProvider<TextBookBloc>.value(value: reader),
            BlocProvider<PersonalNotesBloc>.value(value: notes),
            BlocProvider<SettingsBloc>.value(value: settings),
            BlocProvider<TabsBloc>.value(value: tabs),
            BlocProvider<NavigationBloc>.value(value: navigation),
          ],
          child: Scaffold(
            body: pageShape
                ? SimpleTextViewer(
                    content: content,
                    fontSize: 18,
                    isMainText: !excluded,
                    tab: tab,
                    openBookCallback: (_) {},
                  )
                : CombinedView(
                    data: content,
                    textSize: 18,
                    tab: tab,
                    isPreviewMode: excluded,
                    openBookCallback: (_) {},
                    openLeftPaneTab: (_, {searchText}) {},
                    showCommentaryAsExpansionTiles: false,
                  ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> close(WidgetTester tester) async {
    if (closed) return;
    closed = true;
    try {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    } finally {
      try {
        tab.dispose();
        await _finish(
          tester,
          Future.wait([
            reader.closing ?? Future<void>.value(),
            notes.close(),
            settings.close(),
            tabs.close(),
            navigation.close(),
          ]),
        );
      } finally {
        tester.view.reset();
        debugDefaultTargetPlatformOverride = null;
      }
    }
  }
}

RenderParagraph _firstParagraph(WidgetTester tester) {
  RenderParagraph? found;
  void visit(RenderObject object) {
    if (object is RenderParagraph &&
        object.text.toPlainText().contains('FIRST')) {
      found ??= object;
    } else {
      object.visitChildren(visit);
    }
  }

  visit(tester.renderObject(find.byType(SelectedTextDragRegion).first));
  return found!;
}

Future<void> _selectFirstWord(WidgetTester tester) async {
  final paragraph = _firstParagraph(tester);
  final start = paragraph.text.toPlainText().indexOf('FIRST');
  final box = paragraph
      .getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + 5),
      )
      .single
      .toRect();
  final gesture = await tester.startGesture(
    paragraph.localToGlobal(Offset(box.left + 0.1, box.center.dy)),
    kind: PointerDeviceKind.mouse,
  );
  try {
    await gesture.moveTo(
      paragraph.localToGlobal(Offset(box.right - 0.1, box.center.dy)),
    );
    await tester.pump();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 600));
  } finally {
    await gesture.removePointer();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Settings.init(cacheProvider: MemoryCacheProvider()));

  for (final pageShape in [false, true]) {
    testWidgets(
      'real mouse selection supplies source and HTML, pageShape=$pageShape',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        final h = _Harness(pageShape: pageShape);
        try {
          await h.mount(tester);
          expect(h.registration!.capture(), isNull);
          await _selectFirstWord(tester);
          final snapshot = h.registration!.capture()!;
          expect(snapshot.plainText, 'FIRST');
          expect(snapshot.lineStart, 0);
          expect(snapshot.lineEnd, 0);
          expect(
            snapshot.source,
            isNull,
            reason: 'Plain source text has no injected markers to strip.',
          );
          final result = await _finish(
            tester,
            snapshot.prepare(const ReaderSelectionCopyOptions()),
          );
          expect(result!.plainText, 'FIRST');
          expect(result.htmlText, contains('<b>FIRST</b>'));
          expect((h.reader.state as TextBookLoaded).content, h.content);
        } finally {
          await h.close(tester);
        }
      },
    );

    testWidgets(
      'clearing the real selection invalidates its snapshot, pageShape=$pageShape',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        final h = _Harness(pageShape: pageShape);
        try {
          await h.mount(tester);
          await _selectFirstWord(tester);
          final snapshot = h.registration!.capture()!;
          tester
              .state<SelectableRegionState>(
                find.bySubtype<SelectableRegion>().first,
              )
              .clearSelection();
          await tester.pump();
          expect(snapshot.isCurrent(), isFalse);
          expect(h.registration!.capture(), isNull);
          await expectLater(
            snapshot.prepare(const ReaderSelectionCopyOptions()),
            throwsA(
              isA<Exception>().having(
                (e) => e.toString(),
                'code',
                contains('error.selection_changed'),
              ),
            ),
          );
        } finally {
          await h.close(tester);
        }
      },
    );

    testWidgets(
      'unmount removes only the live reader registration, pageShape=$pageShape',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        final h = _Harness(pageShape: pageShape);
        try {
          await h.mount(tester);
          await _selectFirstWord(tester);
          final registration = h.registration!;
          final snapshot = registration.capture()!;
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          expect(h.registration, isNull);
          expect(registration.isCurrent, isFalse);
          expect(snapshot.isCurrent(), isFalse);
        } finally {
          await h.close(tester);
        }
      },
    );

    testWidgets(
      'real whole-source selection keeps the publisher limit, pageShape=$pageShape',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        final h = _Harness(
          pageShape: pageShape,
          lineCount: 41,
          protected: true,
        );
        try {
          await h.mount(tester);
          tester
              .state<SelectableRegionState>(
                find.bySubtype<SelectableRegion>().first,
              )
              .selectAll();
          await tester.pump();
          final snapshot = h.registration!.capture()!;
          expect(snapshot.lineStart, 0);
          expect(snapshot.lineEnd, 40);
          expect(snapshot.plainText, contains('line40'));
          await expectLater(
            snapshot.prepare(const ReaderSelectionCopyOptions()),
            throwsA(
              isA<Exception>().having(
                (e) => e.toString(),
                'code',
                contains('error.copy_restricted'),
              ),
            ),
          );
        } finally {
          await h.close(tester);
        }
      },
    );

    testWidgets(
      'preview and commentary surfaces do not register as main text, pageShape=$pageShape',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        final h = _Harness(pageShape: pageShape);
        try {
          await h.mount(tester, excluded: true);
          expect(h.registration, isNull);
        } finally {
          await h.close(tester);
        }
      },
    );

    testWidgets(
      'a duplicate across 41 protected source lines cannot use the one-line occurrence, pageShape=$pageShape',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        final tail = List.generate(40, (i) => 'word${i + 1}');
        final selected = 'FIRST ${tail.join(' ')}';
        final h = _Harness(
          pageShape: pageShape,
          protected: true,
          continuous: true,
          sourceLines: ['$selected delimiter FIRST', ...tail],
        );
        try {
          await h.mount(tester);
          final paragraph = _firstParagraph(tester);
          final plain = paragraph.text.toPlainText();
          Offset positionAt(int at, {required bool trailing}) {
            final box = paragraph
                .getBoxesForSelection(
                  TextSelection(baseOffset: at, extentOffset: at + 1),
                )
                .single
                .toRect();
            return paragraph.localToGlobal(
              Offset(
                trailing ? box.right - 0.1 : box.left + 0.1,
                box.center.dy,
              ),
            );
          }

          for (final chooseShortOccurrence in [false, true]) {
            final start = chooseShortOccurrence
                ? plain.indexOf('FIRST')
                : plain.lastIndexOf('FIRST');
            final end =
                (chooseShortOccurrence
                    ? plain.indexOf('word40')
                    : plain.lastIndexOf('word40')) +
                'word40'.length;
            final gesture = await tester.startGesture(
              positionAt(start, trailing: false),
              kind: PointerDeviceKind.mouse,
            );
            try {
              await gesture.moveTo(positionAt(end - 1, trailing: true));
              await tester.pump();
              await gesture.up();
              await tester.pump(const Duration(milliseconds: 600));
            } finally {
              await gesture.removePointer();
            }
            final snapshot = h.registration!.capture()!;
            expect(snapshot.plainText.trim(), selected);
            final operation = snapshot.prepare(
              const ReaderSelectionCopyOptions(),
            );
            if (chooseShortOccurrence) {
              expect(
                (await _finish(tester, operation))?.plainText.trim(),
                selected,
              );
            } else {
              await expectLater(
                operation,
                throwsA(
                  isA<Exception>().having(
                    (e) => e.toString(),
                    'code',
                    contains('error.copy_restricted'),
                  ),
                ),
              );
            }
            tester
                .state<SelectableRegionState>(
                  find.bySubtype<SelectableRegion>().first,
                )
                .clearSelection();
            await tester.pump();
          }
        } finally {
          await h.close(tester);
        }
      },
    );
  }
}
