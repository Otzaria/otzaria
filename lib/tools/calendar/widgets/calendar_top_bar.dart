// lib/tools/calendar/widgets/calendar_top_bar.dart
//
// סרגל עליון ללוח השנה — מבוסס AppTopBar.
//
// פריסה — מסך רחב (RTL):
// ┌──────────────────────────────────────────────────────────────────────┐
// │ [שבוע|חודש]  ║  [← תאריך קבוע →  היום  📅]  ║  [⏰][📋][⚙️] ║ [🖨️] │
// └──────────────────────────────────────────────────────────────────────┘
//
// פריסה — מסך צר (שורה שניה):
// שורה 1: [← תאריך קבוע →]
// שורה 2: [שבוע|חודש | היום | 📅 | 🖨️ | ⏰ | 📋 | ⚙️]
//
// החיצים ותאריך תמיד בשורה עליונה, במיקום קבוע שלא זז עם שינוי אורך התאריך.

import 'dart:math' as math;

import 'package:otzaria/settings/l10n/chrome_directionality.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_input_tokens.dart';
import 'package:otzaria/theme/app_tokens.dart';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/shortcuts/shortcut_validator.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/dialogs/jump_to_date_dialog.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_date_picker_panel.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_side_panel.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart';
import 'package:otzaria/widgets/misc/keyboard_dialog_navigation.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/core/messages/tools_messages.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/widgets/layout/floating_panel.dart';

// הרוחב שמתחתיו עוברים לשורה שנייה
const double _kTopBarNarrowBreakpoint = 540.0;
const double _kTopBarMediumBreakpoint = 860.0;
const double _kMonthDateAreaWidth = 252.0;
const double _kWeekDateAreaWidth = 344.0;
const double _kMonthDateNavGap = 20.0;
// רוחב הפופאפ של "מעבר לתאריך": רוחב שדה התאריך, בין שני הערכים.
const double _kJumpPopoverMinWidth = 300.0;
const double _kJumpPopoverMaxWidth = 340.0;
const double _kWeekDateNavGap = 12.0;

class CalendarTopBar extends StatefulWidget {
  final CalendarState state;
  final VoidCallback onJumpToToday;
  final VoidCallback onPreviousPeriod;
  final VoidCallback onNextPeriod;
  final ValueChanged<CalendarView> onViewChanged;
  final CalendarSidePanelView activeSidePanelView;
  final bool isSidePanelVisible;
  final bool isSettingsPanelOpen;
  final VoidCallback onToggleTimesPanel;
  final VoidCallback onToggleEventsPanel;
  final VoidCallback onToggleSettingsPanel;
  final VoidCallback onPrint;
  final bool isJumpToDateSearchOpen;
  final VoidCallback onToggleJumpToDateSearch;
  final VoidCallback onCloseJumpToDateSearch;
  final DateTime? Function(String input) parseInputDate;
  final ValueChanged<DateTime> onJumpToDateSelected;

  /// במצב מנותק סנכרון Google קפוא, כמו בהגדרות לוח השנה.
  final bool isOfflineMode;

  const CalendarTopBar({
    super.key,
    required this.state,
    required this.onJumpToToday,
    required this.onPreviousPeriod,
    required this.onNextPeriod,
    required this.onViewChanged,
    required this.activeSidePanelView,
    required this.isSidePanelVisible,
    required this.isSettingsPanelOpen,
    required this.onToggleTimesPanel,
    required this.onToggleEventsPanel,
    required this.onToggleSettingsPanel,
    required this.onPrint,
    required this.isJumpToDateSearchOpen,
    required this.onToggleJumpToDateSearch,
    required this.onCloseJumpToDateSearch,
    required this.parseInputDate,
    required this.onJumpToDateSelected,
    this.isOfflineMode = false,
  });

  @override
  State<CalendarTopBar> createState() => _CalendarTopBarState();
}

