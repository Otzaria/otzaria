import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/core/info/app_info_service.dart';
import 'package:otzaria/core/info/view/info_section_fields.dart';
import 'package:otzaria/core/info/view/info_section_view.dart';
import 'package:otzaria/core/messages/messages_exports.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/theme/layout_tokens.dart';
import 'package:otzaria/tools/calendar/helpers/calendar_date_helpers.dart';
import 'package:otzaria/widgets/widgets_exports.dart';
import 'package:otzaria/widgets/misc/app_selection_area.dart';

export 'package:otzaria/core/info/view/info_section_view.dart'
    show InfoTopicIcon;

/// מציג את דוח [AppInfoReport] בפופאפ קטן ומעוצב.
Future<void> showAppInfoDialog(
  BuildContext context,
  AppInfoReport report,
) => showSingleActionDialog(
  context: context,
  title: report.topic.title,
  icon: report.topic.icon,
  size: AppDialogSize.medium,
  confirmText: 'סגור',
  customContent: AppInfoDialogContent(report: report),
);

/// תוכן פופאפ המידע: מקטע לכל נושא, ומתחתיו ה-JSON הגולמי להעתקה.
class AppInfoDialogContent extends StatefulWidget {
  const AppInfoDialogContent({super.key, required this.report});

  final AppInfoReport report;

  @override
  State<AppInfoDialogContent> createState() => _AppInfoDialogContentState();
}

class _AppInfoDialogContentState extends State<AppInfoDialogContent> {
  bool _showRawJson = false;

  String get _prettyJson =>
      const JsonEncoder.withIndent('  ').convert(widget.report.toJson());

  Future<void> _copyJson() async {
    try {
      await Clipboard.setData(ClipboardData(text: _prettyJson));
      UiSnack.show(CommonMessages.textCopied);
    } catch (_) {
      UiSnack.showError(CommonMessages.clipboardCopyError);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sections = widget.report.sections;
    // AlertDialog משאיר לתוכן 80px פחות מרוחב המסך (insetPadding); רוחב קבוע
    // גדול מזה גורם ל-overflow אופקי במסך צר.
    final width = math.min(
      460.0,
      MediaQuery.of(context).size.width - 96,
    );

    return SizedBox(
      width: width,
      child: SingleChildScrollView(
        child: AppSelectionArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(cs),
              const SizedBox(height: AppTokens.spaceMD),
              for (final topic in widget.report.topic.sections)
                if (sections[topic.slug] case final data?) ...[
                  InfoSectionView(topic: topic, data: data),
                  const SizedBox(height: AppTokens.spaceMD),
                ],
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: ActionButton.ghost(
                  text: _showRawJson ? 'הסתר JSON' : 'הצג JSON',
                  onPressed: () => setState(() => _showRawJson = !_showRawJson),
                ),
              ),
              if (_showRawJson)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppSurfaces.panelSection(context),
                    borderRadius: AppTokens.borderRadiusAll,
                  ),
                  child: Text(
                    _prettyJson,
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      fontFamily: AppTextStyles.monospaceFamily,
                      fontSize: AppTokens.fontSM,
                      height: 1.4,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ColorScheme cs) {
    // ברוחב טלפון התאריך והכפתור לא נכנסים בשורה אחת: הכפתור יורד מתחת.
    final narrow = WindowClass.of(context).isCompact;
    final copyButton = ActionButton.ghost(
      onPressed: _copyJson,
      icon: FluentIcons.copy_24_regular,
      text: 'העתק JSON',
    );
    final date = Row(
      children: [
        Icon(
          FluentIcons.clock_24_regular,
          size: AppTokens.iconSM,
          color: cs.onSurfaceVariant,
        ),
        const SizedBox(width: AppTokens.spaceSM),
        Expanded(
          child: Text(
            '${getHebrewDateFormattedAsString(widget.report.generatedAt)}'
            // LRI/PDI: בלעדיהם השעה מתהפכת לפני התאריך בתוך משפט ימני.
            ' · \u2066${InfoValueFormat.dateTime(widget.report.generatedAt)}\u2069',
            style: TextStyle(
              fontSize: AppTokens.fontMD,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
    if (narrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          date,
          Align(alignment: AlignmentDirectional.centerStart, child: copyButton),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: date),
        copyButton,
      ],
    );
  }
}
