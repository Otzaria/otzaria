import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/plugins/utils/plugin_safe_mode.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/windowing/device_chrome.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/bloc/plugin_system_state.dart';
import 'package:otzaria/plugins/bloc/plugin_updates_cubit.dart';
import 'package:otzaria/plugins/services/plugin_runtime_dispatcher.dart';
import 'package:otzaria/plugins/view/widgets/plugin_update_chip.dart';
import 'package:otzaria/plugins/services/plugin_usage_tracker.dart';
import 'package:otzaria/settings/engine/settings_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/tool_tab.dart';
import 'package:otzaria/tabs/view/pane_drag_handle.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/calendar/calendar_screen.dart';
import 'package:otzaria/tools/gematria/gematria_search_screen.dart';
import 'package:otzaria/tools/tool_catalog_entry.dart';
import 'package:otzaria/tools/tool_page_factory.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/utils/ui/editable_focus.dart';
import 'package:otzaria/widgets/misc/exit_fullscreen_button.dart';
import 'package:otzaria/widgets/misc/page_keys.dart';

/// האם למקד את צומת התוכן של טאב כלי.
/// WebView של תוסף מאבד את סמן הכתיבה אם צומת האב מקבל פוקוס.
@visibleForTesting
bool shouldRequestToolContentFocus({
  required bool isPlugin,
  required bool contentIsAttached,
  required bool contentHasFocus,
}) {
  if (isPlugin) return false;
  return contentIsAttached && !contentHasFocus;
}

/// מייצב את תוצאת [lookupTool] מול מצבי ביניים של רישום התוספים.
///
/// `PluginSystemBloc` אינו נמצא ב-`PluginSystemLoaded` לאורך כל חייו: טעינה
/// מחדש של הרישום (אחרי התקנה, הצמדה, סידור מחדש) ודיאלוג ההרשאות של התקנה
/// מעבירים אותו במצבים אחרים, ובהם `lookupTool` מחזיר `loading` — כלומר
/// "עדיין לא ידוע", לא "אינו זמין". החלפת הכלי בספינר באותם רגעים מוציאה את
/// `PluginTabPage` מהעץ, הורסת את ה-WebView של התוסף וגורמת לו להיטען מאפס.
/// לכן כל עוד ידוע כלי קודם — ממשיכים להציג אותו.
@visibleForTesting
ToolLookupResult resolveToolLookup(
  ToolLookupResult lookup,
  ToolCatalogEntry? lastEntry,
) {
  if (lastEntry != null &&
      lookup is ToolUnavailable &&
      lookup.reason == ToolUnavailableReason.loading) {
    return ToolAvailable(lastEntry);
  }
  return lookup;
}

/// מסך של כלי מובנה או תוסף בתוך מסך העיון.
class ToolTabScreen extends StatefulWidget {
  final ToolTab tab;

  const ToolTabScreen({super.key, required this.tab});

  @override
  State<ToolTabScreen> createState() => ToolTabScreenState();
}

