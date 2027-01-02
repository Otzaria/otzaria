// lib/tools/calendar/calendar_screen.dart

import 'package:otzaria/tools/calendar/dialogs/calendar_about_dialog.dart';

import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:kosher_dart/kosher_dart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/printing/pdf_export_cancellation.dart';
import 'package:otzaria/printing/view/printing_screen.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/shortcuts/shortcut_helper.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/layout/context_overlay_panel.dart';
import 'package:otzaria/widgets/layout/adaptive_side_pane.dart';
import 'package:otzaria/widgets/layout/side_pane_specs.dart';
import 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';
import 'package:otzaria/tools/calendar/dialogs/calendar_event_dialog.dart';
import 'package:otzaria/tools/calendar/dialogs/calendar_print_dialog.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_navigation_helpers.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_side_panel.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_events_panel.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_settings_panel.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_times_panel.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_main_panel.dart';
import 'package:otzaria/tools/calendar/widgets/calendar_top_bar.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_print_helpers.dart'
    as print_helper;
import 'package:otzaria/widgets/widgets_exports.dart';

export 'package:otzaria/tools/calendar/bloc/calendar_cubit.dart';

/// מתחת לגובה הזה, בפריסה המוערמת (רוחב צר), שורות החודש נדחסות והתוכן בתאים
/// גולש מהם. לכן החלונית שמתחת ללוח מוסתרת כברירת מחדל והלוח תופס את כל
/// הגובה; כפתורי הזמנים והאירועים בסרגל מציגים אותה.
const double _kStackedSidePanelMinHeight = 600;

class CalendarWidget extends StatefulWidget {
  const CalendarWidget({super.key});

  @override
  State<CalendarWidget> createState() => CalendarWidgetState();
}

class CalendarWidgetState extends State<CalendarWidget> {
  late final FocusNode _keyboardFocusNode;
  Timer? _keyRepeatTimer;
  LogicalKeyboardKey? _currentPressedKey;
  bool _isJumpToDateSearchOpen = false;
  bool _isCreateEventDialogOpen = false;

  // אותו מופע בכל בנייה של המסך: הלוח נבנה מחדש רק כשמשתנה משהו שהוא מציג
  // (ר' CalendarMainPanel), ולא בכל בחירת יום או עדכון של חלונית הצד.
  late final Widget _mainPanel = CalendarMainPanel(
    onCreateEvent: ({existingEvent, specificDate}) => _showCreateEventDialog(
      context,
      context.read<CalendarCubit>().state,
      existingEvent: existingEvent,
      specificDate: specificDate,
    ),
  );
  bool _isPrintDialogOpen = false;
  bool _isSidebarVisible = false;
  bool _isSidebarExplicitlyClosed = false;
  bool _isSidebarAutoHiddenForNarrow = false;
  bool? _lastHasRoomForSideBySide;
  bool? _lastShortStacked;
  bool _isSettingsPanelOpen = false;
  double _sidePanelWidth = 360;
  CalendarSidePanelView _sidePanelView = CalendarSidePanelView.times;
  // נלכד ב-initState: ב-dispose אין גישה בטוחה ל-context.
  CalendarCubit? _cubit;

