import 'dart:async';
import 'dart:convert';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/core/external_link_launcher.dart';
import 'package:otzaria/app_report/services/app_report_service.dart';
import 'package:otzaria/app_report/services/crash_report_decision.dart';
import 'package:otzaria/app_report/view/app_report_dialog.dart';
import 'package:otzaria/app_report/view/app_report_result_snack.dart';
import 'package:otzaria/app_report/view/widgets/app_report_images_section.dart';
import 'package:otzaria/core/messages/report_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/reports/view_scope.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/settings/panels/report_panel_widgets.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';
import 'package:otzaria/theme/app_input_tokens.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/utils/file/save_file_with_extension.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria_report_contract/otzaria_report_contract.dart';
import 'package:path_provider/path_provider.dart';
import 'package:otzaria/utils/file/hebrew_dated_file_name.dart';

/// דיווחים על התוכנה בחלון ניהול הדיווחים: פתיחת הטופס, מצב הדיווח אחרי
/// קריסה, וניהול התור וההיסטוריה — באותו מבנה כמו דיווחי הטעויות והתוספים.
class AppReportsPanel extends StatefulWidget {
  const AppReportsPanel({
    super.key,
    required this.isOfflineMode,
    required this.crashReportMode,
    required this.onCrashReportModeChanged,
    this.service,
    this.onPendingReportsChanged,
  });

  final bool isOfflineMode;
  final VoidCallback? onPendingReportsChanged;
  final AppCrashReportMode crashReportMode;
  final ValueChanged<AppCrashReportMode> onCrashReportModeChanged;
  final AppReportService? service;

  @override
  State<AppReportsPanel> createState() => _AppReportsPanelState();
}

class _AppReportsPanelState extends State<AppReportsPanel> {
  late final AppReportService _service = widget.service ?? AppReportService();

  bool _isFlushing = false;
  bool _isClearingPending = false;
  bool _isClearingSent = false;
  bool _isExportingHistory = false;
  bool _isPendingExpanded = false;
  bool _isSentExpanded = false;
  bool _isRefreshingIssues = false;
  Set<String> _reviewedWithoutIssue = const {};
  String? _sendingReportId;

