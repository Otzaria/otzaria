import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/search_query_words.dart';
import 'package:otzaria/search/view/advanced_search_controls.dart';
import 'package:otzaria/search/view/search_panel_rows.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';

/// אפשרויות המילה של החיפוש המתקדם, לפי נושא.
const List<(String, List<String>)> kWordOptionGroups = [
  ('דקדוק וכתיב', ['קידומות דקדוקיות', 'סיומות דקדוקיות', 'כתיב מלא/חסר']),
  ('הרחבה חופשית', ['קידומות', 'סיומות', 'חלק ממילה', 'שגיאות כתיב']),
  (
    'ארמית וקיצורים',
    [
      'קידומות ארמיות',
      'סיומות ארמיות',
      'תרגום ארמי',
      'ראשי תיבות',
      'התעלם מגרשיים',
    ],
  ),
  (
    'ניקוד',
    [
      SearchQueryBuilder.matchNikudOptionKey,
      SearchQueryBuilder.matchTaamimOptionKey,
    ],
  ),
];

/// שבב של אפשרות מילה אחת, עם ההסבר שלה.
class WordOptionChip extends StatelessWidget {
  const WordOptionChip({
    super.key,
    required this.option,
    required this.selected,
    required this.onSelected,
  });

  final String option;
  final bool selected;

  /// null כשתוסף פעיל אינו תומך באפשרות.
  final ValueChanged<bool>? onSelected;

  @override
  Widget build(BuildContext context) {
    final chip = FilterChip(
      label: Text(context.settingsText(option)),
      visualDensity: VisualDensity.compact,
      // בלי וי: הוא מרחיב את השבב ומזיז את השכנים (#5562).
      showCheckmark: false,
      selected: selected,
      onSelected: onSelected,
    );
    final description =
        SearchQueryBuilder.wordOptionDescriptions[option] ??
        AdvancedSearchControls.optionTooltips[option];
    return description == null
        ? chip
        : Tooltip(message: context.settingsText(description), child: chip);
  }
}

/// מקטע עריכת המילים בחלונית: על מי ההגדרות חלות, מילים חילופיות, מרווח
/// מיוחד וצורות המילה.
class SearchWordOptionsSection extends StatefulWidget {
  const SearchWordOptionsSection({
    super.key,
    required this.title,
    required this.words,
    required this.generalSpacing,
    required this.inputFocus,
    required this.onSubmit,
    this.leading = const [],
    this.trailing = const [],
    this.showsEditor = true,
    this.spacingEnabled = true,
    this.disabledOptionIds = const {},
    this.takesPhraseAlternatives,
  });

  final String title;
  final SearchQueryWords words;

  /// המרווח של מילים בלי מרווח מיוחד.
  final int generalSpacing;

  /// true כשהפוקוס בשדה שמטפל ב-Enter בעצמו.
  final ValueNotifier<bool> inputFocus;

  /// Enter בשדה ריק של מילה חילופית מגיש את החיפוש.
  final VoidCallback onSubmit;

  /// שורות באותו כרטיס, לפני העורך ואחריו.
  final List<Widget> leading;
  final List<Widget> trailing;
  final bool showsEditor;

  /// false כשהמרחק בין המילים אינו מוגבל.
  final bool spacingEnabled;

  /// אפשרויות שתוסף פעיל סימן כלא תואמות למנוע שלו.
  final Set<String> disabledOptionIds;

  /// null: חלופה היא מילה אחת בלבד (כמו במילים המוחרגות).
  final PhraseAlternativesRule? takesPhraseAlternatives;

  @override
  State<SearchWordOptionsSection> createState() =>
      _SearchWordOptionsSectionState();
}

class _SearchWordOptionsSectionState extends State<SearchWordOptionsSection> {
  /// שאילתה ארוכה (למשל פסקה שהודבקה) הייתה ממלאת את החלונית בשבבים.
  static const int _maxWordChips = 60;
  static const int _maxSpacing = 30;
  static const double _dotSize = 6;

  final _alternativeController = TextEditingController();
  final _alternativeFocus = FocusNode();
  String? _alternativeError;

  /// המילה שההגדרות חלות עליה, או null לכל המילים.
  int? _target;

  SearchQueryWords get _words => widget.words;

  @override
  void initState() {
    super.initState();
    _alternativeFocus.addListener(_onAlternativeFocus);
  }

  @override
  void dispose() {
    _alternativeFocus.removeListener(_onAlternativeFocus);
    if (_alternativeFocus.hasFocus) widget.inputFocus.value = false;
    _alternativeFocus.dispose();
    _alternativeController.dispose();
    super.dispose();
  }

  void _onAlternativeFocus() =>
      widget.inputFocus.value = _alternativeFocus.hasFocus;

  void _selectTarget(int? index) => setState(() {
    _target = index;
    _alternativeError = null;
    _alternativeController.clear();
  });

  void _addAlternative(QueryWordSpan word) {
    final text = _alternativeController.text.trim();
    // חלופה של כמה מילים נמצאת רק כביטוי, ורק במקום שהמנוע מחפש כך (#6351).
    final error = _phraseError(word, [text], added: text);
    if (error != null) {
      setState(() => _alternativeError = error);
    } else if (text.isNotEmpty) {
      _words.addAlternative(word, text);
      _alternativeController.clear();
    }
    _alternativeFocus.requestFocus();
  }

