import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_spinbox/flutter_spinbox.dart';
import 'package:otzaria/search/bloc/search_bloc.dart';
import 'package:otzaria/search/bloc/search_event.dart';
import 'package:otzaria/search/bloc/search_state.dart';
import 'package:otzaria/search/models/external_search_status.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/search/models/search_configuration.dart';
import 'package:otzaria/search/models/search_snippet_density.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';
import 'package:otzaria/utils/text/numeral_formats.dart';
import 'package:otzaria_search_engine/otzaria_search_engine.dart';

class FuzzyDistance extends StatefulWidget {
  const FuzzyDistance({
    super.key,
    required this.tab,
    this.inputFocusNotifier,
    this.triggerSearch = true,
  });

  final SearchingTab tab;
  final ValueNotifier<bool>? inputFocusNotifier;
  final bool triggerSearch;

  @override
  State<FuzzyDistance> createState() => _FuzzyDistanceState();
}

class _FuzzyDistanceState extends State<FuzzyDistance> {
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    // מאזין לשינויים במרווחים המותאמים אישית
    widget.tab.spacingValuesChanged.addListener(_onSpacingChanged);
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    widget.tab.spacingValuesChanged.removeListener(_onSpacingChanged);
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    super.dispose();
  }

  void _onSpacingChanged() {
    setState(() {
      // עדכון התצוגה כשמשתמש משנה מרווחים
    });
  }

  void _onFocusChanged() {
    widget.inputFocusNotifier?.value = _focusNode.hasFocus;
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SearchBloc, SearchState>(
      builder: (context, state) {
        // טווח קרבה "פסקה"/"כותרת" מייתר את מגבלת המרווח — השדה מושבת
        // ומציג את שם הטווח במקומה. גם התאמה חלקית (לא "כל המילים")
        // מוותרת על סדר ומרחק ולכן מייתרת אותו.
        final scope = state.proximityScope;
        final wordMatchMode = state.wordMatchMode;
        final modeOverridesDistance =
            state.isAdvancedSearchEnabled && wordMatchMode != WordMatchMode.all;
        final scopeOverridesDistance =
            state.isAdvancedSearchEnabled && scope != SearchScope.wordDistance;
        // בדיקה אם יש מרווחים מותאמים אישית
        final hasCustomSpacing =
            state.isAdvancedSearchEnabled &&
            widget.tab.spacingValues.isNotEmpty &&
            !scopeOverridesDistance &&
            !modeOverridesDistance;
        final isEnabled =
            !hasCustomSpacing &&
            !scopeOverridesDistance &&
            !modeOverridesDistance;

        // במקורב המספר הוא מרחק עריכה בין המילה שהוקלדה לתוצאה,
        // לא מרווח בין מילים — התווית וההסבר משקפים זאת.
        final isFuzzy = state.configuration.searchMode == SearchMode.fuzzy;
        final String label;
        if (modeOverridesDistance) {
          label = context.settingsText(wordMatchMode.label);
        } else if (scopeOverridesDistance) {
          label = context.settingsText(scope.label);
        } else if (hasCustomSpacing) {
          label = context.settingsText('מרווח בין מילים (מושבת)');
        } else if (isFuzzy) {
          label = context.settingsText('מרחק חיפוש');
        } else {
          label = context.settingsText('מרווח בין מילים');
        }

        final spinBox = Tooltip(
          message: modeOverridesDistance
              ? context.settingsText(wordMatchMode.tooltip)
              : scopeOverridesDistance
              ? context.settingsText(scope.tooltip)
              : isFuzzy
              ? context.settingsText(
                  'קובע עד כמה מותר לתוצאה להיות שונה מהמילים שהוקלדו.',
                )
              : context.settingsText(
                  'קובע כמה מילים יכולות להופיע בין מילות החיפוש. כאשר מוגדרים מרווחים ידניים בין מילים, השדה הזה מושבת.',
                ),
          child: Focus(
            focusNode: _focusNode,
            child: SpinBox(
              enabled: isEnabled,
              decoration: InputDecoration(
                labelText: label,
                labelStyle: TextStyle(
                  color:
                      hasCustomSpacing ||
                          scopeOverridesDistance ||
                          modeOverridesDistance
                      ? Theme.of(context).colorScheme.onSurfaceVariant
                      : null,
                ),
                border: OutlineInputBorder(
                  borderRadius: AppTokens.borderRadiusAll,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16.0,
                  vertical: 16.0,
                ),
              ),
              min: 0,
              // תוספים יכולים לקבוע ערכים מעל טווח הבורר הרגיל.
              max: isFuzzy
                  ? kMaxFuzzyDistance.toDouble()
                  : max(30, state.distance).toDouble(),
              value: state.distance.toDouble(),
              onChanged: isEnabled
                  ? (value) => context.read<SearchBloc>().add(
                      widget.triggerSearch
                          ? UpdateDistance(value.toInt())
                          : UpdateDistanceWithoutSearch(value.toInt()),
                    )
                  : null,
            ),
          ),
        );

        // במצב "לפחות X מילים" שדה המרווח (חסר המשמעות) מוחלף בשדה מספר
        // המילים הנדרש.
        final countBox = Tooltip(
          message: 'מספר מילות החיפוש המזערי שחייב להופיע בכל תוצאה.',
          child: Focus(
            focusNode: _focusNode,
            child: SpinBox(
              decoration: InputDecoration(
                labelText: 'מספר מילים',
                border: OutlineInputBorder(
                  borderRadius: AppTokens.borderRadiusAll,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16.0,
                  vertical: 16.0,
                ),
              ),
              min: 1,
              max: max(30, state.wordMatchCount).toDouble(),
              value: state.wordMatchCount.toDouble(),
              onChanged: (value) => context.read<SearchBloc>().add(
                widget.triggerSearch
                    ? UpdateWordMatchMode(wordMatchMode, count: value.toInt())
                    : UpdateWordMatchModeWithoutSearch(
                        wordMatchMode,
                        count: value.toInt(),
                      ),
              ),
            ),
          ),
        );

        // בורר הטווח רלוונטי רק לחיפוש המתקדם: במדויק אין קרבה כלל,
        // ובמקורב המרווח משמש כמרחק עריכה.
        if (!state.isAdvancedSearchEnabled) {
          return SizedBox(width: 140, child: spinBox);
        }

        // Wrap: בחלון צר "סדר המילים" יורד לשורה הבאה במקום לגלוש.
        return Wrap(
          spacing: 4,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _ScopeAndMatchMenu(
              scope: scope,
              mode: wordMatchMode,
              onSelected: (selectedScope, selectedMode) {
                final bloc = context.read<SearchBloc>();
                final config = bloc.state.configuration;
                if (selectedScope == config.proximityScope &&
                    selectedMode == config.wordMatchMode) {
                  return;
                }
                // מעדכנים את שני הערכים בשקט ומריצים חיפוש אחד בסוף, כדי
                // שלא ירוצו שני חיפושים גם כשרק אחד מהם השתנה.
                bloc.add(UpdateProximityScopeWithoutSearch(selectedScope));
                bloc.add(UpdateWordMatchModeWithoutSearch(selectedMode));
                if (widget.triggerSearch) {
                  bloc.add(const RerunSearch());
                }
              },
            ),
            SizedBox(
              width: 150,
              child: wordMatchMode == WordMatchMode.atLeast
                  ? countBox
                  : spinBox,
            ),
            WordOrderCheckbox(
              tab: widget.tab,
              triggerSearch: widget.triggerSearch,
            ),
          ],
        );
      },
    );
  }
}

