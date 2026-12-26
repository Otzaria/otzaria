import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/pdf_book/view/pdf_zoom_bar.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_header.dart';
import 'package:otzaria/widgets/layout/result_card_frame.dart';
import 'package:otzaria/widgets/layout/tool_result_card_shell.dart';
import 'package:otzaria/widgets/lists/items_list_view.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';

import 'density_harness.dart';

/// כותרות ארוכות, עצים עמוקים, RTL/LTR והגדלת טקסט: המצומצם לא מוסיף גלישה
/// שאין ברגיל, ולא חותך טקסט לגובה.
const _long =
    'שולחן ערוך חושן משפט עם נושאי כליו ופירושי האחרונים הארוכים מאוד מאוד';

Map<String, Widget Function()> _gallery() => {
  'tileDeep': () => NavTreeTile.category(
    title: _long,
    level: 10,
    hasChildren: true,
    count: 1234,
    onTap: () {},
    onToggleExpand: () {},
  ),
  'tileBook': () =>
      NavTreeTile.book(title: _long, level: 3, count: 12, onTap: () {}),
  'tileSub': () =>
      NavTreeTile(title: _long, subtitle: _long, level: 0, onTap: () {}),
  'heading': () => NavTreeTile.heading(
    title: _long,
    level: 4,
    hasChildren: true,
    onTap: () {},
    onToggleExpand: () {},
  ),
  'header': () => NavTreeHeader(
    title: _long,
    count: 1234,
    onTap: () {},
    onClearFilter: () {},
  ),
  'header2': () => const NavTreeHeader(title: _long, count: 1234),
  'content': () => NavTreeContentRow(onTap: () {}, child: const Text(_long)),
  'zoom': () => Center(
    child: PdfZoomBar(
      currentZoom: 1,
      onZoomIn: () {},
      onZoomOut: () {},
      onResetZoom: () {},
    ),
  ),
  'dlgHeader': () => AppDialogHeader(
    compact: true,
    icon: Icons.abc,
    title: _long,
    subtitle: _long,
    onClose: () {},
    trailing: const Text('12/34'),
  ),
  'dlgHeader1': () => AppDialogHeader(
    compact: true,
    icon: Icons.abc,
    title: _long,
    titleMaxLines: 1,
    onClose: () {},
  ),
  'cardShell': () =>
      ToolResultCardShell(onTap: () {}, child: const Text(_long)),
  'card': () => const ResultCardFrame(child: Text(_long)),
  'items': () => SizedBox(
    height: 400,
    child: ItemsListView(
      items: [for (var i = 0; i < 4; i++) _Item('$_long $i')],
      onItemTap: (_, _, _) {},
      onDelete: (_, _) {},
      onClearAll: (_) {},
      hintText: 'חיפוש',
      emptyText: '',
      notFoundText: '',
      clearAllText: 'נקה',
      subtitleBuilder: (_) => _long,
      leadingIconBuilder: (_) => const Icon(Icons.book),
      groupKeyBuilder: (_) => 'x',
      groupTitleBuilder: (_) => _long,
    ),
  ),
};

/// טקסטים שהתיבה שלהם נמוכה ממה שהם צריכים. בלי הרמז של שדה החיפוש: גובה
/// השדה במצומצם (36) נקבע ב-AppInputTokens ולא כאן.
Set<String> _clippedTexts() => {
  for (final element in find.byType(RichText).evaluate())
    if (element.findAncestorWidgetOfExactType<InputDecorator>() == null)
      if (element.renderObject! case final RenderParagraph paragraph
          when paragraph.size.height <
              paragraph.getMinIntrinsicHeight(paragraph.size.width) - 0.5)
        paragraph.text.toPlainText(),
};

void main() {
  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    for (final direction in TextDirection.values) {
      for (final entry in _gallery().entries) {
        testWidgets('${entry.key} ${platform.name} ${direction.name}', (
          tester,
        ) async {
          debugDefaultTargetPlatformOverride = platform;
          try {
            for (final width in [220.0, 320.0, 360.0]) {
              for (final scale in [1.0, 1.15, 1.3, 2.0]) {
                Future<(List<String>, Set<String>)> layout({
                  required bool compact,
                }) async {
                  await tester.pumpWidget(const SizedBox.shrink());
                  final errors = await collectErrors(
                    () => DensityHost(
                      tester,
                      size: Size(width, 900),
                      textScale: scale,
                      direction: direction,
                      compact: compact,
                    ).pump(SingleChildScrollView(child: entry.value())),
                  );
                  return (errors, _clippedTexts());
                }

                final (regularErrors, regularClipped) = await layout(
                  compact: false,
                );
                final (compactErrors, compactClipped) = await layout(
                  compact: true,
                );
                final reason = 'רוחב $width, הגדלה $scale';
                expect(
                  compactErrors.length,
                  lessThanOrEqualTo(regularErrors.length),
                  reason: '$reason: $compactErrors',
                );
                expect(
                  compactClipped.difference(regularClipped),
                  isEmpty,
                  reason: reason,
                );
              }
            }
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        });
      }
    }
  }
}

class _Item {
  const _Item(this.ref);
  final String ref;
  _ItemBook get book => _ItemBook(ref);
}

class _ItemBook {
  const _ItemBook(this.title);
  final String title;
}
