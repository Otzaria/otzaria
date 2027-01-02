import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/widgets/misc/app_popup_menu.dart';
import 'package:otzaria/widgets/navigation/search_result_navigator.dart';
import 'package:otzaria/tabs/models/external_book_matches.dart';
import 'package:otzaria/tabs/models/pdf_tab.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_tokens.dart';

/// מיקום העמוד [page] ביחס ל-[pages] הממוינים: [exact] כשהוא עצמו התאמה,
/// ו-[previous]/[next] — ההתאמות הקרובות לפניו ואחריו (אינדקסים).
@visibleForTesting
({int? exact, int? previous, int? next}) externalMatchCursor(
  List<int> pages,
  int page,
) {
  final index = lowerBound(pages, page);
  final exact = index < pages.length && pages[index] == page ? index : null;
  final next = exact == null ? index : index + 1;
  return (
    exact: exact,
    previous: index == 0 ? null : index - 1,
    next: next < pages.length ? next : null,
  );
}

/// סרגל ניווט בין עמודי התאמה שסופקו על-ידי מנוע חיפוש חיצוני (תוסף).
///
/// מוצג מתחת לסרגל העליון של קורא ה-PDF רק כשלטאב יש [ExternalBookMatches].
/// ההדגשה בתוך העמוד אינה באחריותו — ספרי היברובוקס הם לרוב סריקות ללא שכבת
/// טקסט, ולכן הערך המרכזי הוא הקפיצה המדויקת בין עמודי ההתאמה.
class PdfExternalMatchesBar extends StatefulWidget {
  final PdfBookTab tab;
  final Future<void> Function(int page) onNavigateToPage;

  /// חיפוש מחדש בתוך הספר דרך הספק החיצוני. null = אין ספק רשום, ושדה
  /// החיפוש מוסתר (הניווט בין ההתאמות הקיימות עדיין פעיל).
  final Future<ExternalBookMatches?> Function(String query)? onProviderSearch;

  const PdfExternalMatchesBar({
    super.key,
    required this.tab,
    required this.onNavigateToPage,
    this.onProviderSearch,
  });

  @override
  State<PdfExternalMatchesBar> createState() => _PdfExternalMatchesBarState();
}

class _PdfExternalMatchesBarState extends State<PdfExternalMatchesBar> {
  late final TextEditingController _queryController;

  /// העמוד שבקורא — גם אחרי גלילה ידנית, כדי ש"הבא" ימשיך מהמקום הנוכחי.
  int _page = 1;
  bool _searching = false;
  String? _error;

  static const double _leadingGap = 8;
  static const double _fieldWidth = 220;

  /// השדה מצטמצם עד הרוחב הזה כדי להישאר בשורה אחת עם הניווט; מתחתיו הניווט
  /// יורד לשורה שנייה והשדה מקבל את כל הרוחב.
  static const double _fieldMinWidth = 150;

  /// כמו [_fieldMinWidth], לטקסט השאילתה כשאין שדה.
  static const double _queryMinWidth = 48;

  /// החצים וכפתור הסגירה, בלי המונה שביניהם.
  static const double _navigationButtonsWidth =
      2 * SearchResultNavigator.buttonSize + kMinInteractiveDimension;

  /// הריפוד של המונה משני צדדיו.
  static const double _statusPadding = 2 * 6;

