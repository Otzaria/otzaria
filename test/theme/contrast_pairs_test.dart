import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/windows_contrast_theme.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/controls/bar_split_button.dart';
import 'package:otzaria/widgets/controls/status_chip.dart';
import 'package:otzaria/widgets/feedback/app_info_banner.dart';
import 'package:otzaria/widgets/layout/app_card.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';
import 'package:otzaria/widgets/layout/result_card_frame.dart';
import 'package:otzaria/widgets/lists/compact_list_row.dart';
import 'package:otzaria/widgets/lists/filter_chips_widget.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/navigation/nav_rail_item.dart';
import 'package:otzaria/widgets/navigation/nav_side_panel.dart';
import 'package:otzaria/widgets/navigation/sidebar_nav_item.dart';
import 'package:otzaria/widgets/text/otzaria_search_field_button.dart';

import '../support/contrast_audit.dart';

/// ערכות הניגודיות המובנות של Windows 11 וערכה מותאמת בצהוב על שחור.
const Map<String, WindowsSystemColors> palettes = {
  'Aquatic': WindowsSystemColors(
    window: Color(0xFF202020),
    windowText: Color(0xFFFFFFFF),
    hotlight: Color(0xFF75E9FC),
    grayText: Color(0xFFA6A6A6),
    highlight: Color(0xFF8EE3F0),
    highlightText: Color(0xFF263B50),
    buttonFace: Color(0xFF202020),
    buttonText: Color(0xFFFFFFFF),
  ),
  'Desert': WindowsSystemColors(
    window: Color(0xFFFFFAEF),
    windowText: Color(0xFF3D3D3D),
    hotlight: Color(0xFF1C5E75),
    grayText: Color(0xFF676767),
    highlight: Color(0xFF903909),
    highlightText: Color(0xFFFFF5E3),
    buttonFace: Color(0xFFFFFAEF),
    buttonText: Color(0xFF202020),
  ),
  'Dusk': WindowsSystemColors(
    window: Color(0xFF2D3236),
    windowText: Color(0xFFFFFFFF),
    hotlight: Color(0xFF70EBDE),
    grayText: Color(0xFFA6A6A6),
    highlight: Color(0xFFA1BFDE),
    highlightText: Color(0xFF212D3B),
    buttonFace: Color(0xFF2D3236),
    buttonText: Color(0xFFB6F6F0),
  ),
  'Night sky': WindowsSystemColors.nightSky,
  'black + yellow': WindowsSystemColors(
    window: Color(0xFF000000),
    windowText: Color(0xFFFFFF00),
    hotlight: Color(0xFF00FFFF),
    grayText: Color(0xFF00FF00),
    highlight: Color(0xFFFFFF00),
    highlightText: Color(0xFF000000),
    buttonFace: Color(0xFF000000),
    buttonText: Color(0xFFFFFF00),
  ),
};

/// רכיב משותף אחד במצב אחד.
typedef Case = ({String name, Widget Function() build});