class _CalendarTopBarState extends State<CalendarTopBar>
    with WidgetsBindingObserver {
  late final TextEditingController _jumpDateController;
  late final FocusNode _jumpDateFocusNode;
  late final FocusNode _dialogFocusNode;
  late DateTime _pendingJumpDate;
  bool _jumpShowHebrew = true;
  final GlobalKey _jumpSearchBarKey = GlobalKey();
  final OverlayPortalController _overlayPortalController =
      OverlayPortalController();

  @override
  void initState() {
    super.initState();
    _jumpDateController = TextEditingController();
    _jumpDateFocusNode = FocusNode(debugLabel: 'calendarJumpDateSearch');
    _dialogFocusNode = FocusNode(debugLabel: 'calendarJumpDateDialog');
    _pendingJumpDate = widget.state.selectedGregorianDate;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // סגירה רק בהעברה אמיתית לרקע (paused). inactive/hidden נשלחים גם כשהחלון
    // מאבד פוקוס ל-OS — ואז החיפוש צריך להישאר פתוח, כמו כל דיאלוג.
    if (state == AppLifecycleState.paused && widget.isJumpToDateSearchOpen) {
      widget.onCloseJumpToDateSearch();
    }
  }

  @override
  void didUpdateWidget(covariant CalendarTopBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isJumpToDateSearchOpen && widget.isJumpToDateSearchOpen) {
      _prepareJumpDateSearch();
      // show() נדחה ל-postFrameCallback כדי לוודא שה-layout של שדה החיפוש
      // הסתיים לפני ש-_buildDialogOverlay מנסה לקרוא localToGlobal.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _overlayPortalController.show();
        _jumpDateFocusNode.requestFocus();
      });
    }
    if (oldWidget.isJumpToDateSearchOpen && !widget.isJumpToDateSearchOpen) {
      // hide() נדחה ל-postFrameCallback כדי להימנע מקריאת setState
      // על ה-OverlayPortal בזמן שה-build frame עדיין פעיל.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_overlayPortalController.isShowing) {
          _overlayPortalController.hide();
        }
      });
    }
    if (oldWidget.state.selectedGregorianDate !=
            widget.state.selectedGregorianDate &&
        !widget.isJumpToDateSearchOpen) {
      _pendingJumpDate = widget.state.selectedGregorianDate;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _jumpDateController.dispose();
    _jumpDateFocusNode.dispose();
    _dialogFocusNode.dispose();
    super.dispose();
  }

  String _formatWeekHebrewRange(CalendarState state) {
    final selected = state.selectedGregorianDate;
    final weekStart = addCalendarDays(selected, -(selected.weekday % 7));
    final weekEnd = addCalendarDays(weekStart, 6);
    final startJewish = JewishDate.fromDateTime(weekStart);
    final endJewish = JewishDate.fromDateTime(weekEnd);

    final sameHebrewMonth =
        startJewish.getJewishMonth() == endJewish.getJewishMonth() &&
        startJewish.getJewishYear() == endJewish.getJewishYear();

    if (sameHebrewMonth) {
      return '${formatHebrewDay(startJewish.getJewishDayOfMonth())}-${formatHebrewDay(endJewish.getJewishDayOfMonth())} '
          '${getHebrewMonthNameFor(startJewish)} '
          '${formatHebrewYear(startJewish.getJewishYear())}';
    }

    return '${formatHebrewDay(startJewish.getJewishDayOfMonth())} ${getHebrewMonthNameFor(startJewish)} '
        '${formatHebrewYear(startJewish.getJewishYear())}'
        ' - '
        '${formatHebrewDay(endJewish.getJewishDayOfMonth())} ${getHebrewMonthNameFor(endJewish)} '
        '${formatHebrewYear(endJewish.getJewishYear())}';
  }

  String _formatWeekGregorianRange(CalendarState state) {
    final selected = state.selectedGregorianDate;
    final weekStart = addCalendarDays(selected, -(selected.weekday % 7));
    final weekEnd = addCalendarDays(weekStart, 6);

    final sameGregorianMonth =
        weekStart.month == weekEnd.month && weekStart.year == weekEnd.year;

    if (sameGregorianMonth) {
      return '${weekStart.day}-${weekEnd.day} ${getGregorianMonthName(weekStart.month)} ${weekStart.year}';
    }

    return '${weekStart.day} ${getGregorianMonthName(weekStart.month)} ${weekStart.year}'
        ' - '
        '${weekEnd.day} ${getGregorianMonthName(weekEnd.month)} ${weekEnd.year}';
  }

  Widget _buildDateText(BuildContext context) {
    final s = widget.state;
    final showOhrPrefix =
        s.calendarView != CalendarView.week &&
        shouldShowOhrPrefixForCalendarHeader(state: s);
    final heb = s.calendarView == CalendarView.week
        ? _formatWeekHebrewRange(s)
        : '${showOhrPrefix ? 'אור ל' : ''}${formatHebrewDay(s.selectedJewishDate.getJewishDayOfMonth())} '
              '${getHebrewMonthNameFor(s.selectedJewishDate)} '
              '${formatHebrewYear(s.selectedJewishDate.getJewishYear())}';
    final greg = s.calendarView == CalendarView.week
        ? _formatWeekGregorianRange(s)
        : '${s.selectedGregorianDate.day} ${getGregorianMonthName(s.selectedGregorianDate.month)} ${s.selectedGregorianDate.year}';

    final defaultStyle = Theme.of(context).textTheme.bodyMedium!;
    final baseStyle = s.calendarView == CalendarView.week
        ? defaultStyle.copyWith(
            fontSize: ((defaultStyle.fontSize ?? 14) - 1).clamp(12.0, 14.0),
          )
        : defaultStyle;

    return FittedBox(
      fit: BoxFit.scaleDown,
      // עברי ראשון ב-RTL: העברי תמיד בימין והלועזי בשמאל, גם בממשק LTR.
      child: ContentDirectionality(
        child: RichText(
          textScaler: MediaQuery.textScalerOf(context),
          overflow: TextOverflow.visible,
          maxLines: 1,
          text: TextSpan(
            style: baseStyle,
            children: [
              TextSpan(
                text: heb,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const TextSpan(text: '  •  '),
              TextSpan(
                text: greg,
                style: const TextStyle(fontWeight: FontWeight.normal),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatInputDate(DateTime date) {
    return '${date.day}/${date.month}/${date.year}';
  }

  String _buildCurrentDateHint() {
    final s = widget.state;
    final heb = s.calendarView == CalendarView.week
        ? _formatWeekHebrewRange(s)
        : '${formatHebrewDay(s.selectedJewishDate.getJewishDayOfMonth())} '
              '${getHebrewMonthNameFor(s.selectedJewishDate)} '
              '${formatHebrewYear(s.selectedJewishDate.getJewishYear())}';
    final greg = s.calendarView == CalendarView.week
        ? _formatWeekGregorianRange(s)
        : '${s.selectedGregorianDate.day} ${getGregorianMonthName(s.selectedGregorianDate.month)} ${s.selectedGregorianDate.year}';
    return '$heb • $greg';
  }

  void _prepareJumpDateSearch() {
    _pendingJumpDate = clampJumpToDate(widget.state.selectedGregorianDate);
    _jumpShowHebrew = calendarDefaultShowHebrew(widget.state.calendarType);
    _jumpDateController.clear();
  }

  void _handleJumpDateChanged(String value) {
    final input = value.trim();
    if (input.isEmpty) {
      setState(() {
        _pendingJumpDate = widget.state.selectedGregorianDate;
      });
      return;
    }
    final result = widget.parseInputDate(input);
    if (result == null) return;
    setState(() {
      _pendingJumpDate = clampJumpToDate(result);
    });
  }

  void _refocusSearchWithSelection() {
    _jumpDateFocusNode.requestFocus();
    _jumpDateController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _jumpDateController.text.length,
    );
  }

  void _submitJumpDateSearch() {
    final input = _jumpDateController.text.trim();
    final result = input.isEmpty
        ? _pendingJumpDate
        : widget.parseInputDate(input);
    if (result == null) {
      UiSnack.showError(ToolsMessages.dateParseFailed);
      _refocusSearchWithSelection();
      return;
    }
    if (!isJumpToDateInRange(result)) {
      UiSnack.showError(ToolsMessages.dateOutOfRange);
      _refocusSearchWithSelection();
      return;
    }
    widget.onCloseJumpToDateSearch();
    widget.onJumpToDateSelected(result);
  }

  void _focusDialog() {
    FocusManager.instance.primaryFocus?.unfocus();
    _dialogFocusNode.requestFocus();
  }

  void _movePendingDateByDays(int days) {
    setState(() {
      _pendingJumpDate = clampJumpToDate(
        addCalendarDays(_pendingJumpDate, days),
      );
      _jumpDateController.text = _formatInputDate(_pendingJumpDate);
    });
  }

  /// Enter של רכיב ממוקד בפופאפ (יום, כפתור) שייך לו.
  KeyEventResult _handleDialogKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || !ShortcutHelper.hasNoModifiers) {
      return KeyEventResult.ignored;
    }
    final focused = primaryFocus?.context;
    if (DialogKeyboardNavigator.isConfirmKey(event) &&
        focused != null &&
        !DialogKeyboardNavigator.focusedControlOwnsEnter(focused)) {
      _submitJumpDateSearch();
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.escape ||
            node.hasPrimaryFocus &&
                event.logicalKey == LogicalKeyboardKey.backspace)) {
      widget.onCloseJumpToDateSearch();
      return KeyEventResult.handled;
    }
    // כמו רשת הלוח: ב-RTL התא השמאלי הוא היום הבא.
    final forwardKey = Directionality.of(context) == TextDirection.rtl
        ? LogicalKeyboardKey.arrowLeft
        : LogicalKeyboardKey.arrowRight;
    final backKey = Directionality.of(context) == TextDirection.rtl
        ? LogicalKeyboardKey.arrowRight
        : LogicalKeyboardKey.arrowLeft;
    if (event.logicalKey == forwardKey) {
      _movePendingDateByDays(1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == backKey) {
      _movePendingDateByDays(-1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      _movePendingDateByDays(-7);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _movePendingDateByDays(7);
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  // ── Overlay dialog ────────────────────────────────────────────────────────

  Widget _buildDialogOverlay(BuildContext overlayCtx) {
    final anchorBox =
        _jumpSearchBarKey.currentContext?.findRenderObject() as RenderBox?;
    if (anchorBox == null || !anchorBox.hasSize) return const SizedBox.shrink();

    // קואורדינטות גלובליות (ה-Overlay בד"כ מכסה כל המסך). הפופאפ נצמד לקצה
    // ההתחלה של השדה: הימני ב-RTL, והמרחק מוחשב מקצה ההתחלה של המסך.
    final anchorOffset = anchorBox.localToGlobal(Offset.zero);
    final anchorSize = anchorBox.size;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isRtl = Directionality.of(overlayCtx) == TextDirection.rtl;
    const edge = AppTokens.spaceMD;
    // תיקון narrow screen: הבטח שהגבול העליון של clamp לא יהיה קטן מהתחתון
    final maxAllowedWidth = math.max(1.0, screenWidth - 2 * edge);
    final width = math.min(
      anchorSize.width.clamp(_kJumpPopoverMinWidth, _kJumpPopoverMaxWidth),
      maxAllowedWidth,
    );
    final anchorStart = isRtl
        ? screenWidth - (anchorOffset.dx + anchorSize.width)
        : anchorOffset.dx;
    final maxStart = math.max(edge, screenWidth - width - edge);
    final start = anchorStart.clamp(edge, maxStart);
    final top = anchorOffset.dy + anchorSize.height + AppTokens.spaceXS;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Barrier — translucent: מזהה את ה-tap (לסגירה) אך מאפשר
        // לאירועים לעבור דרכו גם לוידג'טים שמתחת (כגון לוח השנה).
        PositionedDirectional(
          top: anchorOffset.dy + anchorSize.height,
          start: 0,
          end: 0,
          bottom: 0,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: widget.onCloseJumpToDateSearch,
          ),
        ),
        PositionedDirectional(
          start: start,
          top: top,
          width: width,
          child: Focus(
            focusNode: _dialogFocusNode,
            onKeyEvent: _handleDialogKeyEvent,
            child: FloatingPanel(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppDialogHeader(
                    compact: true,
                    icon: FluentIcons.calendar_search_20_regular,
                    title: 'מעבר לתאריך',
                    onClose: widget.onCloseJumpToDateSearch,
                  ),
                  Padding(
                    padding: const EdgeInsets.all(AppTokens.spaceSM),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AppSegmentedControl<bool>(
                          expandToFillWidth: true,
                          currentValue: _jumpShowHebrew,
                          onChanged: (value) =>
                              setState(() => _jumpShowHebrew = value),
                          options: const [
                            SegmentOption(value: true, label: 'לוח עברי'),
                            SegmentOption(value: false, label: 'לוח לועזי'),
                          ],
                        ),
                        const SizedBox(height: AppTokens.spaceSM),
                        JumpToDatePanel(
                          selectedDate: _pendingJumpDate,
                          currentDate: widget.state.todayGregorianDate,
                          showHebrew: _jumpShowHebrew,
                          onDateChanged: (date) {
                            setState(() {
                              _pendingJumpDate = date;
                              _jumpDateController.text = _formatInputDate(
                                date,
                              );
                            });
                          },
                          onCancel: widget.onCloseJumpToDateSearch,
                          onConfirm: _submitJumpDateSearch,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// עוטף פעולה כך שאם החיפוש פתוח — יסגר לפני הפעולה
  VoidCallback _withClose(VoidCallback action) {
    if (!widget.isJumpToDateSearchOpen) return action;
    return () {
      widget.onCloseJumpToDateSearch();
      action();
    };
  }

  Widget _buildInlineSearchField(BuildContext context) {
    const searchKey = ShortcutValidator.currentWindowSearchKey;
    final searchShortcut = context.select(
      (SettingsBloc bloc) =>
          bloc.state.shortcuts[searchKey] ??
          ShortcutValidator.defaultShortcuts[searchKey] ??
          '',
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape):
            widget.onCloseJumpToDateSearch,
        for (final activator in ShortcutHelper.activatorsFromShortcut(
          searchShortcut,
        ))
          activator: widget.onCloseJumpToDateSearch,
      },
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent || !ShortcutHelper.hasNoModifiers) {
            return KeyEventResult.ignored;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
              event.logicalKey == LogicalKeyboardKey.arrowUp) {
            _focusDialog();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: AppTopBarField(
          key: _jumpSearchBarKey,
          child: OtzariaSearchField(
            controller: _jumpDateController,
            focusNode: _jumpDateFocusNode,
            autofocus: true,
            // צר תמיד: השדה יושב בשורה אחת עם הכפתורים, ושדה גבוה מהם היה
            // מכווץ את כל השורה בסרגל.
            slim: true,
            hintText: _buildCurrentDateHint(),
            onChanged: _handleJumpDateChanged,
            onSubmitted: (_) => _submitJumpDateSearch(),
            onClear: () {
              _handleJumpDateChanged('');
              _jumpDateFocusNode.requestFocus();
            },
          ),
        ),
      ),
    );
  }

  Widget _buildGoogleSyncStatus(BuildContext context) {
    final state = widget.state;
    if (!state.googleCalendarEnabled || widget.isOfflineMode) {
      return const SizedBox.shrink();
    }

    final scheme = Theme.of(context).colorScheme;
    final isSyncing = state.googleCalendarSyncInProgress;
    final hasError =
        state.googleCalendarSyncError != null &&
        state.googleCalendarSyncError!.isNotEmpty;

    final backgroundColor = hasError
        ? scheme.errorContainer.withValues(alpha: 0.75)
        : isSyncing
        ? scheme.primaryContainer.withValues(alpha: 0.75)
        : scheme.secondaryContainer.withValues(alpha: 0.55);
    final foregroundColor = hasError
        ? scheme.onErrorContainer
        : isSyncing
        ? scheme.onPrimaryContainer
        : scheme.onSecondaryContainer;

    final tooltip = hasError
        ? state.googleCalendarSyncError!
        : isSyncing
        ? 'סנכרון Google פעיל'
        : state.googleCalendarConnected
        ? 'Google Calendar מחובר'
        : 'Google Calendar מופעל אך לא מחובר';

    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 4),
      child: ContainedTooltip(
        message: tooltip,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: AppTokens.borderRadiusAll,
            border: Border.all(
              color: foregroundColor.withValues(alpha: 0.18),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isSyncing)
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(foregroundColor),
                  ),
                )
              else
                Icon(
                  hasError
                      ? FluentIcons.warning_24_regular
                      : state.googleCalendarConnected
                      ? FluentIcons.arrow_sync_circle_24_filled
                      : FluentIcons.arrow_sync_24_regular,
                  size: 14,
                  color: foregroundColor,
                ),
              const SizedBox(width: 6),
              Text(
                isSyncing ? 'מסנכרן' : (hasError ? 'שגיאת סנכרון' : 'Google'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: foregroundColor,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;

    return OverlayPortal(
      controller: _overlayPortalController,
      overlayChildBuilder: _buildDialogOverlay,
      child: Builder(
        builder: (context) {
          final isCompact = AppDensity.of(context).isCompact;

          // ── כפתורים משותפים ───────────────────────────────────────────────
          final prevBtn = BarButton.icon(
            compact: isCompact,
            tooltip: 'קודם',
            icon: FluentIcons.chevron_left_24_regular,
            onPressed: _withClose(widget.onPreviousPeriod),
          );
          final nextBtn = BarButton.icon(
            compact: isCompact,
            tooltip: 'הבא',
            icon: FluentIcons.chevron_right_24_regular,
            onPressed: _withClose(widget.onNextPeriod),
          );
          final todayBtn = BarButton.text(
            text: 'היום',
            icon: FluentIcons.calendar_today_24_regular,
            onPressed: _withClose(widget.onJumpToToday),
          );
          // כשהחיפוש פתוח — כפתור ה-jump הופך לכפתור סגירה עם אייקון X
          final jumpBtn = BarButton.icon(
            compact: isCompact,
            tooltip: widget.isJumpToDateSearchOpen
                ? 'סגור מעבר לתאריך'
                : 'מעבר לתאריך',
            icon: widget.isJumpToDateSearchOpen
                ? FluentIcons.dismiss_24_regular
                : FluentIcons.calendar_search_20_regular,
            iconWidget: widget.isJumpToDateSearchOpen
                ? Icon(
                    FluentIcons.dismiss_24_regular,
                    size: isCompact ? 16 : 20,
                  )
                : Icon(
                    FluentIcons.calendar_search_20_regular,
                    size: isCompact ? 16 : 20,
                  ),
            selected: widget.isJumpToDateSearchOpen,
            onPressed: widget.onToggleJumpToDateSearch,
          );
          final settingsBtn = BarButton.icon(
            compact: isCompact,
            tooltip: 'הגדרות לוח שנה',
            icon: widget.isSettingsPanelOpen
                ? FluentIcons.settings_24_filled
                : FluentIcons.settings_24_regular,
            selected: widget.isSettingsPanelOpen,
            onPressed: _withClose(widget.onToggleSettingsPanel),
          );
          final eventsBtn = BarButton.icon(
            compact: isCompact,
            tooltip: 'אירועים',
            icon:
                widget.isSidePanelVisible &&
                    widget.activeSidePanelView == CalendarSidePanelView.events
                ? OtzariaIcons.task_list_square_24_filled
                : OtzariaIcons.task_list_square_24_regular,
            selected:
                widget.isSidePanelVisible &&
                widget.activeSidePanelView == CalendarSidePanelView.events,
            onPressed: _withClose(widget.onToggleEventsPanel),
          );
          final timesBtn = BarButton.icon(
            compact: isCompact,
            tooltip: 'זמנים',
            icon:
                widget.isSidePanelVisible &&
                    widget.activeSidePanelView == CalendarSidePanelView.times
                ? FluentIcons.clock_24_filled
                : FluentIcons.clock_24_regular,
            selected:
                widget.isSidePanelVisible &&
                widget.activeSidePanelView == CalendarSidePanelView.times,
            onPressed: _withClose(widget.onToggleTimesPanel),
          );
          final printBtn = BarButton.icon(
            compact: isCompact,
            tooltip: 'הדפסה',
            icon: FluentIcons.print_24_regular,
            onPressed: _withClose(widget.onPrint),
          );
          final viewSwitcher = _buildViewSwitcher(state);
          final trailingActions = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildGoogleSyncStatus(context),
              printBtn,
              _buildTopBarDivider(context, isCompact),
              timesBtn,
              eventsBtn,
              _buildTopBarDivider(context, isCompact),
              settingsBtn,
            ],
          );
          final dateAreaWidth = state.calendarView == CalendarView.week
              ? _kWeekDateAreaWidth
              : _kMonthDateAreaWidth;
          final dateNavGap = state.calendarView == CalendarView.week
              ? _kWeekDateNavGap
              : _kMonthDateNavGap;
          // ── אזור התאריך — todayBtn ו-jumpBtn תמיד צמודים לתאריך ─────────────
          // סדר (RTL): todayBtn | jumpBtn | ← prevBtn  תאריך  nextBtn →
          final dateSlot = Padding(
            padding: EdgeInsets.symmetric(horizontal: dateNavGap),
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: dateAreaWidth),
              child: IntrinsicWidth(
                child: Center(child: _buildDateText(context)),
              ),
            ),
          );
          final dateNavGroup = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              todayBtn,
              const SizedBox(width: 4),
              jumpBtn,
              const SizedBox(width: 4),
              prevBtn,
              // בחיפוש רק התאריך מתחלף בשדה, באותו רוחב, והכפתורים נשארים
              // במקומם (#7559).
              if (widget.isJumpToDateSearchOpen)
                Stack(
                  alignment: Alignment.center,
                  clipBehavior: Clip.none,
                  children: [
                    // בגובה השדה, כדי שכל השדה יקבל לחיצות.
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: AppInputTokens.compactHeight,
                      ),
                      child: Visibility(
                        visible: false,
                        maintainState: true,
                        maintainAnimation: true,
                        maintainSize: true,
                        child: dateSlot,
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      child: _buildInlineSearchField(context),
                    ),
                  ],
                )
              else
                dateSlot,
              nextBtn,
            ],
          );

          return LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < _kTopBarNarrowBreakpoint;
              final isMedium =
                  constraints.maxWidth >= _kTopBarNarrowBreakpoint &&
                  constraints.maxWidth < _kTopBarMediumBreakpoint;

              // medium — layout דו-שורתי:
              // שורה 1: viewSwitcher + trailingActions
              // שורה 2: todayBtn | jumpBtn | ← תאריך → (dateNavGroup כולל הכל)
              // narrow — שלוש שורות: ארבעת הכפתורים לא נכנסים לצד
              // ה-viewSwitcher, וב-Wrap הם יורדים לשורה שנייה שנחתכת בגובה
              // הסרגל ונסתרת מאחורי שורת התאריך. ה-viewSwitcher עובר לשורה משלו.
              if (isNarrow || isMedium) {
                final dateRow = Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.center,
                      child: dateNavGroup,
                    ),
                  ),
                );

                if (isNarrow) {
                  return AppTopBar(
                    center: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: trailingActions,
                      ),
                    ),
                    secondaryRow: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsetsDirectional.fromSTEB(
                            AppTokens.spaceSM,
                            AppTokens.spaceSM,
                            AppTokens.spaceSM,
                            0,
                          ),
                          child: Center(child: viewSwitcher),
                        ),
                        dateRow,
                      ],
                    ),
                  );
                }

                return AppTopBar(
                  center: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    runAlignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: AppTokens.spaceSMD,
                    runSpacing: 8,
                    children: [
                      viewSwitcher,
                      trailingActions,
                    ],
                  ),
                  secondaryRow: dateRow,
                );
              }

              // wide (≥ _kTopBarMediumBreakpoint): NavigationToolbar ממרכז
              // את dateNavGroup גאומטרית בסרגל, viewSwitcher ו-trailingActions בצדדים.
              return AppTopBar(
                leadingItems: [
                  AppTopBarItem(widget: viewSwitcher),
                ],
                center: Align(
                  alignment: Alignment.center,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: dateNavGroup,
                  ),
                ),
                trailingItems: [
                  AppTopBarItem(widget: trailingActions),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildTopBarDivider(BuildContext context, bool isCompact) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: SizedBox(
        height: isCompact ? 18.0 : 24.0,
        child: VerticalDivider(
          width: 9.0,
          thickness: 1.0,
          color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.32),
        ),
      ),
    );
  }

  // ── View switcher ─────────────────────────────────────────────────────────

  Widget _buildViewSwitcher(CalendarState state) {
    return AppSegmentedControl<CalendarView>(
      currentValue: state.calendarView,
      options: const [
        SegmentOption(
          value: CalendarView.week,
          label: 'שבוע',
          icon: FluentIcons.calendar_week_start_24_regular,
        ),
        SegmentOption(
          value: CalendarView.month,
          label: 'חודש',
          icon: FluentIcons.calendar_month_24_regular,
        ),
      ],
      onChanged: (view) => _withClose(() => widget.onViewChanged(view))(),
    );
  }
}
