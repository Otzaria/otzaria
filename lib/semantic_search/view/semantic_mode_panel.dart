import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/core/messages/semantic_search_messages.dart';
import 'package:otzaria/search/view/search_panel_rows.dart';
import 'package:otzaria/search_feedback/semantic_search_strings.dart';
import 'package:otzaria/semantic_search/models/semantic_availability.dart';
import 'package:otzaria/semantic_search/models/semantic_failure.dart';
import 'package:otzaria/semantic_search/models/semantic_mode_gate.dart';
import 'package:otzaria/semantic_search/view/semantic_progress_text.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/app_dialogs.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/search/models/search_engine_types.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';

/// שדה השאלה של החיפוש החכם. [lines] מעל 1 = שדה גבוה לתיאור ארוך, שגם בו
/// Enter מגיש.
class SemanticQueryField extends StatelessWidget {
  const SemanticQueryField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onSubmit,
    this.trailingAction,
    this.lines = 1,
    this.showsHelp = true,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onSubmit;

  /// פעולה בסוף השדה (היסטוריית החיפושים).
  final Widget? trailingAction;
  final int lines;

  /// כפתור "איך לנסח"; מיותר כשההסבר מוצג ליד השדה.
  final bool showsHelp;

  // הכפתורים מחוץ ל-decoration: שדה רב-שורתי ממזג את הסמנטיקה שלו, ואייקונים
  // בתוכו שוברים את עץ הנגישות.
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: focusNode,
    builder: (context, child) => Material(
      color: AppSurfaces.searchFieldFill(
        Theme.of(context).colorScheme,
        focused: focusNode.hasFocus,
      ),
      borderRadius: AppTokens.borderRadiusAll,
      child: child,
    ),
    child: Row(
      children: [
        IconButton(
          key: const ValueKey('semantic-query-search'),
          tooltip: context.settingsText('חיפוש'),
          onPressed: onSubmit,
          icon: const Icon(OtzariaIcons.search_24_regular),
        ),
        Expanded(
          child: RtlTextField(
            key: const ValueKey('semantic-query-field'),
            controller: controller,
            focusNode: focusNode,
            autofocus: true,
            minLines: lines == 1 ? null : lines,
            maxLines: lines == 1 ? 1 : lines + 2,
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(
                vertical: AppTokens.spaceSMD,
              ),
              hintText: context.settingsText(
                'תארו במילים שלכם את העניין שאתם מחפשים',
              ),
              hintMaxLines: lines,
            ),
            onSubmitted: (_) => onSubmit(),
          ),
        ),
        OtzariaSearchClearButton(
          buttonKey: const ValueKey('semantic-query-clear'),
          controller: controller,
        ),
        if (showsHelp)
          OtzariaSearchAction.icon(
            iconData: FluentIcons.info_24_regular,
            tooltip: context.settingsText('איך לנסח שאלה לחיפוש החכם'),
            onPressed: () => _showQueryHelp(context),
          ),
        ?trailingAction,
      ],
    ),
  );
}

/// מה שמוצג מעל טופס החיפוש החכם או במקומו: בקשת הסכמה, מצב הנתונים וההורדה,
/// ובפיתוח באנר התצוגה המקדימה. [canSearch] אומר אם יש להציג את הטופס.
class SemanticModeNotices extends StatelessWidget {
  const SemanticModeNotices({
    super.key,
    required this.availability,
    required this.onGrantConsent,
    required this.onDeclineConsent,
    required this.onDownload,
    required this.onCancelDownload,
    this.debug = false,
  });

  final SemanticAvailability availability;
  final VoidCallback onGrantConsent;
  final VoidCallback onDeclineConsent;
  final VoidCallback onDownload;
  final VoidCallback onCancelDownload;

  /// מצב פיתוח (kDebugMode), שבו מותרת תצוגה מקדימה בלי מנוע.
  final bool debug;

  static const Set<SemanticAvailabilityPhase> _statusPhases = {
    SemanticAvailabilityPhase.needsDownload,
    SemanticAvailabilityPhase.vectorsNotPublished,
    SemanticAvailabilityPhase.downloading,
    SemanticAvailabilityPhase.installing,
    SemanticAvailabilityPhase.failed,
  };

  static bool canSearch(
    SemanticAvailability availability, {
    required bool debug,
  }) =>
      isSemanticModeVisible(availability, debug: debug) &&
      availability.consentGranted &&
      (availability.isUsable ||
          isSemanticDebugPreview(availability, debug: debug));