/// "שמור על סדר המילים המקורי": מסומן — המילים לפי הסדר (ברירת המחדל);
/// מבוטל — בכל סדר בתוך מגבלת המרווח. מושבת כשהסדר אינו חל.
class WordOrderCheckbox extends StatelessWidget {
  const WordOrderCheckbox({
    super.key,
    required this.tab,
    this.triggerSearch = true,
  });

  final SearchingTab tab;
  final bool triggerSearch;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: tab.spacingValuesChanged,
      builder: (context, _, _) => BlocBuilder<SearchBloc, SearchState>(
        builder: (context, state) => _build(context, state),
      ),
    );
  }

  Widget _build(BuildContext context, SearchState state) {
    final advanced = state.isAdvancedSearchEnabled;
    final String? disabledReason;
    if (advanced && state.wordMatchMode != WordMatchMode.all) {
      disabledReason = context.settingsText(
        'סדר המילים חל רק כשכל המילים נדרשות.',
      );
    } else if (advanced && state.proximityScope != SearchScope.wordDistance) {
      disabledReason = context.settingsText(
        'סדר המילים חל רק בטווח "מרווח בין מילים".',
      );
    } else if (advanced &&
        SearchQueryBuilder.hasCustomSpacing(tab.spacingValues)) {
      disabledReason = context.settingsText(
        'סדר המילים אינו חל כשמוגדרים מרווחים ידניים.',
      );
    } else {
      disabledReason = null;
    }
    final enabled = disabledReason == null;
    // כשהסדר אינו חל מוצג "שמור", כדי שתיבה ריקה לא תרמוז ש"בכל סדר" פעיל.
    final keepOrder = !enabled || !state.anyOrder;
    void onChanged(bool keep) => context.read<SearchBloc>().add(
      triggerSearch
          ? UpdateWordOrder(!keep)
          : UpdateWordOrderWithoutSearch(!keep),
    );
    final colorScheme = Theme.of(context).colorScheme;
    return Tooltip(
      message:
          disabledReason ??
          context.settingsText(
            'כשמבוטל, מילות החיפוש נמצאות בכל סדר בתוך מגבלת המרווח.',
          ),
      child: InkWell(
        key: const ValueKey('search-word-order-checkbox'),
        onTap: enabled ? () => onChanged(!keepOrder) : null,
        borderRadius: AppTokens.borderRadiusAll,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(end: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Checkbox(
                value: keepOrder,
                onChanged: enabled ? (value) => onChanged(value ?? true) : null,
                visualDensity: VisualDensity.compact,
              ),
              Flexible(
                child: Text(
                  context.settingsText('שמור על סדר המילים המקורי'),
                  style: TextStyle(
                    color: enabled ? null : colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// תפריט מרוכז לטווח הקרבה ולמצב התאמת המילים: התפריט הראשי הוא טווח
/// הקרבה, ותחת כל טווח תת-תפריט לבחירת מצב ההתאמה.
class _ScopeAndMatchMenu extends StatelessWidget {
  const _ScopeAndMatchMenu({
    required this.scope,
    required this.mode,
    required this.onSelected,
  });

  final SearchScope scope;
  final WordMatchMode mode;
  final void Function(SearchScope scope, WordMatchMode mode) onSelected;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDefault =
        scope == SearchScope.wordDistance && mode == WordMatchMode.all;
    final current = (scope, mode);
    return Tooltip(
      message: context.settingsText(
        'טווח קרבה: {scope} · התאמת מילים: {mode}',
        args: {
          'scope': context.settingsText(scope.label),
          'mode': context.settingsText(mode.label),
        },
      ),
      child: AppDropdownField<(SearchScope, WordMatchMode)>(
        value: current,
        isExpanded: false,
        menuMinWidth: 230,
        // הבחירה מטופלת ע"י תת-התפריטים; פריט ראשי אינו מחזיר ערך.
        onSelected: (_) {},
        entries: [
          for (final scopeOption in SearchScope.values)
            AppMenuEntry(
              value: (scopeOption, mode),
              label: context.settingsText(scopeOption.label),
            ),
        ],
        selectedBuilder: (context, value) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              OtzariaIcons.apps_list_24_regular,
              size: 20,
              color: isDefault ? colorScheme.onSurface : colorScheme.primary,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '${context.settingsText(scope.label)} · '
                '${context.settingsText(mode.label)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        menuItemsBuilder: (context, metrics) => [
          for (final scopeOption in SearchScope.values)
            buildAppSubmenuPopupMenuItem<(SearchScope, WordMatchMode)>(
              context: context,
              metrics: metrics,
              label: context.settingsText(scopeOption.label),
              menuChildren: [
                for (final modeOption in WordMatchMode.values)
                  buildAppPopupMenuItem<(SearchScope, WordMatchMode)>(
                    context,
                    AppMenuEntry(
                      value: (scopeOption, modeOption),
                      label: context.settingsText(modeOption.label),
                      labelWidget: Tooltip(
                        message: context.settingsText(modeOption.tooltip),
                        child: Text(context.settingsText(modeOption.label)),
                      ),
                    ),
                    metrics,
                    current,
                  ),
              ],
              onSelected: (selected) => onSelected(selected.$1, selected.$2),
            ),
        ],
      ),
    );
  }
}

/// שאילתה ארוכה (למשל ספר שלם שהודבק) מוצגת בשורה אחת ברוחב לא מוגבל;
/// מעבר לזה עיצוב השורה והציור שלה תוקעים את ה-UI לשניות.
const int _maxDisplayedQueryWords = 60;

class SearchTermsDisplay extends StatefulWidget {
  const SearchTermsDisplay({super.key, required this.tab, this.query});

  final SearchingTab tab;

  /// השאילתה להצגה; בלי ערך — השאילתה שהורצה ב-SearchBloc.
  final String? query;

  @override
  State<SearchTermsDisplay> createState() => _SearchTermsDisplayState();
}

class _SearchTermsDisplayState extends State<SearchTermsDisplay> {
  late ScrollController _scrollController;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    _attachTabListeners(widget.tab);
  }

  void _attachTabListeners(SearchingTab tab) {
    tab.queryController.addListener(_onTextChanged);
    tab.searchOptionsChanged.addListener(_onSearchOptionsChanged);
    tab.alternativeWordsChanged.addListener(_onAlternativeWordsChanged);
  }

  void _detachTabListeners(SearchingTab tab) {
    tab.queryController.removeListener(_onTextChanged);
    tab.searchOptionsChanged.removeListener(_onSearchOptionsChanged);
    tab.alternativeWordsChanged.removeListener(_onAlternativeWordsChanged);
  }

  @override
  void didUpdateWidget(covariant SearchTermsDisplay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.tab, widget.tab)) {
      _detachTabListeners(oldWidget.tab);
      _attachTabListeners(widget.tab);
    }
  }

  void _onSearchOptionsChanged() {
    // עדכון התצוגה כשמשתמש משנה אפשרויות
    setState(() {
      // זה יגרום לעדכון של התצוגה
    });
  }

  void _onAlternativeWordsChanged() {
    // עדכון התצוגה כשמשתמש משנה מילים חילופיות
    setState(() {
      // זה יגרום לעדכון של התצוגה
    });
  }

  double _calculateFormattedTextWidth(String text, BuildContext context) {
    if (text.trim().isEmpty) return 0.0;

    // יצירת TextSpan עם הטקסט המעוצב
    final spans = _buildFormattedTextSpans(text, context);

    // שימוש ב-TextPainter למדידת הרוחב האמיתי
    final textPainter = TextPainter(
      text: TextSpan(children: spans),
      maxLines: 1,
      textDirection: TextDirection.rtl,
      textScaler: MediaQuery.textScalerOf(context),
    );

    textPainter.layout(maxWidth: double.infinity);
    return textPainter.size.width;
  }

  String _convertToSubscript(String number) =>
      number.split('').map((char) => subscriptDigits[char] ?? char).join();

  List<TextSpan> _buildFormattedTextSpans(String text, BuildContext context) {
    if (text.trim().isEmpty) return [const TextSpan(text: '')];

    // פיצול דרך המנוע — המפתחות "{word}_{index}" חייבים להתאים לאלו
    // שבונה advanced_search_controls מ-splitQueryWords (רמב"ם מילה אחת,
    // בית-דין שתיים), אחרת האפשרויות יוצגו ליד המילה הלא-נכונה.
    final words = SearchQueryBuilder.splitQueryWords(text);
    final List<TextSpan> spans = [];
    final activeParameters = SearchQueryBuilder.normalizeParametersForMode(
      widget.tab.searchBloc.state.configuration.searchMode,
      customSpacing: widget.tab.spacingValues,
      alternativeWords: widget.tab.alternativeWords,
      searchOptions: widget.tab.effectiveSearchOptions(query: text),
    );

    // מיפוי אפשרויות לקיצורים
    const Map<String, String> optionAbbreviations = {
      'קידומות': 'ק',
      'סיומות': 'ס',
      'קידומות דקדוקיות': 'קד',
      'סיומות דקדוקיות': 'סד',
      'כתיב מלא/חסר': 'מח',
      'חלק ממילה': 'ש',
      'קידומות ארמיות': 'קא',
      'סיומות ארמיות': 'סא',
      'התעלם מגרשיים': 'גר',
      'תרגום ארמי': 'תא',
      'ראשי תיבות': 'רת',
    };

    // אפשרויות שמופיעות אחרי המילה (סיומות)
    const Set<String> suffixOptions = {
      'סיומות',
      'סיומות דקדוקיות',
      'סיומות ארמיות',
    };

    final shownWords = words.length < _maxDisplayedQueryWords
        ? words.length
        : _maxDisplayedQueryWords;
    for (int i = 0; i < shownWords; i++) {
      final word = words[i];
      final wordKey = '${word}_$i';

      // בדיקה אם יש אפשרויות למילה הזו
      final wordOptions = activeParameters.searchOptions[wordKey];
      final selectedOptions =
          wordOptions?.entries
              .where((entry) => entry.value)
              .map((entry) => entry.key)
              .toList() ??
          [];

      // בדיקה אם יש מילים חילופיות למילה הזו
      final alternativeWords = activeParameters.alternativeWords[i] ?? [];

      // הפרדה בין קידומות לסיומות
      final prefixes = selectedOptions
          .where((opt) => !suffixOptions.contains(opt))
          .map((opt) => optionAbbreviations[opt] ?? opt)
          .toList();

      final suffixes = selectedOptions
          .where((opt) => suffixOptions.contains(opt))
          .map((opt) => optionAbbreviations[opt] ?? opt)
          .toList();

      // הוספת קידומות לפני המילה
      if (prefixes.isNotEmpty) {
        spans.add(
          TextSpan(
            text: '(${prefixes.join(',')})',
            style: TextStyle(
              fontSize: 10, // גופן קטן יותר לקיצורים
              fontWeight: FontWeight.normal,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        );
        spans.add(const TextSpan(text: ' '));
      }

      // הוספת המילה המודגשת
      spans.add(
        TextSpan(
          text: word,
          style: TextStyle(
            fontSize: 16, // גופן גדול יותר למילים
            fontWeight: FontWeight.bold,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      );

      // הוספת מילים חילופיות אם יש
      if (alternativeWords.isNotEmpty) {
        for (final altWord in alternativeWords) {
          // הוספת "או" בצבע הסיומות
          spans.add(const TextSpan(text: ' '));
          spans.add(
            TextSpan(
              text: 'או',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.normal,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          );
          spans.add(const TextSpan(text: ' '));

          // הוספת המילה החילופית המודגשת
          spans.add(
            TextSpan(
              text: altWord,
              style: TextStyle(
                fontSize: 16, // גופן גדול יותר למילים
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
          );
        }
      }

      // הוספת סיומות אחרי המילה (והמילים החילופיות)
      if (suffixes.isNotEmpty) {
        spans.add(const TextSpan(text: ' '));
        spans.add(
          TextSpan(
            text: '(${suffixes.join(',')})',
            style: TextStyle(
              fontSize: 10, // גופן קטן יותר לקיצורים
              fontWeight: FontWeight.normal,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        );
      }

      // הוספת + בין המילים (לא אחרי המילה האחרונה)
      if (i < shownWords - 1) {
        // בדיקה אם יש מרווח מוגדר בין המילים
        final spacingKey = '$i-${i + 1}';
        final spacingValue = activeParameters.customSpacing[spacingKey];

        if (spacingValue != null && spacingValue.isNotEmpty) {
          // הצגת + עם המרווח מתחת
          spans.add(const TextSpan(text: ' '));

          // הוספת + עם המספר כתת-כתב
          spans.add(
            TextSpan(
              text: '+',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
          );
          // הוספת המספר כתת-כתב עם Unicode subscript characters
          final subscriptValue = _convertToSubscript(spacingValue);
          spans.add(
            TextSpan(
              text: subscriptValue,
              style: TextStyle(
                fontSize: 14, // גופן מעט יותר גדול למספר המרווח
                fontWeight: FontWeight.normal,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          );

          spans.add(const TextSpan(text: ' '));
        } else {
          // + רגיל ללא מרווח
          spans.add(
            TextSpan(
              text: ' + ',
              style: TextStyle(
                fontSize: 16, // גופן גדול יותר ל-+
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
          );
        }
      }
    }
    if (shownWords < words.length) {
      spans.add(
        TextSpan(
          text: ' …',
          style: Theme.of(context).textTheme.bodyLarge?.copyWith(
            fontWeight: FontWeight.bold,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      );
    }

    return spans;
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _detachTabListeners(widget.tab);
    super.dispose();
  }

  void _onTextChanged() {
    setState(() {
      // עדכון התצוגה כשהטקסט משתנה
    });
  }

  Widget _buildFormattedText(String text, BuildContext context) {
    if (text.trim().isEmpty) return const SizedBox.shrink();

    final spans = _buildFormattedTextSpans(text, context);
    return RichText(
      textScaler: MediaQuery.textScalerOf(context),
      text: TextSpan(children: spans),
      textAlign: TextAlign.center,
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SearchBloc, SearchState>(
      buildWhen: (previous, current) =>
          previous.searchQuery != current.searchQuery ||
          previous.configuration.searchMode != current.configuration.searchMode,
      builder: (context, state) {
        // נציג את הטקסט מה-state של החיפוש (לא מה-controller שמשתנה)
        final displayText = widget.query ?? state.searchQuery;

        if (displayText.isEmpty) {
          return const SizedBox.shrink();
        }

        return LayoutBuilder(
          builder: (context, constraints) {
            final double formattedTextWidth = _calculateFormattedTextWidth(
              displayText,
              context,
            );

            // תצוגה פשוטה ללא מסגרת - ללא width קבוע כדי לאפשר מרכוז
            return formattedTextWidth <= (constraints.maxWidth - 20)
                ? _buildFormattedText(displayText, context)
                : SizedBox(
                    width: double.infinity,
                    child: LayoutBuilder(
                      builder: (context, _) {
                        // וידוא שה-ScrollController מחובר לפני הצגת Scrollbar
                        // ui-lint: allow UIL-031 — פס אופקי; הכלל עוסק בצד וברצועה של פס אנכי
                        return Scrollbar(
                          controller: _scrollController,
                          thumbVisibility: true,
                          trackVisibility: true,
                          thickness: 3.0,
                          child: SingleChildScrollView(
                            controller: _scrollController,
                            scrollDirection: Axis.horizontal,
                            child: _buildFormattedText(displayText, context),
                          ),
                        );
                      },
                    ),
                  );
          },
        );
      },
    );
  }
}

/// גודל כפתורי האייקון של בוררי התוצאות — נמוך מגובה הסרגל העליון במצב
/// קומפקטי (44), שאחרת ה-IconButton בגודל ברירת המחדל (48) גולש ממנו.
const BoxConstraints _iconOnlyConstraints = BoxConstraints.tightFor(
  width: 36,
  height: 36,
);

class OrderOfResults extends StatelessWidget {
  const OrderOfResults({super.key, this.iconOnly = false});

  /// כשאין מקום בסרגל — כפתור אייקון מיון בלבד במקום ה-dropdown.
  final bool iconOnly;

  static const _entries = [
    AppMenuEntry(value: ResultsOrder.relevance, label: 'לפי רלוונטיות'),
    AppMenuEntry(value: ResultsOrder.catalogue, label: 'לפי סדר קטלוגי'),
    AppMenuEntry(value: ResultsOrder.generation, label: 'לפי סדר הדורות'),
  ];

  static String _labelOf(ResultsOrder order) =>
      _entries.firstWhere((entry) => entry.value == order).label;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SearchBloc, SearchState>(
      buildWhen: (previous, current) => previous.sortBy != current.sortBy,
      builder: (context, state) {
        if (iconOnly) {
          return AppPopupMenuButton<ResultsOrder>(
            tooltip: 'מיון: ${_labelOf(state.sortBy)}',
            icon: const Icon(FluentIcons.arrow_sort_24_regular, size: 20),
            highlighted: true,
            constraints: _iconOnlyConstraints,
            initialValue: state.sortBy,
            entries: _entries,
            onSelected: (value) {
              context.read<SearchBloc>().add(UpdateSortOrder(value));
            },
          );
        }
        return SizedBox(
          width: 183,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
            child: AppDropdownField<ResultsOrder>(
              value: state.sortBy,
              semanticLabel: 'מיון',
              entries: _entries,
              onSelected: (value) {
                if (value != null) {
                  context.read<SearchBloc>().add(UpdateSortOrder(value));
                }
              },
            ),
          ),
        );
      },
    );
  }
}

/// בורר מצב איחוד תוצאות — מקביל ויזואלית ל-[OrderOfResults]:
/// dropdown כשיש מקום בסרגל, וכפתור אייקון כשאין.
class GroupingOfResults extends StatelessWidget {
  const GroupingOfResults({super.key, this.iconOnly = false});

  /// כשאין מקום בסרגל — כפתור אייקון סינון בלבד במקום ה-dropdown.
  final bool iconOnly;

  static final _entries = [
    for (final mode in ResultGroupingMode.values)
      AppMenuEntry(
        value: mode,
        label: mode.label,
        labelWidget: Tooltip(
          message: mode.tooltip,
          child: Text(mode.label),
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SearchBloc, SearchState>(
      buildWhen: (previous, current) =>
          previous.resultGrouping != current.resultGrouping,
      builder: (context, state) {
        if (iconOnly) {
          return AppPopupMenuButton<ResultGroupingMode>(
            tooltip: 'איחוד תוצאות: ${state.resultGrouping.label}',
            icon: const Icon(FluentIcons.filter_24_regular, size: 20),
            highlighted: true,
            constraints: _iconOnlyConstraints,
            initialValue: state.resultGrouping,
            entries: _entries,
            onSelected: (value) {
              context.read<SearchBloc>().add(UpdateResultGrouping(value));
            },
          );
        }
        return SizedBox(
          width: 183,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
            child: Tooltip(
              message: state.resultGrouping.tooltip,
              child: AppDropdownField<ResultGroupingMode>(
                value: state.resultGrouping,
                semanticLabel: 'איחוד תוצאות',
                entries: _entries,
                onSelected: (value) {
                  if (value != null) {
                    context.read<SearchBloc>().add(UpdateResultGrouping(value));
                  }
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

/// בורר תצוגת התוצאות: רגילה, גזירים (1–3 שורות הקשר) או שורה אחת צפופה.
///
/// הבחירה נשמרת בהגדרות ([SettingsState.searchSnippetDensity],
/// [SettingsState.searchSnippetLines]) ומשנה את הכרטיסים בלבד, בלי חיפוש
/// מחדש.
class SnippetDensityControl extends StatelessWidget {
  const SnippetDensityControl({super.key});

  static String _linesLabel(int lines) =>
      lines == 1 ? 'שורה אחת' : '$lines שורות';

  static final _entries = [
    const AppMenuEntry(
      value: (SearchSnippetDensity.regular, defaultSearchSnippetLines),
      label: 'תצוגה רגילה',
      subtitle: 'כל הטקסט של כל תוצאה',
    ),
    for (
      var lines = minSearchSnippetLines;
      lines <= maxSearchSnippetLines;
      lines++
    )
      AppMenuEntry(
        value: (SearchSnippetDensity.snippets, lines),
        label: 'גזירים · ${_linesLabel(lines)}',
        subtitle: 'קטע קצר סביב מילות החיפוש',
      ),
    const AppMenuEntry(
      value: (SearchSnippetDensity.singleLine, 1),
      label: 'שורה אחת צפופה',
      subtitle: 'ספר, מיקום וגזיר באותה שורה',
    ),
  ];

  /// הערך שבתפריט; בתצוגה הרגילה ובשורה האחת מספר השורות אינו משנה.
  static (SearchSnippetDensity, int) _valueOf(SettingsState settings) =>
      switch (settings.searchSnippetDensity) {
        SearchSnippetDensity.regular => (
          SearchSnippetDensity.regular,
          defaultSearchSnippetLines,
        ),
        SearchSnippetDensity.snippets => (
          SearchSnippetDensity.snippets,
          settings.searchSnippetLines,
        ),
        SearchSnippetDensity.singleLine => (SearchSnippetDensity.singleLine, 1),
      };

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: (p, c) =>
          p.searchSnippetDensity != c.searchSnippetDensity ||
          p.searchSnippetLines != c.searchSnippetLines,
      builder: (context, settings) {
        final value = _valueOf(settings);
        final label = _entries
            .firstWhere((entry) => entry.value == value)
            .label;
        void onSelected((SearchSnippetDensity, int) selected) {
          final (density, lines) = selected;
          // הבחירה ב"רגילה" או ב"שורה אחת" שומרת את מספר שורות הגזירים.
          context.read<SettingsBloc>().add(
            UpdateSearchSnippetView(
              density,
              density == SearchSnippetDensity.snippets
                  ? lines
                  : settings.searchSnippetLines,
            ),
          );
        }

        // כפתור אייקון בכל רוחב: dropdown נוסף היה דוחק את שדה החיפוש.
        return AppPopupMenuButton<(SearchSnippetDensity, int)>(
          tooltip: 'תצוגת תוצאות: $label',
          icon: const Icon(
            FluentIcons.text_density_24_regular,
            size: AppTokens.iconMD,
          ),
          highlighted: true,
          constraints: _iconOnlyConstraints,
          initialValue: value,
          entries: _entries,
          onSelected: onSelected,
        );
      },
    );
  }
}

/// בורר מיקום התוצאות ממקור חיצוני — "תוצאות מ<מקור> קודמות/מאוחרות".
///
/// מוצג רק כשספק תוצאות חיצוני של תוסף פעיל בטאב (יש
/// [SearchingTab.externalSearchStatus]); שם המקור מגיע מהצהרת התוסף, כך
/// שהליבה אינה מכירה מקור מסוים. הבחירה נשמרת בהגדרות
/// ([SettingsState.externalResultsFirst]) וחלה גם על מיקום הבלוק ברשימת
/// התוצאות המאוחדת וגם על מיקום קטגוריית "עוד מ<מקור>" בעץ הסינון.
class ExternalResultsPositionControl extends StatelessWidget {
  const ExternalResultsPositionControl({
    super.key,
    required this.tab,
    this.compact = false,
  });

  final SearchingTab tab;

  /// במצב קומפקטי מוצג כפתור שפותח תפריט נפתח במקום dropdown רגיל.
  final bool compact;

  List<AppMenuEntry<bool>> _entries(String sourceTitle) => [
    AppMenuEntry(
      value: false,
      label: 'תוצאות מ$sourceTitle מאוחרות',
      subtitle: 'אחרי תוצאות אוצריא, והקטגוריה בסוף העץ',
    ),
    AppMenuEntry(
      value: true,
      label: 'תוצאות מ$sourceTitle קודמות',
      subtitle: 'לפני תוצאות אוצריא, והקטגוריה בראש העץ',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ExternalSearchStatus?>(
      valueListenable: tab.externalSearchStatus,
      builder: (context, status, _) {
        if (status == null) return const SizedBox.shrink();
        return BlocBuilder<SettingsBloc, SettingsState>(
          buildWhen: (p, c) => p.externalResultsFirst != c.externalResultsFirst,
          builder: (context, settings) {
            final entries = _entries(status.sourceTitle);
            if (compact) {
              void onSelected(bool value) => context.read<SettingsBloc>().add(
                UpdateExternalResultsFirst(value),
              );
              // בחלון צר (מתחת ל-600) גם הצ'יפ עם שם המקור אינו נכנס בסרגל, ולכן
              // כמו מיון ואיחוד הוא כפתור אייקון עם tooltip.
              if (WindowClass.of(context).isCompact) {
                return AppPopupMenuButton<bool>(
                  tooltip: 'מיקום תוצאות ${status.sourceTitle}',
                  icon: const Icon(
                    FluentIcons.arrow_swap_24_regular,
                    size: AppTokens.iconMD,
                  ),
                  highlighted: true,
                  constraints: _iconOnlyConstraints,
                  initialValue: settings.externalResultsFirst,
                  entries: entries,
                  onSelected: onSelected,
                );
              }
              return AppPopupMenuButton<bool>(
                tooltip: 'מיקום תוצאות ${status.sourceTitle}',
                initialValue: settings.externalResultsFirst,
                entries: entries,
                onSelected: onSelected,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10.0,
                    vertical: 5.0,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outline,
                    ),
                    borderRadius: AppTokens.borderRadiusAll,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        status.sourceTitle,
                        style: TextStyle(
                          fontSize: 14,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        FluentIcons.chevron_down_12_regular,
                        size: 12,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ],
                  ),
                ),
              );
            }
            return SizedBox(
              width: 220,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8.0,
                  vertical: 4.0,
                ),
                child: AppDropdownField<bool>(
                  value: settings.externalResultsFirst,
                  semanticLabel: 'מיקום תוצאות ${status.sourceTitle}',
                  entries: entries,
                  onSelected: (value) {
                    if (value != null) {
                      context.read<SettingsBloc>().add(
                        UpdateExternalResultsFirst(value),
                      );
                    }
                  },
                ),
              ),
            );
          },
        );
      },
    );
  }
}