  /// ההודעה על [alternatives] של [word] שלא יימצאו, עם [added] שנוספת לה.
  String? _phraseError(
    QueryWordSpan word,
    Iterable<String> alternatives, {
    String? added,
  }) => phraseAlternativeError(alternatives, widget.takesPhraseAlternatives, [
    for (final w in _words.words)
      [..._words.alternativesOf(w), if (w.index == word.index) ?added],
  ]);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _words.changes,
    builder: (context, _) {
      final words = _words.words;
      if (_target case final target? when target >= words.length) {
        _target = null;
      }
      final target = switch (_target) {
        final index? => words[index],
        null => null,
      };
      return SearchPanelSection(
        title: widget.title,
        action: widget.showsEditor && _words.differFrom(target)
            ? ActionButton.inline(
                text: context.settingsText('החלה על כל המילים'),
                onPressed: () => _words.applyToAllWords(target),
              )
            : null,
        children: [
          ...widget.leading,
          if (widget.showsEditor) ...[
            if (words.isNotEmpty) _buildTargets(words, target),
            if (target != null) ...[
              _buildAlternatives(target),
              if (target.index < words.length - 1)
                _buildSpacing(target, words[target.index + 1]),
            ],
            for (final (label, options) in kWordOptionGroups)
              SearchChipGroup(
                label: context.settingsText(label),
                children: [
                  for (final option in options)
                    WordOptionChip(
                      option: option,
                      selected: _words.optionsOf(target)[option] ?? false,
                      onSelected:
                          widget.disabledOptionIds.contains(
                            SearchQueryBuilder
                                .pluginOptionIdByWordOptionKey[option],
                          )
                          ? null
                          : (value) => _words.setOption(target, option, value),
                    ),
                ],
              ),
          ],
          ...widget.trailing,
        ],
      );
    },
  );

  Widget _buildTargets(List<QueryWordSpan> words, QueryWordSpan? target) {
    final dotColor = Theme.of(context).colorScheme.primary;
    return SearchChipGroup(
      label: context.settingsText('ההגדרות חלות על'),
      children: [
        ChoiceChip(
          label: Text(context.settingsText('כל המילים')),
          visualDensity: VisualDensity.compact,
          showCheckmark: false,
          selected: target == null,
          onSelected: (_) => _selectTarget(null),
        ),
        for (final word in words.take(_maxWordChips))
          ChoiceChip(
            key: ValueKey('search-word-target-${word.index}'),
            label: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(word.word, overflow: TextOverflow.ellipsis),
                ),
                if (_words.isCustomized(word)) ...[
                  const SizedBox(width: AppTokens.spaceXS),
                  Semantics(
                    label: context.settingsText('יש הגדרות משלה'),
                    child: Container(
                      key: ValueKey('search-word-dot-${word.index}'),
                      width: _dotSize,
                      height: _dotSize,
                      decoration: BoxDecoration(
                        color: dotColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            visualDensity: VisualDensity.compact,
            showCheckmark: false,
            selected: target?.index == word.index,
            onSelected: (_) => _selectTarget(word.index),
          ),
      ],
    );
  }

  Widget _buildAlternatives(QueryWordSpan word) => SearchChipGroup(
    label: context.settingsText(
      'או אחת מהמילים האלה במקום "{word}"',
      args: {'word': word.word},
    ),
    children: [
      for (final alternative in _words.alternativesOf(word))
        InputChip(
          label: Text(alternative),
          visualDensity: VisualDensity.compact,
          deleteButtonTooltipMessage: context.settingsText(
            'הסרת {word}',
            args: {'word': alternative},
          ),
          deleteIcon: const Icon(
            FluentIcons.dismiss_16_regular,
            size: AppTokens.iconXS,
          ),
          onDeleted: () => _words.removeAlternative(word, alternative),
        ),
      RtlTextField(
        key: const ValueKey('search-alternative-field'),
        controller: _alternativeController,
        focusNode: _alternativeFocus,
        decoration: InputDecoration(
          isDense: true,
          hintText: context.settingsText('הוספת מילה חילופית'),
          // גם חלופה שכבר נוספה, כשההגדרות השתנו מאז ואינן מחפשות אותה
          errorText: switch (_alternativeError ??
              _phraseError(word, _words.alternativesOf(word))) {
            final error? => context.settingsText(error),
            null => null,
          },
          suffixIcon: AppIconButton(
            size: AppIconButtonSize.small,
            icon: const Icon(FluentIcons.add_24_regular),
            tooltip: context.settingsText('הוסף מילה חלופית'),
            onPressed: () => _addAlternative(word),
          ),
        ),
        onChanged: (_) {
          if (_alternativeError != null) {
            setState(() => _alternativeError = null);
          }
        },
        onSubmitted: (text) =>
            text.trim().isEmpty ? widget.onSubmit() : _addAlternative(word),
      ),
    ],
  );

  Widget _buildSpacing(QueryWordSpan word, QueryWordSpan next) {
    final special = _words.spacingAfter(word);
    return SearchStepperRow(
      key: ValueKey('search-word-spacing-${word.index}'),
      title: context.settingsText(
        'מרווח מיוחד עד "{word}"',
        args: {'word': next.word},
      ),
      // במילים המוחרגות אין מרווח כללי.
      subtitle: _words.negative
          ? null
          : context.settingsText(
              special == null ? 'כרגע לפי המרווח הכללי' : 'במקום המרווח הכללי',
            ),
      value: special ?? widget.generalSpacing,
      min: 0,
      max: _maxSpacing,
      enabled: widget.spacingEnabled,
      onChanged: (value) => _words.setSpacingAfter(word, value),
      onClear: special == null
          ? null
          : () => _words.setSpacingAfter(word, null),
      clearTooltip: context.settingsText('חזרה למרווח הכללי'),
    );
  }
}
