import 'dart:async';

import 'package:flutter/material.dart';
import 'package:otzaria/reports/view/report_drafts_section.dart';
import 'package:otzaria/app_report/view/app_report_dialog.dart';
import 'package:otzaria/settings/dialogs/reports_management_dialog.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/search/settings_search_registry.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria_icons/otzaria_icons.dart';

/// The "דיווחים" card in System settings: a summary of saved and sent reports
/// of every kind, with the reports dialog behind "הדיווחים שלי".
class ReportsCard extends StatefulWidget {
  const ReportsCard({
    super.key,
    this.loadCounts = ReportCounts.load,
    this.openManagement = showReportsManagementDialog,
  });

  static const cardId = 'system.reports';

  final Future<ReportCounts> Function() loadCounts;
  final Future<void> Function(BuildContext context, {ReportsTab? initialTab})
  openManagement;

  @override
  State<ReportsCard> createState() => _ReportsCardState();
}

class _ReportsCardState extends State<ReportsCard> {
  ReportCounts? _counts;
  late final _registry = SettingsSearchRegistry.of(context);
  bool _loading = false;
  bool _dirty = false;

  /// The settings page stays alive, and book and plugin reports are made
  /// elsewhere, so the counts follow the stores and not only this card.
  late final List<StreamSubscription<Object?>> _countChanges;

  @override
  void initState() {
    super.initState();
    _registry.registerSectionOpener(
      ReportsCard.cardId,
      _openSection,
    );
    _countChanges = ReportCounts.watch(_loadCounts);
    _loadCounts();
  }

  @override
  void dispose() {
    for (final subscription in _countChanges) {
      unawaited(subscription.cancel());
    }
    _registry.unregisterSectionOpener(
      ReportsCard.cardId,
      _openSection,
    );
    super.dispose();
  }

  Future<void> _loadCounts() async {
    if (!mounted) return;
    // A burst of writes needs at most one additional load while one is active.
    if (_loading) {
      _dirty = true;
      return;
    }
    _loading = true;
    try {
      do {
        _dirty = false;
        try {
          final counts = await widget.loadCounts();
          if (mounted && !_dirty) setState(() => _counts = counts);
        } catch (error, stack) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stack,
              library: 'reports card',
            ),
          );
        }
      } while (mounted && _dirty);
    } finally {
      _loading = false;
    }
  }

  /// A [ReportsTab] name opens that tab; any other section opens the default.
  void _openSection(String section, {bool Function()? isCurrent}) {
    if (isCurrent?.call() == false) return;
    _openDialog(ReportsTab.values.asNameMap()[section]);
  }

  Future<void> _openDialog([ReportsTab? tab]) =>
      widget.openManagement(context, initialTab: tab);

  Future<void> _openReportForm() =>
      showAppReportDialog(context, dialogBuilder: settingsDialogBuilder);

  String _summary(BuildContext context) {
    final counts = _counts;
    if (counts == null) return context.settingsText('טוען...');
    final pending = counts.pending == 0
        ? context.settingsText('אין דיווחים שמורים בתור')
        : context.settingsText(
            '{count} שמורים בתור',
            args: {'count': counts.pending},
          );
    final sent = context.settingsText(
      '{count} נשלחו',
      args: {'count': counts.sent},
    );
    // Only app problems are reported from here, so the card says where the
    // other kinds are sent from.
    final elsewhere = context.settingsText(
      'על טעות בספר מדווחים מתוך הספר, ועל תוסף מתוך התוסף',
    );
    return '$pending · $sent\n$elsewhere';
  }

  @override
  Widget build(BuildContext context) {
    return SettingsCard(
      cardId: ReportsCard.cardId,
      title: context.settingsText('דיווחים'),
      children: [
        SettingsActionTile.text(
          icon: OtzariaIcons.task_list_24_regular,
          title: context.settingsText('הדיווחים שלך'),
          subtitle: _summary(context),
          actions: [
            ActionButton.neutral(
              key: const ValueKey('reports-card-open-app-report'),
              text: context.settingsText('דווח על תקלה בתוכנה'),
              onPressed: _openReportForm,
            ),
            ActionButton.recommended(
              key: const ValueKey('reports-card-manage'),
              text: context.settingsText('הדיווחים שלי'),
              onPressed: _openDialog,
            ),
          ],
        ),
        const ReportDraftsSection(),
      ],
    );
  }
}