  ExternalBookMatches? get _matches => widget.tab.externalMatches.value;

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController(text: _matches?.query ?? '');
    widget.tab.externalMatches.addListener(_onMatchesChanged);
    _page = widget.tab.pageNumber;
    widget.tab.pdfViewerController.addListener(_onViewerChanged);
  }

  @override
  void dispose() {
    widget.tab.pdfViewerController.removeListener(_onViewerChanged);
    widget.tab.externalMatches.removeListener(_onMatchesChanged);
    _queryController.dispose();
    super.dispose();
  }

  void _onViewerChanged() {
    final controller = widget.tab.pdfViewerController;
    if (!mounted || !controller.isReady || _matches == null) return;
    final page = controller.pageNumber;
    if (page == null || page == _page) return;
    setState(() => _page = page);
  }

  void _onMatchesChanged() {
    if (!mounted) return;
    setState(() {
      final query = _matches?.query;
      if (query != null && query.isNotEmpty) _queryController.text = query;
    });
  }

  Future<void> _goToIndex(int index) async {
    final matches = _matches;
    if (matches == null || matches.pages.isEmpty) return;
    final clamped = index.clamp(0, matches.pages.length - 1);
    setState(() => _page = matches.pages[clamped]);
    await widget.onNavigateToPage(matches.pages[clamped]);
  }

  Future<void> _runProviderSearch() async {
    final search = widget.onProviderSearch;
    final query = _queryController.text.trim();
    if (search == null || query.isEmpty || _searching) return;
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final result = await search(query);
      if (!mounted) return;
      if (result == null || result.isEmpty) {
        setState(() => _error = 'לא נמצאו התאמות');
        return;
      }
      widget.tab.externalMatches.value = result;
      await _goToIndex(0);
    } catch (_) {
      if (mounted) setState(() => _error = 'החיפוש בספר נכשל');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  double _textWidth(BuildContext context, String text, TextStyle? style) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width.ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ExternalBookMatches?>(
      valueListenable: widget.tab.externalMatches,
      builder: (context, matches, _) {
        if (matches == null) return const SizedBox.shrink();
        final theme = Theme.of(context);
        final pages = matches.pages;
        final hasPages = pages.isNotEmpty;
        final cursor = externalMatchCursor(pages, _page);
        final position = cursor.exact == null ? '–' : '${cursor.exact! + 1}';
        final status = hasPages
            ? 'עמוד $_page · $position/${pages.length}'
            : 'אין התאמות';
        final hasField = widget.onProviderSearch != null;
        final leadingMinWidth =
            AppTokens.iconSM +
            _leadingGap +
            (hasField
                ? _fieldMinWidth
                : matches.query.isEmpty
                ? 0
                : _queryMinWidth);
        return Material(
          color: theme.colorScheme.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final navigationWidth =
                    _navigationButtonsWidth +
                    _statusPadding +
                    _textWidth(context, status, theme.textTheme.bodySmall);
                final maxStatusWidth = math.max(
                  0.0,
                  width - _navigationButtonsWidth,
                );
                final twoRows = width < leadingMinWidth + navigationWidth;
                // אותו עץ בשורה אחת ובשתיים: מעבר הסף לא מאבד את הפוקוס ואת
                // הטקסט שבשדה.
                return Flex(
                  direction: twoRows ? Axis.vertical : Axis.horizontal,
                  mainAxisSize: twoRows ? MainAxisSize.min : MainAxisSize.max,
                  crossAxisAlignment: twoRows
                      ? CrossAxisAlignment.end
                      : CrossAxisAlignment.center,
                  children: [
                    Flexible(
                      flex: twoRows ? 0 : 1,
                      fit: FlexFit.tight,
                      child: Row(
                        children: [
                          Icon(
                            OtzariaIcons.book_search_24_regular,
                            size: AppTokens.iconSM,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: _leadingGap),
                          if (hasField)
                            Expanded(
                              child: Align(
                                alignment: AlignmentDirectional.centerStart,
                                heightFactor: 1,
                                child: SizedBox(
                                  width: twoRows
                                      ? double.infinity
                                      : AppDensity.widthOf(
                                          context,
                                          _fieldWidth,
                                        ),
                                  child: RtlTextField(
                                    controller: _queryController,
                                    textInputAction: TextInputAction.search,
                                    onSubmitted: (_) => _runProviderSearch(),
                                    decoration: InputDecoration(
                                      hintText: 'חיפוש בספר...',
                                      isDense: true,
                                      border: InputBorder.none,
                                      errorText: _error,
                                      suffixIcon: _searching
                                          ? const Padding(
                                              padding: EdgeInsets.all(8),
                                              child: SizedBox(
                                                width: 14,
                                                height: 14,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                    ),
                                              ),
                                            )
                                          : IconButton(
                                              icon: const Icon(
                                                OtzariaIcons.search_24_regular,
                                                size: AppTokens.iconSM,
                                              ),
                                              tooltip: 'חפש',
                                              onPressed: _runProviderSearch,
                                            ),
                                    ),
                                  ),
                                ),
                              ),
                            )
                          else if (matches.query.isNotEmpty)
                            Flexible(
                              child: Text(
                                '"${matches.query}"',
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          if (!hasField) const Spacer(),
                        ],
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (hasPages)
                          SearchResultNavigator(
                            axis: Axis.horizontal,
                            previousTooltip: 'המופע הקודם',
                            nextTooltip: 'המופע הבא',
                            onPrevious: cursor.previous == null
                                ? null
                                : () => _goToIndex(cursor.previous!),
                            onNext: cursor.next == null
                                ? null
                                : () => _goToIndex(cursor.next!),
                            counter: ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: maxStatusWidth,
                              ),
                              child: Tooltip(
                                message: 'רשימת עמודי ההתאמה',
                                child: AppPopupMenuButton<int>(
                                  onSelected: _goToIndex,
                                  // The popup reads entries only when it opens.
                                  entries: UnmodifiableListView(
                                    Iterable.generate(
                                      pages.length,
                                      (i) => AppMenuEntry(
                                        value: i,
                                        label: 'עמוד ${pages[i]}',
                                      ),
                                    ),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 4,
                                    ),
                                    child: Text(
                                      status,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          )
                        else
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: maxStatusWidth,
                            ),
                            child: Text(
                              status,
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        IconButton(
                          icon: const Icon(FluentIcons.dismiss_24_regular),
                          iconSize: AppTokens.iconSM,
                          tooltip: 'סגור את סרגל ההתאמות',
                          onPressed: () =>
                              widget.tab.externalMatches.value = null,
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}