  @override
  Widget build(BuildContext context) {
    return AppCard.section(
      children: [
        SettingsActionTile.text(
          icon: FluentIcons.bug_24_regular,
          title: context.settingsText('דווח על תקלה בתוכנה'),
          subtitle: context.settingsText(
            'תקלה, קריסה, בעיית ביצועים או הצעה לשיפור',
          ),
          actions: [
            ActionButton.recommended(
              key: const ValueKey('app-reports-open-dialog'),
              text: context.settingsText('פתח טופס דיווח'),
              onPressed: () => showAppReportDialog(
                context,
                dialogBuilder: settingsDialogBuilder,
              ).then(_refresh),
            ),
          ],
        ),
        SettingsSegmentedTile<AppCrashReportMode>(
          icon: FluentIcons.warning_24_regular,
          title: context.settingsText('דיווח אחרי קריסה או תקיעה'),
          subtitle: context.settingsText(
            'מה לעשות כשהתוכנה נסגרת בלי סגירה מסודרת או מפסיקה להגיב',
          ),
          options: [
            SegmentOption(
              value: AppCrashReportMode.ask,
              label: context.settingsText('שאל אותי'),
            ),
            SegmentOption(
              value: AppCrashReportMode.always,
              label: context.settingsText('שלח אוטומטית'),
            ),
            SegmentOption(
              value: AppCrashReportMode.never,
              label: context.settingsText('לעולם לא'),
            ),
          ],
          currentValue: widget.crashReportMode,
          onChanged: widget.onCrashReportModeChanged,
        ),
        FutureBuilder<List<AppReport>>(
          future: _service.getPendingReports(),
          builder: (context, snapshot) {
            final pending = snapshot.data ?? const <AppReport>[];
            final hasReports = pending.isNotEmpty;
            return ExpandableCard(
              wrapInCard: false,
              isExpanded: _isPendingExpanded && hasReports,
              header: ExpandableSettingsTile(
                icon: OtzariaIcons.task_list_24_regular,
                title: context.settingsText('ניהול דיווחים שמורים'),
                subtitle: pendingReportsSubtitle(
                  context,
                  count: pending.length,
                ),
                isExpanded: _isPendingExpanded,
                onTap: hasReports
                    ? () => setState(
                        () => _isPendingExpanded = !_isPendingExpanded,
                      )
                    : null,
              ),
              children: [
                if (hasReports)
                  buildPendingQueueToolbar(
                    canSend: !widget.isOfflineMode,
                    hasReports: hasReports,
                    onSend: _flush,
                    isSending: _isFlushing,
                    onClear: _clearPending,
                    isClearing: _isClearingPending,
                  ),
                if (widget.isOfflineMode && hasReports)
                  buildOfflineQueueNote(context),
                ...pending.map((report) => _buildPendingTile(context, report)),
              ],
            );
          },
        ),
        FutureBuilder<(List<AppReport>, int)>(
          future: (
            _service.getSentReports(),
            _service.getSentReportsTotal(),
          ).wait,
          builder: (context, snapshot) {
            final sent = snapshot.data?.$1 ?? const <AppReport>[];
            return ExpandableCard(
              wrapInCard: false,
              isExpanded: _isSentExpanded && sent.isNotEmpty,
              header: ExpandableSettingsTile(
                icon: FluentIcons.checkmark_circle_24_regular,
                title: context.settingsText('דיווחים שנשלחו'),
                subtitle: sentReportsSubtitle(
                  context,
                  shown: sent.length,
                  total: snapshot.data?.$2 ?? 0,
                ),
                isExpanded: _isSentExpanded,
                onTap: sent.isNotEmpty ? _toggleSentReports : null,
              ),
              children: [
                if (sent.isNotEmpty)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: AppTokens.spaceMD,
                      end: AppTokens.spaceMD,
                      bottom: AppTokens.spaceSMD,
                    ),
                    child: Wrap(
                      spacing: AppTokens.spaceSM,
                      runSpacing: AppTokens.spaceSM,
                      children: [
                        ActionButton.neutral(
                          text: context.settingsText('ייצא היסטוריה'),
                          icon: FluentIcons.arrow_download_24_regular,
                          onPressed: _isExportingHistory
                              ? null
                              : () => _exportHistory(includeText: false),
                        ),
                        ActionButton.neutral(
                          text: context.settingsText('ייצא עם תוכן הדיווחים'),
                          icon: FluentIcons.document_text_24_regular,
                          onPressed: _isExportingHistory
                              ? null
                              : () => _exportHistory(includeText: true),
                        ),
                      ],
                    ),
                  ),
                buildClearSentHistoryButton(
                  context,
                  enabled: sent.isNotEmpty,
                  onPressed: _clearSent,
                  isLoading: _isClearingSent,
                ),
                ...sent.map((report) => _buildSentTile(context, report)),
              ],
            );
          },
        ),
      ],
    );
  }

  void _toggleSentReports() {
    setState(() => _isSentExpanded = !_isSentExpanded);
    if (_isSentExpanded) unawaited(_refreshIssues());
  }

  Future<void> _refreshIssues() async {
    if (widget.isOfflineMode || _isRefreshingIssues) return;
    _isRefreshingIssues = true;
    try {
      final reviewed = await _service.refreshSentReportIssues();
      if (mounted) setState(() => _reviewedWithoutIssue = reviewed);
    } catch (e) {
      debugPrint('App report history refresh failed: $e');
    } finally {
      _isRefreshingIssues = false;
    }
  }

  Widget _buildPendingTile(BuildContext context, AppReport report) =>
      buildPendingReportTile(
        context,
        icon: FluentIcons.bug_24_regular,
        title: report.title,
        subtitle: _summaryLine(context, report),
        canSend: !widget.isOfflineMode,
        isSending: _sendingReportId == report.reportId,
        onView: () => _showDetails(report, sent: false),
        onEdit: () => _editPending(report),
        onDelete: () => _deletePending(report),
        onMarkSent: () => _markPendingAsSent(report),
        onSend: () => _sendPending(report),
      );

  Widget _buildSentTile(BuildContext context, AppReport report) {
    final issueUrl = report.issueUrl;
    final noIssue = issueUrl == null || issueUrl.isEmpty;
    final summary = report.isCarriedByOfflineUpdate
        ? [
            ?carriedReportStatus(
              context,
              carried: true,
              carriedAt: report.carriedAt,
            ),
            _summaryLine(context, report, withDate: false),
          ].join(' · ')
        : _summaryLine(context, report);
    return buildSentReportTile(
      context,
      icon: report.isCarriedByOfflineUpdate
          ? carriedReportIcon
          : FluentIcons.checkmark_24_regular,
      title: report.title,
      // השרת שומר דיווח ידני לבדיקה ופותח את ה-issue רק אחריה, ולכן אין עדיין
      // קישור לכפתור.
      subtitle: [
        summary,
        if (noIssue && report.issuePending)
          context.settingsText(
            'הדיווח בבדיקה. אם ייפתח issue, הקישור יופיע כאן.',
          )
        else if (noIssue && _reviewedWithoutIssue.contains(report.reportId))
          context.settingsText('הבדיקה הסתיימה בלי לפתוח issue.'),
      ].join('\n'),
      onView: () => _showDetails(report, sent: true),
      onDelete: () => _deleteSent(report),
      extraAction: noIssue
          ? null
          : ActionButton.neutral(
              key: ValueKey('app-report-open-issue-${report.reportId}'),
              text: report.issueNumber == null
                  ? context.settingsText('פתח ב-GitHub')
                  : context.settingsText(
                      'פתח דיווח #{number}',
                      args: {'number': report.issueNumber},
                    ),
              icon: FluentIcons.open_24_regular,
              onPressed: () => _openIssue(issueUrl),
            ),
    );
  }

  String _summaryLine(
    BuildContext context,
    AppReport report, {
    bool withDate = true,
  }) {
    final local = (report.sentAt ?? report.createdAt).toLocal();
    final parts = [
      _typeLabel(context, report.type),
      if (withDate) '${local.day}.${local.month}.${local.year}',
      if (report.issueNumber != null) '#${report.issueNumber}',
      if (report.merged) context.settingsText('צורף לדיווח קיים'),
    ];
    return parts.join(' · ');
  }

  String _typeLabel(BuildContext context, AppReportType type) => switch (type) {
    AppReportType.bug => context.settingsText('תקלה'),
    AppReportType.crash => context.settingsText('קריסה'),
    AppReportType.performance => context.settingsText('ביצועים'),
    AppReportType.suggestion => context.settingsText('הצעה'),
  };

  void _refresh(AppReportDeliveryResult? result) {
    if (!mounted) return;
    setState(() {});
    if (result != null) widget.onPendingReportsChanged?.call();
  }

  Future<void> _showDetails(AppReport report, {required bool sent}) async {
    final signature = report.signature;
    await showReportDetailsDialog(
      context,
      title: sent
          ? sentReportDetailsTitle(
              context,
              carried: report.isCarriedByOfflineUpdate,
            )
          : context.settingsText('פרטי דיווח שמור'),
      heading: _summaryLine(context, report),
      entries: [
        if (report.description.trim().isNotEmpty)
          ReportDetailEntry(
            context.settingsText('תיאור'),
            report.description.trim(),
          ),
        if (report.stepsToReproduce.trim().isNotEmpty)
          ReportDetailEntry(
            context.settingsText('שלבים לשחזור:'),
            report.stepsToReproduce.trim(),
          ),
        if (signature != null && signature.exceptionType.isNotEmpty)
          ReportDetailEntry(
            context.settingsText('חתימת הקריסה'),
            '${signature.exceptionType}\n${signature.frames.join('\n')}',
            ltr: true,
          ),
      ],
    );
  }

  Future<void> _openIssue(String url) async {
    final uri = Uri.tryParse(url);
    final opened =
        uri != null && await launchExternalUrl(uri, context: context);
    if (!mounted) return;
    if (!opened) {
      UiSnack.showError(
        context.settingsText(ReportMessages.appReportCannotOpenIssue),
      );
    }
  }

  Future<void> _flush() => flushReportQueue(
    context,
    pendingCount: _service.getPendingReportsCount,
    flush: _service.flushPendingReports,
    setBusy: (busy) => setState(() => _isFlushing = busy),
    onPendingReportsChanged: widget.onPendingReportsChanged,
  );

  Future<void> _sendPending(AppReport report) async {
    setState(() => _sendingReportId = report.reportId);
    AppReportDeliveryResult? result;
    try {
      result = await _service.submitPendingReport(report);
    } catch (e) {
      if (mounted) {
        UiSnack.showError(
          context.settingsText(
            'שגיאה בשליחת הדיווח: {error}',
            args: {'error': e},
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _sendingReportId = null);
        widget.onPendingReportsChanged?.call();
      }
    }
    if (result != null && mounted) {
      showAppReportResultSnack(result, context: context);
    }
  }

  Future<void> _editPending(AppReport report) async {
    final edited = await showAppReportEditDialog(
      context,
      report,
      typeLabel: (type) => _typeLabel(context, type),
    );
    if (edited == null || !mounted) return;

    // טקסט שהוקלד בעריכה עובר אותה הסתרה כמו בטופס המקורי.
    final redacted = (await edited.redactedInBackground(
      AppReportRedactor.fromPlatform(),
    )).forEditedTransport();
    if (!mounted) return;
    final invalidField = redacted.validate();
    if (invalidField != null) {
      UiSnack.showError(
        appReportInvalidFieldMessage(
          invalidField,
          emailEmpty: redacted.reporterEmail.trim().isEmpty,
          context: context,
        ),
      );
      return;
    }

    await _service.updatePendingReport(redacted);
    if (!mounted) return;
    setState(() {});
    UiSnack.showSuccess(context.settingsText(ReportMessages.reportUpdated));
  }

  Future<void> _deletePending(AppReport report) async {
    await _service.deletePendingReport(report.reportId);
    if (!mounted) return;
    setState(() {});
    widget.onPendingReportsChanged?.call();
    UiSnack.show(context.settingsText(ReportMessages.removedFromQueue));
  }

  Future<void> _markPendingAsSent(AppReport report) async {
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
    if (confirmed != true) return;

    await _service.markPendingReportAsSent(report);
    if (!mounted) return;
    setState(() {});
    widget.onPendingReportsChanged?.call();
    UiSnack.show(context.settingsText(ReportMessages.markedAsSent));
  }

  Future<void> _deleteSent(AppReport report) async {
    await _service.deleteSentReport(report.reportId);
    if (!mounted) return;
    setState(() {});
    UiSnack.show(context.settingsText(ReportMessages.deletedFromHistory));
  }

  Future<void> _clearPending() => clearPendingReports(
    context,
    clear: _service.clearPendingReports,
    setBusy: (busy) => setState(() => _isClearingPending = busy),
    onPendingReportsChanged: widget.onPendingReportsChanged,
  );

  Future<void> _clearSent() => clearSentReports(
    context,
    subtitle: context.settingsText(
      'הפעולה לא מוחקת דיווחים שכבר נשלחו לצוות אוצריא.',
    ),
    clear: _service.clearSentReports,
    setBusy: (busy) => setState(() => _isClearingSent = busy),
  );

  Future<void> _exportHistory({required bool includeText}) async {
    if (_isExportingHistory) return;
    setState(() => _isExportingHistory = true);
    try {
      if (includeText) {
        final confirmed = await showChoiceDialog<bool>(
          context: context,
          title: context.settingsText('ייצוא תוכן הדיווחים'),
          content: context.settingsText(
            'הקובץ יכלול כותרות, תיאורים ושלבי שחזור, שעשויים להכיל '
            'כתובות מייל, נתיבי קבצים ומידע אישי אחר שנכתב בהם. '
            'שדה כתובת המייל והצרופות לא ייכללו. שמרו את הקובץ במקום מוגן.',
          ),
          cancelText: context.settingsText('ביטול'),
          choices: [
            AppDialogChoice(
              label: context.settingsText('ייצא כולל תוכן'),
              value: true,
            ),
          ],
        );
        if (confirmed != true || !mounted) return;
      }

      final reports = await _service.getSentReports();
      if (!mounted || reports.isEmpty) return;
      final directory = await getDownloadsDirectory();
      if (!mounted) return;
      final payload = serializeSentAppReportHistory(
        reports,
        includeText: includeText,
      );
      final path = await saveFileWithExtension(
        context: context,
        dialogTitle: context.settingsText('בחר מיקום לשמירת היסטוריית דיווחים'),
        fileName: hebrewDatedFileName(
          context.settingsText(
            includeText ? 'דיווחים שנשלחו כולל תוכן' : 'דיווחים שנשלחו',
          ),
          'json',
          DateTime.now(),
        ),
        initialDirectory: directory?.path,
        extension: 'json',
        bytes: Uint8List.fromList(utf8.encode(payload)),
        directoryPurpose: 'app-reports.export-history',
      );
      if (path != null && mounted) {
        UiSnack.showSuccess(
          context.settingsText(ReportMessages.historyExportSaved),
        );
      }
    } catch (e, stackTrace) {
      debugPrint('Sent app report history export failed: $e\n$stackTrace');
      if (mounted) {
        UiSnack.showError(
          context.settingsText(ReportMessages.historyExportFailed),
        );
      }
    } finally {
      if (mounted) setState(() => _isExportingHistory = false);
    }
  }
}

