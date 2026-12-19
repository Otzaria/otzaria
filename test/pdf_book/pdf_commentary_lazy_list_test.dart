import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/data/data_providers/book_composite_key.dart';
import 'package:otzaria/data/data_providers/library_provider.dart';
import 'package:otzaria/data/data_providers/library_provider_manager.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/book_common/utils/link_anchor_markers.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/pdf_book/view/pdf_commentary_panel.dart';
import 'package:otzaria/widgets/commentary/commentary_content.dart';
import 'package:positioned_sliver_list/positioned_list.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_event.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_state.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';

import '../helpers/memory_settings_cache.dart';
import '../test_helpers/selected_text_drag_keeps_selection.dart';
import '../test_helpers/stub_settings_bloc.dart';

// כותרות ייחודיות: מטמון התוכן של Link סטטי ומשותף לכל הבדיקות.
const _commentatorPrefix = 'מפרש רשימה עצלה PDF';
const _groupCount = 60;
late _FakeLibraryProvider _provider;

// ריפוד באפסים: מיון הקישורים לפי כותרת שווה למיון המספרי.
String _title(int i) => '$_commentatorPrefix ${i.toString().padLeft(2, "0")}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Settings.init(cacheProvider: MemorySettingsCache());
  });

  setUp(() {
    final provider = _provider = _FakeLibraryProvider();
    LibraryProviderManager.instance.resetForTesting();
    LibraryProviderManager.instance.seedMappingsForTesting(
      mapping: {
        for (var i = 1; i <= _groupCount; i++)
          BookCompositeKey.create(
            title: _title(i),
            categoryId: 1,
            fileType: 'txt',
          ): provider,
      },
      providers: [provider],
    );
  });

  tearDown(LibraryProviderManager.instance.resetForTesting);

  testWidgets('העתקה וגרירה ב־PDF מסירות ציון מוכר גם מפריט שטרם נבנה', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final protection = BookProtectionRepository.instance;
    protection.debugRepositoryFor = (_) async => null;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      debugSelectedTextCopyHandler = null;
      protection.debugReset();
    });
    _provider.contentLoader = (link) async => link.index2 == 100
        ? 'אחרון <sup class="footnote-marker">(149)</sup> תוכן (73)'
        : 'קטע רגיל';
    final tab = _bigGroupTab(100, group: 11);
    addTearDown(tab.dispose);
    await tester.pumpWidget(
      _wrap(
        _panel(
          tab,
          copyProfile: const TextDisplayProfile(
            anchorMarkers: MarkVisibility.hide,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('אחרון', findRichText: true), findsNothing);
    tester
        .widget<Focus>(
          find
              .descendant(
                of: find.bySubtype<SelectableRegion>().first,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is Focus &&
                      widget.focusNode?.debugLabel == 'SelectableRegion',
                ),
              )
              .first,
        )
        .focusNode!
        .requestFocus();
    await tester.pump();
    ({String plainText, String htmlText})? copied;
    debugSelectedTextCopyHandler = (value) => copied = value;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(copied, isNotNull);
    for (final text in [copied!.plainText, copied!.htmlText]) {
      expect(text, contains(_title(11)));
      expect(text, contains('אחרון תוכן (73)'));
      expect(text, isNot(contains('(149)')));
    }
    copied = null;
    final drag = tester.widget<SelectedTextDragRegion>(
      find.byType(SelectedTextDragRegion),
    );
    expect(drag.selectedText(), contains('(149)'));
    final dragged = await drag.captureContent(drag.selectedText()!)!();
    expect(copied, isNull);
    expect(dragged, isNotNull);
    for (final text in [dragged!.plainText, dragged.htmlText]) {
      expect(text, contains(_title(11)));
      expect(text, contains('אחרון תוכן (73)'));
      expect(text, isNot(contains('(149)')));
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final fullScreen in [false, true]) {
    testWidgets(
      'גרירה ממפרשי PDF כוללת בחירה מלאה עצלה והגבלת מו״ל (טאב: $fullScreen)',
      (tester) async {
        final tab = _bigGroupTab(100, group: 8);
        addTearDown(tab.dispose);
        final protection = BookProtectionRepository.instance;
        addTearDown(protection.debugReset);
        protection.debugRepositoryFor = (_) async =>
            _ProtectedCommentaryRepository(tab.activeCommentators.single);
        await tester.pumpWidget(_wrap(_panel(tab, isFullScreen: fullScreen)));
        await tester.pumpAndSettle();

        final dragFinder = find.byType(SelectedTextDragRegion);
        final drag = tester.widget<SelectedTextDragRegion>(dragFinder);
        final region = tester.state<SelectableRegionState>(
          find.descendant(
            of: dragFinder,
            matching: find.bySubtype<SelectableRegion>(),
          ),
        );
        region.selectAll();
        await tester.pump();
        final text = drag.selectedText()!;
        expect('טָהוֹר'.allMatches(text), hasLength(100));
        final protectedDrag = drag.captureContent(text)!;
        region.clearSelection();
        await tester.pump();
        expect(await protectedDrag(), isNull);

        protection.debugRepositoryFor = (_) async => null;
        region.selectAll();
        await tester.pump();
        final content = await drag.captureContent(drag.selectedText()!)!();
        expect('טָהוֹר'.allMatches(content!.plainText), hasLength(100));
      },
    );
  }

  for (final fullScreen in [false, true]) {
    testWidgets(
      'גרירת הטקסט הנבחר החוצה לא מוחקת את הבחירה במפרשי PDF (טאב: $fullScreen)',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final protection = BookProtectionRepository.instance;
        protection.debugRepositoryFor = (_) async => null;
        addTearDown(protection.debugReset);
        final tab = _bigGroupTab(3, group: 13);
        addTearDown(tab.dispose);
        await tester.pumpWidget(_wrap(_panel(tab, isFullScreen: fullScreen)));
        await tester.pumpAndSettle();
        await expectSelectedTextDragKeepsSelection(tester);
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  testWidgets('בחירה מלאה מעתיקה גם קטעים שטרם נבנו', (tester) async {
    final tab = _bigGroupTab(100);
    addTearDown(tab.dispose);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(_wrap(_panel(tab)));
    await tester.pumpAndSettle();
    final region = tester.state<SelectableRegionState>(
      find.bySubtype<SelectableRegion>().first,
    );
    region.selectAll();
    region.contextMenuButtonItems
        .firstWhere((item) => item.type == ContextMenuButtonType.copy)
        .onPressed!();
    await tester.pump();
    expect('טָהוֹר'.allMatches(copied!).length, 100);
    expect(
      find.byType(CommentaryContent, skipOffstage: false).evaluate().length,
      lessThan(40),
    );

    region.selectAll();
    tester
        .widget<ScrollablePositionedList>(find.byType(ScrollablePositionedList))
        .itemScrollController!
        .jumpTo(index: 85);
    await tester.pumpAndSettle();
    copied = null;
    region.contextMenuButtonItems
        .firstWhere((item) => item.type == ContextMenuButtonType.copy)
        .onPressed!();
    await tester.pump();
    expect('טָהוֹר'.allMatches(copied!).length, 100);
  });

  testWidgets('הגבלת רוחב מפרשי PDF מבטלת מדידה מחוץ למסך', (tester) async {
    final tab = _bigGroupTab(100);
    addTearDown(tab.dispose);
    await tester.pumpWidget(_wrap(_panel(tab)));
    await tester.pumpAndSettle();

    final list = find.byType(ScrollablePositionedList);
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

    await tester.pumpWidget(_wrap(_panel(tab, contentMaxWidth: 120)));
    await tester.pumpAndSettle();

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

  testWidgets('בחירה מלאה מתחלפת בבחירה חלקית native', (tester) async {
    final tab = _bigGroupTab(100, group: 7);
    addTearDown(tab.dispose);
    final copy = _ClipboardCapture(tester);
    await tester.pumpWidget(_wrap(_panel(tab)));
    await tester.pumpAndSettle();
    copy.selectAll();
    final region = copy.region;
    String? copied;
    final paragraph = find
        .descendant(
          of: find.byType(CommentaryContent).hitTestable().first,
          matching: find.byWidgetPredicate((widget) => widget is RichText),
        )
        .evaluate()
        .map((e) => e.renderObject)
        .whereType<RenderParagraph>()
        .firstWhere((p) => p.text.toPlainText().contains('טָהוֹר'));
    region.selectAll();
    final wordBox = paragraph
        .getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: 'דְּבֵין'.length),
        )
        .first
        .toRect();
    final gesture = await tester.startGesture(
      paragraph.localToGlobal(Offset(wordBox.right + 1, wordBox.center.dy)),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveTo(
      paragraph.localToGlobal(Offset(wordBox.left - 1, wordBox.center.dy)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.pumpAndSettle();
    await copy.copy();
    copied = copy.text;
    expect(copied, ' עָמֹק בֵּין דֵּהֶה טָהוֹר');
  });

  testWidgets('כיווץ מוחק בחירה ישנה ובחירה מלאה כוללת כותרת סגורה בלבד', (
    tester,
  ) async {
    final tab = _bigGroupTab(100);
    addTearDown(tab.dispose);
    final copy = _ClipboardCapture(tester);
    await tester.pumpWidget(_wrap(_panel(tab)));
    await tester.pumpAndSettle();
    copy.selectAll();
    tester
        .state<PdfCommentaryPanelState>(find.byType(PdfCommentaryPanel))
        .toggleAllExpanded();
    await tester.pumpAndSettle();
    await copy.copy();
    expect(copy.text, isNull);
    copy.selectAll();
    await copy.copy();
    expect(copy.text, _title(1));
    tester
        .state<PdfCommentaryPanelState>(find.byType(PdfCommentaryPanel))
        .toggleAllExpanded();
    await tester.pumpAndSettle();
    copy.selectAll();
    await copy.copy();
    expect('טָהוֹר'.allMatches(copy.text!).length, 100);
  });

  testWidgets('שינוי פרופיל מבטל בחירה ישנה ומעתיק את הניקוד המוצג', (
    tester,
  ) async {
    final tab = _bigGroupTab(100);
    addTearDown(tab.dispose);
    final copy = _ClipboardCapture(tester);
    await tester.pumpWidget(_wrap(_panel(tab)));
    await tester.pumpAndSettle();
    copy.selectAll();
    await tester.pumpWidget(
      _wrap(
        _panel(
          tab,
          profile: const TextDisplayProfile(nikud: MarkVisibility.hide),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await copy.copy();
    expect(copy.text, isNull);
    copy.selectAll();
    await copy.copy();
    expect('טהור'.allMatches(copy.text!).length, 100);
    expect(copy.text, isNot(contains('טָהוֹר')));
  });

  testWidgets('טעינה מאוחרת של טווח קודם אינה חוזרת להעתקה', (tester) async {
    final pending = Completer<String>();
    _provider.contentLoader = (_) => pending.future;
    final oldTab = _bigGroupTab(100, group: 2);
    final newTab = _bigGroupTab(3, group: 3);
    addTearDown(oldTab.dispose);
    addTearDown(newTab.dispose);
    final copy = _ClipboardCapture(tester);
    await tester.pumpWidget(_wrap(_panel(oldTab)));
    await tester.pumpAndSettle();
    copy.selectAll();
    await copy.copy();
    expect(copy.text, isNull);
    _provider.contentLoader = (_) async => 'תוכן חדש';
    await tester.pumpWidget(_wrap(_panel(newTab)));
    await tester.pumpAndSettle();
    pending.complete('תוכן ישן');
    await tester.pumpAndSettle();
    copy.selectAll();
    await copy.copy();
    expect('תוכן חדש'.allMatches(copy.text!).length, 3);
    expect(copy.text, isNot(contains('תוכן ישן')));
    expect(copy.text, contains(_title(3)));
    expect(copy.text, isNot(contains(_title(2))));
    expect(tester.takeException(), isNull);
  });

  testWidgets('קיצור מקלדת בוחר את כל הקבוצה ומעתיק טקסט HTML לפי הפרופיל', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    _provider.contentLoader = (_) async => '<b>יְהוָה</b> טָהוֹר<br>סוף';
    final tab = _bigGroupTab(100, group: 4);
    addTearDown(tab.dispose);
    final copy = _ClipboardCapture(tester);
    await tester.pumpWidget(
      _wrap(
        _panel(
          tab,
          profile: const TextDisplayProfile(nikud: MarkVisibility.hide),
        ),
      ),
    );
    await tester.pumpAndSettle();
    tester
        .widget<Focus>(
          find
              .descendant(
                of: find.bySubtype<SelectableRegion>().first,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is Focus &&
                      widget.focusNode?.debugLabel == 'SelectableRegion',
                ),
              )
              .first,
        )
        .focusNode!
        .requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await copy.copy();
    expect('יקוק טהור סוף'.allMatches(copy.text!).length, 100);
    expect(copy.text, isNot(contains('<b>')));
    expect(copy.text, isNot(contains('<br>')));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('בחירה בזמן טעינה זמינה כשהתוכן מגיע ללא בחירה חוזרת', (
    tester,
  ) async {
    final pending = Completer<String>();
    _provider.contentLoader = (_) => pending.future;
    final tab = _bigGroupTab(100, group: 5);
    addTearDown(tab.dispose);
    final copy = _ClipboardCapture(tester);
    await tester.pumpWidget(_wrap(_panel(tab)));
    await tester.pumpAndSettle();
    copy.selectAll();
    final container = tester.widget<SelectionContainer>(
      find
          .ancestor(
            of: find.byType(ScrollablePositionedList),
            matching: find.byType(SelectionContainer),
          )
          .first,
    );
    expect(container.delegate!.getSelectedContent(), isNull);
    pending.complete('טקסט נטען');
    await tester.pumpAndSettle();
    await copy.copy();
    expect('טקסט נטען'.allMatches(copy.text!).length, 100);
    expect(tester.takeException(), isNull);
  });

  for (final (key, shortcut) in [
    (LogicalKeyboardKey.keyR, null),
    (LogicalKeyboardKey.arrowUp, 'ctrl+shift+arrowup'),
    (LogicalKeyboardKey.arrowDown, 'ctrl+shift+arrowdown'),
  ]) {
    testWidgets(
      'קיצור ${key.keyLabel} מדווח על בחירה במפרש PDF (issue #2678)',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        ShortcutHelper.isMacForTesting = false;
        addTearDown(() {
          debugDefaultTargetPlatformOverride = null;
          ShortcutHelper.isMacForTesting = null;
        });
        final previous = Settings.getValue<String>(
          ShortcutValidator.reportErrorKey,
        );
        await Settings.setValue(ShortcutValidator.reportErrorKey, shortcut);
        addTearDown(
          () => Settings.setValue(ShortcutValidator.reportErrorKey, previous),
        );
        final tab = _bigGroupTab(1, group: 9);
        addTearDown(tab.dispose);
        final outerKeys = <LogicalKeyboardKey>[];
        final outerFocus = FocusNode();
        addTearDown(outerFocus.dispose);
        await tester.pumpWidget(
          _wrap(
            KeyboardListener(
              focusNode: outerFocus,
              onKeyEvent: (e) {
                if (e is KeyDownEvent) outerKeys.add(e.logicalKey);
              },
              child: _panel(tab),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.textContaining('טָהוֹר'),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(kDoubleTapTimeout);
        _ClipboardCapture(tester).selectAll();
        await tester.pump();
        final modifier = ShortcutHelper.usesMacModifiers
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(modifier);
        await tester.pump();
        expect(outerKeys, isNot(contains(key)));
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  testWidgets('PageDown גולל מסך בחלונית המפרשים של PDF (issue #3272)', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final tab = _bigGroupTab(300);
    addTearDown(tab.dispose);
    await tester.pumpWidget(_wrap(_panel(tab)));
    await tester.pumpAndSettle();
    await tester.tap(
      find.textContaining('טָהוֹר').first,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    final position = tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(ScrollablePositionedList).first,
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    final before = position.pixels;
    final page = position.viewportDimension * 0.8;

    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(position.pixels - before, closeTo(page, 1));

    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    await tester.pumpAndSettle();
    expect(position.pixels, closeTo(before, 1));
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  group('כותרת זהה לקודמת מוסתרת בחלונית המפרשים של PDF (#7621)', () {
    // אותו כלל של התצוגה הטקסטואלית (#5098): הראשון ברצף שומר את כותרתו.
    Future<PdfBookTab> pumpTitles(
      WidgetTester tester,
      List<({int group, String ref, int? anchor})> entries,
    ) async {
      final tab = PdfBookTab(
        book: PdfBook(title: 'ספר בדיקה', path: '/books/ספר בדיקה.pdf'),
        pageNumber: 1,
      );
      addTearDown(tab.dispose);
      tab.currentTextLineNumber = 10;
      tab.currentTextLineNumberEnd = 40;
      tab.links = [
        for (final (i, entry) in entries.indexed)
          Link(
            heRef: '${_title(entry.group)}, ${entry.ref}',
            index1: 12,
            path2: '${_title(entry.group)}.txt',
            index2: i + 1,
            connectionType: 'COMMENTARY',
            targetCategoryId: 1,
            targetFileType: 'txt',
            anchorStart: entry.anchor,
            anchorLabel: entry.anchor == null ? null : 'ז',
          ),
      ];
      final groupIds = {for (final entry in entries) entry.group};
      tab.activeCommentators = {for (final g in groupIds) _title(g)};
      await tester.pumpWidget(
        _wrap(
          PdfCommentaryPanel(
            tab: tab,
            linksCount: tab.links.length,
            openBookCallback: (_) {},
            fontSize: 16,
            commentaryGroupsLoader: (links) async => [
              for (final g in groupIds)
                LinkGroup(
                  bookTitle: _title(g),
                  links: [
                    for (final link in links)
                      if (link.path2 == '${_title(g)}.txt') link,
                  ],
                ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tab;
    }

    Finder itemTitle(int group, String ref) =>
        find.text('${_title(group)}, $ref');

    testWidgets('שלושה קטעים רצופים באותה כתובת — כותרת אחת', (tester) async {
      await pumpTitles(tester, [
        (group: 41, ref: 'ל', anchor: null),
        (group: 41, ref: 'ל', anchor: null),
        (group: 41, ref: 'ל', anchor: null),
      ]);
      expect(find.byType(CommentaryContent), findsNWidgets(3));
      expect(itemTitle(41, 'ל'), findsOneWidget);
    });

    testWidgets('כתובת שונה מוצגת, וחזרה לכתובת קודמת מוצגת שוב', (
      tester,
    ) async {
      await pumpTitles(tester, [
        (group: 42, ref: 'ל', anchor: null),
        (group: 42, ref: 'ל', anchor: null),
        (group: 42, ref: 'לא', anchor: null),
        (group: 42, ref: 'ל', anchor: null),
      ]);
      expect(itemTitle(42, 'ל'), findsNWidgets(2));
      expect(itemTitle(42, 'לא'), findsOneWidget);
    });

    testWidgets('מפרש אחר — הקטע הראשון שלו תמיד עם כותרת', (tester) async {
      await pumpTitles(tester, [
        (group: 43, ref: 'ל', anchor: null),
        (group: 43, ref: 'ל', anchor: null),
        (group: 44, ref: 'ל', anchor: null),
        (group: 44, ref: 'ל', anchor: null),
      ]);
      expect(itemTitle(43, 'ל'), findsOneWidget);
      expect(itemTitle(44, 'ל'), findsOneWidget);
    });

    testWidgets('כותרת מוסתרת משאירה את אות העוגן', (tester) async {
      final tab = await pumpTitles(tester, [
        (group: 45, ref: 'ל', anchor: null),
        (group: 45, ref: 'ל', anchor: 3),
      ]);
      expect(itemTitle(45, 'ל'), findsOneWidget);
      expect(
        find.textContaining('${_title(45)}, ל'),
        findsOneWidget,
        reason: 'הכותרת המלאה אינה חוזרת גם לצד אות העוגן',
      );
      expect(find.text(anchorMarkerText(tab.links[1])!), findsOneWidget);
    });

    testWidgets('קטע שפותח באות העוגן שלו — האות אינה חוזרת בכותרת (#7824)', (
      tester,
    ) async {
      _provider.contentLoader = (_) async => '(ז) אחרונים: וכן כתב';
      final clipboard = _ClipboardCapture(tester);
      final tab = await pumpTitles(tester, [
        (group: 47, ref: 'ל', anchor: null),
        (group: 47, ref: 'ל', anchor: 3),
      ]);
      expect(itemTitle(47, 'ל'), findsOneWidget);
      expect(find.text(anchorMarkerText(tab.links[1])!), findsNothing);
      clipboard.selectAll();
      await clipboard.copy();
      expect('(ז)'.allMatches(clipboard.text!), hasLength(2));
    });

    testWidgets('העתקת הכל כוללת את הכותרת החוזרת פעם אחת בלבד', (
      tester,
    ) async {
      final clipboard = _ClipboardCapture(tester);
      await pumpTitles(tester, [
        (group: 46, ref: 'ל', anchor: null),
        (group: 46, ref: 'ל', anchor: null),
        (group: 46, ref: 'ל', anchor: null),
        (group: 46, ref: 'לא', anchor: null),
      ]);
      clipboard.selectAll();
      await clipboard.copy();
      final copied = clipboard.text!;
      expect('טָהוֹר'.allMatches(copied), hasLength(4));
      expect('${_title(46)}, ל\n'.allMatches(copied), hasLength(1));
      expect(copied, contains('${_title(46)}, לא'));
    });
  });

  group('רשימת המפרשים של PDF בונה רק את מה שעל המסך (#844)', () {
    testWidgets('קבוצה גדולה ופתוחה אינה בונה את כל הקטעים', (tester) async {
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tab = _bigGroupTab(300);
      addTearDown(tab.dispose);
      await tester.pumpWidget(_wrap(_panel(tab)));
      await tester.pumpAndSettle();

      final built = find
          .byType(CommentaryContent, skipOffstage: false)
          .evaluate()
          .length;
      expect(built, greaterThan(0));
      expect(built, lessThan(40));
    });

    testWidgets('"כווץ הכל" ו"הרחב הכל" משאירים בתצוגה את הקבוצה העליונה', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tab = _manyGroupsTab(groups: 60, perGroup: 5);
      addTearDown(tab.dispose);
      await tester.pumpWidget(
        _wrap(
          PdfCommentaryPanel(
            tab: tab,
            linksCount: tab.links.length,
            openBookCallback: (_) {},
            fontSize: 16,
            commentaryGroupsLoader: (links) async => [
              for (var g = 1; g <= 60; g++)
                LinkGroup(
                  bookTitle: _title(g),
                  links: [
                    for (final link in links)
                      if (link.path2 == '${_title(g)}.txt') link,
                  ],
                ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.dragUntilVisible(
        find.text(_title(20)),
        find.byType(ScrollablePositionedList).first,
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();

      tester
          .state<PdfCommentaryPanelState>(find.byType(PdfCommentaryPanel))
          .toggleAllExpanded();
      await tester.pumpAndSettle();

      expect(find.text(_title(20)).hitTestable(), findsOneWidget);

      tester
          .state<PdfCommentaryPanelState>(find.byType(PdfCommentaryPanel))
          .toggleAllExpanded();
      await tester.pumpAndSettle();

      expect(find.text(_title(20)).hitTestable(), findsOneWidget);
    });
  });

  testWidgets('הקלדה בחיפוש אינה גוזרת מחדש את מפתחות כל המפרשים (perf)', (
    tester,
  ) async {
    const count = 300;
    final tab = _bigGroupTab(count);
    addTearDown(tab.dispose);
    tab.links = [
      for (final link in tab.links)
        _CountingLink(
          heRef: link.heRef,
          index1: link.index1,
          path2: link.path2,
          index2: link.index2,
          connectionType: link.connectionType,
          targetCategoryId: link.targetCategoryId,
          targetFileType: link.targetFileType,
        ),
    ];
    final search = TextEditingController();
    addTearDown(search.dispose);
    await tester.pumpWidget(
      _wrap(
        PdfCommentaryPanel(
          displayProfile: TextDisplayProfile.defaults,
          tab: tab,
          linksCount: tab.links.length,
          openBookCallback: (_) {},
          fontSize: 16,
          externalSearchController: search,
          commentaryGroupsLoader: (links) async => [
            LinkGroup(bookTitle: tab.activeCommentators.single, links: links),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    _CountingLink.index1Reads = 0;
    search.text = 'טהור';
    await tester.pump();

    // רק הפריטים הבנויים גוזרים את מפתחם, ולא כל מפרשי הקטע.
    expect(_CountingLink.index1Reads, lessThan(count));
    await tester.pumpAndSettle();
  });
}

/// סופר קריאות של [index1], שממנו נגזר מפתח הפריט.
class _CountingLink extends Link {
  _CountingLink({
    required super.heRef,
    required super.index1,
    required super.path2,
    required super.index2,
    required super.connectionType,
    super.targetCategoryId,
    super.targetFileType,
  });

  static int index1Reads = 0;

  @override
  int get index1 {
    index1Reads++;
    return super.index1;
  }
}

/// [groups] commentators with [perGroup] commentaries each.
PdfBookTab _manyGroupsTab({required int groups, required int perGroup}) {
  final tab = PdfBookTab(
    book: PdfBook(title: 'ספר בדיקה', path: '/books/ספר בדיקה.pdf'),
    pageNumber: 1,
  );
  tab.currentTextLineNumber = 10;
  tab.currentTextLineNumberEnd = 40;
  tab.links = [
    for (var g = 1; g <= groups; g++)
      for (var i = 1; i <= perGroup; i++)
        Link(
          // Unlike the group header, so the header text is found once.
          heRef: '${_title(g)}, $i',
          index1: 12,
          path2: '${_title(g)}.txt',
          index2: i,
          connectionType: 'COMMENTARY',
          targetCategoryId: 1,
          targetFileType: 'txt',
        ),
  ];
  tab.activeCommentators = {for (var g = 1; g <= groups; g++) _title(g)};
  return tab;
}

PdfCommentaryPanel _panel(
  PdfBookTab tab, {
  TextDisplayProfile profile = TextDisplayProfile.defaults,
  double? contentMaxWidth,
  TextDisplayProfile? copyProfile,
  bool isFullScreen = false,
}) => PdfCommentaryPanel(
  displayProfile: profile,
  copyDisplayProfile: copyProfile,
  isFullScreen: isFullScreen,
  tab: tab,
  linksCount: tab.links.length,
  openBookCallback: (_) {},
  fontSize: 16,
  contentMaxWidth: contentMaxWidth,
  commentaryGroupsLoader: (links) async => [
    LinkGroup(bookTitle: tab.activeCommentators.single, links: links),
  ],
);

class _ProtectedCommentaryRepository extends Fake implements SeforimRepository {
  _ProtectedCommentaryRepository(this.title);

  final String title;

  @override
  Future<BookProtectionTables> getBookProtectionTables() async => (
    levels: {1: 2},
    banners: <int, String>{},
    booksByTitle: <String, List<({int id, int? categoryId})>>{
      title: [(id: 1, categoryId: 1)],
    },
  );
}

/// One commentator with [count] commentaries on the shown range, each with
/// its own reference (and so its own title).
PdfBookTab _bigGroupTab(int count, {int group = 1}) {
  final tab = PdfBookTab(
    book: PdfBook(title: 'ספר בדיקה', path: '/books/ספר בדיקה.pdf'),
    pageNumber: 1,
  );
  tab.currentTextLineNumber = 10;
  tab.currentTextLineNumberEnd = 40;
  tab.links = [
    for (var i = 1; i <= count; i++)
      Link(
        // כתובת שונה לכל קטע: כותרת זהה לקודמת מוסתרת (#7621).
        heRef: '${_title(group)}, $i',
        index1: 12,
        path2: '${_title(group)}.txt',
        index2: i,
        connectionType: 'COMMENTARY',
        targetCategoryId: 1,
        targetFileType: 'txt',
      ),
  ];
  tab.activeCommentators = {_title(group)};
  return tab;
}

Widget _wrap(Widget child) => MaterialApp(
  home: MultiBlocProvider(
    providers: [
      BlocProvider<SettingsBloc>.value(value: StubSettingsBloc()),
      BlocProvider<PersonalNotesBloc>.value(value: _FakePersonalNotesBloc()),
    ],
    child: Scaffold(body: child),
  ),
);

class _FakePersonalNotesBloc
    extends Bloc<PersonalNotesEvent, PersonalNotesState>
    implements PersonalNotesBloc {
  _FakePersonalNotesBloc()
    : super(
        const PersonalNotesState(
          isLoading: false,
          bookId: '',
          locatedNotes: [],
          missingNotes: [],
          errorMessage: null,
          filteredLocatedNotes: [],
          filteredMissingNotes: [],
        ),
      ) {
    on<PersonalNotesEvent>((_, _) {});
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeLibraryProvider implements LibraryProvider {
  Future<String> Function(Link)? contentLoader;
  @override
  String get displayName => 'Fake';

  @override
  bool get isInitialized => true;

  @override
  int get priority => 0;

  @override
  String get providerId => 'fake';

  @override
  String get sourceIndicator => 'T';

  @override
  Future<Library> buildLibraryCatalog(
    Map<String, Map<String, dynamic>> metadata,
    String rootPath,
  ) async {
    throw UnimplementedError();
  }

  @override
  Future<List<Link>> getAllLinksForBook(
    String title,
    int categoryId,
    String fileType,
  ) async => const [];

  @override
  Future<Set<String>> getAvailableBookTitles() async => const {};

  @override
  Future<String?> getBookText(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => null;

  @override
  Future<List<TocEntry>?> getBookToc(
    String title,
    int categoryId,
    String fileType, {
    BookSource preferSource = BookSource.official,
  }) async => const [];

  @override
  Future<String> getLinkContent(Link link) async => contentLoader != null
      ? await contentLoader!(link)
      : 'דְּבֵין עָמֹק בֵּין דֵּהֶה טָהוֹר.';

  @override
  Future<bool> hasBook(String title, int categoryId, String fileType) async =>
      title.startsWith(_commentatorPrefix);

  @override
  Future<void> initialize() async {}

  @override
  Future<Map<String, List<Book>>> loadBooks(
    Map<String, Map<String, dynamic>> metadata,
  ) async => const {};
}

class _ClipboardCapture {
  _ClipboardCapture(this.tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          text = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
  }
  final WidgetTester tester;
  String? text;
  SelectableRegionState get region => tester.state<SelectableRegionState>(
    find.bySubtype<SelectableRegion>().first,
  );
  void selectAll() => region.selectAll();
  Future<void> copy() async {
    text = null;
    final actions = region.contextMenuButtonItems.where(
      (item) => item.type == ContextMenuButtonType.copy,
    );
    if (actions.isNotEmpty) actions.first.onPressed!();
    await tester.pump();
  }
}
