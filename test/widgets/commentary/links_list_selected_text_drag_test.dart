import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:irondash_message_channel/irondash_message_channel.dart';
import 'package:otzaria/book_protection/models/book_protection.dart';
import 'package:otzaria/book_protection/repository/book_protection_repository.dart';
import 'package:otzaria/divine_names/repository/divine_names_repository.dart';
import 'package:otzaria/migration/database/repository/seforim_repository.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/text_book/repository/book_notes_repository.dart';
import 'package:otzaria/text_book/view/selection/selected_text_copy.dart';
import 'package:otzaria/text_book/view/selection/selected_text_drag.dart';
import 'package:otzaria/text_display/models/text_display_profile.dart';
import 'package:otzaria/widgets/commentary/links_list_view.dart';
import 'package:otzaria/widgets/commentary/panel_anchor_links.dart';
import 'package:super_native_extensions/src/native/context.dart';

import '../../test_helpers/selected_text_drag_keeps_selection.dart';
import '../../test_helpers/stub_settings_bloc.dart';

class _Link extends Link {
  _Link(
    String title, {
    this.sourceLines = const ['תוכן קישור לגרירה החוצה'],
    this.invalidMapping = false,
  }) : super(
         heRef: '$title, א',
         index1: 1,
         path2: title,
         index2: 1,
         index2End: sourceLines.length == 1 ? null : sourceLines.length,
         targetBookId: 1,
         connectionType: LinkTypes.mesoratHashas,
       );

  final List<String> sourceLines;
  final bool invalidMapping;
  int sourceReads = 0;

  @override
  Future<String> get content => Future.value(sourceLines.join('<br>'));

  @override
  Future<List<LinkContentLine>> get contentLines async {
    sourceReads++;
    return [
      for (var i = 0; i < sourceLines.length; i++)
        (lineIndex: invalidMapping ? i + 1 : i, content: sourceLines[i]),
    ];
  }

  @override
  Future<String> get displayReference => Future.value(fallbackDisplayReference);
}

class _ProtectedRepository extends Fake implements SeforimRepository {
  @override
  Future<BookProtectionTables> getBookProtectionTables() async => (
    levels: {1: 2},
    banners: <int, String>{},
    booksByTitle: <String, List<({int id, int? categoryId})>>{},
  );
}