/// "עריכת דיווח שמור": השדות של [AppReportEditFields] בדיאלוג שהגוף שלו גולל,
/// עם פס גלוי, והכפתורים קבועים בתחתית. מחזיר את הדיווח הערוך, או null
/// בביטול.
@visibleForTesting
Future<AppReport?> showAppReportEditDialog(
  BuildContext context,
  AppReport report, {
  required String Function(AppReportType type) typeLabel,
}) async {
  var edited = report;
  final hasChanges = ValueNotifier(false);
  final confirmed = await showTwoActionsDialog(
    context: context,
    title: context.settingsText('עריכת דיווח שמור'),
    icon: FluentIcons.edit_24_regular,
    size: AppDialogSize.medium,
    cancelText: context.settingsText('ביטול'),
    confirmText: context.settingsText('שמור'),
    handleEnterKey: false,
    scrollable: true,
    customContent: wrapWithReportScope(
      context,
      AppReportEditFields(
        report: report,
        typeLabel: typeLabel,
        onChanged: (value) {
          edited = value;
          hasChanges.value =
              value.type != report.type ||
              value.title != report.title ||
              value.description != report.description ||
              value.stepsToReproduce != report.stepsToReproduce ||
              value.reporterEmail != report.reporterEmail ||
              !listEquals(value.images, report.images);
        },
      ),
    ),
    isDirty: hasChanges,
  );
  hasChanges.dispose();
  return confirmed == true ? edited : null;
}