  // ─── Lifecycle ──────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _cubit = context.read<CalendarCubit>();
    _cubit?.registerCalendarWidget();
    _keyboardFocusNode = FocusNode(skipTraversal: true, canRequestFocus: true);
    _keyboardFocusNode.addListener(_onFocusChange);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _requestFocusIfNeeded(),
    );
  }

  @override
  void didUpdateWidget(CalendarWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _requestFocusIfNeeded(),
    );
  }

  void _onFocusChange() {
    if (!_keyboardFocusNode.hasFocus) _stopKeyRepeat();
  }

  void _requestFocusIfNeeded() {
    if (!mounted || !_keyboardFocusNode.canRequestFocus) return;
    if (!_keyboardFocusNode.hasFocus) {
      _keyboardFocusNode.requestFocus();
    }
  }

  void requestKeyboardFocus() => _requestFocusIfNeeded();

  @override
  void deactivate() {
    if (_isSettingsPanelOpen) {
      _isSettingsPanelOpen = false;
    }
    super.deactivate();
  }

  @override
  void dispose() {
    _keyboardFocusNode.removeListener(_onFocusChange);
    _stopKeyRepeat();
    _keyboardFocusNode.dispose();
    _cubit?.unregisterCalendarWidget();
    super.dispose();
  }

  // ─── Keyboard ───────────────────────────────────────────────────────────────

  void _stopKeyRepeat() {
    _keyRepeatTimer?.cancel();
    _keyRepeatTimer = null;
    _currentPressedKey = null;
  }

  bool _isNavigationKey(LogicalKeyboardKey key) {
    return key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown;
  }

  KeyEventResult _handleCalendarKeyEvent(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (!_isNavigationKey(key)) return KeyEventResult.ignored;
    // בשדה החיפוש ובחלונית ההגדרות החיצים שייכים להם, לא לתאריך.
    if (event is! KeyUpEvent &&
        (ShortcutHelper.isEditingText ||
            _isSettingsPanelOpen && !node.hasPrimaryFocus)) {
      return KeyEventResult.ignored;
    }
    // Ctrl+חצים הם ניווט חודש/שנה (CallbackShortcuts שמעל), ושאר הצירופים
    // לקיצורי המשתמש; בלי זה הצומת הזה בולע אותם כמעבר יום/שבוע.
    if (!ShortcutHelper.hasNoModifiers) {
      if (event is KeyUpEvent) _stopKeyRepeat();
      return KeyEventResult.ignored;
    }
    final cubit = context.read<CalendarCubit>();
    if (event is KeyRepeatEvent) return KeyEventResult.handled;
    if (event is KeyDownEvent) {
      if (_currentPressedKey != key) {
        _executeNavigationAction(key, cubit);
        _currentPressedKey = key;
        _keyRepeatTimer?.cancel();
        _keyRepeatTimer = Timer(const Duration(milliseconds: 400), () {
          _keyRepeatTimer = Timer.periodic(const Duration(milliseconds: 80), (
            timer,
          ) {
            final pressedKey = _currentPressedKey;
            if (pressedKey != null &&
                mounted &&
                HardwareKeyboard.instance.logicalKeysPressed.contains(
                  pressedKey,
                )) {
              _executeNavigationAction(pressedKey, cubit);
            } else {
              _stopKeyRepeat();
              timer.cancel();
            }
          });
        });
      }
    } else if (event is KeyUpEvent) {
      if (key == _currentPressedKey) _stopKeyRepeat();
    }
    return KeyEventResult.handled;
  }

  void _executeNavigationAction(LogicalKeyboardKey key, CalendarCubit cubit) {
    if (key == LogicalKeyboardKey.arrowRight) {
      cubit.navigateToPreviousDay();
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      cubit.navigateToNextDay();
    } else if (key == LogicalKeyboardKey.arrowUp) {
      cubit.navigateToPreviousWeek();
    } else if (key == LogicalKeyboardKey.arrowDown) {
      cubit.navigateToNextWeek();
    }
  }

  bool _isTextFieldFocused() {
    final w = FocusManager.instance.primaryFocus?.context?.widget;
    return w is TextField ||
        w is EditableText ||
        w.runtimeType.toString().contains('TextField');
  }

  /// ממיר מחרוזת קיצור (כגון 'ctrl+shift+f') ל-[ShortcutActivator].
  ///
  /// מחזיר [SingleActivator] עם modifiers מתאימים.
  /// אם המחרוזת אינה ניתנת לניתוח, או שהמשתמש הסיר את הקיצור, מחזיר `null`.
  ShortcutActivator? _shortcutActivator(
    Map<String, String> shortcuts,
    String key,
    String fallback,
  ) {
    final configuredShortcut = shortcuts[key];
    if (configuredShortcut == '') return null;
    final configuredActivator = configuredShortcut == null
        ? null
        : ShortcutHelper.activatorFromShortcut(
            configuredShortcut,
          );
    if (configuredShortcut != null && configuredActivator == null) {
      debugPrint('Invalid shortcut for $key: $configuredShortcut');
    }

    final fallbackActivator = ShortcutHelper.activatorFromShortcut(fallback);
    if (fallbackActivator == null) {
      debugPrint('Invalid fallback shortcut for $key: $fallback');
    }

    return configuredActivator ?? fallbackActivator;
  }

  void _navigateMonth(BuildContext context, {required bool forward}) {
    final cubit = context.read<CalendarCubit>();
    final newDate = shiftGregorianMonthPreservingDay(
      cubit.state.selectedGregorianDate,
      forward: forward,
    );
    cubit.jumpToDate(newDate);
  }

  void _navigateYear(BuildContext context, {required bool forward}) {
    final cubit = context.read<CalendarCubit>();
    final current = cubit.state.selectedGregorianDate;
    cubit.jumpToDate(
      DateTime(current.year + (forward ? 1 : -1), current.month, current.day),
    );
  }

  void _toggleTimesPanel() {
    setState(() {
      if (_sidePanelView == CalendarSidePanelView.times && _isSidebarVisible) {
        _isSidebarVisible = false;
        _isSidebarExplicitlyClosed = true;
        return;
      }
      _sidePanelView = CalendarSidePanelView.times;
      _isSidebarVisible = true;
      _isSidebarExplicitlyClosed = false;
      _isSidebarAutoHiddenForNarrow = false;
    });
  }

  void _toggleEventsPanel() {
    setState(() {
      if (_sidePanelView == CalendarSidePanelView.events && _isSidebarVisible) {
        _isSidebarVisible = false;
        _isSidebarExplicitlyClosed = true;
        return;
      }
      _sidePanelView = CalendarSidePanelView.events;
      _isSidebarVisible = true;
      _isSidebarExplicitlyClosed = false;
      _isSidebarAutoHiddenForNarrow = false;
    });
  }

  /// מהפריסה האחרונה (LayoutBuilder של המסך).
  bool _hasRoomForSideBySide = true;

  void _toggleSettingsPanel() {
    // אותה החלטה כמו בפריסה: לפי הרוחב שהמסך קיבל, לא לפי החלון.
    final isNarrowForOverlay = !_hasRoomForSideBySide;

    setState(() {
      final nextOpen = !_isSettingsPanelOpen;
      _isSettingsPanelOpen = nextOpen;

      if (nextOpen && isNarrowForOverlay && _isSidebarVisible) {
        _isSidebarVisible = false;
        _isSidebarAutoHiddenForNarrow = true;
      }
    });
  }

  // ─── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<CalendarCubit, CalendarState>(
      builder: (context, state) {
        final (shortcuts, isOfflineMode) = context
            .select<SettingsBloc, (Map<String, String>, bool)>(
              (bloc) => (bloc.state.shortcuts, bloc.state.isOfflineMode),
            );
        final bindings = <ShortcutActivator, VoidCallback>{};

        void registerShortcut(
          String settingsKey,
          String fallback,
          VoidCallback callback,
        ) {
          final activator = _shortcutActivator(
            shortcuts,
            settingsKey,
            fallback,
          );
          if (activator != null) {
            bindings[activator] = callback;
          }
          // מקשי לוח הספרות המקבילים.
          for (final equivalent in ShortcutHelper.activatorsFromShortcut(
            shortcuts[settingsKey] ?? fallback,
          ).skip(1)) {
            bindings[equivalent] = callback;
          }
        }

        registerShortcut(
          'key-shortcut-calendar-toggle-times',
          'ctrl+t',
          () {
            if (_isTextFieldFocused()) return;
            _toggleTimesPanel();
          },
        );
        registerShortcut(
          'key-shortcut-calendar-toggle-events',
          'ctrl+e',
          () {
            if (_isTextFieldFocused()) return;
            _toggleEventsPanel();
          },
        );
        registerShortcut(
          'key-shortcut-calendar-today',
          'ctrl+d',
          () {
            if (_isTextFieldFocused()) return;
            context.read<CalendarCubit>().jumpToToday();
          },
        );
        registerShortcut(
          'key-shortcut-search-current-window',
          'ctrl+f',
          () {
            if (_isTextFieldFocused()) return;
            _toggleJumpToDateSearch();
          },
        );
        registerShortcut(
          'key-shortcut-calendar-create-event',
          'ctrl+shift+n',
          () {
            if (_isTextFieldFocused()) return;
            _showCreateEventDialog(context, state);
          },
        );
        registerShortcut(
          'key-shortcut-calendar-toggle-view',
          'ctrl+shift+e',
          () {
            if (_isTextFieldFocused()) return;
            final cubit = context.read<CalendarCubit>();
            cubit.changeCalendarView(switch (state.calendarView) {
              CalendarView.month => CalendarView.week,
              CalendarView.week => CalendarView.month,
              CalendarView.day => CalendarView.month,
            });
          },
        );
        registerShortcut('key-shortcut-print', 'ctrl+p', () {
          if (_isTextFieldFocused()) return;
          _togglePrintCalendar(context, state);
        });
        registerShortcut(
          'key-shortcut-open-context-settings',
          'ctrl+shift+comma',
          _toggleSettingsPanel,
        );

        bindings[const SingleActivator(
          LogicalKeyboardKey.arrowLeft,
          control: true,
        )] = () {
          if (_isTextFieldFocused()) return;
          _navigateMonth(context, forward: true);
        };
        bindings[const SingleActivator(
          LogicalKeyboardKey.arrowRight,
          control: true,
        )] = () {
          if (_isTextFieldFocused()) return;
          _navigateMonth(context, forward: false);
        };
        bindings[const SingleActivator(
          LogicalKeyboardKey.arrowUp,
          control: true,
        )] = () {
          if (_isTextFieldFocused()) return;
          _navigateYear(context, forward: true);
        };
        bindings[const SingleActivator(
          LogicalKeyboardKey.arrowDown,
          control: true,
        )] = () {
          if (_isTextFieldFocused()) return;
          _navigateYear(context, forward: false);
        };

        // חלופה ל-Ctrl+חצים בכל הפלטפורמות: ב-macOS הצירופים האלה שמורים
        // למערכת (Spaces) והאפליקציה כמעט לא מקבלת אותם.
        // קיצורים קבועים, לא מהגדרות הקיצורים.
        for (final entry in <(LogicalKeyboardKey, bool, bool)>[
          (LogicalKeyboardKey.pageDown, false, true),
          (LogicalKeyboardKey.pageUp, false, false),
          (LogicalKeyboardKey.pageDown, true, true),
          (LogicalKeyboardKey.pageUp, true, false),
        ]) {
          final (key, byYear, forward) = entry;
          bindings[SingleActivator(key, shift: byYear)] = () {
            if (_isTextFieldFocused()) return;
            if (byYear) {
              _navigateYear(context, forward: forward);
            } else {
              _navigateMonth(context, forward: forward);
            }
          };
        }

        return CallbackShortcuts(
          bindings: bindings,
          child: Focus(
            focusNode: _keyboardFocusNode,
            autofocus: true,
            onKeyEvent: _handleCalendarKeyEvent,
            child: GestureDetector(
              onTap: () => _keyboardFocusNode.requestFocus(),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final isMobile =
                      constraints.maxWidth < LayoutBreakpoints.compact;
                  final hasRoomForSideBySide =
                      constraints.maxWidth >=
                      LayoutConstraints.sideBySideMinWidth;
                  _hasRoomForSideBySide = hasRoomForSideBySide;
                  _syncSidebarVisibilityForWidth(
                    hasRoomForSideBySide,
                    isMobile: isMobile,
                    isShortStacked:
                        isMobile &&
                        constraints.maxHeight < _kStackedSidePanelMinHeight,
                  );
                  return Scaffold(
                    backgroundColor: Colors.transparent,
                    // ── גוף: Topbar + תוכן ──────────────────────────────
                    body: Column(
                      children: [
                        CalendarTopBar(
                          state: state,
                          isOfflineMode: isOfflineMode,
                          onJumpToToday: () =>
                              context.read<CalendarCubit>().jumpToToday(),
                          onPreviousPeriod: () =>
                              context.read<CalendarCubit>().previous(),
                          onNextPeriod: () =>
                              context.read<CalendarCubit>().next(),
                          onViewChanged: (v) => context
                              .read<CalendarCubit>()
                              .changeCalendarView(v),
                          activeSidePanelView: _sidePanelView,
                          isSidePanelVisible: _isSidebarVisible,
                          isSettingsPanelOpen: _isSettingsPanelOpen,
                          onToggleTimesPanel: _toggleTimesPanel,
                          onToggleEventsPanel: _toggleEventsPanel,
                          onToggleSettingsPanel: _toggleSettingsPanel,
                          onPrint: () => _togglePrintCalendar(context, state),
                          isJumpToDateSearchOpen: _isJumpToDateSearchOpen,
                          onToggleJumpToDateSearch: _toggleJumpToDateSearch,
                          onCloseJumpToDateSearch: _closeJumpToDateSearch,
                          parseInputDate: (input) =>
                              parseCalendarInputDate(context, input),
                          onJumpToDateSelected: (date) {
                            context.read<CalendarCubit>().jumpToDate(date);
                          },
                        ),
                        // תוכן
                        Expanded(
                          child: isMobile
                              ? _buildMobileLayout(
                                  context,
                                  state,
                                  shortStacked:
                                      constraints.maxHeight <
                                      _kStackedSidePanelMinHeight,
                                )
                              : _buildDesktopLayout(context, state),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  // ─── Layouts ────────────────────────────────────────────────────────────────

  Widget _buildDesktopLayout(BuildContext context, CalendarState state) {
    return Stack(
      children: [
        // תוכן ראשי + חלונית צד
        AdaptiveSidePane(
          isOpen: _isSidebarVisible,
          alignment: AlignmentDirectional.centerStart, // שמאל בעברית (RTL)
          mainContent: _mainPanel,
          paneContent: _buildSidePanel(context, state),
          paneWidth: _sidePanelWidth,
          minMainContentWidth: SidePaneSpecs.calendar.minMainContentWidth,
          onClose: _handleSidebarClosedByUser,
          autoHandleResponsiveVisibility: false,
          isResizable: true,
          minPaneWidth: SidePaneSpecs.calendar.minPaneWidth,
          maxPaneWidth: SidePaneSpecs.calendar.maxPaneWidth,
          onPaneWidthChanged: (nextWidth) {
            _sidePanelWidth = nextWidth;
          },
          widePaneBuilder: (context, paneContent, paneWidth) => Padding(
            // מרווח קטן בימין: שם פס הגלילה של חלונית הזמנים
            // (EdgeScrollbarBehavior.right). תוכן המסך תמיד RTL
            // (ContentDirectionality), ולכן start הוא תמיד ימין.
            padding: const EdgeInsetsDirectional.only(start: 4, end: 16),
            child: paneContent,
          ),
          narrowPaneBuilder: (context, paneContent) => Material(
            color: AppSurfaces.panelBackground(context),
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(8, 4, 8, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // בשורה משלו ולא מעל התוכן: בפינה הזאת יושבים הפקדים
                    // הראשונים של חלוניות הזמנים והאירועים.
                    BarButton.icon(
                      tooltip: 'סגור חלונית',
                      icon: FluentIcons.dismiss_24_regular,
                      onPressed: _handleSidebarClosedByUser,
                    ),
                    Expanded(child: paneContent),
                  ],
                ),
              ),
            ),
          ),
        ),
        // פאנל הגדרות overlay
        ContextOverlayPanel(
          isOpen: _isSettingsPanelOpen,
          onClose: _toggleSettingsPanel,
          title: 'הגדרות',
          child: const Expanded(
            child: CalendarSettingsPanel(),
          ),
        ),
      ],
    );
  }

  Widget _buildMobileLayout(
    BuildContext context,
    CalendarState state, {
    required bool shortStacked,
  }) {
    // בגובה נמוך שני החלקים לא נכנסים יחד (תאי היום נלחצים לגובה של פיקסלים
    // בודדים), ולכן החלונית שהמשתמש הציג מחליפה את הלוח, וכפתור "סגור חלונית"
    // שבה מחזיר אותו.
    final panelOnly = shortStacked && _isSidebarVisible;
    // במסך צר אין מקום לפריסה זה-לצד-זה (sideBySideMinWidth=840), אז במקום
    // להחביא את חלונית הצד מאחורי טוגל מוצגים אותה מתחת ללוח. חלוקה 3:2 —
    // הלוח (חלוקת התצוגה הראשית) מקבל את רוב המקום והזמנים/אירועים מתחת.
    // המשתמש עדיין יכול לכווץ את החלק התחתון דרך כפתור ה-toggle בסרגל העליון.
    return Stack(
      children: [
        Column(
          children: [
            if (!panelOnly)
              Expanded(
                flex: 3,
                child: _mainPanel,
              ),
            if (_isSidebarVisible) ...[
              if (!panelOnly)
                Divider(
                  height: 1,
                  thickness: 1,
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              Expanded(
                flex: 2,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 8,
                  ),
                  child: _buildSidePanel(context, state),
                ),
              ),
            ],
          ],
        ),
        ContextOverlayPanel(
          isOpen: _isSettingsPanelOpen,
          onClose: _toggleSettingsPanel,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Text(
                      'הגדרות',
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
              const Expanded(
                child: CalendarSettingsPanel(),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _syncSidebarVisibilityForWidth(
    bool hasRoomForSideBySide, {
    required bool isMobile,
    required bool isShortStacked,
  }) {
    final previousHasRoomForSideBySide = _lastHasRoomForSideBySide;
    _lastHasRoomForSideBySide = hasRoomForSideBySide;
    final wasShortStacked = _lastShortStacked;
    _lastShortStacked = isShortStacked;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      // במסך מוביילי הפריסה מוערמת — לוח למעלה וזמנים למטה — כך ששתי
      // החלוניות נראות יחד ואין צורך לחבא את חלונית הצד. דילוג על מנגנון
      // ה-auto-hide המיועד לטווח ה-medium (600-840) שבו חלונית הצד הופכת
      // ל-overlay.
      if (isMobile) {
        // גובה נמוך: החלונית מוסתרת כברירת מחדל והמשתמש מציג אותה בכפתור. עם
        // הגדלת הגובה היא חוזרת (אלא אם המשתמש סגר אותה בעצמו).
        if (isShortStacked) {
          if (wasShortStacked != true &&
              (_isSidebarVisible || !_isSidebarAutoHiddenForNarrow)) {
            setState(() {
              _isSidebarVisible = false;
              _isSidebarAutoHiddenForNarrow = !_isSidebarExplicitlyClosed;
            });
          }
          return;
        }
        if (!_isSidebarVisible &&
            !_isSidebarExplicitlyClosed &&
            (_isSidebarAutoHiddenForNarrow ||
                previousHasRoomForSideBySide == null)) {
          setState(() {
            _isSidebarVisible = true;
            _isSidebarAutoHiddenForNarrow = false;
          });
        }
        return;
      }

      if (previousHasRoomForSideBySide == null) {
        if (hasRoomForSideBySide &&
            !_isSidebarVisible &&
            !_isSidebarExplicitlyClosed) {
          setState(() {
            _isSidebarVisible = true;
            _isSidebarAutoHiddenForNarrow = false;
          });
        }
        return;
      }

      if (previousHasRoomForSideBySide == true &&
          !hasRoomForSideBySide &&
          _isSidebarVisible &&
          !_isSidebarAutoHiddenForNarrow) {
        setState(() {
          _isSidebarVisible = false;
          _isSidebarAutoHiddenForNarrow = true;
        });
        return;
      }

      if (previousHasRoomForSideBySide == false &&
          hasRoomForSideBySide &&
          !_isSidebarVisible &&
          !_isSidebarExplicitlyClosed) {
        setState(() {
          _isSidebarVisible = true;
          _isSidebarAutoHiddenForNarrow = false;
        });
        return;
      }

      if (hasRoomForSideBySide && _isSidebarAutoHiddenForNarrow) {
        setState(() {
          _isSidebarAutoHiddenForNarrow = false;
        });
      }
    });
  }

  void _handleSidebarClosedByUser() {
    setState(() {
      _isSidebarVisible = false;
      _isSidebarExplicitlyClosed = true;
      _isSidebarAutoHiddenForNarrow = false;
    });
  }

  Widget _buildSidePanel(BuildContext context, CalendarState state) {
    return CalendarSidePanel(
      activeView: _sidePanelView,
      timesPanel: CalendarTimesPanel(
        state: state,
        onOpenCalendarCalculationPage: _openCalendarCalculationPage,
      ),
      eventsPanel: CalendarEventsPanel(
        state: state,
        // ה-select ב-build מבטיח בנייה מחדש כשמצב מנותק משתנה.
        isOfflineMode: context.read<SettingsBloc>().state.isOfflineMode,
        onCreateEvent: ({existingEvent, specificDate}) =>
            _showCreateEventDialog(
              context,
              state,
              existingEvent: existingEvent,
              specificDate: specificDate,
            ),
      ),
    );
  }

  // ─── Dialogs ─────────────────────────────────────────────────────────────────

  void _toggleJumpToDateSearch() {
    setState(() => _isJumpToDateSearchOpen = !_isJumpToDateSearchOpen);
  }

  void _closeJumpToDateSearch() {
    setState(() => _isJumpToDateSearchOpen = false);
  }

  void _showCreateEventDialog(
    BuildContext context,
    CalendarState state, {
    CustomEvent? existingEvent,
    DateTime? specificDate,
  }) {
    if (_isCreateEventDialogOpen) {
      Navigator.of(context).pop();
      _isCreateEventDialogOpen = false;
      return;
    }
    _isCreateEventDialogOpen = true;
    showCalendarEventDialog(
      context: context,
      state: state,
      existingEvent: existingEvent,
      specificDate: specificDate,
    ).then((result) {
      _isCreateEventDialogOpen = false;
      if (result == null || !context.mounted) return;
      final cubit = context.read<CalendarCubit>();
      if (existingEvent != null) {
        final jd = JewishDate.fromDateTime(result.selectedDate);
        cubit.updateEvent(
          existingEvent.copyWith(
            title: result.title,
            description: result.description,
            baseGregorianDate: result.selectedDate,
            baseJewishYear: jd.getJewishYear(),
            baseJewishMonth: jd.getJewishMonth(),
            baseJewishDay: jd.getJewishDayOfMonth(),
            recurrenceType: result.recurrenceType,
            weeklyDays: () => result.weeklyDays,
            recurringYears: () => result.recurringYears,
            eventTime: () => result.eventTime,
            endTime: () => result.endTime,
            endGregorianDate: () => result.endGregorianDate,
            colorIndex: result.colorChanged ? () => result.colorIndex : null,
            inheritedColorIndex: result.colorChanged ? () => null : null,
            googleColorId: result.colorChanged
                ? () => CalendarEventColors.googleColorIdForIndex(
                    result.colorIndex,
                  )
                : null,
            notificationMinutes: result.notificationMinutes,
            leapAdarMonth: () => result.leapAdarMonth,
          ),
        );
      } else {
        cubit.addEvent(
          title: result.title,
          description: result.description,
          baseGregorianDate: result.selectedDate,
          recurrenceType: result.recurrenceType,
          weeklyDays: result.weeklyDays,
          recurringYears: result.recurringYears,
          eventTime: result.eventTime,
          endTime: result.endTime,
          endGregorianDate: result.endGregorianDate,
          colorIndex: result.colorIndex,
          notificationMinutes: result.notificationMinutes,
          leapAdarMonth: result.leapAdarMonth,
        );
      }
    });
  }

  void _togglePrintCalendar(BuildContext context, CalendarState state) {
    if (_isPrintDialogOpen) {
      Navigator.of(context).pop();
      _isPrintDialogOpen = false;
      return;
    }
    _isPrintDialogOpen = true;
    showCalendarPrintDialog(
      context: context,
      calendarView: state.calendarView,
      enabledZmanim: state.enabledZmanim,
      closeShortcut: _shortcutActivator(
        context.read<SettingsBloc>().state.shortcuts,
        'key-shortcut-print',
        'ctrl+p',
      ),
    ).then((request) {
      _isPrintDialogOpen = false;
      if (request == null || !context.mounted) return;
      final cancellation = PdfExportCancellationToken();
      showDialogUntilTornDown(
        context: context,
        barrierDismissible: false,
        builder: (_) => PrintingScreen(
          data: Future.value(''),
          bookId: 'calendar',
          createPdfOverride: (format) => print_helper.createCalendarPdf(
            state,
            format,
            count: request.count,
            view: request.view,
            includeEvents: request.includeEvents,
            printedZmanim: request.zmanim,
            cancellation: cancellation,
          ),
        ),
      ).whenComplete(cancellation.dispose);
    });
  }

  Future<void> _openCalendarCalculationPage(BuildContext context) =>
      showCalendarAboutDialog(context);
}
