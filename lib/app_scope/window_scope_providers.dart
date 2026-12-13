import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/app_scope/process_duties.dart';
import 'package:otzaria/attached_libraries/bloc/attached_libraries_bloc.dart';
import 'package:otzaria/core/focus_repository.dart';
import 'package:otzaria/core/startup_timeline.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/core/windowing/app_window_scope.dart';
import 'package:otzaria/core/windowing/multiview/in_process_tab_drop.dart';
import 'package:otzaria/core/windowing/window_fullscreen_cubit.dart';
import 'package:otzaria/core/windowing/window_fullscreen_top_bar.dart';
import 'package:otzaria/find_ref/bloc/find_ref_bloc.dart';
import 'package:otzaria/find_ref/repository/find_ref_factory.dart';
import 'package:otzaria/history/bloc/history_bloc.dart';
import 'package:otzaria/history/history_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_bloc.dart';
import 'package:otzaria/navigation/bloc/navigation_event.dart';
import 'package:otzaria/navigation/bloc/navigation_state.dart';
import 'package:otzaria/navigation/navigation_repository.dart';
import 'package:otzaria/personal_notes/bloc/personal_notes_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/bloc/plugin_system_event.dart';
import 'package:otzaria/plugins/declarative/services/declarative_library_book_access.dart';
import 'package:otzaria/plugins/declarative/services/declarative_plugin_host_service.dart';
import 'package:otzaria/plugins/repository/plugin_registry_repository.dart';
import 'package:otzaria/plugins/services/plugin_reader_actions.dart';
import 'package:otzaria/plugins/services/plugin_search_completed_publisher.dart';
import 'package:otzaria/plugins/services/plugin_toolbar_registry.dart';
import 'package:otzaria/settings/services/custom_folders/bloc/custom_folders_bloc.dart';
import 'package:otzaria/tools/calendar/services/calendar_alerts_client.dart';
import 'package:otzaria/tabs/bloc/tabs_bloc.dart';
import 'package:otzaria/tabs/bloc/tabs_event.dart';
import 'package:otzaria/tabs/models/tab.dart';
import 'package:otzaria/tabs/tabs_repository.dart';
import 'package:otzaria/utils/navigation/book_open_coordinator.dart';
import 'package:otzaria/utils/ui/reading_left_pane_policy.dart';
import 'package:otzaria/widgets/misc/link_preview_overlay.dart';
import 'package:otzaria/work_status/work_status_cubit.dart';
import 'package:otzaria/workspaces/bloc/workspace_bloc.dart';
import 'package:otzaria/workspaces/bloc/workspace_event.dart';
import 'package:otzaria/workspaces/workspace_repository.dart';

/// ספקים של חלון אחד: כל מה שמחזיק מצב של החלון. נשען על [AppScopeProviders]
/// שמעליו; הכיוון ההפוך (ספק תהליך שקורא ספק חלון) אסור.
class WindowScopeProviders extends StatelessWidget {
  const WindowScopeProviders({
    super.key,
    required this.historyRepository,
    this.initialTab,
    this.takeInitialGroup,
    this.onInitialGroupApplied,
    this.tabsSession,
    this.duties,
    this.initialFullscreen,
    required this.child,
  });

  final HistoryRepository historyRepository;

  /// כרטיסיה שהחלון נפתח איתה; נוספת פעם אחת, ביצירת `TabsBloc`.
  final OpenedTab? initialTab;

  /// מסירת הבעלות על קבוצת הכרטיסיות ל־[TabsBloc] עם יצירתו.
  final List<OpenedTab> Function()? takeInitialGroup;
  final ValueChanged<bool>? onInitialGroupApplied;

  /// סשן הכרטיסיות של החלון; `null` — [WindowTabsSession.current].
  final WindowTabsSession? tabsSession;

  /// `null` — [ProcessDuties.current], וה-`PluginSystemBloc` קורא אותו בכל אירוע.
  final ProcessDuties? duties;

