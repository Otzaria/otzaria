import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/reports/view_scope.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/panels/report_panel_widgets.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/text_book/view/text_correction_editor.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/services/direct_error_report_service.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/widgets/feedback/app_info_banner.dart';
import 'package:otzaria/widgets/dialogs/error_report_sender_email_dialog.dart';
import 'package:otzaria/reports/view/report_sender_email_field.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/text_book/view/error_report_dialog.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';

/// Direct error reports on books: identification email, offline queueing,
/// the saved queue and the sent history.
class ErrorReportsPanel extends StatefulWidget {
  const ErrorReportsPanel({
    super.key,
    required this.isOfflineMode,
    this.onPendingReportsChanged,
  });

  final bool isOfflineMode;
  final VoidCallback? onPendingReportsChanged;

  @override
  State<ErrorReportsPanel> createState() => _ErrorReportsPanelState();
}

class _ErrorReportsPanelState extends State<ErrorReportsPanel> {
  bool _isFlushingPendingReports = false;
  bool _isClearingPendingReports = false;
  bool _isClearingSentReports = false;
  bool _isPendingReportsExpanded = false;
  bool _isSentReportsExpanded = false;
  String? _sendingPendingReportId;

  @override
  Widget build(BuildContext context) {
    final reportService = DirectErrorReportService();
    final senderEmail = reportService.senderEmail;
    final queueWhenOffline = reportService.queueWhenOfflineEnabled;

    return AppCard.section(
      children: [
        SettingsActionTile.text(
          icon: FluentIcons.mail_24_regular,
          title: context.settingsText('כתובת דואר אלקטרוני לזיהוי'),
          subtitle: senderEmail.isEmpty
              ? context.settingsText('עדיין לא הוגדרה כתובת זיהוי')
              : senderEmail,
          subtitleLtr: senderEmail.isNotEmpty,
          actions: [
            if (senderEmail.isNotEmpty)
              ActionButton.neutral(
                text: context.settingsText('נקה'),
                onPressed: _clearSenderEmail,
              ),
            ActionButton.recommended(
              text: context.settingsText(
                senderEmail.isEmpty ? 'הגדר' : 'ערוך',
              ),
              onPressed: _editSenderEmail,
            ),
          ],
        ),
        SettingsSwitchTile(
          icon: FluentIcons.cloud_arrow_up_24_regular,
          title: context.settingsText('שמירת דיווחים אוטומטית כשאין חיבור'),
          subtitle: queueWhenOffline
              ? context.settingsText(
                  'דיווחים שלא נשלחו יישמרו ויישלחו אוטומטית בהמשך',
                )
              : context.settingsText(
                  'במצב אופליין לא יתבצע תור אוטומטי לדיווחים ישירים',
                ),
          value: queueWhenOffline,
          onChanged: (value) async {
            await reportService.setQueueWhenOfflineEnabled(value);
            if (!mounted) return;
            setState(() {});
          },
        ),
        FutureBuilder<DirectReportQueueSnapshot>(
          future: reportService.getPendingReportsSnapshot(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return AppInfoBanner(
                message: context.settingsText(
                  ReportMessages.reportQueueReadFailed,
                ),
                tone: AppInfoBannerTone.error,
              );
            }
            final pendingReports =
                snapshot.data?.reports ?? const <DirectErrorReport>[];
            final unreadableCount = snapshot.data?.unreadableCount ?? 0;
            final pendingCount = pendingReports.length + unreadableCount;
            final hasReports = pendingCount > 0;

            return ExpandableCard(
              wrapInCard: false,
              isExpanded: _isPendingReportsExpanded && hasReports,
              header: ExpandableSettingsTile(
                icon: OtzariaIcons.task_list_24_regular,
                title: context.settingsText('ניהול דיווחים שמורים'),
                subtitle: pendingReportsSubtitle(context, count: pendingCount),
                isExpanded: _isPendingReportsExpanded,
                onTap: hasReports
                    ? () => setState(
                        () => _isPendingReportsExpanded =
                            !_isPendingReportsExpanded,
                      )
                    : null,
              ),
              children: [
                if (unreadableCount > 0)
                  AppInfoBanner(
                    message: context.settingsText(
                      ReportMessages.unreadableSavedReports,
                    ),
                    tone: AppInfoBannerTone.warning,
                  ),
                if (pendingReports.isNotEmpty)
                  buildPendingQueueToolbar(
                    canSend: !widget.isOfflineMode,
                    hasReports: hasReports,
                    onSend: _flushPendingReports,
                    isSending: _isFlushingPendingReports,
                    onClear: _clearPendingReports,
                    isClearing: _isClearingPendingReports,
                  ),
                if (widget.isOfflineMode) buildOfflineQueueNote(context),
                if (pendingReports.isNotEmpty)
                  ...pendingReports.map(
                    (report) => _buildPendingReportTile(
                      context,
                      report,
                      canSend: !widget.isOfflineMode,
                    ),
                  ),
              ],
            );
          },
        ),
        FutureBuilder<(DirectReportQueueSnapshot, int)>(
          future: (
            reportService.getSentReportsSnapshot(),
            reportService.getSentReportsTotal(),
          ).wait,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return AppInfoBanner(
                message: context.settingsText(
                  ReportMessages.reportQueueReadFailed,
                ),
                tone: AppInfoBannerTone.error,
              );
            }
            final sentReports =
                snapshot.data?.$1.reports ?? const <DirectErrorReport>[];
            final unreadableCount = snapshot.data?.$1.unreadableCount ?? 0;

            return ExpandableCard(
              wrapInCard: false,
              isExpanded:
                  _isSentReportsExpanded &&
                  (sentReports.isNotEmpty || unreadableCount > 0),
              header: ExpandableSettingsTile(
                icon: FluentIcons.checkmark_circle_24_regular,
                title: context.settingsText('דיווחים שנשלחו'),
                subtitle: sentReportsSubtitle(
                  context,
                  shown: sentReports.length + unreadableCount,
                  total: snapshot.data?.$2 ?? 0,
                ),
                isExpanded: _isSentReportsExpanded,
                onTap: sentReports.isNotEmpty || unreadableCount > 0
                    ? () => setState(
                        () => _isSentReportsExpanded = !_isSentReportsExpanded,
                      )
                    : null,
              ),
              children: [
                if (unreadableCount > 0)
                  AppInfoBanner(
                    message: context.settingsText(
                      ReportMessages.unreadableSavedReports,
                    ),
                    tone: AppInfoBannerTone.warning,
                  ),
                buildClearSentHistoryButton(
                  context,
                  enabled: sentReports.isNotEmpty,
                  onPressed: _clearSentReports,
                  isLoading: _isClearingSentReports,
                ),
                if (sentReports.isNotEmpty)
                  ...sentReports.map(
                    (report) => _buildSentReportTile(context, report),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Future<void> _editSenderEmail() async {
    final reportService = DirectErrorReportService();
    final email = await showErrorReportSenderEmailDialog(
      context: context,
      initialValue: reportService.senderEmail,
      validator: (value) => DirectErrorReportService.isValidSenderEmail(value)
          ? null
          : context.settingsText('יש להזין כתובת דוא"ל תקינה.'),
    );

    if (email == null) {
      return;
    }

    await reportService.saveSenderEmail(email);
    if (!mounted) return;
    setState(() {});
    UiSnack.showSuccess(context.settingsText(ReportMessages.senderEmailSaved));
  }

  Future<void> _clearSenderEmail() async {
    await DirectErrorReportService().clearSenderEmail();
    if (!mounted) return;
    setState(() {});
    UiSnack.show(context.settingsText(ReportMessages.senderEmailCleared));
  }

  Future<void> _flushPendingReports() {
    final reportService = DirectErrorReportService();
    return flushReportQueue(
      context,
      pendingCount: reportService.getPendingReportsCount,
      flush: reportService.flushPendingReports,
      setBusy: (busy) => setState(() => _isFlushingPendingReports = busy),
      onPendingReportsChanged: widget.onPendingReportsChanged,
    );
  }

  Future<void> _sendPendingReport(DirectErrorReport report) async {
    setState(() {
      _sendingPendingReportId = report.id;
    });

    DirectReportDeliveryResult? result;
    try {
      result = await DirectErrorReportService().submitPendingReport(report);
    } catch (e) {
      debugPrint('Failed to send pending direct report: $e');
      if (mounted) {
        UiSnack.showError(
          context.settingsText(
            'שגיאה בשליחת הדיווח: {error}',
            args: {'error': e},
          ),
        );
      }
      return;
    } finally {
      if (mounted) {
        setState(() {
          _sendingPendingReportId = null;
        });
        widget.onPendingReportsChanged?.call();
      }
    }

    if (!mounted) return;
    if (result.isSent) {
      if (result.isDuplicate || result.correctionNotSupported) {
        UiSnack.show(reportFeedbackText(context, result.message));
      } else {
        await ErrorReportHelper.showDirectReportDetailsDialog(
          context,
          title: context.settingsText(ReportMessages.sentSuccessTitle),
          report: report,
        );
      }
      if (!mounted) return;
      setState(() {});
    } else if (result.isQueued) {
      UiSnack.show(reportFeedbackText(context, result.message));
    } else {
      UiSnack.showError(reportFeedbackText(context, result.message));
    }
  }

  Future<void> _markPendingReportAsSent(DirectErrorReport report) async {
    final confirmed = await showTwoActionsDialog(
      context: context,
      title: context.settingsText('לסמן כנשלח?'),
      icon: FluentIcons.mail_checkmark_24_regular,
      content: context.settingsText(
        'הדיווח יעבור להיסטוריית הדיווחים שנשלחו ויוסר מהתור, ללא שליחה לשרת. '
        'השתמשו בכך אם כבר שלחתם את הדיווח בדרך אחרת.',
      ),
      cancelText: context.settingsText('ביטול'),
      confirmText: context.settingsText('סמן כנשלח'),
    );
    if (confirmed != true) {
      return;
    }

    await DirectErrorReportService().markPendingReportAsSent(report);
    if (!mounted) return;
    setState(() {});
    widget.onPendingReportsChanged?.call();
    UiSnack.show(context.settingsText(ReportMessages.markedAsSent));
  }

  Future<void> _editPendingReport(DirectErrorReport report) async {
    var editValues = _PendingReportEditValues(
      selectedText: report.selectedText,
      errorDetails: report.errorDetails,
      contextText: report.contextText,
      senderEmail: report.senderEmail,
      proposedTarget: report.linkTarget?.proposedTarget,
      linkProblem: switch (report.linkTarget) {
        final link? => LinkProblem.of(link),
        null => null,
      },
    );
    final hasChanges = ValueNotifier(false);
    final emailField = GlobalKey<ReportSenderEmailFieldState>();

    final confirmed = await showTwoActionsDialog(
      context: context,
      title: context.settingsText('עריכת דיווח שמור'),
      icon: FluentIcons.edit_24_regular,
      size: AppDialogSize.medium,
      cancelText: context.settingsText('ביטול'),
      confirmText: context.settingsText('שמור'),
      handleEnterKey: false,
      isDirty: hasChanges,
      onConfirm: () {
        if (!(emailField.currentState?.validate() ?? true)) return false;
        if (report.linkTarget case final link?) {
          try {
            final updated = report.copyWith(
              linkTarget: editValues.linkProblem!.data(
                link.context,
                editValues.proposedTarget ?? '',
              ),
              errorDetails: editValues.errorDetails,
            );
            if (updated.exceedsApiBodyLimit) {
              UiSnack.showError(
                context.settingsText(
                  ReportMessages.bodyTooLargeTemplate,
                  args: {'limit': DirectErrorReport.maxApiBodyBytes ~/ 1024},
                ),
              );
              return false;
            }
          } on ArgumentError {
            UiSnack.showError(
              context.settingsText(ReportMessages.linkTargetRequired),
            );
            return false;
          }
        }
        return true;
      },
      customContent: wrapWithReportScope(
        context,
        SizedBox(
          width: 560,
          child: _PendingReportEditFields(
            initialValues: editValues,
            emailField: emailField,
            correction: report.correction,
            linkTarget: report.linkTarget,
            onChanged: (values) {
              editValues = values;
              final draft = values.correctionDraft;
              hasChanges.value =
                  values.selectedText != report.selectedText ||
                  values.errorDetails != report.errorDetails ||
                  values.contextText != report.contextText ||
                  values.senderEmail.trim() != report.senderEmail ||
                  values.proposedTarget != report.linkTarget?.proposedTarget ||
                  (report.linkTarget != null &&
                      values.linkProblem !=
                          LinkProblem.of(report.linkTarget!)) ||
                  (draft != null && draft.correction != report.correction);
            },
          ),
        ),
      ),
    );
    hasChanges.dispose();

    if (confirmed == true && mounted) {
      final draft = editValues.correctionDraft;
      if (!report.isLinkTarget &&
          draft == null &&
          editValues.errorDetails.trim().isEmpty) {
        UiSnack.showError(context.settingsText(ReportMessages.detailsRequired));
        return;
      }
      if (draft != null &&
          (!draft.isValid ||
              (!draft.hasProposal && editValues.errorDetails.trim().isEmpty))) {
        UiSnack.showError(
          reportFeedbackText(
            context,
            draft.error ?? ReportMessages.proposalNeedsDetailsOrChange,
          ),
        );
        return;
      }
      final senderEmail = editValues.senderEmail.trim();
      await DirectErrorReportService().updatePendingReport(
        report.copyWith(
          senderEmail: senderEmail,
          selectedText: replaceLoneSurrogates(editValues.selectedText.trim()),
          errorDetails: report.isLinkTarget
              ? editValues.errorDetails
              : replaceLoneSurrogates(editValues.errorDetails.trim()),
          contextText: replaceLoneSurrogates(editValues.contextText.trim()),
          correction: draft?.correction,
          linkTarget: report.linkTarget == null
              ? null
              : editValues.linkProblem!.data(
                  report.linkTarget!.context,
                  editValues.proposedTarget ?? '',
                ),
          clearRejectionReason: true,
        ),
      );
      if (!mounted) return;
      setState(() {});
      UiSnack.showSuccess(context.settingsText(ReportMessages.reportUpdated));
    }
  }

  Future<void> _showReportDetails(
    DirectErrorReport report, {
    required bool sent,
  }) async {
    await ErrorReportHelper.showDirectReportDetailsDialog(
      context,
      title: sent
          ? sentReportDetailsTitle(
              context,
              carried: report.isCarriedByOfflineUpdate,
            )
          : context.settingsText('פרטי דיווח שמור'),
      report: report,
    );
  }

  Future<void> _deletePendingReport(DirectErrorReport report) async {
    await DirectErrorReportService().deletePendingReport(report.id);
    if (!mounted) return;
    setState(() {});
    widget.onPendingReportsChanged?.call();
    UiSnack.show(context.settingsText(ReportMessages.removedFromQueue));
  }

  Future<void> _deleteSentReport(DirectErrorReport report) async {
    await DirectErrorReportService().deleteSentReport(report.id);
    if (!mounted) return;
    setState(() {});
    UiSnack.show(context.settingsText(ReportMessages.deletedFromHistory));
  }

  Future<void> _clearSentReports() => clearSentReports(
    context,
    subtitle: context.settingsText('הפעולה לא מוחקת דיווחים שכבר נשלחו לצוות.'),
    clear: () => DirectErrorReportService().clearSentReports(),
    setBusy: (busy) => setState(() => _isClearingSentReports = busy),
  );

  Future<void> _clearPendingReports() => clearPendingReports(
    context,
    clear: () => DirectErrorReportService().clearPendingReports(),
    setBusy: (busy) => setState(() => _isClearingPendingReports = busy),
    onPendingReportsChanged: widget.onPendingReportsChanged,
  );

  String _reportSummary(BuildContext context, DirectErrorReport report) {
    if (report.linkTarget case final link?) {
      return [
        context.settingsText(
          link.isMissingLink
              ? LinkProblem.missingLink.label
              : 'הצעת יעד מדויק לקישור',
        ),
        report.currentRef,
        if (link.proposedTarget case final target?)
          target
        else if (!link.isMissingLink)
          context.settingsText(LinkProblem.of(link).label),
        if (report.rejectionReason != null)
          reportFeedbackText(context, report.rejectionReason!),
      ].join(' · ');
    }
    final noDetails = context.settingsText('ללא פירוט');
    return '${report.currentRef} · '
        '${report.errorDetails.isEmpty ? noDetails : report.errorDetails}';
  }

  Widget _buildPendingReportTile(
    BuildContext context,
    DirectErrorReport report, {
    required bool canSend,
  }) => buildPendingReportTile(
    context,
    icon: OtzariaIcons.document_bullet_list_24_regular,
    title: report.bookTitle,
    subtitle: _reportSummary(context, report),
    canSend: canSend,
    isSending: _sendingPendingReportId == report.id,
    onView: () => _showReportDetails(report, sent: false),
    onEdit: () => _editPendingReport(report),
    onDelete: () => _deletePendingReport(report),
    onMarkSent: () => _markPendingReportAsSent(report),
    onSend: () => _sendPendingReport(report),
  );

  Widget _buildSentReportTile(BuildContext context, DirectErrorReport report) =>
      buildSentReportTile(
        context,
        icon: report.isCarriedByOfflineUpdate
            ? carriedReportIcon
            : report.rejectionReason == null
            ? FluentIcons.checkmark_24_regular
            : FluentIcons.error_circle_24_regular,
        title: report.bookTitle,
        subtitle: [
          ?carriedReportStatus(
            context,
            carried: report.isCarriedByOfflineUpdate,
            carriedAt: report.carriedAt,
          ),
          _reportSummary(context, report),
        ].join(' · '),
        onView: () => _showReportDetails(report, sent: true),
        onDelete: () => _deleteSentReport(report),
      );
}

class _PendingReportEditValues {
  final String selectedText;
  final String errorDetails;
  final String contextText;
  final String senderEmail;
  final TextCorrectionDraft? correctionDraft;
  final String? proposedTarget;
  final LinkProblem? linkProblem;

  const _PendingReportEditValues({
    required this.selectedText,
    required this.errorDetails,
    required this.contextText,
    required this.senderEmail,
    this.correctionDraft,
    this.proposedTarget,
    this.linkProblem,
  });
}

class _PendingReportEditFields extends StatefulWidget {
  final _PendingReportEditValues initialValues;
  final ValueChanged<_PendingReportEditValues> onChanged;
  final GlobalKey<ReportSenderEmailFieldState> emailField;

  /// בדיווח הצעת תיקון נפתח אותו עורך כמו בטופס המקורי.
  final TextCorrection? correction;
  final LinkTargetReportData? linkTarget;

  const _PendingReportEditFields({
    required this.initialValues,
    required this.onChanged,
    required this.emailField,
    this.correction,
    this.linkTarget,
  });

  @override
  State<_PendingReportEditFields> createState() =>
      _PendingReportEditFieldsState();
}

class _PendingReportEditFieldsState extends State<_PendingReportEditFields> {
  late final TextEditingController _selectedTextController;
  late final TextEditingController _detailsController;
  late final TextEditingController _contextController;
  late final TextEditingController _emailController;
  late final TextEditingController _targetController;
  late LinkProblem _linkProblem;
  TextCorrectionDraft? _draft;

  @override
  void initState() {
    super.initState();
    _selectedTextController = TextEditingController(
      text: widget.initialValues.selectedText,
    );
    _detailsController = TextEditingController(
      text: widget.initialValues.errorDetails,
    );
    _contextController = TextEditingController(
      text: widget.initialValues.contextText,
    );
    _emailController = TextEditingController(
      text: widget.initialValues.senderEmail,
    );
    _linkProblem =
        widget.initialValues.linkProblem ?? LinkProblem.correctTarget;
    _targetController = TextEditingController(
      text: widget.initialValues.proposedTarget ?? '',
    );
  }

  @override
  void dispose() {
    _selectedTextController.dispose();
    _detailsController.dispose();
    _contextController.dispose();
    _emailController.dispose();
    _targetController.dispose();
    super.dispose();
  }

  void _notifyChanged() {
    widget.onChanged(
      _PendingReportEditValues(
        selectedText: _selectedTextController.text,
        errorDetails: _detailsController.text,
        contextText: _contextController.text,
        senderEmail: _emailController.text,
        correctionDraft: _draft,
        proposedTarget: widget.linkTarget == null
            ? null
            : _linkProblem.asksTarget
            ? _targetController.text
            : null,
        linkProblem: widget.linkTarget == null ? null : _linkProblem,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final correction = widget.correction;
    if (widget.linkTarget != null) {
      return SingleChildScrollView(
        padding: const EdgeInsets.only(top: AppTokens.spaceSM),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(context.settingsText(ReportMessages.linkTargetReview)),
            const SizedBox(height: AppTokens.spaceSM),
            Text(widget.initialValues.contextText),
            const SizedBox(height: AppTokens.spaceMD),
            if (_linkProblem != LinkProblem.missingLink)
              LinkProblemChoice(
                value: _linkProblem,
                onChanged: (problem) {
                  setState(() => _linkProblem = problem);
                  _notifyChanged();
                },
              ),
            if (_linkProblem.asksTarget) ...[
              const SizedBox(height: AppTokens.spaceMD),
              RtlTextField(
                key: const ValueKey('book-report-edit-proposed-target'),
                controller: _targetController,
                minLines: 2,
                maxLines: 4,
                onChanged: (_) => _notifyChanged(),
                decoration: InputDecoration(
                  labelText: context.settingsText(
                    _linkProblem == LinkProblem.missingLink
                        ? 'לאן הקישור צריך להוביל (רשות)'
                        : 'היעד המדויק המוצע (חובה)',
                  ),
                ),
              ),
            ],
            const SizedBox(height: AppTokens.spaceMD),
            RtlTextField(
              key: const ValueKey('book-report-edit-details'),
              controller: _detailsController,
              minLines: 1,
              maxLines: 6,
              onChanged: (_) => _notifyChanged(),
              decoration: InputDecoration(
                labelText: context.settingsText('הסבר להצעת היעד (רשות)'),
              ),
            ),
            const SizedBox(height: AppTokens.spaceMD),
            _buildEmailField(context),
          ],
        ),
      );
    }
    if (correction != null) {
      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextCorrectionEditor(
              original: correction,
              restoreProposal: true,
              fontSize: Theme.of(context).textTheme.bodyLarge?.fontSize ?? 16,
              onChanged: (draft) {
                _draft = draft;
                _notifyChanged();
              },
            ),
            const SizedBox(height: 12),
            RtlTextField(
              controller: _detailsController,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              minLines: 1,
              maxLines: 6,
              onChanged: (_) => _notifyChanged(),
              decoration: InputDecoration(
                labelText: context.settingsText('פירוט הטעות'),
                isDense: true,
                contentPadding: const EdgeInsets.only(top: 12, bottom: 12),
              ),
            ),
            const SizedBox(height: 12),
            _buildEmailField(context),
          ],
        ),
      );
    }
    return SingleChildScrollView(
      key: const ValueKey('book-report-edit-scroll'),
      // Floating labels extend above an outlined field's border.
      padding: const EdgeInsets.only(top: AppTokens.spaceSM),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Directionality(
            textDirection: reportContentDirection(_selectedTextController.text),
            child: RtlTextField(
              key: const ValueKey('book-report-edit-selection'),
              controller: _selectedTextController,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              minLines: 1,
              maxLines: 5,
              onChanged: (_) => _notifyChanged(),
              decoration: InputDecoration(
                labelText: context.settingsText('הטקסט שנבחר'),
                isDense: true,
                contentPadding: const EdgeInsets.only(top: 12, bottom: 12),
              ),
            ),
          ),
          const SizedBox(height: 12),
          RtlTextField(
            key: const ValueKey('book-report-edit-details'),
            controller: _detailsController,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
            minLines: 1,
            maxLines: 6,
            onChanged: (_) => _notifyChanged(),
            decoration: InputDecoration(
              labelText: context.settingsText('פירוט הטעות'),
              isDense: true,
              contentPadding: const EdgeInsets.only(top: 12, bottom: 12),
            ),
          ),
          const SizedBox(height: 12),
          Directionality(
            textDirection: reportContentDirection(_contextController.text),
            child: RtlTextField(
              key: const ValueKey('book-report-edit-context'),
              controller: _contextController,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              minLines: 1,
              maxLines: 6,
              onChanged: (_) => _notifyChanged(),
              decoration: InputDecoration(
                labelText: context.settingsText('הקשר'),
                isDense: true,
                contentPadding: const EdgeInsets.only(top: 12, bottom: 12),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _buildEmailField(context),
        ],
      ),
    );
  }

  /// הכתובת שתצורף לדיווח הזה בלבד. כתובת הזיהוי הכללית נערכת בראש הלוח.
  Widget _buildEmailField(BuildContext context) => ReportSenderEmailField(
    key: widget.emailField,
    controller: _emailController,
    isRequired: true,
    onChanged: (_) => _notifyChanged(),
  );
}
