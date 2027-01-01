import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/widgets.dart';
import 'package:otzaria/book_common/view/reading_history_tooltip.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/text_book/view/reading_viewport/line_scroll_controller.dart';
import 'package:otzaria/widgets/controls/bar_split_button.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';

/// חזרה למיקום הקודם ובחירת מיקום מהיסטוריית הקורא הנוכחי.
class ReaderBackButton extends StatefulWidget {
  const ReaderBackButton({
    super.key,
    required this.lines,
    this.describe,
    this.compact = false,
  });

  final LineScrollController lines;

  /// שם המיקום לתיאור הכפתור, למשל "ביצה ג"; ריק כשאין כותרת.
  final String Function(ReadingAnchor anchor)? describe;
  final bool compact;

  @override
  State<ReaderBackButton> createState() => _ReaderBackButtonState();
}

class _ReaderBackButtonState extends State<ReaderBackButton> {
  Future<void> _showHistory(BuildContext anchorContext) async {
    final lines = widget.lines;
    final snapshot = lines.backHistory;
    if (snapshot.anchors.isEmpty) return;
    final shown = <Object>{};
    final entries = <AppMenuEntry<int>>[
      for (var index = 0; index < snapshot.anchors.length; index++)
        if (lines.historyEntryFor(snapshot.anchors[index]) ??
                snapshot.anchors[index].line
            case final place when shown.add(place))
          AppMenuEntry(value: index, label: _labelFor(snapshot.anchors[index])),
    ];
    final selected = await showAnchoredAppMenu<int>(
      context: context,
      anchorContext: anchorContext,
      offset: const Offset(0, 8),
      itemsBuilder: (metrics) => [
        for (final entry in entries)
          buildAppPopupMenuItem<int>(context, entry, metrics, null),
      ],
    );
    if (!mounted || !identical(widget.lines, lines) || selected == null) return;
    unawaited(lines.goBackTo(snapshot, selected));
  }

  String _labelFor(ReadingAnchor anchor) {
    final described = widget.describe?.call(anchor).trim() ?? '';
    return described.isNotEmpty
        ? described
        : context.settingsText(
            'פסקה {number}',
            args: {'number': '${anchor.line + 1}'},
          );
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<ReadingHistoryEnds>(
        valueListenable: widget.lines.history,
        builder: (context, history, _) {
          final back = history.back;
          return BarSplitButton<int>(
            key: const ValueKey('reader-back-location'),
            tooltip: historyTooltip(
              context,
              back == null ? '' : widget.describe?.call(back) ?? '',
              'חזרה למיקום הקודם',
              'חזרה אל {place}',
            ),
            icon: FluentIcons.bookmark_24_regular,
            compact: widget.compact,
            onPressed: back != null
                ? () => unawaited(widget.lines.goBack())
                : null,
            entries: const [],
            onSelected: null,
            menuTooltip: context.settingsText('מיקומים קודמים בספר'),
            onArrowPressed: back != null ? _showHistory : null,
          );
        },
      );
}