Future<void> _openLinks(WidgetTester tester, List<Link> links) async {
  final settings = StubSettingsBloc();
  addTearDown(settings.close);
  CommentaryService.seedEraCache({
    for (final link in links) link.path2: CommentaryEra.other,
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: TargetPlatform.windows),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: BlocProvider<SettingsBloc>.value(
          value: settings,
          child: Scaffold(
            body: LinksListView(
              displayProfile: const TextDisplayProfile(
                anchorMarkers: MarkVisibility.hide,
              ),
              copyDisplayProfile: const TextDisplayProfile(
                punctuation: MarkVisibility.hide,
              ),
              links: links,
              chipSourceLinks: links,
              openBookTitle: 'ספר מקור',
              selectedLinkTypes: const {},
              onSelectedLinkTypesChanged: (_) {},
              openBookCallback: (_) {},
              fontSize: 16,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  for (final link in links) {
    await tester.tap(
      find.descendant(
        of: find.byType(ExpansionTile),
        matching: find.text(link.path2),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Offset _textPoint(WidgetTester tester, String word) {
  final paragraphs = tester.renderObjectList<RenderParagraph>(
    find.descendant(
      of: find.byType(PanelAnchoredText),
      matching: find.byWidgetPredicate((widget) => widget is RichText),
    ),
  );
  for (final paragraph in paragraphs) {
    final offset = paragraph.text.toPlainText().indexOf(word);
    if (offset < 0) continue;
    final box = paragraph
        .getBoxesForSelection(
          TextSelection(baseOffset: offset, extentOffset: offset + word.length),
        )
        .first;
    return paragraph.localToGlobal(box.toRect().center);
  }
  throw StateError('Missing rendered word: $word');
}

/// גרירת טקסט נבחר החוצה (#3921) חסרה גם בחלונית הקישורים (issue #6780).
void main() {
  final channel = MockMessageChannelContext();
  setContextOverride(channel);
  final payloads = <String>[];
  channel.registerMockMethodCallHandler('DataProviderManager', (call) {
    if (call.method == 'registerDataProvider') {
      final representations =
          (call.arguments as Map)['representations'] as Iterable;
      payloads.add((representations.first as Map)['data'] as String);
      throw StateError('Stop after capturing drag payload');
    }
    return null;
  });
  final notes = BookNotesRepository.instance;
  final names = DivineNamesRepository.instance;
  setUp(() {
    BookProtectionRepository.instance.debugRepositoryFor = (_) async => null;
    notes.debugIsDatabaseBook = (_, {categoryId, fileType}) async => false;
    names.debugIsDatabaseBook = (_, {categoryId, fileType}) async => false;
  });
  tearDown(() {
    BookProtectionRepository.instance.debugReset();
    notes.debugIsDatabaseBook = null;
    names.debugIsDatabaseBook = null;
    notes.clear();
    names.clear();
    debugSelectedTextCopyHandler = null;
  });
  tearDown(CommentaryService.clearEraCache);

  testWidgets('טקסט נבחר בקישור פתוח נגרר החוצה כמו בקורא', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await _openLinks(tester, [_Link('ספר קישור')]);

    final regionFinder = find.byType(SelectedTextDragRegion);
    expect(
      regionFinder,
      findsOneWidget,
      reason: 'חלונית הקישורים צריכה לאפשר גרירה החוצה כמו הקורא',
    );
    tester
        .state<SelectableRegionState>(
          find.descendant(
            of: regionFinder,
            matching: find.bySubtype<SelectableRegion>(),
          ),
        )
        .selectAll();
    await tester.pumpAndSettle();
    final region = tester.widget<SelectedTextDragRegion>(regionFinder);
    final selected = region.selectedText();
    expect(selected, contains('תוכן קישור לגרירה'));
    final prepare = region.captureContent(selected!)!;
    final content = await tester.runAsync(prepare);
    debugDefaultTargetPlatformOverride = null;
    expect(content?.plainText, contains('תוכן קישור לגרירה'));
  });

  testWidgets('תפריט של קישור אחר אינו משתמש בבחירה שבוטלה', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final first = _Link('מקור ראשון', sourceLines: ['סימון']);
    final second = _Link('מקור שני', sourceLines: ['סימון יעד']);
    await _openLinks(tester, [first, second]);

    final firstBody = find.byWidgetPredicate(
      (widget) => widget is PanelAnchoredText && widget.link == first,
    );
    final firstRegion = tester.state<SelectableRegionState>(
      find.ancestor(
        of: firstBody,
        matching: find.bySubtype<SelectableRegion>(),
      ),
    );
    firstRegion.widget.focusNode?.requestFocus();
    firstRegion.selectAll();
    await tester.pumpAndSettle();

    final regions = tester.widgetList<SelectedTextDragRegion>(
      find.byType(SelectedTextDragRegion),
    );
    expect(
      regions.map((region) => region.selectedText()),
      unorderedEquals([
        'סימון',
        null,
      ]),
    );

    final right = await tester.startGesture(
      _textPoint(tester, 'יעד'),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await tester.pump(const Duration(milliseconds: 200));
    await right.up();
    await tester.pumpAndSettle();

    expect(regions.map((region) => region.selectedText()), [null, null]);
    expect(find.byTooltip('חיפוש "סימון" בכל הספרים'), findsNothing);
    expect(find.byTooltip('חיפוש בכל הספרים'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('גרירת הטקסט הנבחר החוצה לא מוחקת את הבחירה בקישור', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await _openLinks(tester, [_Link('ספר קישור לשימור בחירה')]);
    await expectSelectedTextDragKeepsSelection(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final invalidMapping in [false, true]) {
    testWidgets(
      'גרירת בחירה חלקית מקישור מוגן עם מיפוי לא תקין: $invalidMapping',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        BookProtectionRepository.instance.debugRepositoryFor = (_) async =>
            _ProtectedRepository();
        payloads.clear();
        final link = _Link(
          'קישור מוגן',
          sourceLines: [
            'ראשית<br>אמצע!<br>סיום',
            for (var i = 1; i <= BookProtection.copySegmentLimit; i++)
              'המשך $i',
          ],
          invalidMapping: invalidMapping,
        );
        var clipboardWrites = 0;
        debugSelectedTextCopyHandler = (_) => clipboardWrites++;
        await _openLinks(tester, [link]);
        // The link view also reads source lines when loading its annotations.
        final initialSourceReads = link.sourceReads;

        final select = await tester.startGesture(
          _textPoint(tester, 'ראשית'),
          kind: PointerDeviceKind.mouse,
        );
        await select.moveTo(_textPoint(tester, 'סיום'));
        await tester.pump();
        await select.up();
        await tester.pump(const Duration(milliseconds: 600));
        final region = tester.widget<SelectedTextDragRegion>(
          find.byType(SelectedTextDragRegion),
        );
        expect(region.selectedText(), contains('אמצע!'));
        expect(region.selectedText(), isNot(contains('המשך')));

        final drag = await tester.startGesture(
          _textPoint(tester, 'אמצע'),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(link.sourceReads, initialSourceReads);
        expect(payloads, isEmpty);
        await drag.moveBy(const Offset(-24, 0));
        await tester.pump();
        await drag.up();
        await tester.pump();

        expect(link.sourceReads, initialSourceReads + 1);
        expect(clipboardWrites, 0);
        if (invalidMapping) {
          expect(payloads, isEmpty);
        } else {
          expect(payloads, hasLength(1));
          expect(payloads.single, contains('אמצע'));
          expect(payloads.single, isNot(contains('!')));
        }
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
}