  @override
  Widget build(BuildContext context) {
    if (!isSemanticModeVisible(availability, debug: debug)) {
      return const SizedBox.shrink();
    }
    if (!availability.consentGranted) return _buildConsentCard(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_statusPhases.contains(availability.phase)) ...[
          _buildStatusCard(context),
          const SizedBox(height: AppTokens.spaceSMD),
        ],
        if (isSemanticDebugPreview(availability, debug: debug)) ...[
          const SemanticDebugPreviewBanner(),
          const SizedBox(height: AppTokens.spaceSMD),
        ],
      ],
    );
  }

  String _modeName(BuildContext context) =>
      context.settingsText(kSemanticSearchModeName);

  Widget _card(BuildContext context, {required Widget child, Key? key}) {
    return Container(
      key: key,
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppSurfaces.card(context),
        borderRadius: AppTokens.borderRadiusAll,
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: child,
    );
  }

  Widget _buildConsentCard(BuildContext context) {
    final theme = Theme.of(context);
    return _card(
      context,
      key: const ValueKey('semantic-consent-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                FluentIcons.shield_checkmark_24_regular,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.settingsText(kSemanticSearchModeLabel),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            context.settingsText(
              kSemanticSearchConsentTemplate,
            ),
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ActionButton.recommended(
                key: const ValueKey('semantic-consent-grant'),
                text: context.settingsText('אני מסכים'),
                onPressed: onGrantConsent,
              ),
              ActionButton.neutral(
                key: const ValueKey('semantic-consent-decline'),
                text: context.settingsText('לא עכשיו'),
                onPressed: onDeclineConsent,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatusCard(BuildContext context) {
    final theme = Theme.of(context);
    final progress = availability.progress;
    final fraction = progress?.fraction;
    final name = {'name': _modeName(context)};
    final staged = availability.stagedDataFound;
    final String text = switch (availability.phase) {
      SemanticAvailabilityPhase.needsDownload when staged =>
        context.settingsText(
          SemanticSearchMessages.stagedDataFound,
          args: name,
        ),
      SemanticAvailabilityPhase.needsDownload
          when availability.previousFormatDataFound =>
        context.settingsText(
          SemanticSearchMessages.previousFormatData,
          args: name,
        ),
      SemanticAvailabilityPhase.needsDownload => context.settingsText(
        'כדי להשתמש ב{name} יש להוריד תחילה את הנתונים שלו (כ-3GB).',
        args: name,
      ),
      SemanticAvailabilityPhase.vectorsNotPublished => context.settingsText(
        'נתוני החיפוש לגרסת הספרייה {version} עוד לא פורסמו. הם יורדו כשיתפרסמו.',
        args: {'version': '${availability.unpublishedLibraryVersion ?? ''}'},
      ),
      SemanticAvailabilityPhase.downloading ||
      SemanticAvailabilityPhase.installing when progress != null =>
        semanticProgressText(context, progress),
      SemanticAvailabilityPhase.downloading => context.settingsText(
        'מוריד את הנתונים',
      ),
      SemanticAvailabilityPhase.installing => context.settingsText(
        'מתקין את הנתונים',
      ),
      _ => context.settingsText(
        SemanticSearchMessages.failure(
          availability.failure?.kind ?? SemanticFailureKind.internal,
        ),
        args: name,
      ),
    };
    final isFailure = availability.phase == SemanticAvailabilityPhase.failed;
    final downloadAgain =
        isFailure &&
        SemanticSearchMessages.asksToDownloadAgain(
          availability.failure?.kind ?? SemanticFailureKind.internal,
        );
    final Widget? action = switch (availability.phase) {
      SemanticAvailabilityPhase.needsDownload => ActionButton.recommended(
        key: const ValueKey('semantic-status-download'),
        text: context.settingsText(
          staged ? SemanticSearchMessages.install : 'הורד',
        ),
        icon: FluentIcons.arrow_download_24_regular,
        onPressed: onDownload,
      ),
      SemanticAvailabilityPhase.vectorsNotPublished => ActionButton.neutral(
        key: const ValueKey('semantic-status-recheck'),
        text: context.settingsText('בדוק שוב'),
        icon: FluentIcons.arrow_clockwise_24_regular,
        onPressed: onDownload,
      ),
      SemanticAvailabilityPhase.downloading => ActionButton.neutral(
        key: const ValueKey('semantic-status-cancel'),
        text: context.settingsText('ביטול'),
        onPressed: onCancelDownload,
      ),
      SemanticAvailabilityPhase.failed when downloadAgain =>
        ActionButton.recommended(
          key: const ValueKey('semantic-status-redownload'),
          text: context.settingsText(SemanticSearchMessages.downloadAgain),
          icon: FluentIcons.arrow_download_24_regular,
          onPressed: onDownload,
        ),
      SemanticAvailabilityPhase.failed => ActionButton.recommended(
        key: const ValueKey('semantic-status-retry'),
        text: context.settingsText('נסה שוב'),
        icon: FluentIcons.arrow_clockwise_24_regular,
        onPressed: onDownload,
      ),
      _ => null,
    };
    final showsProgress =
        availability.phase == SemanticAvailabilityPhase.downloading ||
        availability.phase == SemanticAvailabilityPhase.installing;
    return _card(
      context,
      key: const ValueKey('semantic-status-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                isFailure
                    ? FluentIcons.warning_24_regular
                    : FluentIcons.arrow_download_24_regular,
                color: isFailure
                    ? theme.colorScheme.error
                    : theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: isFailure ? theme.colorScheme.error : null,
                  ),
                ),
              ),
              if (action != null) ...[const SizedBox(width: 8), action],
            ],
          ),
          if (showsProgress) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: availability.phase == SemanticAvailabilityPhase.installing
                  ? null
                  : fraction,
            ),
          ],
        ],
      ),
    );
  }
}