class ToolTabScreenState extends State<ToolTabScreen>
    with AutomaticKeepAliveClientMixin {
  /// מאגר הפוקוס של החלון; נשמר כאן כי ב-dispose אסור לחפש ב-context.
  late final FocusRepository _focus;

  static const int _calendarFocusRetryCount = 6;

  final GlobalKey<CalendarWidgetState> _calendarKey =
      GlobalKey<CalendarWidgetState>();
  final GlobalKey<GematriaSearchScreenState> _gematriaKey =
      GlobalKey<GematriaSearchScreenState>();
  final FocusNode _contentFocusNode = FocusNode(skipTraversal: true);

  /// הרכיב שהחזיק את הפוקוס בתוך הכלי. חזרה לטאב ממקדת אותו ולא את העוטף:
  /// מהעוטף קיצורי הכלי אינם נשמעים, כי הם רשומים מתחתיו.
  FocusNode? _lastContentFocus;

  /// התוכן נבנה רק כשהטאב מוצג, כדי לא ליצור WebView מראש.
  bool _activated = false;

  /// נראות הטאב: ההצגה הראשונה, ובדיקת העדכונים בכל חזרה לטאב תוסף. מאזין
  /// ולא תלות: תלות ב-TickerMode בנתה מחדש את כל עמוד הכלי בכל מעבר כרטיסיה.
  ValueListenable<TickerModeData>? _visibility;

  /// סריקת המניפסטים של תוספי הפיתוח נעשית פעם אחת לכל טאב — build רץ שוב
  /// ושוב, ואין טעם לקרוא את הקבצים בכל פריים.
  bool _devRescanRequested = false;

  /// הכלי שהוצג לאחרונה — ראה [resolveToolLookup].
  ToolCatalogEntry? _lastEntry;

  @override
  bool get wantKeepAlive => _activated;

  @override
  void initState() {
    super.initState();
    _focus = FocusRepository.of(context);
    _focus.registerTabContentFocusRequester(
      widget.tab,
      _requestContentFocus,
    );
    FocusManager.instance.addListener(_rememberContentFocus);
  }

  void _rememberContentFocus() {
    if (_contentFocusNode.hasFocus && !_contentFocusNode.hasPrimaryFocus) {
      _lastContentFocus = FocusManager.instance.primaryFocus;
    }
  }

  @override
  void dispose() {
    _visibility?.removeListener(_onVisibilityChanged);
    FocusManager.instance.removeListener(_rememberContentFocus);
    _focus.unregisterTabContentFocusRequester(widget.tab);
    _contentFocusNode.dispose();
    super.dispose();
  }

  void _requestContentFocus() {
    if (!mounted) return;
    if (widget.tab.toolId == 'builtin.calendar') {
      _requestCalendarFocus();
      return;
    }
    if (widget.tab.isPlugin) {
      // פוקוס ה-WebView חי מחוץ לעץ של Flutter, ולכן נדרשת העברה נייטיבית.
      unawaited(
        PluginRuntimeDispatcher.instance.requestKeyboardFocus(
          widget.tab.toolId,
          instanceId: widget.tab.instanceId,
        ),
      );
      return;
    }
    if (shouldRequestToolContentFocus(
      isPlugin: widget.tab.isPlugin,
      contentIsAttached: _contentFocusNode.enclosingScope != null,
      contentHasFocus: _contentFocusNode.hasFocus,
    )) {
      final last = _lastContentFocus;
      if (last == null ||
          !_contentFocusNode.descendants.contains(last) ||
          !restoreFocusTo(last, allowTextField: !DeviceChrome.isMobile)) {
        _contentFocusNode.requestFocus();
      }
    }
  }

  void _requestCalendarFocus({
    int remainingAttempts = _calendarFocusRetryCount,
  }) {
    if (!mounted) return;
    final calendarState = _calendarKey.currentState;
    if (calendarState != null) {
      calendarState.requestKeyboardFocus();
      return;
    }
    if (remainingAttempts <= 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Future<void>.delayed(const Duration(milliseconds: 50), () {
        if (mounted) {
          _requestCalendarFocus(remainingAttempts: remainingAttempts - 1);
        }
      });
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateVisibilityObserver();
  }

  @override
  void activate() {
    super.activate();
    // פיצול טאב מעביר את החלונית הקיימת תחת TickerMode אחר.
    _updateVisibilityObserver();
  }

  void _updateVisibilityObserver() {
    final visibility = TickerMode.getValuesNotifier(context);
    if (identical(visibility, _visibility)) return;
    _visibility?.removeListener(_onVisibilityChanged);
    _visibility = visibility..addListener(_onVisibilityChanged);
    _onVisibilityChanged();
  }

  void _onVisibilityChanged() {
    if (!_isVisible) return;
    if (!_activated) return _markActivated();
    if (_lastEntry?.plugin != null) {
      _requestUpdateCheck(context.read<PluginSystemBloc>().state);
    }
  }

  void _markActivated() {
    if (_activated) return;
    // עדכון מצב מתוך build נדחה לסוף הפריים.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _activated) return;
      setState(() => _activated = true);
      updateKeepAlive();
    });
  }

  /// האם הטאב מוצג כרגע.
  bool get _isVisible => _visibility?.value.enabled ?? false;

  @override
  Widget build(BuildContext context) {
    super.build(context);

    if (!_activated) return const SizedBox.shrink();

    // רק מה שהכלי קורא: שינוי הגדרה אחרת לא בונה מחדש כלי פתוח, גם ברקע.
    final (hiddenBuiltInToolIds, isOfflineMode) = context
        .select<SettingsBloc, (Set<String>, bool)>(
          (bloc) => (bloc.state.hiddenBuiltInToolIds, bloc.state.isOfflineMode),
        );
    final isFullscreen = context.watch<WindowFullscreenCubit>().state;
    final pluginState = context.watch<PluginSystemBloc>().state;
    final lookup = resolveToolLookup(
      lookupTool(
        widget.tab.toolId,
        hiddenBuiltInToolIds: hiddenBuiltInToolIds,
        isOfflineMode: isOfflineMode,
        pluginState: pluginState,
      ),
      _lastEntry,
    );

    final Widget content = switch (lookup) {
      ToolAvailable(:final entry) => _buildToolContent(_lastEntry = entry),
      // ספינר רק בטעינה הראשונה — אחריה resolveToolLookup מחזיר את הכלי הקודם.
      ToolUnavailable(reason: ToolUnavailableReason.loading) => const Center(
        child: CircularProgressIndicator(),
      ),
      final ToolUnavailable unavailable => _buildUnavailable(unavailable),
    };

    final plugin = lookup is ToolAvailable ? lookup.entry.plugin : null;
    if (plugin != null) _requestUpdateCheck(pluginState);

    // בטאב מפוצל לחלונית של תוסף אין AppTopBar שיציג את ידית הגרירה (#2635).
    final shell = Stack(
      children: [
        Positioned.fill(
          child: Focus(
            focusNode: _contentFocusNode,
            onKeyEvent: handleScreenScrollKeys,
            child: ColoredBox(
              color: AppSurfaces.panelBackground(context),
              child: content,
            ),
          ),
        ),
        // WebView עלול לבלוע Escape במסך מלא. הלחצן בפינה השמאלית —
        // באותה פינה שבה יושב לחצן הכניסה למסך מלא בשורת הכותרת.
        if (isFullscreen)
          const PositionedDirectional(
            top: 8,
            end: 8,
            child: ExitFullscreenButton(),
          ),
        if (plugin != null)
          PositionedDirectional(
            bottom: 16,
            start: 16,
            child: PluginUpdateChip(plugin: plugin),
          ),
      ],
    );
    // כלי מובנה מציג את הידית בסרגל שלו; העטיפה נשארת, כדי שהעץ לא ישתנה.
    return FloatingPaneDragHandle(enabled: plugin != null, child: shell);
  }

  /// בדיקת עדכונים עצלה בפתיחת טאב תוסף — הקוביט מתלכד וממטמן, כך שפתיחת
  /// כמה טאבים גוררת לכל היותר קריאת רשת אחת לחלון זמן. באותה הזדמנות נסרקים
  /// גם המניפסטים של תוספי הפיתוח: `manifest.json` שנערך כשהתוכנה הייתה סגורה
  /// (או לפני שה-watcher עלה) משאיר גרסה תקועה ברשומה, ואחריה `plugin.listInstalled`
  /// מדווח גרסה ישנה. פעם אחת לכל טאב, ובלי תוספי פיתוח זו שאילתה אחת ותו לא.
  void _requestUpdateCheck(PluginSystemState pluginState) {
    if (pluginState is! PluginSystemLoaded) return;
    final cubit = context.read<PluginUpdatesCubit>();
    final pluginSystem = context.read<PluginSystemBloc>();
    final plugins = pluginState.plugins;
    final needsDevRescan = !_devRescanRequested;
    _devRescanRequested = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      cubit.ensureChecked(plugins);
      if (needsDevRescan) {
        pluginSystem.add(const RescanDevelopmentManifests());
      }
    });
  }

  Widget _buildToolContent(ToolCatalogEntry entry) {
    final plugin = entry.plugin;
    if (plugin != null) {
      return Listener(
        onPointerDown: (_) =>
            PluginUsageTracker.instance.recordUse(plugin.pluginId),
        child: buildPluginToolPage(
          plugin,
          instanceId: widget.tab.instanceId,
          isPrimary: !widget.tab.allowMultipleInstances,
        ),
      );
    }
    return buildBuiltInToolPage(
          entry.toolId,
          calendarKey: _calendarKey,
          gematriaKey: _gematriaKey,
          queryInbox: widget.tab.queryInbox,
        ) ??
        _buildUnavailable(
          const ToolUnavailable(ToolUnavailableReason.notFound),
        );
  }

  Widget _buildUnavailable(ToolUnavailable unavailable) {
    // הכלי אינו זמין (הוסר/הושבת/הוסתר) — אין למה לחזור בטעינה הבאה.
    _lastEntry = null;
    final name = unavailable.name ?? widget.tab.baseTitle;
    final (message, subtitle) = switch (unavailable.reason) {
      ToolUnavailableReason.builtInHidden => (
        'הכלי "$name" מוסתר',
        'ניתן להציג אותו דרך הגדרות ← כלים',
      ),
      ToolUnavailableReason.pluginDisabled when PluginSafeMode.isActive => (
        'התוסף "$name" מושבת במצב בטוח',
        'התוספים ייטענו שוב בהפעלה מחדש רגילה',
      ),
      ToolUnavailableReason.pluginDisabled => (
        'התוסף "$name" מושבת',
        'ניתן להפעיל אותו דרך הגדרות ← כלים',
      ),
      ToolUnavailableReason.pluginRequiresInternet => (
        'התוסף "$name" דורש חיבור אינטרנט',
        'התוסף חסום כל עוד אוצריא במצב מנותק',
      ),
      ToolUnavailableReason.pluginHeadless => (
        'התוסף "$name" פועל ברקע בלבד',
        'אין לו כרטיסייה לפתוח',
      ),
      _ => ('הכלי "$name" אינו זמין', 'ייתכן שהוסר מהתוכנה'),
    };

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Expanded(
          child: OtzariaEmptyState(
            icon: FluentIcons.plug_disconnected_24_regular,
            title: message,
            message: subtitle,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: AppTokens.spaceXL),
          child: ActionButton.neutral(
            text: 'סגור כרטיסייה',
            onPressed: () =>
                context.read<TabsBloc>().add(RemoveTab(widget.tab)),
          ),
        ),
      ],
    );
  }
}
