import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/models/link_types.dart';
import 'package:otzaria/models/links.dart';
import 'package:otzaria/text_book/utils/reader_menu_entries.dart';
import 'package:otzaria/widgets/misc/app_context_menu.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';

Link _link(
  String reference,
  String type, {
  int? anchorStart,
  List<LinkAnchorSpan> anchorSpans = const [],
  int? linkedAnchorStart,
}) => Link(
  heRef: reference,
  index1: 159,
  path2: reference,
  index2: 1,
  connectionType: type,
  anchorStart: anchorStart,
  anchorSpans: anchorSpans,
  linkedAnchorStart: linkedAnchorStart,
);

List<AppContextMenuEntry> _entries(
  List<Link> links, {
  bool isLoading = false,
  AppContextMenuEntry? openPaneEntry,
  void Function(Link)? onOpenLink,
}) => buildParagraphLinksMenuChildren(
  links: links,
  isLoading: isLoading,
  removeNikud: false,
  removePunctuation: false,
  maxFontSize: 18,
  openPaneEntry: openPaneEntry,
  onOpenLink: onOpenLink ?? (_) {},
);

List<String> _labels(List<AppContextMenuEntry> entries) => [
  for (final entry in entries) entry.isDivider ? '—' : entry.label!,
];

void main() {
  tearDown(LinkPreviewOverlay.dismiss);

  test('בית יוסף או״ח ח:ו:א מפריד בסיס, מובאות מעוגנות ויתר הקישורים', () {
    final kiddushin = _link('קידושין כט:', LinkTypes.linker, anchorStart: 0);
    final shabbatCitation = _link(
      'שבת קנו:',
      LinkTypes.linker,
      anchorSpans: const [LinkAnchorSpan(start: 15, end: 23)],
    );
    final shabbatRelated = _link('שבת קנו:', LinkTypes.related);
    final tur = _link('טור אורח חיים ח:א', LinkTypes.source);
    final benIshHai = _link('בן איש חי שנה א נח ט:א', LinkTypes.other);
    final input = List<Link>.unmodifiable([
      kiddushin,
      shabbatRelated,
      shabbatCitation,
      tur,
      benIshHai,
    ]);
    final opened = <Link>[];
    final entries = _entries(input, onOpenLink: opened.add);

    expect(_labels(entries), [
      'טור אורח חיים ח:א',
      '—',
      'קידושין כט:',
      'שבת קנו:',
      '—',
      'שבת קנו:',
      'בן איש חי שנה א נח ט:א',
    ]);
    for (final entry in entries.where((entry) => !entry.isDivider)) {
      expect(entry.hoverPreviewBuilder, isNotNull);
      entry.onTap!();
    }
    expect(opened, [
      tur,
      kiddushin,
      shabbatCitation,
      shabbatRelated,
      benIshHai,
    ]);
    expect(input, [kiddushin, shabbatRelated, shabbatCitation, tur, benIshHai]);
    expect(shabbatRelated.connectionType, LinkTypes.related);
    expect(benIshHai.connectionType, LinkTypes.other);
  });

  test('LINKER הפוך או מה־SDK ללא עוגן מקומי נשאר בקישורים הנוספים', () {
    final incoming = _link('קישור נכנס', LinkTypes.linker);
    final targetAnchor = _link(
      'עוגן בצד המקושר',
      LinkTypes.linker,
      linkedAnchorStart: 0,
    );
    final local = _link('הפניה בטקסט', LinkTypes.linker, anchorStart: 0);
    final related = _link('זיקה', LinkTypes.related, anchorStart: 4);
    expect(_labels(_entries([incoming, targetAnchor, related, local])), [
      'הפניה בטקסט',
      '—',
      'קישור נכנס',
      'עוגן בצד המקושר',
      'זיקה',
    ]);
  });

  test('סוגים מנורמלים בלי שינוי בערך המקורי', () {
    final source = _link('מקור', ' source ');
    final citation = _link('מובאה', 'linker', anchorStart: 2);
    final unknown = _link('אחר', 'custom-type', anchorStart: 7);
    expect(_labels(_entries([unknown, citation, source])), [
      'מקור',
      '—',
      'מובאה',
      '—',
      'אחר',
    ]);
    expect(source.connectionType, ' source ');
  });

  for (var mask = 0; mask < 8; mask++) {
    test('מפרידים רק בין קבוצות מלאות, צירוף $mask', () {
      final links = [
        if (mask & 1 != 0) _link('בסיס', LinkTypes.source),
        if (mask & 2 != 0) _link('מובאה', LinkTypes.linker, anchorStart: 3),
        if (mask & 4 != 0) _link('קישור', LinkTypes.reference),
      ];
      final entries = _entries(links.reversed.toList());
      expect(entries.where((entry) => !entry.isDivider).length, links.length);
      expect(
        entries.where((entry) => entry.isDivider).length,
        links.isEmpty ? 0 : links.length - 1,
      );
      if (entries.isNotEmpty) {
        expect(entries.first.isDivider, isFalse);
        expect(entries.last.isDivider, isFalse);
      }
      expect(
        entries.where((entry) => !entry.isDivider).map((entry) => entry.label),
        links.map((link) => link.heRef),
      );
    });
  }

  test('סדר הקלט נשמר בתוך כל קבוצה, כולל שני מקורות', () {
    final links = [
      _link('אחר ב', LinkTypes.other),
      _link('מקור ב', LinkTypes.source),
      _link('מובאה ב', LinkTypes.linker, anchorStart: 9),
      _link('אחר א', LinkTypes.other),
      _link('מובאה א', LinkTypes.linker, anchorStart: 1),
      _link('מקור א', LinkTypes.source),
    ];
    expect(_labels(_entries(links)), [
      'מקור ב',
      'מקור א',
      '—',
      'מובאה ב',
      'מובאה א',
      '—',
      'אחר ב',
      'אחר א',
    ]);
  });

  test('פתיחת חלונית קודמת לקבוצות בלי מפריד נוסף או קבוצה ריקה', () {
    expect(
      _labels(
        _entries(
          [_link('קישור', LinkTypes.other)],
          openPaneEntry: const AppContextMenuEntry(label: 'פתח חלונית'),
        ),
      ),
      ['פתח חלונית', '—', 'קישור'],
    );
    final loading = _entries([], isLoading: true);
    expect(loading.single.enabled, isFalse);
    expect(loading.single.isDivider, isFalse);
  });

  for (final direction in TextDirection.values) {
    testWidgets('תפריט מקובץ שומר פתיחה ו־Escape ב־$direction', (
      tester,
    ) async {
      final key = GlobalKey<AppContextMenuRegionState>();
      final focus = FocusNode();
      addTearDown(focus.dispose);
      final source = _link('מקור', LinkTypes.source);
      final citation = _link('מובאה', LinkTypes.linker, anchorStart: 0);
      final other = _link('קישור נוסף', LinkTypes.other);
      final opened = <Link>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: direction,
            child: Scaffold(
              body: Focus(
                focusNode: focus,
                autofocus: true,
                child: AppContextMenuRegion(
                  key: key,
                  menuBuilder: (_, _) => [
                    AppContextMenuEntry(
                      label: 'קישורים',
                      children: _entries(
                        [other, citation, source],
                        onOpenLink: opened.add,
                      ),
                    ),
                  ],
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      );
      await key.currentState!.openMenuAt(const Offset(100, 60));
      await tester.pumpAndSettle();
      await tester.tap(find.text('קישורים'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('מקור')).dy,
        lessThan(tester.getTopLeft(find.text('מובאה')).dy),
      );
      expect(
        tester.getTopLeft(find.text('מובאה')).dy,
        lessThan(tester.getTopLeft(find.text('קישור נוסף')).dy),
      );
      expect(focus.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('מקור'), findsNothing);
      expect(find.text('קישורים'), findsOneWidget);
      await tester.tap(find.text('קישורים'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('מובאה'));
      await tester.pumpAndSettle();
      expect(opened, [citation]);
      expect(focus.hasPrimaryFocus, isTrue);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