String _orderLabel(BuildContext context, ResultsOrder order) =>
    context.settingsText(switch (order) {
      ResultsOrder.relevance => 'לפי רלוונטיות',
      ResultsOrder.catalogue => 'לפי סדר קטלוגי',
      ResultsOrder.generation => 'לפי סדר הדורות',
    });

/// טופס החיפוש החכם בתוך ספר: השאלה והאפשרויות בשורות נעטפות.
class SemanticInBookForm extends StatelessWidget {
  const SemanticInBookForm({
    super.key,
    required this.queryField,
    required this.includeLexical,
    required this.onIncludeLexicalChanged,
    required this.groupIdenticalText,
    required this.onGroupIdenticalTextChanged,
    required this.order,
    required this.onOrderChanged,
  });

  final Widget queryField;
  final bool includeLexical;
  final ValueChanged<bool> onIncludeLexicalChanged;
  final bool groupIdenticalText;
  final ValueChanged<bool> onGroupIdenticalTextChanged;
  final ResultsOrder order;
  final ValueChanged<ResultsOrder> onOrderChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('semantic-search-form'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        queryField,
        const SizedBox(height: 8),
        Align(
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Tooltip(
                message: context.settingsText(_includeLexicalTooltip),
                child: FilterChip(
                  key: const ValueKey('semantic-include-lexical'),
                  label: Text(context.settingsText('שלב גם התאמה מילולית')),
                  visualDensity: VisualDensity.compact,
                  selected: includeLexical,
                  onSelected: onIncludeLexicalChanged,
                ),
              ),
              FilterChip(
                key: const ValueKey('semantic-group-identical'),
                label: Text(context.settingsText('איחוד טקסטים זהים')),
                visualDensity: VisualDensity.compact,
                selected: groupIdenticalText,
                onSelected: onGroupIdenticalTextChanged,
              ),
              AppDropdownField<ResultsOrder>(
                key: const ValueKey('semantic-order'),
                value: order,
                isExpanded: false,
                semanticLabel: context.settingsText('סדר התוצאות'),
                entries: [
                  for (final value in ResultsOrder.values)
                    AppMenuEntry(
                      value: value,
                      label: _orderLabel(context, value),
                    ),
                ],
                onSelected: (value) {
                  if (value != null) onOrderChanged(value);
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

const String _includeLexicalTooltip =
    'כבוי: רק קטעים שנמצאו לפי המשמעות. פעיל: גם קטעים שמכילים את מילות החיפוש או צורות שלהן.';

/// האפשרויות של החיפוש החכם כמקטעים בחלונית החיפוש.
class SemanticPanelOptions extends StatelessWidget {
  const SemanticPanelOptions({
    super.key,
    required this.includeLexical,
    required this.onIncludeLexicalChanged,
    required this.groupIdenticalText,
    required this.onGroupIdenticalTextChanged,
    required this.order,
    required this.onOrderChanged,
    required this.suggestsNarrowing,
  });

  final bool includeLexical;
  final ValueChanged<bool> onIncludeLexicalChanged;
  final bool groupIdenticalText;
  final ValueChanged<bool> onGroupIdenticalTextChanged;
  final ResultsOrder order;
  final ValueChanged<ResultsOrder> onOrderChanged;

  /// ההיקף הוא כל הספרייה, ולכן מומלץ לצמצם אותו.
  final bool suggestsNarrowing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hintStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Column(
      key: const ValueKey('semantic-search-form'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SearchPanelSection(
          title: context.settingsText('איך לחפש'),
          children: [
            Tooltip(
              message: context.settingsText(_includeLexicalTooltip),
              child: SearchSwitchRow(
                key: const ValueKey('semantic-include-lexical'),
                title: context.settingsText('שילוב התאמה מילולית'),
                subtitle: context.settingsText(
                  'גם קטעים שמכילים את המילים עצמן',
                ),
                value: includeLexical,
                onChanged: onIncludeLexicalChanged,
              ),
            ),
            SearchSwitchRow(
              key: const ValueKey('semantic-group-identical'),
              title: context.settingsText('איחוד טקסטים זהים'),
              value: groupIdenticalText,
              onChanged: onGroupIdenticalTextChanged,
            ),
            SearchChoiceRow<ResultsOrder>(
              key: const ValueKey('semantic-order'),
              title: context.settingsText('סדר התוצאות'),
              value: order,
              choices: [
                for (final value in ResultsOrder.values)
                  SearchChoice(value, _orderLabel(context, value)),
              ],
              onSelected: onOrderChanged,
            ),
          ],
        ),
        SearchPanelSection(
          title: context.settingsText('איך לנסח'),
          children: [
            SizedBox(
              width: double.infinity,
              child: Padding(
                padding: AppTokens.cardPadding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.settingsText(
                        'תארו את העניין במילים שלכם, וציינו את ההקשר: מי, מתי, באיזה מצב. לדוגמה: "אדם ששכח לברך ברכת המזון ונזכר רק אחרי שיצא מהבית".',
                      ),
                      style: hintStyle,
                    ),
                    if (suggestsNarrowing) ...[
                      const SizedBox(height: AppTokens.spaceSM),
                      SemanticNarrowScopeHint(style: hintStyle),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// הסבר על ניסוח שאלה טובה (#3170): המלצה בלבד, שאילתה קצרה עדיין מותרת.
void _showQueryHelp(BuildContext context) {
  showSingleActionDialog(
    context: context,
    icon: AppDialogIcons.info,
    title: context.settingsText('איך לנסח שאלה לחיפוש החכם'),
    content: context.settingsText(
      'החיפוש החכם מחפש לפי המשמעות, ולא לפי המילים המדויקות.\n\n'
      '• תארו את העניין במילים שלכם, ולא כפי שאתם משערים שהוא כתוב בספרים.\n'
      '• ציינו את ההקשר והנסיבות: מי, מתי, באיזה מצב.\n'
      '• הוסיפו פרטים רלוונטיים כדי להסביר את השאלה. גם שאילתה קצרה מותרת.\n\n'
      'דוגמה: "אדם ששכח לברך ברכת המזון ונזכר רק אחרי שיצא מהבית שבו אכל, '
      'האם עליו לחזור למקום שאכל בו או שאפשר לברך במקום שהוא נמצא בו?"',
    ),
  );
}

/// המלצה לצמצם את ההיקף, כשהחיפוש רץ על כל הספרייה.
class SemanticNarrowScopeHint extends StatelessWidget {
  const SemanticNarrowScopeHint({super.key, this.style});

  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Text(
      context.settingsText(
        'החיפוש מדויק יותר כשמצמצמים אותו לספרים או לקטגוריות מסוימות.',
      ),
      key: const ValueKey('semantic-narrow-scope-hint'),
      style: style,
    );
  }
}

/// באנר התצוגה המקדימה בפיתוח.
class SemanticDebugPreviewBanner extends StatelessWidget {
  const SemanticDebugPreviewBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('semantic-debug-banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.tertiaryContainer,
        borderRadius: AppTokens.borderRadiusAll,
      ),
      child: Row(
        children: [
          Icon(
            FluentIcons.beaker_24_regular,
            size: AppTokens.iconSM,
            color: colorScheme.onTertiaryContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.settingsText(kSemanticDebugPreviewBanner),
              style: TextStyle(color: colorScheme.onTertiaryContainer),
            ),
          ),
        ],
      ),
    );
  }
}