  /// מצב החלון בפועל; null משמר את שחזור חלון ה־window_manager מההגדרות.
  final bool? initialFullscreen;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<_WindowUiLifetime>(
          lazy: false,
          create: (_) => _WindowUiLifetime(AppWindowKeys.of(context)),
          dispose: (lifetime) => lifetime.dispose(),
        ),
        // של החלון הזה ולא של החלון הפעיל, שבזמן היצירה עשוי להיות אחר.
        RepositoryProvider<FocusRepository>(
          create: (context) =>
              FocusRepository.forWindow(AppWindowKeys.of(context)),
        ),
        RepositoryProvider<ProcessDuties>.value(
          value: duties ?? ProcessDuties.current,
        ),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider<LibraryBloc>(
            // LoadLibrary נשלח מ-MainWindowScreen אחרי הופעת הספר הפעיל: בניית
            // הקטלוג (~300ms CPU) כאן הייתה מעכבת אותה.
            create: (_) => LibraryBloc(),
          ),
          BlocProvider<CustomFoldersBloc>(
            create: (context) => CustomFoldersBloc(
              addLibraryEvent: (event) =>
                  context.read<LibraryBloc>().add(event),
            )..add(const LoadCustomFolders()),
          ),
          // לא עצל: הבלוק מאזין לשינויי המסדים המצורפים (גם מהסריקה בעלייה)
          // ומרענן את העץ, גם כשמסך ההגדרות לא נפתח.
          BlocProvider<AttachedLibrariesBloc>(
            lazy: false,
            create: (context) => AttachedLibrariesBloc(
              addLibraryEvent: (event) =>
                  context.read<LibraryBloc>().add(event),
            ),
          ),
          BlocProvider<TabsBloc>(
            create: (_) {
              final bloc = StartupTimeline.instance.phaseSync(
                'tabsBloc',
                () {
                  final repository = TabsRepository(window: tabsSession);
                  return TabsBloc(
                    repository: repository,
                    session: repository.window,
                    searchCompletedPublisher: PluginSearchCompletedPublisher(
                      viewId: View.of(context).viewId,
                      windowId: AppWindowKeys.of(context).id.value,
                    ),
                  );
                },
              );
              final tab = initialTab;
              final group = takeInitialGroup?.call() ?? const <OpenedTab>[];
              if (group.isEmpty) {
                bloc.add(LoadTabs());
                if (tab != null) bloc.add(AddTab(tab));
              } else {
                // העברה משמרת את הכרטיסיות הקיימות, כולל מופעים מסשן ישן.
                unawaited(
                  _replaceWindowTabs(bloc, group, group.indexOf(tab!)).then(
                    (_) => onInitialGroupApplied?.call(true),
                    onError: (Object _, StackTrace _) =>
                        onInitialGroupApplied?.call(false),
                  ),
                );
              }
              return bloc;
            },
          ),
          // ⚠️ אחרי TabsBloc: ה-context של create רואה רק ספקים שמעליו.
          // נלכד כאן ולא ב-currentTab: ב-close() ה-context כבר מפורק.
          BlocProvider<HistoryBloc>(
            create: (context) {
              final tabsBloc = context.read<TabsBloc>();
              return HistoryBloc(
                historyRepository,
                currentTab: () => tabsBloc.state.currentTab,
              );
            },
          ),
          BlocProvider<NavigationBloc>(
            create: (context) {
              // הבנאי משחזר את כל הכרטיסיות השמורות סינכרונית (loadTabs) —
              // נמדד כי זה רץ בתוך build, לפני שהמסך הראשי קיים.
              final nav = StartupTimeline.instance.phaseSync(
                'navigationBloc',
                () =>
                    NavigationBloc(
                      repository: NavigationRepository(),
                      tabsRepository: TabsRepository(window: tabsSession),
                      // "חיפוש" ו"עיון" הם אותו עמוד טאבים; היישור לפי
                      // החלונית הפעילה שומר שהאייקון המודגש בסרגל יתאים
                      // למה שמוצג בפועל.
                      activePaneStream: context
                          .read<TabsBloc>()
                          .stream
                          .map((tabsState) => tabsState.activePane)
                          .distinct(),
                    )..add(
                      const CheckLibrary(),
                    ),
              );
              // ⚠️ אחרי `CheckLibrary` ולא במקומו. `CheckLibrary` מחליט
              // לאן לנווט לפי מצב הספרייה, ובחלון שנפתח עם כרטיסיה מועברת
              // ההחלטה שגויה: הוא היה נשאר במסך הספרייה בעוד הכרטיסיה
              // פתוחה מאחוריו — בדיוק מה שנצפה. הניווט נשלח אחריו ולכן
              // גובר עליו.
              if (AppWindowScope.roleOf(context).openedWithTab) {
                nav.add(const NavigateToScreen(Screen.reading));
              }
              return nav;
            },
          ),
          BlocProvider<FindRefBloc>(
            create: (_) => FindRefBloc(
              findRefRepository: buildFindRefRepository(),
            ),
          ),
          BlocProvider<PersonalNotesBloc>(
            create: (_) => PersonalNotesBloc(),
          ),
          BlocProvider<WorkspaceBloc>(
            create: (context) {
              final tabsBloc = context.read<TabsBloc>();
              final session = tabsSession;
              final windowKeys = AppWindowKeys.of(context);
              final windowId = windowKeys.id;
              return WorkspaceBloc(
                windowKeys: windowKeys,
                isOpenInOtherWindow: (id) => InProcessTabDrops.current
                    .isWorkspaceOpenElsewhere(windowId, id),
                repository: WorkspaceRepository(
                  slot: session == null ? null : () => session.slot,
                ),
                onWorkspaceTabsChanged:
                    (
                      List<OpenedTab> tabs,
                      int activeIndex,
                      String? activePane,
                    ) => _replaceWindowTabs(
                      tabsBloc,
                      tabs,
                      activeIndex,
                      activePane: activePane,
                    ),
              )..add(LoadWorkspaces());
            },
          ),
          BlocProvider<WorkStatusCubit>(
            create: (_) => WorkStatusCubit(),
          ),
          BlocProvider<WindowFullscreenCubit>(
            create: (_) => WindowFullscreenCubit(initial: initialFullscreen),
          ),
          BlocProvider<PluginSystemBloc>(
            create: (context) => StartupTimeline.instance.phaseSync(
              'pluginSystemBloc',
              () => _createPluginSystemBloc(context, duties),
            ),
          ),
        ],
        // יעד להעברת כרטיסיה ישירה מחלון אחר בתהליך.
        child: WindowFullscreenTopBarScope(
          child: InProcessTabDropReceiver(child: child),
        ),
      ),
    );
  }
}

