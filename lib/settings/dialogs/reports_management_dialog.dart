import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/app_report/services/crash_report_decision.dart';
import 'package:otzaria/core/user_state/pending_report_store.dart';
import 'package:otzaria/core/user_state/user_state_list_store.dart';
import 'package:otzaria/plugins/services/plugin_report_service.dart';
import 'package:otzaria/services/direct_error_report_service.dart';
import 'package:otzaria/services/sent_reports_counter.dart';
import 'package:otzaria/settings/engine/settings_engine_exports.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/panels/app_reports_panel.dart';
import 'package:otzaria/settings/panels/error_reports_panel.dart';
import 'package:otzaria/settings/panels/plugin_reports_panel.dart';
import 'package:otzaria/settings/panels/report_panel_widgets.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/layout/panel_scrollable_content.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';

/// A tab of the reports dialog. [name] is also the settings search section.
enum ReportsTab { books, app, plugins }

/// Saved (pending) reports per kind, and sent reports of all kinds.
@immutable
class ReportCounts {
  const ReportCounts({
    this.books = 0,
    this.app = 0,
    this.plugins = 0,
    this.sent = 0,
  });

  final int books;
  final int app;
  final int plugins;
  final int sent;

  int get pending => books + app + plugins;

  int pendingOf(ReportsTab tab) => switch (tab) {
    ReportsTab.books => books,
    ReportsTab.app => app,
    ReportsTab.plugins => plugins,
  };

  static Future<ReportCounts> load({PendingReportStore? reportStore}) async {
    final direct = DirectErrorReportService(reportStore: reportStore);
    final app = AppReportService(reportStore: reportStore);
    final plugins = PluginReportService(reportStore: reportStore);
    final (books, appPending, pluginPending, sent) = await (
      direct.getPendingReportsCount(),
      app.getPendingReportsCount(),
      plugins.getPendingReportsCount(),
      Future.wait([
        direct.getSentReportsTotal(),
        app.getSentReportsTotal(),
        plugins.getSentReportsTotal(),
      ]),
    ).wait;
    return ReportCounts(
      books: books,
      app: appPending,
      plugins: pluginPending,
      sent: sent.fold(0, (a, b) => a + b),
    );
  }

  /// Calls [onChange] after every write to the report queues, the sent
  /// history and the sent counter, wherever the report was made (issue #8421).
  static List<StreamSubscription<Object?>> watch(VoidCallback onChange) => [
    PendingReportStore.instance.changes.listen((_) => onChange()),
    UserStateListStore.instance.changes
        .where((change) => change.key == SentReportsCounter.defaultKey)
        .listen((_) => onChange()),
  ];
}

/// Opens the reports dialog on [initialTab], or on the first tab with saved
/// reports when none is given.
Future<void> showReportsManagementDialog(
  BuildContext context, {
  ReportsTab? initialTab,
}) async {
  var tab = initialTab;
  if (tab == null) {
    final counts = await ReportCounts.load();
    tab = ReportsTab.values.firstWhere(
      (t) => counts.pendingOf(t) > 0,
      orElse: () => ReportsTab.books,
    );
  }
  if (!context.mounted) return;
  await showDialogUntilTornDown<void>(
    context: context,
    builder: settingsDialogBuilder(
      context,
      (_) => ReportsManagementDialog(initialTab: tab!),
    ),
  );
}

class ReportsManagementDialog extends StatefulWidget {
  const ReportsManagementDialog({super.key, required this.initialTab});

  final ReportsTab initialTab;

  @override
  State<ReportsManagementDialog> createState() =>
      _ReportsManagementDialogState();
}