List<Case> cases() => [
  for (final selected in [false, true]) ...[
    (
      name: 'NavTreeTile selected=$selected',
      build: () => NavTreeTile(
        title: 'בראשית',
        subtitle: 'פרק א',
        level: 1,
        isSelected: selected,
        hasChildren: true,
        count: 12,
        onTap: () {},
      ),
    ),
    (
      name: 'NavTreeTile.category selected=$selected',
      build: () => NavTreeTile.category(
        title: 'תנ"ך',
        level: 0,
        isSelected: selected,
        onTap: () {},
      ),
    ),
    (
      name: 'CompactListRow selected=$selected',
      build: () => CompactListRow(
        title: const Text('שולחן עבודה'),
        subtitle: 'שלוש כרטיסיות',
        trailingText: '3',
        icon: const Icon(Icons.desktop_windows_outlined),
        isSelected: selected,
        onTap: () {},
      ),
    ),
    (
      name: 'CompactListRow marked=$selected',
      build: () => CompactListRow(
        title: const Text('שולחן עבודה'),
        subtitle: 'שלוש כרטיסיות',
        icon: const Icon(Icons.desktop_windows_outlined),
        isMarked: selected,
        onTap: () {},
      ),
    ),
    // כפתור סרגל נבחר: הרקע (barButtonSelected) והאייקון (onSecondaryContainer)
    // הם זוג אחד גם כשאין סביבו שורה נבחרת.
    (
      name: 'BarButton selected=$selected',
      build: () => BarButton.icon(
        tooltip: 'חיפוש',
        icon: Icons.search,
        selected: selected,
        onPressed: () {},
      ),
    ),
    (
      name: 'BarSplitButton selected=$selected',
      build: () => BarSplitButton<int>(
        icon: Icons.search,
        tooltip: 'חיפוש',
        selected: selected,
        onPressed: () {},
        // בלי פריטים החץ מושבת: גם הוא על רקע הבחירה.
        entries: const [],
        onSelected: (_) {},
      ),
    ),
    (
      name: 'OtzariaSearchFieldButton selected=$selected',
      build: () => OtzariaSearchFieldButton(
        icon: Icons.tune,
        tooltip: 'מסננים',
        selected: selected,
        onPressed: () {},
      ),
    ),
    (
      name: 'OtzariaSearchFieldButton labeled selected=$selected',
      build: () => OtzariaSearchFieldButton(
        icon: Icons.tune,
        tooltip: 'מסננים',
        label: 'מסננים',
        selected: selected,
        onPressed: () {},
      ),
    ),
    // כפתור הצגת/הסתרת הניווט יושב על רקע החלון, לא על צבע הבחירה.
    (
      name: 'NavPanelToggleButton open=$selected',
      build: () => NavPanelToggleButton(isOpen: selected, onToggle: () {}),
    ),
    (
      name: 'SidebarNavItem selected=$selected',
      build: () => SidebarNavItem(
        icon: Icons.library_books_outlined,
        label: 'ספרייה',
        isSelected: selected,
        onTap: () {},
      ),
    ),
    (
      name: 'NavRailItem selected=$selected',
      build: () => NavRailItem(
        icon: Icons.search,
        label: 'חיפוש',
        isSelected: selected,
        onTap: () {},
      ),
    ),
    (
      name: 'AppCard selected=$selected',
      build: () => AppCard(
        selected: selected,
        onTap: () {},
        child: Builder(
          builder: (context) {
            final cs = Theme.of(context).colorScheme;
            return Column(
              children: [
                Text('כותרת', style: TextStyle(color: cs.onSurface)),
                Text('פרטים', style: TextStyle(color: cs.onSurfaceVariant)),
                Text('קישור', style: TextStyle(color: cs.primary)),
              ],
            );
          },
        ),
      ),
    ),
    (
      name: 'ResultCardFrame previewed=$selected',
      build: () => ResultCardFrame(
        isPreviewed: selected,
        child: Builder(
          builder: (context) {
            final cs = Theme.of(context).colorScheme;
            return Column(
              children: [
                Text('תוצאה', style: TextStyle(color: cs.onSurface)),
                Text('מקור', style: TextStyle(color: cs.onSurfaceVariant)),
              ],
            );
          },
        ),
      ),
    ),
    (
      name: 'FilterChipsSelector selected=$selected',
      build: () => FilterChipsSelector<String>(
        items: const ['תורה', 'נביאים'],
        selectedItems: selected ? const ['תורה', 'נביאים'] : const [],
        labelBuilder: (s) => s,
        onSelectionChanged: (_) {},
      ),
    ),
  ],
  (
    name: 'TabBar',
    build: () => const DefaultTabController(
      length: 2,
      child: TabBar(
        tabs: [
          Tab(text: 'תוכן', icon: Icon(Icons.list)),
          Tab(text: 'חיפוש', icon: Icon(Icons.search)),
        ],
      ),
    ),
  ),
  (
    name: 'AppIconButton tonal',
    build: () => AppIconButton(
      icon: const Icon(Icons.add),
      tooltip: 'הוסף',
      fill: AppIconButtonFill.tonal,
      onPressed: () {},
    ),
  ),
  (
    name: 'StatusChip',
    build: () => StatusChip(
      icon: const Icon(Icons.download),
      label: 'מוריד',
      tooltip: 'מוריד',
      onPressed: () {},
    ),
  ),
  for (final tone in MetaChipTone.values)
    (
      name: 'MetaChip $tone',
      build: () => MetaChip(label: 'פעיל', icon: Icons.check, tone: tone),
    ),
  for (final tone in AppInfoBannerTone.values)
    (
      name: 'AppInfoBanner $tone',
      build: () => AppInfoBanner(
        title: 'הודעה',
        message: 'הספרייה עודכנה',
        icon: Icons.info_outline,
        tone: tone,
      ),
    ),
  // גוונים חצי שקופים מעל רקע החלון, עם הטקסט שמצויר עליהם בפועל.
  for (final (name, bg, fgs)
      in <
        (
          String,
          Color Function(ColorScheme),
          List<Color Function(ColorScheme)>,
        )
      >[
        (
          'highlightedLineBackground',
          AppSurfaces.highlightedLineBackground,
          [(cs) => cs.onSurface, AppSurfaces.readerLink],
        ),
        (
          'permanentMark',
          AppSurfaces.permanentMark,
          [AppSurfaces.onPermanentMark, AppSurfaces.readerLink],
        ),
        (
          'searchHitCurrentBackground',
          AppSurfaces.searchHitCurrentBackground,
          [AppSurfaces.searchHitCurrent],
        ),
        (
          'selectedReaderLine',
          AppSurfaces.selectedReaderLine,
          [(cs) => cs.onSurface, AppSurfaces.readerLink],
        ),
        (
          'dragTargetHighlight',
          AppSurfaces.dragTargetHighlight,
          [(cs) => cs.onSurface],
        ),
        ('focusedRow', AppSurfaces.focusedRow, [(cs) => cs.onSurface]),
        ('hoverRow', AppSurfaces.hoverRow, [(cs) => cs.onSurface]),
        (
          'barButtonSelected',
          AppSurfaces.barButtonSelected,
          // כל מי שצובע את הרקע הזה מצייר עליו ב-onSecondaryContainer.
          [(cs) => cs.onSecondaryContainer],
        ),
        (
          'multiSelected',
          AppSurfaces.multiSelected,
          [(cs) => cs.onSurface, (cs) => cs.onPrimaryContainer],
        ),
        (
          'calendarSpecialDay',
          AppSurfaces.calendarSpecialDay,
          [(cs) => cs.onSurface],
        ),
        (
          'calendarSpecialDayCard',
          AppSurfaces.calendarSpecialDayCard,
          [
            AppSurfaces.onCalendarSpecialDayCard,
            AppSurfaces.onCalendarSpecialDayCardVariant,
          ],
        ),
        ('calendarToday', AppSurfaces.calendarToday, [(cs) => cs.onSurface]),
        (
          'togglePill active',
          (cs) => AppSurfaces.togglePill(cs, active: true),
          [(cs) => cs.onSurface],
        ),
        ('followChipFill', AppSurfaces.followChipFill, [(cs) => cs.primary]),
        (
          'semanticPassageHighlight',
          AppSurfaces.semanticPassageHighlight,
          [(cs) => cs.onSurface],
        ),
      ])
    (
      name: 'tint $name',
      build: () => Builder(
        builder: (context) {
          final cs = Theme.of(context).colorScheme;
          return ColoredBox(
            color: bg(cs),
            child: Column(
              children: [
                for (final fg in fgs)
                  Text('טקסט על הגוון', style: TextStyle(color: fg(cs))),
              ],
            ),
          );
        },
      ),
    ),
  (
    name: 'ThemeData.focusColor',
    build: () => Builder(
      builder: (context) {
        final theme = Theme.of(context);
        final cs = theme.colorScheme;
        return ColoredBox(
          color: theme.focusColor,
          child: Column(
            children: [
              Text('שורה בפוקוס', style: TextStyle(color: cs.onSurface)),
              Text('קישור', style: TextStyle(color: cs.primary)),
            ],
          ),
        );
      },
    ),
  ),
  (
    name: 'selectedRow + onSelectedRow',
    build: () => Builder(
      builder: (context) {
        final cs = Theme.of(context).colorScheme;
        return ColoredBox(
          color: AppSurfaces.selectedRow(cs),
          child: Text(
            'שורה נבחרת',
            style: TextStyle(color: AppSurfaces.onSelectedRow(cs)),
          ),
        );
      },
    ),
  ),
];

Widget _host(ThemeData theme, Widget child) => RepaintBoundary(
  key: ContrastAudit.boundaryKey,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: theme,
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(width: 360, child: child),
        ),
      ),
    ),
  ),
);

void main() {
  for (final MapEntry(key: palette, value: colors) in palettes.entries) {
    group(palette, () {
      for (final c in cases()) {
        testWidgets(c.name, (tester) async {
          final theme = WindowsContrastTheme.build(
            colors,
            compactMenuMode: false,
          );
          await tester.binding.setSurfaceSize(const Size(400, 300));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          await tester.pumpWidget(_host(theme, c.build()));
          await tester.pumpAndSettle();
          final samples = await ContrastAudit.measure(tester);
          expect(samples, isNotEmpty, reason: 'no text found');
          final bad = ContrastAudit.failures(samples);
          // ignore: avoid_print
          for (final s in samples) {
            // ignore: avoid_print
            print('PAIR\t$palette\t${c.name}\t$s');
          }
          expect(bad, isEmpty, reason: bad.join('\n'));
        });
      }
    });
  }
}