Future<void> _replaceWindowTabs(
  TabsBloc bloc,
  List<OpenedTab> tabs,
  int activeIndex, {
  String? activePane,
}) async {
  // ההמתנה נרשמת לפני השליחה כדי לקבל גם עדכון מצב מיידי.
  final applied = bloc.stream.firstWhere(
    (state) =>
        identical(state.tabs, tabs) && state.currentTabIndex == activeIndex,
  );
  bloc.add(ReplaceAllTabs(tabs, activeIndex, activePane: activePane));
  await applied;
}

class _WindowUiLifetime {
  _WindowUiLifetime(this.keys);
  final AppWindowKeys keys;

  void dispose() {
    UiSnack.hide(window: keys);
    LinkPreviewOverlay.dismiss(window: keys);
  }
}

PluginSystemBloc _createPluginSystemBloc(
  BuildContext context,
  ProcessDuties? duties,
) {
  final repository = PluginRegistryRepository();
  final tabsBloc = context.read<TabsBloc>();
  final coordinator = BookOpenCoordinator(
    tabsBloc: tabsBloc,
    historyBloc: context.read<HistoryBloc>(),
    navigationBloc: context.read<NavigationBloc>(),
    layoutWidth: readingLayoutWidthResolverOf(context),
  );
  final bookAccess = DeclarativeLibraryBookAccess.otzaria(
    coordinator,
  );
  final toolbar = PluginToolbarRegistry.forWindow();
  final host = DeclarativePluginHostService(
    toolbarRegistry: toolbar,
    loadPlugin: repository.getPlugin,
    loadPermissions: (pluginId) async =>
        (await repository.getGrantedPermissionNames(
          pluginId,
        )).toSet(),
    bookResolver: bookAccess,
    bookOpener: bookAccess,
    parallelEditionsFinder: bookAccess.parallelEditionsForIdentity,
    readerScroller: PluginDeclarativeReaderScroller(
      tabsBloc: tabsBloc,
    ),
    searchOpener: PluginDeclarativeSearchOpener(coordinator),
    onError: (pluginId, error, stackTrace) => debugPrint(
      'Declarative plugin host [$pluginId]: $error\n$stackTrace',
    ),
  );
  return PluginSystemBloc(
      repository: repository,
      alertsClient: CalendarAlertsClient.forCurrentWindow(),
      declarativeHost: host,
      toolbarRegistry: toolbar,
      readerStates: tabsBloc.stream,
      initialReaderState: tabsBloc.state,
      processDuties: duties,
    )
    ..add(const SeedBundledPlugins())
    ..add(LoadPlugins());
}
