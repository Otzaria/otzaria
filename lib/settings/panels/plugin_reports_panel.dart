import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/app_report/view/widgets/app_report_images_section.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/panels/report_panel_widgets.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/plugins/services/plugin_report_service.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

/// Reports sent to plugin developers through the Otzaria site: the saved
/// queue and the sent history.
class PluginReportsPanel extends StatefulWidget {
  const PluginReportsPanel({
    super.key,
    required this.isOfflineMode,
    this.onPendingReportsChanged,
  });

  final bool isOfflineMode;
  final VoidCallback? onPendingReportsChanged;

  @override
  State<PluginReportsPanel> createState() => _PluginReportsPanelState();
}

class _PluginReportsPanelState extends State<PluginReportsPanel> {
  bool _isFlushingPluginReports = false;
  bool _isClearingPluginPendingReports = false;
  bool _isClearingPluginSentReports = false;
  bool _isPluginPendingReportsExpanded = false;
  bool _isPluginSentReportsExpanded = false;
  String? _sendingPluginReportId;

  @override
  Widget build(BuildContext context) {
    final reportService = PluginReportService();

    return AppCard.section(
      children: [
        FutureBuilder<List<PluginReportRecord>>(
          future: reportService.getPendingReports(),
          builder: (context, snapshot) {
            final pendingRecords =
                snapshot.data ?? const <PluginReportRecord>[];
            final pendingCount = pendingRecords.length;
            final hasReports = pendingCount > 0;

            return ExpandableCard(
              wrapInCard: false,
              isExpanded: _isPluginPendingReportsExpanded && hasReports,
              header: ExpandableSettingsTile(
                icon: OtzariaIcons.task_list_24_regular,
                title: context.settingsText('ניהול דיווחים שמורים'),
                subtitle: pendingReportsSubtitle(context, count: pendingCount),
                isExpanded: _isPluginPendingReportsExpanded,
                onTap: hasReports
                    ? () => setState(
                        () => _isPluginPendingReportsExpanded =
                            !_isPluginPendingReportsExpanded,
                      )
                    : null,
              ),
              children: [
                if (hasReports)
                  buildPendingQueueToolbar(
                    canSend: !widget.isOfflineMode,
                    hasReports: hasReports,
                    onSend: _flushPluginReports,
                    isSending: _isFlushingPluginReports,
                    onClear: _clearPluginPendingReports,
                    isClearing: _isClearingPluginPendingReports,
                  ),
                if (widget.isOfflineMode && hasReports)
                  buildOfflineQueueNote(context),
                ...pendingRecords.map(
                  (record) => _buildPluginPendingReportTile(
                    context,
                    record,
                    canSend: !widget.isOfflineMode,
                  ),
                ),
              ],
            );
          },
        ),
        FutureBuilder<(List<PluginReportRecord>, int)>(
          future: (
            reportService.getSentReports(),
            reportService.getSentReportsTotal(),
          ).wait,
          builder: (context, snapshot) {
            final sentRecords =
                snapshot.data?.$1 ?? const <PluginReportRecord>[];

            return ExpandableCard(
              wrapInCard: false,
              isExpanded:
                  _isPluginSentReportsExpanded && sentRecords.isNotEmpty,
              header: ExpandableSettingsTile(
                icon: FluentIcons.checkmark_circle_24_regular,
                title: context.settingsText('דיווחים שנשלחו'),
                subtitle: sentReportsSubtitle(
                  context,
                  shown: sentRecords.length,
                  total: snapshot.data?.$2 ?? 0,
                ),
                isExpanded: _isPluginSentReportsExpanded,
                onTap: sentRecords.isNotEmpty
                    ? () => setState(
                        () => _isPluginSentReportsExpanded =
                            !_isPluginSentReportsExpanded,
                      )
                    : null,
              ),
              children: [
                buildClearSentHistoryButton(
                  context,
                  enabled: sentRecords.isNotEmpty,
                  onPressed: _clearPluginSentReports,
                  isLoading: _isClearingPluginSentReports,
                ),
                ...sentRecords.map(
                  (record) => _buildPluginSentReportTile(context, record),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  String _pluginReportTypeLabel(BuildContext context, String reportType) {
    switch (reportType) {
      case 'bug':
        return context.settingsText('תקלה');
      case 'crash':
        return context.settingsText('קריסה');
      case 'content':
        return context.settingsText('תוכן לא תקין');
      default:
        return context.settingsText('אחר');
    }
  }

  String _formatPluginReportDate(DateTime date) {
    return '${date.day}.${date.month}.${date.year}';
  }

  Future<void> _flushPluginReports() {
    final reportService = PluginReportService();
    return flushReportQueue(
      context,
      pendingCount: reportService.getPendingReportsCount,
      flush: reportService.flushPendingReports,
      setBusy: (busy) => setState(() => _isFlushingPluginReports = busy),
      onPendingReportsChanged: widget.onPendingReportsChanged,
    );
  }

  Future<void> _sendPendingPluginReport(PluginReportRecord record) async {
    setState(() {
      _sendingPluginReportId = record.reportId;
    });

    PluginReportDeliveryStatus? status;
    try {
      status = await PluginReportService().submitPendingReport(record);
    } catch (e) {
      debugPrint('Failed to send pending plugin report: $e');
      if (mounted) {
        UiSnack.showError(ReportMessages.sendError(e));
      }
      return;
    } finally {
      if (mounted) {
        setState(() {
          _sendingPluginReportId = null;
        });
        widget.onPendingReportsChanged?.call();
      }
    }

    if (!mounted) return;
    if (status == PluginReportDeliveryStatus.sent) {
      setState(() {});
      UiSnack.showSuccess(ReportMessages.sentToOtzaria);
    } else if (status == PluginReportDeliveryStatus.sentWithoutImages) {
      setState(() {});
      UiSnack.showWarning(ReportMessages.pluginReportImagesNotStored);
    } else {
      UiSnack.showWarning(ReportMessages.queuedAfterFailure('אוצריא'));
    }
  }

  Future<void> _editPendingPluginReport(PluginReportRecord record) async {
    var reportType = record.reportType;
    var details = record.details;
    var images = record.images;
    final hasChanges = ValueNotifier(false);

    final confirmed = await showTwoActionsDialog(
      context: context,
      title: context.settingsText('עריכת דיווח שמור'),
      icon: FluentIcons.edit_24_regular,
      size: AppDialogSize.medium,
      cancelText: context.settingsText('ביטול'),
      confirmText: context.settingsText('שמור'),
      handleEnterKey: false,
      customContent: SingleChildScrollView(
        child: SizedBox(
          width: 560,
          child: _PluginReportEditFields(
            initialType: record.reportType,
            initialDetails: record.details,
            initialImages: record.images,
            typeLabel: (type) => _pluginReportTypeLabel(context, type),
            onChanged: (type, text, nextImages) {
              reportType = type;
              details = text;
              images = nextImages;
              hasChanges.value =
                  type != record.reportType ||
                  text != record.details ||
                  nextImages.length != record.images.length ||
                  Iterable.generate(
                    nextImages.length,
                  ).any((i) => nextImages[i] != record.images[i]);
            },
          ),
        ),
      ),
      isDirty: hasChanges,
    );
    hasChanges.dispose();
    if (confirmed != true) return;
    if (details.trim().isEmpty) {
      UiSnack.showError(ReportMessages.detailsRequired);
      return;
    }

    await PluginReportService().updatePendingReport(
      record.reportId,
      reportType: reportType,
      details: details,
      images: images,
    );
    if (!mounted) return;
    setState(() {});
    UiSnack.showSuccess(ReportMessages.reportUpdated);
  }

  Future<void> _deletePendingPluginReport(PluginReportRecord record) async {
    await PluginReportService().deletePendingReport(record.reportId);
    if (!mounted) return;
    setState(() {});
    widget.onPendingReportsChanged?.call();
    UiSnack.show(ReportMessages.removedFromQueue);
  }

  Future<void> _deleteSentPluginReport(PluginReportRecord record) async {
    await PluginReportService().deleteSentReport(record.reportId);
    if (!mounted) return;
    setState(() {});
    UiSnack.show(ReportMessages.deletedFromHistory);
  }

  Future<void> _clearPluginPendingReports() => clearPendingReports(
    context,
    clear: () => PluginReportService().clearPendingReports(),
    setBusy: (busy) => setState(() => _isClearingPluginPendingReports = busy),
    onPendingReportsChanged: widget.onPendingReportsChanged,
  );

  Future<void> _clearPluginSentReports() => clearSentReports(
    context,
    subtitle: context.settingsText(
      'הפעולה לא מוחקת דיווחים שכבר נשלחו למפתחים.',
    ),
    clear: () => PluginReportService().clearSentReports(),
    setBusy: (busy) => setState(() => _isClearingPluginSentReports = busy),
  );

  Future<void> _showPluginReportDetails(
    PluginReportRecord record, {
    required bool sent,
  }) async {
    final typeLabel = _pluginReportTypeLabel(context, record.reportType);
    final date = _formatPluginReportDate(record.createdAt);
    await showReportDetailsDialog(
      context,
      title: sent
          ? sentReportDetailsTitle(
              context,
              carried: record.isCarriedByOfflineUpdate,
            )
          : context.settingsText('פרטי דיווח שמור'),
      heading: '${record.pluginName} (${record.pluginVersion})',
      subtitle: '$typeLabel · $date',
      entries: [
        ReportDetailEntry(context.settingsText('פירוט'), record.details),
        if (record.images.isNotEmpty)
          ReportDetailEntry(
            context.settingsText('תמונות מצורפות'),
            '${record.images.length}',
          ),
      ],
    );
  }

  String _pluginReportSummary(
    BuildContext context,
    PluginReportRecord record,
  ) =>
      '${_pluginReportTypeLabel(context, record.reportType)} · ${record.details}';

  Widget _buildPluginPendingReportTile(
    BuildContext context,
    PluginReportRecord record, {
    required bool canSend,
  }) => buildPendingReportTile(
    context,
    icon: OtzariaIcons.plugin_error_24_regular,
    title: record.pluginName,
    subtitle: _pluginReportSummary(context, record),
    canSend: canSend,
    isSending: _sendingPluginReportId == record.reportId,
    onView: () => _showPluginReportDetails(record, sent: false),
    onEdit: () => _editPendingPluginReport(record),
    onDelete: () => _deletePendingPluginReport(record),
    onSend: () => _sendPendingPluginReport(record),
  );

  Widget _buildPluginSentReportTile(
    BuildContext context,
    PluginReportRecord record,
  ) => buildSentReportTile(
    context,
    icon: record.isCarriedByOfflineUpdate
        ? carriedReportIcon
        : FluentIcons.checkmark_24_regular,
    title: record.pluginName,
    subtitle: [
      ?carriedReportStatus(
        context,
        carried: record.isCarriedByOfflineUpdate,
        carriedAt: record.carriedAt,
      ),
      _pluginReportSummary(context, record),
    ].join(' · '),
    onView: () => _showPluginReportDetails(record, sent: true),
    onDelete: () => _deleteSentPluginReport(record),
  );
}

class _PluginReportEditFields extends StatefulWidget {
  final String initialType;
  final String initialDetails;
  final List<AppReportImage> initialImages;
  final String Function(String type) typeLabel;
  final void Function(String type, String details, List<AppReportImage> images)
  onChanged;

  const _PluginReportEditFields({
    required this.initialType,
    required this.initialDetails,
    required this.initialImages,
    required this.typeLabel,
    required this.onChanged,
  });

  @override
  State<_PluginReportEditFields> createState() =>
      _PluginReportEditFieldsState();
}

class _PluginReportEditFieldsState extends State<_PluginReportEditFields> {
  late String _type = PluginReportService.normalizeReportType(
    widget.initialType,
  );
  late final TextEditingController _detailsController = TextEditingController(
    text: widget.initialDetails,
  );

  @override
  void dispose() {
    _detailsController.dispose();
    super.dispose();
  }

  late List<AppReportImage> _images = widget.initialImages;

  void _notifyChanged() =>
      widget.onChanged(_type, _detailsController.text, _images);

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppSegmentedControl<String>(
          expandToFillWidth: true,
          options: [
            for (final type in PluginReportService.reportTypes)
              SegmentOption(value: type, label: widget.typeLabel(type)),
          ],
          currentValue: _type,
          onChanged: (type) {
            setState(() => _type = type);
            _notifyChanged();
          },
        ),
        const SizedBox(height: 12),
        RtlTextField(
          controller: _detailsController,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          minLines: 3,
          maxLines: 8,
          onChanged: (_) => _notifyChanged(),
          decoration: InputDecoration(
            labelText: context.settingsText('פירוט'),
            isDense: true,
            contentPadding: const EdgeInsets.only(top: 12, bottom: 12),
          ),
        ),
        const SizedBox(height: 12),
        AppReportImagesSection(
          images: _images,
          onChanged: (images) {
            setState(() => _images = List.unmodifiable(images));
            _notifyChanged();
          },
        ),
      ],
    );
  }
}
