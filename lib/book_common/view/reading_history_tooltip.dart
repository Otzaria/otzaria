import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/widgets/controls/bar_button.dart';
import 'package:otzaria/widgets/controls/bar_split_button.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';

/// תיאור כפתור היסטוריה: עם שם היעד כשידוע, אחרת הנוסח הכללי.
String historyTooltip(
  BuildContext context,
  String place,
  String generic,
  String withPlace,
) {
  final trimmed = place.trim();
  return trimmed.isEmpty
      ? context.settingsText(generic)
      : context.settingsText(withPlace, args: {'place': trimmed});
}

/// רשימת "חזרה" בפתיחת התפריט, מהקרוב לרחוק; [go] לא זז אם ההיסטוריה השתנתה.
typedef ReaderBackList = ({List<String> labels, void Function(int index) go});

/// "חזרה" ו"קדימה" של סרגל הקורא, לכל תצוגות הטקסט ול-PDF. "קדימה" צמוד
/// ל"חזרה", כמו בדפדפן; [forward] — שם היעד ('' בלי שם), null כשאין לאן.
List<AppTopBarItem> readerHistoryItems(
  BuildContext context, {
  required ReaderBackButton back,
  required String? forward,
  required VoidCallback onForward,
  AppTopBarPriority backPriority = AppTopBarPriority.critical,
}) {
  final forwardTooltip = forward == null
      ? null
      : historyTooltip(context, forward, 'מעבר קדימה', 'מעבר קדימה אל {place}');
  return [
    AppTopBarItem(
      priority: backPriority,
      menuAction: AppTopBarMenuAction(
        label: context.settingsText('חזרה למיקום הקודם'),
        icon: FluentIcons.bookmark_24_regular,
        onPressed: back.place() == null ? null : back.onBack,
      ),
      widget: back,
    ),
    if (forwardTooltip != null)
      AppTopBarItem(
        priority: AppTopBarPriority.normal,
        menuAction: AppTopBarMenuAction(
          label: forwardTooltip,
          icon: FluentIcons.arrow_right_24_regular,
          onPressed: onForward,
        ),
        widget: BarButton.icon(
          key: ValueKey('${back.keyPrefix}-forward-location'),
          icon: FluentIcons.arrow_right_24_regular,
          tooltip: forwardTooltip,
          onPressed: onForward,
          compact: AppDensity.of(context).isCompact,
        ),
      ),
  ];
}

/// חזרה למיקום הקודם, ובחץ — בחירת מיקום מהיסטוריית הקורא.
class ReaderBackButton extends StatefulWidget {
  const ReaderBackButton({
    super.key,
    required this.keyPrefix,
    required this.history,
    required this.place,
    required this.onBack,
    required this.previous,
  });

  /// ספר טקסט: היסטוריית [lines]; מיקום בלי שם מ-[describe] — "פסקה N".
  ReaderBackButton.lines(
    LineScrollController lines, {
    super.key,
    String Function(ReadingAnchor anchor)? describe,
  }) : keyPrefix = 'reader',
       history = lines.history,
       place = (() => switch (lines.history.value.back) {
         final back? => describe?.call(back) ?? '',
         null => null,
       }),
       onBack = (() => unawaited(lines.goBack())),
       previous = ((context) {
         final snapshot = lines.backHistory;
         final shown = <Object>{};
         // מקום שחוזר מוצג פעם אחת, במופע הקרוב.
         final places = [
           for (final (index, anchor) in snapshot.anchors.indexed)
             if (shown.add(lines.historyEntryFor(anchor) ?? anchor.line)) index,
         ];
         return (
           labels: [
             for (final anchor in places.map((i) => snapshot.anchors[i]))
               switch (describe?.call(anchor).trim() ?? '') {
                 '' => context.settingsText(
                   'פסקה {number}',
                   args: {'number': '${anchor.line + 1}'},
                 ),
                 final described => described,
               },
           ],
           go: (item) => unawaited(lines.goBackTo(snapshot, places[item])),
         );
       });

  /// המפתחות `<keyPrefix>-back-location` / `-forward-location`.
  final String keyPrefix;

  /// מתעדכן כשהיא משתנה; בחירה מתפריט של היסטוריה אחרת לא מבוצעת.
  final Listenable history;

  /// שם יעד "חזרה" ('' כשאין שם), או null כשאין לאן לחזור.
  final String? Function() place;
  final VoidCallback onBack;
  final ReaderBackList Function(BuildContext context) previous;

  @override
  State<ReaderBackButton> createState() => _ReaderBackButtonState();
}

class _ReaderBackButtonState extends State<ReaderBackButton> {
  Future<void> _showHistory(BuildContext anchorContext) async {
    final history = widget.history;
    final list = widget.previous(context);
    if (list.labels.isEmpty) return;
    final selected = await showAnchoredAppMenu<int>(
      context: context,
      anchorContext: anchorContext,
      offset: const Offset(0, 8),
      itemsBuilder: (metrics) => [
        for (var index = 0; index < list.labels.length; index++)
          buildAppPopupMenuItem<int>(
            context,
            AppMenuEntry(value: index, label: list.labels[index]),
            metrics,
            null,
          ),
      ],
    );
    if (mounted && identical(widget.history, history) && selected != null) {
      list.go(selected);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.history,
    builder: (context, _) {
      final place = widget.place();
      return BarSplitButton<int>(
        key: ValueKey('${widget.keyPrefix}-back-location'),
        tooltip: historyTooltip(
          context,
          place ?? '',
          'חזרה למיקום הקודם',
          'חזרה אל {place}',
        ),
        icon: FluentIcons.bookmark_24_regular,
        compact: AppDensity.of(context).isCompact,
        onPressed: place != null ? widget.onBack : null,
        entries: const [],
        onSelected: null,
        menuTooltip: context.settingsText('מיקומים קודמים בספר'),
        onArrowPressed: place != null ? _showHistory : null,
      );
    },
  );
}
