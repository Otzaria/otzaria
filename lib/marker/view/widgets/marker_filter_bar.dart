import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/marker/models/marker_palette.dart';
import 'package:otzaria/marker/models/marker_query.dart';
import 'package:otzaria/marker/view/widgets/marker_color_dot.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/theme/layout_tokens.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';

/// מסנני מהירות: מצב, צבע ותגית, עם מונה לכל מסנן בתוך החיפוש הנוכחי.
/// מסנן שאין בו תוצאות מוסתר, אבל מסנן שהוצג נשאר במקומו כשבוחרים מסנן מהיר
/// אחר, כדי שהשורה לא תזוז מתחת לסמן.
class MarkerFilterBar extends StatefulWidget {
  final MarkerQuery query;
  final MarkerCounts counts;
  final MarkerPalette palette;
  final List<({String tag, int count})> tags;
  final ValueChanged<MarkerQuery> onChanged;

  const MarkerFilterBar({
    super.key,
    required this.query,
    required this.counts,
    required this.palette,
    required this.tags,
    required this.onChanged,
  });

  @override
  State<MarkerFilterBar> createState() => _MarkerFilterBarState();
}

class _MarkerFilterBarState extends State<MarkerFilterBar> {
  /// החיפוש שבלי מסנני המהירות; כשהוא משתנה מתחילים מחדש.
  MarkerQuery? _scope;

  /// החיפוש השתנה והמונים שלו עוד לא הגיעו.
  bool _scopeChanged = false;

  /// המסננים שהוצגו בחיפוש הנוכחי: מצב או מזהה צבע.
  final Set<Object> _shown = {};

  @override
  void initState() {
    super.initState();
    _remember(null);
  }

  @override
  void didUpdateWidget(covariant MarkerFilterBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _remember(oldWidget.counts);
  }

  void _remember(MarkerCounts? previous) {
    final query = widget.query;
    final scope = query.copyWith(
      status: MarkerStatusFilter.all,
      colorId: () => null,
      sort: MarkerSort.newest,
      group: MarkerGroup.none,
    );
    if (scope != _scope) {
      _scope = scope;
      _scopeChanged = true;
    }
    // בזמן הטעינה מגיעה השאילתה החדשה עם המונים הקודמים. בלי מסנן מהיר
    // המונים החדשים הם של החיפוש כולו, ולכן הם לבדם קובעים.
    final fresh = previous == null || !identical(widget.counts, previous);
    final quick =
        query.status != MarkerStatusFilter.all || query.colorId != null;
    if (fresh && (_scopeChanged || !quick)) {
      _scopeChanged = false;
      _shown.clear();
    }
    final counts = widget.counts;
    for (final (status, count) in [
      (MarkerStatusFilter.favorites, counts.favorites),
      (MarkerStatusFilter.noted, counts.noted),
      (MarkerStatusFilter.tagged, counts.tagged),
      (MarkerStatusFilter.needsRepair, counts.needsRepair),
    ]) {
      if (count > 0 || query.status == status) _shown.add(status);
    }
    for (final color in widget.palette.colors) {
      if ((counts.byColor[color.id] ?? 0) > 0 || query.colorId == color.id) {
        _shown.add(color.id);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = widget.query;
    final counts = widget.counts;
    final onChanged = widget.onChanged;
    final statusChips = [
      (MarkerStatusFilter.favorites, 'מועדפים', counts.favorites),
      (MarkerStatusFilter.noted, 'עם הערה', counts.noted),
      (MarkerStatusFilter.tagged, 'עם תגית', counts.tagged),
      (MarkerStatusFilter.needsRepair, 'דורשים תיקון', counts.needsRepair),
    ];
    final chips = <Widget>[
      // בלי וי: הוא מרחיב את הצ'יפ הנבחר ומזיז את שכניו.
      FilterChip(
        showCheckmark: false,
        label: const Text('הכול'),
        selected: !query.hasFilters,
        onSelected: (_) => onChanged(
          MarkerQuery(sort: query.sort, group: query.group),
        ),
      ),
      for (final (status, label, count) in statusChips)
        if (_shown.contains(status))
          FilterChip(
            showCheckmark: false,
            label: Text('$label · $count'),
            selected: query.status == status,
            onSelected: (selected) => onChanged(
              query.copyWith(
                status: selected ? status : MarkerStatusFilter.all,
              ),
            ),
          ),
      for (final color in widget.palette.colors)
        if (_shown.contains(color.id))
          FilterChip(
            showCheckmark: false,
            avatar: MarkerColorDot(Color(color.argb)),
            label: Text(
              '${color.label} · ${counts.byColor[color.id] ?? 0}',
            ),
            selected: query.colorId == color.id,
            onSelected: (selected) => onChanged(
              query.copyWith(colorId: () => selected ? color.id : null),
            ),
          ),
      if (widget.tags.isNotEmpty || query.tag != null)
        AppPopupMenuButton<String>(
          tooltip: 'סינון לפי תגית',
          iconData: FluentIcons.tag_24_regular,
          highlighted: query.tag != null,
          initialValue: query.tag ?? '',
          onSelected: (tag) => onChanged(
            query.copyWith(tag: () => tag.isEmpty ? null : tag),
          ),
          entries: [
            const AppMenuEntry(value: '', label: 'כל התגיות'),
            for (final tag in widget.tags)
              AppMenuEntry(
                value: tag.tag,
                label: '${tag.tag} · ${tag.count}',
              ),
          ],
        ),
      if (query.tag != null)
        InputChip(
          avatar: const Icon(
            FluentIcons.tag_24_regular,
            size: AppTokens.iconSM,
          ),
          label: Text(query.tag!),
          deleteButtonTooltipMessage: 'הסרת המסנן',
          onDeleted: () => onChanged(query.copyWith(tag: () => null)),
        ),
      if (query.bookTitle != null)
        InputChip(
          avatar: const Icon(
            FluentIcons.book_24_regular,
            size: AppTokens.iconSM,
          ),
          label: Text(markerBookLabel(query.bookTitle!, pdf: query.bookPdf)),
          deleteButtonTooltipMessage: 'הסרת המסנן',
          onDeleted: () => onChanged(query.copyWith(bookTitle: () => null)),
        ),
    ];
    // בטלפון שורה אחת שנגללת לרוחב, כדי שהמסננים לא יתפסו חצי מסך.
    final narrow = WindowClass.of(context).isCompact;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
        AppTokens.spaceSM,
        AppTokens.spaceSM,
        AppTokens.spaceSM,
        AppTokens.space2XS,
      ),
      child: narrow
          ? SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final chip in chips)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(
                        end: AppTokens.spaceSM,
                      ),
                      child: chip,
                    ),
                ],
              ),
            )
          : Wrap(
              spacing: AppTokens.spaceSM,
              runSpacing: AppTokens.spaceSM,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: chips,
            ),
    );
  }
}
