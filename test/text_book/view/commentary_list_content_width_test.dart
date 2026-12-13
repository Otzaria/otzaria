import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/book_common/view/content_width.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/view/commentary_list_base.dart';
import 'package:otzaria/widgets/feedback/scrollable_positioned_list_scrollbar.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

import '../../test_helpers/fake_commentary_library_provider.dart';
import '../../test_helpers/memory_cache_provider.dart';
import '../../test_helpers/stub_text_book_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemoryCacheProvider());
  });

  late EmittingStubTextBookBloc textBookBloc;
  late _TestSettingsBloc settingsBloc;

  setUp(() {
    LibraryProviderManager.instance.resetForTesting();
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {
        BookCompositeKey.create(
          title: 'מפרש בדיקה',
          categoryId: 1,
          fileType: 'txt',
        ): FakeCommentaryLibraryProvider(),
      },
      providers: [FakeCommentaryLibraryProvider()],
    );

    textBookBloc = EmittingStubTextBookBloc(_loadedState());
    settingsBloc = _TestSettingsBloc(SettingsState.initial());
  });

  tearDown(() async {
    await textBookBloc.close();
    await settingsBloc.close();
    LibraryProviderManager.instance.resetForTesting();
  });

  Future<void> pumpList(WidgetTester tester, double contentMaxWidth) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: MultiBlocProvider(
            providers: [
              BlocProvider<TextBookBloc>.value(value: textBookBloc),
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
            ],
            child: Scaffold(
              body: CommentaryListBase(
                openBookCallback: _noopOpenBook,
                fontSize: 18,
                showSearch: true,
                shrinkWrap: false,
                contentMaxWidth: contentMaxWidth,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void unmountAfterTest(WidgetTester tester) {
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 20));
    });
  }

  testWidgets('הגבלת רוחב תוכן המפרשים משאירה את פס הגלילה בדופן', (
    tester,
  ) async {
    unmountAfterTest(tester);
    await pumpList(tester, 200);

    final screenWidth = tester.getSize(find.byType(Scaffold)).width;
    final scrollbar = tester.getRect(
      find.byType(ScrollablePositionedListScrollbar),
    );
    expect(
      scrollbar.right,
      screenWidth,
      reason: 'ב-RTL הפס יושב בקצה ההתחלה — הוא חייב להגיע עד דופן החלון',
    );

    final list = tester.getRect(find.byType(ScrollablePositionedList));
    expect(
      list.width,
      screenWidth,
      reason: 'הגלילה נקלטת בכל רוחב החלונית, גם בשוליים (#6779)',
    );
    final text = tester.getRect(find.textContaining('זהו פירוש').first);
    expect(
      text.width,
      lessThanOrEqualTo(200.0),
      reason: 'התוכן עצמו מוגבל לרוחב שהתבקש',
    );
    final column = Rect.fromCenter(
      center: Offset(screenWidth / 2, text.center.dy),
      width: 200,
      height: text.height,
    );
    expect(text.left, greaterThanOrEqualTo(column.left - 0.5));
    expect(text.right, lessThanOrEqualTo(column.right + 0.5));
  });

  testWidgets('גלילה בשוליים גוללת את המפרשים כמו מעל הטקסט (#6779)', (
    tester,
  ) async {
    unmountAfterTest(tester);
    textBookBloc.emitState(_loadedState(links: 40));
    await pumpList(tester, 200);

    final screen = tester.getRect(find.byType(Scaffold));
    // שוליים: משמאל לעמודת התוכן (רוחב 200 במרכז).
    final margin = Offset(screen.left + 40, screen.center.dy);
    double pixels() => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(ScrollablePositionedList),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position
        .pixels;

    Future<double> touchpadAt(Offset at) async {
      final before = pixels();
      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      await gesture.panZoomStart(at);
      for (var i = 1; i <= 10; i++) {
        await gesture.panZoomUpdate(at, pan: Offset(0, -30.0 * i));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.panZoomEnd();
      await tester.pumpAndSettle();
      return pixels() - before;
    }

    Future<double> wheelAt(Offset at) async {
      final before = pixels();
      tester.binding.handlePointerEvent(
        PointerScrollEvent(position: at, scrollDelta: const Offset(0, 300)),
      );
      await tester.pumpAndSettle();
      return pixels() - before;
    }

    expect(
      await touchpadAt(margin),
      greaterThan(0),
      reason: 'משטח מגע בשוליים לא גלל',
    );
    expect(await touchpadAt(screen.center), greaterThan(0));
    expect(
      await wheelAt(margin),
      greaterThan(0),
      reason: 'גלגלת בשוליים',
    );
    expect(await wheelAt(screen.center), greaterThan(0));
  });

  testWidgets('שינוי רוחב תוכן המפרשים מבטל מדידה מחוץ למסך', (tester) async {
    unmountAfterTest(tester);
    textBookBloc.emitState(_loadedState(links: 100));
    await pumpList(tester, 200);

    final list = find.byType(ScrollablePositionedList);
    // קיבוץ של 100 קישורים רץ ב-isolate, מחוץ לשעון המדומה של הטסט.
    for (var i = 0; i < 100 && list.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(list, findsOneWidget);
    await tester.pumpAndSettle();
    final initialWidth = tester.getSize(list).width;
    final positionedList = tester.widget<ScrollablePositionedList>(list);
    final controller = positionedList.listController!;
    final measuredExtent = controller.extentForIndex(1);
    expect(measuredExtent.$2, isFalse);
    positionedList.itemScrollController!.jumpTo(index: 90);
    await tester.pumpAndSettle();
    expect(controller.visibleRange!.first, greaterThan(1));
    expect(controller.extentForIndex(1), measuredExtent);
    final visibleIndex = controller.visibleRange!.first;
    final visibleExtent = controller.extentForIndex(visibleIndex);
    expect(visibleExtent.$2, isFalse);

    await pumpList(tester, 120);

    expect(tester.getSize(list).width, initialWidth);
    expect(controller.visibleRange!.first, greaterThan(1));
    expect(controller.extentForIndex(1).$2, isTrue);
    final remeasuredExtent = controller.extentForIndex(visibleIndex);
    expect(remeasuredExtent.$2, isFalse);
    expect(remeasuredExtent.$1, greaterThan(visibleExtent.$1));

    positionedList.itemScrollController!.jumpTo(index: 1);
    await tester.pumpAndSettle();
    final revisitedExtent = controller.extentForIndex(1);
    expect(revisitedExtent.$2, isFalse);
    expect(revisitedExtent.$1, greaterThan(measuredExtent.$1));
  });

  testWidgets('כותרת בלי גוף נשארת בקצה עמודת הטקסט', (tester) async {
    const heading = Text('כותרת');
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: constrainToContentWidth(
              const Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [heading, SizedBox.shrink()],
              ),
              200,
            ),
          ),
        ),
      ),
    );

    final screen = tester.getRect(find.byType(Scaffold));
    expect(
      tester.getTopRight(find.byWidget(heading)).dx,
      screen.center.dx + 100,
    );
  });
}

void _noopOpenBook(dynamic _) {}

TextBookLoaded _loadedState({int links = 1}) {
  final all = [
    for (var i = 1; i <= links; i++)
      Link(
        heRef: 'בראשית א',
        index1: 1,
        path2: 'מפרש בדיקה.txt',
        index2: i,
        connectionType: 'COMMENTARY',
        targetCategoryId: 1,
        targetFileType: 'txt',
      ),
  ];

  return TextBookLoaded(
    book: TextBook(title: 'ספר בדיקה'),
    showLeftPane: false,
    content: const ['שורה א', 'שורה ב'],
    fontSize: 18,
    showSplitView: false,
    activeCommentators: const ['מפרש בדיקה'],
    commentatorGroups: const [],
    availableCommentators: const ['מפרש בדיקה'],
    links: all,
    visibleLinks: const [],
    linksByLine: {
      1: all,
    },
    tableOfContents: const [],
    removeNikud: false,
    visibleIndices: const [0],
    selectedIndex: 0,
    searchText: '',
  );
}

class _TestSettingsBloc extends Bloc<SettingsEvent, SettingsState>
    implements SettingsBloc {
  _TestSettingsBloc(super.initialState) {
    on<SettingsEvent>((event, emit) {});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