class _ReportsManagementDialogState extends State<ReportsManagementDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController = TabController(
    length: ReportsTab.values.length,
    initialIndex: widget.initialTab.index,
    vsync: this,
    animationDuration: AppMotion.tabSwitch,
  );
  final _counts = ValueNotifier(const ReportCounts());
  bool _isExporting = false;

  @override
  void initState() {
    super.initState();
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) _loadCounts();
    });
    _loadCounts();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _counts.dispose();
    super.dispose();
  }

  Future<void> _loadCounts() async {
    final counts = await ReportCounts.load();
    if (mounted) _counts.value = counts;
  }

  AppCrashReportMode get _crashReportMode => AppCrashReportMode.parse(
    Settings.getValue<String>(SettingsRepository.keyAppCrashReportMode),
  );

  Future<void> _setCrashReportMode(AppCrashReportMode mode) async {
    await Settings.setValue(
      SettingsRepository.keyAppCrashReportMode,
      mode.wireName,
    );
    if (mounted) setState(() {});
  }

  String _tabLabel(BuildContext context, ReportsTab tab, ReportCounts counts) {
    final label = context.settingsText(switch (tab) {
      ReportsTab.books => 'טעויות בספרים',
      ReportsTab.app => 'התוכנה',
      ReportsTab.plugins => 'תוספים',
    });
    final pending = counts.pendingOf(tab);
    return pending == 0 ? label : '$label ($pending)';
  }

  Widget _tabBody(String description, Widget panel) {
    return PanelScrollableContent(
      thumbVisibility: true,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 12),
            child: Text(description, style: AppTextStyles.settingSubtitle),
          ),
          panel,
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppDialogFrame(
      size: AppDialogSize.large,
      fitTitle: true,
      title: context.settingsText('הדיווחים שלך'),
      icon: FluentIcons.bug_24_regular,
      // סקריפט אחד לכל הדיווחים השמורים, בכותרת ולכן בכל הלשוניות (#7873).
      // הרוחב מוגבל כדי שתווית ארוכה (אנגלית, הגדלת טקסט) תישבר לשורות ולא
      // תדחוק את הכותרת ואת כפתור הסגירה אל מחוץ לרצועה.
      trailing: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 280),
        child: ValueListenableBuilder<ReportCounts>(
          valueListenable: _counts,
          builder: (context, counts, _) => ActionButton.neutral(
            text: context.settingsText('הורד לשליחה במחשב מחובר'),
            icon: FluentIcons.arrow_download_24_regular,
            isLoading: _isExporting,
            onPressed: counts.pending == 0
                ? null
                : () => exportOfflineSendScript(
                    context,
                    setBusy: (busy) => setState(() => _isExporting = busy),
                  ),
          ),
        ),
      ),
      child: BlocSelector<SettingsBloc, SettingsState, bool>(
        selector: (state) => state.isOfflineMode,
        builder: (context, isOfflineMode) => Column(
          children: [
            ValueListenableBuilder<ReportCounts>(
              valueListenable: _counts,
              builder: (context, counts, _) => TabBar(
                controller: _tabController,
                splashBorderRadius: AppTokens.borderRadiusAll,
                tabs: [
                  for (final tab in ReportsTab.values)
                    Tab(text: _tabLabel(context, tab, counts)),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _tabBody(
                    context.settingsText(
                      'שליחה ישירה לצוות אוצריא, כולל תור אוטומטי במצב אופליין.',
                    ),
                    ErrorReportsPanel(
                      isOfflineMode: isOfflineMode,
                      onPendingReportsChanged: _loadCounts,
                    ),
                  ),
                  _tabBody(
                    context.settingsText(
                      'דיווח על תקלות בתוכנה עצמה. הדיווח נפתח כדיווח ציבורי ב-GitHub, וקובצי האבחון גלויים למפתחי אוצריא בלבד.',
                    ),
                    AppReportsPanel(
                      isOfflineMode: isOfflineMode,
                      crashReportMode: _crashReportMode,
                      onCrashReportModeChanged: _setCrashReportMode,
                      onPendingReportsChanged: _loadCounts,
                    ),
                  ),
                  _tabBody(
                    context.settingsText(
                      'דיווחים ששלחתם למפתחי תוספים דרך אתר אוצריא, כולל תור אוטומטי במצב אופליין.',
                    ),
                    PluginReportsPanel(
                      isOfflineMode: isOfflineMode,
                      onPendingReportsChanged: _loadCounts,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
