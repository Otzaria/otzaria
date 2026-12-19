import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/text_tab.dart';
import 'package:otzaria/text_book/bloc/text_book_bloc.dart';
import 'package:otzaria/text_book/bloc/text_book_state.dart';
import 'package:otzaria/text_book/utils/split_book_parts.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';

/// ספר מקרא מחולק (שמואל, מלכים, דברי הימים, עזרא ונחמיה): כשהקורא מגיע לסוף
/// החלק הראשון מופיעה תיבה המעבירה לתחילת השני באותו טאב, ובראש החלק השני —
/// תיבה החוזרת לסוף הראשון. עוטף את רשימת הטקסט הראשי — במסך העיון ובצורת הדף.
class SplitBookNextPartButton extends StatefulWidget {
  const SplitBookNextPartButton({
    super.key,
    required this.tab,
    required this.content,
    required this.child,
    this.enabled = true,
  });

  final TextBookTab tab;

  /// התוכן שהרשימה מציגה; כשאינו תוכן הספר שבמצב — אין כפתור.
  final List<String> content;
  final bool enabled;
  final Widget child;

  @override
  State<SplitBookNextPartButton> createState() =>
      _SplitBookNextPartButtonState();
}

/// החלק [title] שבקטגוריה של [current]; null — אין.
typedef SplitBookPartLoader = Future<TextBook?> Function(
  String title,
  TextBook current,
);

/// מאתר את החלק בספרייה. מבחנים מחליפים אותו.
@visibleForTesting
SplitBookPartLoader splitBookPartLoader = _loadPart;

/// השורה האחרונה של [book] — לחזרה מן החלק השני אל סוף הראשון. מבחנים
/// מחליפים אותה.
@visibleForTesting
Future<int> Function(TextBook book) splitBookPartLastLine = (book) async =>
    math.max(0, (await book.text).trimRight().split('\n').length - 1);

Future<TextBook?> _loadPart(String title, TextBook current) async {
  final library = await DataRepository.instance.library;
  return findTextBookByExactCategory(library, title, current.categoryId);
}

class _SplitBookNextPartButtonState extends State<SplitBookNextPartButton> {
  final ValueNotifier<bool> _atEnd = ValueNotifier(false);
  final ValueNotifier<bool> _atStart = ValueNotifier(true);
  bool _opening = false;
  double _fullViewport = 0;

  @override
  void dispose() {
    _atEnd.dispose();
    _atStart.dispose();
    super.dispose();
  }

  bool _onScrollMetrics(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) return false;
    _atStart.value = metrics.extentBefore <= 0.5;
    if (!_atEnd.value) {
      if (metrics.extentAfter <= 0.5) {
        _fullViewport = metrics.viewportDimension;
        _atEnd.value = true;
      }
    } else {
      // הכפתור מקטין את אזור הטקסט; מותר לגלול עד סוף הטקסט בלי שיעלם.
      final reserved = _fullViewport - metrics.viewportDimension;
      _atEnd.value = metrics.extentAfter <= reserved + 0.5;
    }
    return false;
  }

  /// הספר שבמצב, כשהוא מקרא מחולק והרשימה היא הטקסט שלו; אחרת null.
  TextBookLoaded? _splitState(TextBookState state) {
    if (!widget.enabled || state is! TextBookLoaded || !state.isTanach) {
      return null;
    }
    if (!identical(widget.content, state.content)) return null;
    return state;
  }

  /// פותח את החלק [title]: הבא — בתחילתו; הקודם — בסופו, כהמשך הקריאה לאחור.
  Future<void> _openPart(
    TextBookLoaded state,
    String title, {
    required bool atEnd,
  }) async {
    if (_opening) return;
    _opening = true;
    try {
      final book = await splitBookPartLoader(title, state.book);
      if (book == null || !mounted) return;
      final index = atEnd ? await splitBookPartLastLine(book) : 0;
      if (!mounted) return;
      context.read<TabsBloc>().add(
        ReplaceTab(
          oldTab: widget.tab,
          newTab: TextBookTab(
            book: book,
            index: index,
            commentators: List.of(state.activeCommentators),
            openLeftPane: state.showLeftPane,
            splitedView: state.showSplitView,
            // צורת הדף נשמרת במעבר — החלק הבא נפתח כמו שהיה הקודם.
            showPageShapeView: state.showPageShapeView,
            isPinned: widget.tab.isPinned,
          ),
        ),
      );
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _splitState(context.watch<TextBookBloc>().state);
    final nextTitle = state == null
        ? null
        : splitBookNextPart(state.book.title);
    final previousTitle = state == null
        ? null
        : splitBookPreviousPart(state.book.title);
    final text = NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _onScrollMetrics(n.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => _onScrollMetrics(n.metrics),
        child: widget.child,
      ),
    );
    return ValueListenableBuilder<bool>(
      valueListenable: _atStart,
      builder: (context, atStart, _) => ValueListenableBuilder<bool>(
        valueListenable: _atEnd,
        builder: (context, atEnd, _) => Column(
          children: [
            if (previousTitle != null && atStart)
              SplitBookPartLink(
                key: const ValueKey('split-book-previous-part'),
                text: 'חזור ל$previousTitle',
                up: true,
                onPressed: () => _openPart(state!, previousTitle, atEnd: true),
              ),
            Expanded(child: text),
            if (nextTitle != null && atEnd)
              SplitBookPartLink(
                key: const ValueKey('split-book-next-part'),
                text: 'המשך ל$nextTitle',
                up: false,
                onPressed: () => _openPart(state!, nextTitle, atEnd: false),
              ),
          ],
        ),
      ),
    );
  }
}

/// תיבה מעודנת בין חלקי הספר: קו דק בגוון הבהיר של הערכה, הכיתוב בגוון
/// הכהה, וחץ קטן לכיוון הגלילה — למטה אל החלק הבא, למעלה אל הקודם.
class SplitBookPartLink extends StatelessWidget {
  const SplitBookPartLink({
    super.key,
    required this.text,
    required this.up,
    required this.onPressed,
  });

  final String text;
  final bool up;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: cs.primary,
      letterSpacing: 0.2,
    );
    final radius = BorderRadius.circular(AppTokens.radius);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceSM),
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onPressed,
            borderRadius: radius,
            hoverColor: cs.primaryContainer.withValues(alpha: 0.25),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTokens.spaceMD,
                vertical: AppTokens.spaceXS,
              ),
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(color: cs.primaryContainer, width: 1),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(text, style: style),
                  const SizedBox(width: AppTokens.spaceSM),
                  Icon(
                    up
                        ? FluentIcons.arrow_up_16_regular
                        : FluentIcons.arrow_down_16_regular,
                    size: 14,
                    color: cs.primary.withValues(alpha: 0.7),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