/// שדות העריכה של דיווח תוכנה שמור בתור; מדווח על כל שינוי כדיווח מעודכן.
@visibleForTesting
class AppReportEditFields extends StatefulWidget {
  const AppReportEditFields({
    super.key,
    required this.report,
    required this.typeLabel,
    required this.onChanged,
  });

  final AppReport report;
  final String Function(AppReportType type) typeLabel;
  final ValueChanged<AppReport> onChanged;

  @override
  State<AppReportEditFields> createState() => _AppReportEditFieldsState();
}

class _AppReportEditFieldsState extends State<AppReportEditFields> {
  late final AppReport _editingReport = widget.report.forEditedTransport();
  late AppReportType _type = widget.report.type;
  late final int _otherAttachmentBytes = widget.report
      .copyWith(schema: AppReport.schemaVersion)
      .otherAttachmentBytes;
  late final _title = TextEditingController(text: widget.report.title);
  late final _description = TextEditingController(
    text: widget.report.description,
  );
  late final _steps = TextEditingController(
    text: widget.report.stepsToReproduce,
  );
  late final _email = TextEditingController(text: widget.report.reporterEmail);
  late List<AppReportImage> _images = widget.report.images;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _steps.dispose();
    _email.dispose();
    super.dispose();
  }

  void _notifyChanged() => widget.onChanged(
    _editingReport.copyWith(
      type: _type,
      title: _title.text,
      description: _description.text,
      stepsToReproduce: _steps.text,
      reporterEmail: _email.text.trim(),
      images: _images,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final emailRequired = widget.report.trigger.requiresEmail;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppSegmentedControl<AppReportType>(
          expandToFillWidth: true,
          options: [
            for (final type in AppReportType.values)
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
          key: const ValueKey('app-report-edit-title'),
          controller: _title,
          onChanged: (_) => _notifyChanged(),
          decoration: InputDecoration(
            labelText: context.settingsText('כותרת'),
            isDense: true,
          ).filledOnDialog(context),
        ),
        const SizedBox(height: 12),
        RtlTextField(
          key: const ValueKey('app-report-edit-description'),
          controller: _description,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          // גדל עם הטקסט, כמו בטופס הדיווח: הגוף של הדיאלוג גולל.
          minLines: 3,
          maxLines: null,
          onChanged: (_) => _notifyChanged(),
          decoration: InputDecoration(
            labelText: context.settingsText('תיאור'),
            alignLabelWithHint: true,
            isDense: true,
          ).filledOnDialog(context),
        ),
        const SizedBox(height: 12),
        RtlTextField(
          key: const ValueKey('app-report-edit-steps'),
          controller: _steps,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          minLines: 2,
          maxLines: null,
          onChanged: (_) => _notifyChanged(),
          decoration: InputDecoration(
            labelText: context.settingsText('שלבים לשחזור (לא חובה)'),
            alignLabelWithHint: true,
            isDense: true,
          ).filledOnDialog(context),
        ),
        const SizedBox(height: 12),
        RtlTextField(
          key: const ValueKey('app-report-edit-email'),
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          onChanged: (_) => _notifyChanged(),
          decoration: InputDecoration(
            labelText: emailRequired
                ? context.settingsText('דואר אלקטרוני')
                : context.settingsText('דואר אלקטרוני (לא חובה)'),
            isDense: true,
          ).filledOnDialog(context),
        ),
        const SizedBox(height: 12),
        AppReportImagesSection(
          otherAttachmentBytes: _otherAttachmentBytes,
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

/// מייצא את ההיסטוריה המקומית. שדה המייל והצרופות מושמטים תמיד.
@visibleForTesting
String serializeSentAppReportHistory(
  List<AppReport> reports, {
  required bool includeText,
}) => const JsonEncoder.withIndent('  ').convert({
  'format': 'otzaria-sent-reports-v1',
  'includesText': includeText,
  'reports': [
    for (final report in reports)
      {
        'reportId': report.reportId,
        'type': report.type.name,
        'createdAt': report.createdAt.toUtc().toIso8601String(),
        if (report.sentAt != null)
          'sentAt': report.sentAt!.toUtc().toIso8601String(),
        'appVersion': report.appVersion,
        if (report.issueNumber != null) 'issueNumber': report.issueNumber,
        if (report.issueUrl != null) 'issueUrl': report.issueUrl,
        'merged': report.merged,
        'issuePending': report.issuePending,
        if (report.isCarriedByOfflineUpdate) ...{
          'carriedBy': kCarriedByOfflineUpdate,
          if (report.carriedAt != null)
            'carriedAt': report.carriedAt!.toUtc().toIso8601String(),
        },
        if (includeText) ...{
          'title': report.title,
          'description': report.description,
          'stepsToReproduce': report.stepsToReproduce,
        },
      },
  ],
});
