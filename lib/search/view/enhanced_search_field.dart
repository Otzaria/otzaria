import 'package:flutter/material.dart';
import 'package:otzaria/plugins/models/plugin_book_filter.dart';
import 'package:otzaria/plugins/models/plugin_search_field_action.dart';
import 'package:otzaria/plugins/view/plugin_search_field_actions.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/view/layout_fix_suggestion_banner.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';

class EnhancedSearchField extends StatefulWidget {
  final SearchingTab tab;

  /// האם להציג את כפתור החיפוש המובנה בתוך השדה.
  final bool showInlineSearchButton;

  /// מגיש את החיפוש: Enter בשדה, כפתור החיפוש או שליחה מכפתור תוסף.
  final VoidCallback onSubmit;

  /// ווידג'ט נוסף שיוצג בתוך ה-suffixIcon (לפני כפתור המחיקה).
  /// משמש להוספת כפתורים כגון היסטוריה, בלי לגרום לחפיפה עם תוכן הטקסט.
  final Widget? trailingAction;

  /// ההקשר שנשלח לתוסף בלחיצה על כפתורו; ראו [PluginSearchFieldActions].
  final Map<String, dynamic> Function()? pluginInvocationContext;

  /// ראו [PluginSearchFieldActions.place].
  final PluginFilterPlace? pluginPlace;

  /// הריווח סביב השדה.
  final EdgeInsetsGeometry padding;

  const EnhancedSearchField({
    super.key,
    required this.tab,
    required this.onSubmit,
    this.showInlineSearchButton = true,
    this.trailingAction,
    this.pluginInvocationContext,
    this.pluginPlace,
    this.padding = const EdgeInsets.all(8.0),
  });

  @override
  State<EnhancedSearchField> createState() => _EnhancedSearchFieldState();
}

class _EnhancedSearchFieldState extends State<EnhancedSearchField> {
  /// מתחת לרוחב הזה הרמז המלא ("הקלד מילות חיפוש · לצמצום: ...") נחתך בין
  /// האייקונים, ולכן ברמז רק "הקלד מילות חיפוש", ודרך הצמצום עוברת לשורת עזר
  /// מתחת לשדה (q12 Q8, טלפון).
  static const double _kFullHintMinWidth = 520;

  @override
  void initState() {
    super.initState();
    _attachTabListeners(widget.tab);
  }

  void _attachTabListeners(SearchingTab tab) {
    tab.queryController.addListener(_onTextChanged);
  }

  void _detachTabListeners(SearchingTab tab) {
    tab.queryController.removeListener(_onTextChanged);
  }

  @override
  void didUpdateWidget(covariant EnhancedSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.tab, widget.tab)) {
      _detachTabListeners(oldWidget.tab);
      _attachTabListeners(widget.tab);
    }
  }

  @override
  void dispose() {
    _detachTabListeners(widget.tab);
    // בכוונה לא מנקים כאן את אפשרויות הטאב: הטאב שייך לבעליו (דיאלוג
    // החיפוש או טאב תוצאות חי), וה-dispose של השדה רץ לפני זה של הדיאלוג
    // — ניקוי כאן היה מרוקן את האפשרויות רגע לפני שהדיאלוג זוכר אותן
    // לסשן, ובטאב חי היה מוחק אפשרויות של חיפוש פעיל.
    super.dispose();
  }

  void _onTextChanged() {
    // אם שדה החיפוש התרוקן, נקה את האפשרויות הפר-מיליות (המפתחות שלהן
    // נגזרים ממילים שכבר אינן). האפשרויות הגלובליות אינן תלויות בשאילתה
    // ונשארות — הן נזרעות מברירת המחדל/הסשן ומחיקתן כאן הייתה מוחקת את
    // הסימונים בכל התרוקנות של השדה.
    if (widget.tab.queryController.text.trim().isEmpty) {
      widget.tab.searchOptions.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final shortHint = constraints.maxWidth < _kFullHintMinWidth;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Padding(
              padding: widget.padding,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: Tooltip(
                      message: context.settingsText(
                        'הקלד מילות חיפוש ולחץ Enter או על סמל החיפוש כדי לבצע חיפוש.',
                      ),
                      child: OtzariaSearchField(
                        focusNode: widget.tab.searchFieldFocusNode,
                        controller: widget.tab.queryController,
                        selectAllOnFocus: false,
                        onSubmitted: (_) => widget.onSubmit(),
                        hintText: shortHint
                            ? context.settingsText('הקלד מילות חיפוש')
                            : context.settingsText(
                                'הקלד מילות חיפוש · לצמצום: מצה@רשי/פסחים',
                              ),
                        onIconPressed: widget.showInlineSearchButton
                            ? widget.onSubmit
                            : null,
                        iconTooltip: context.settingsText('חיפוש'),
                        extraActions: PluginSearchFieldExtraActions(
                          PluginSearchField.fullText,
                          invocationContext: widget.pluginInvocationContext,
                          place: widget.pluginPlace,
                        ),
                        trailingActions: [
                          ?widget.trailingAction,
                          OtzariaSearchClearButton(
                            controller: widget.tab.queryController,
                            showWhenEmpty: true,
                            onCleared: () {
                              widget.tab.searchOptions.clear();
                              widget.tab.globalSearchOptions.clear();
                              context.read<SearchBloc>()
                                ..add(UpdateSearchQuery(''))
                                ..add(UpdateFacetCounts({}));
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (shortHint)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppTokens.spaceSMD,
                        AppTokens.spaceXS,
                        AppTokens.spaceSMD,
                        0,
                      ),
                      child: Text(
                        context.settingsText('לצמצום: מצה@רשי/פסחים'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  // הצעת תיקון-מקלדת חיה תוך כדי הקלדה (issue #975):
                  // מוצגת רק כשהטקסט נראה כהקלדה עברית במצב אנגלי,
                  // ולחיצה מחליפה את תוכן השדה בלבד — החיפוש לא רץ מעצמו.
                  TypingLayoutFixSuggestion(
                    controller: widget.tab.queryController,
                    fieldFocusNode: widget.tab.searchFieldFocusNode,
                    hint: 'לחיצה תחליף את הטקסט שהוקלד',
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
