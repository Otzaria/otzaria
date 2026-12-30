import 'dart:math' show max;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/widgets.dart';
import 'package:otzaria/search/saved_alternatives_store.dart';
import 'package:otzaria/search/search_query_builder.dart';
import 'package:otzaria/search/utils/category_query_parser.dart';
import 'package:otzaria/tabs/models/searching_tab.dart';

/// ההגדרות פר־מילה של שדה אחד בטאב: השאילתה, או המילים שמוחרגות ממנה.
///
/// מילה בלי הגדרות משלה מקבלת את ההגדרות של כל המילים. המנוע מכיר רק
/// "כולן יחד" או מפה מלאה לכל מילה, ולכן שולחים את [completedWordOptions].
class SearchQueryWords {
  SearchQueryWords.positive(this.tab)
    : negative = false,
      controller = tab.queryController,
      wordOptions = tab.searchOptions,
      sharedOptions = tab.globalSearchOptions,
      usesSharedOptions = tab.useGlobalSearchOptions,
      alternatives = tab.alternativeWords,
      spacing = tab.spacingValues,
      optionsChanged = tab.searchOptionsChanged,
      alternativesChanged = tab.alternativeWordsChanged,
      spacingChanged = tab.spacingValuesChanged;

  SearchQueryWords.negative(this.tab)
    : negative = true,
      controller = tab.negativeQueryController,
      wordOptions = tab.negativeSearchOptions,
      sharedOptions = tab.negativeGlobalSearchOptions,
      usesSharedOptions = tab.useGlobalNegativeSearchOptions,
      alternatives = tab.negativeAlternativeWords,
      spacing = tab.negativeSpacingValues,
      optionsChanged = tab.negativeSearchOptionsChanged,
      alternativesChanged = tab.negativeAlternativeWordsChanged,
      spacingChanged = tab.negativeSpacingValuesChanged;

  final SearchingTab tab;
  final bool negative;
  final TextEditingController controller;
  final Map<String, Map<String, bool>> wordOptions;
  final Map<String, bool> sharedOptions;
  final ValueNotifier<bool> usesSharedOptions;
  final Map<int, List<String>> alternatives;
  final Map<String, String> spacing;
  final ValueNotifier<int> optionsChanged;
  final ValueNotifier<int> alternativesChanged;
  final ValueNotifier<int> spacingChanged;

  late final Listenable changes = Listenable.merge([
    controller,
    usesSharedOptions,
    optionsChanged,
    alternativesChanged,
    spacingChanged,
  ]);

  /// מילות השדה. בשאילתה החלק שאחרי `@` הוא צמצום היקף ולא מילים.
  List<QueryWordSpan> get words => SearchQueryBuilder.queryWordSpans(
    negative ? controller.text : categoryQueryPart(controller.text),
  );

  static String _keyOf(QueryWordSpan word) =>
      SearchQueryBuilder.buildWordKey(word.word, word.index);

  static String _gapAfter(QueryWordSpan word) =>
      '${word.index}-${word.index + 1}';

  bool get _hasWordOptions => !usesSharedOptions.value;

  /// האם יש מילה שהאפשרויות שלה שונות מאלה של [word].
  bool differFrom(QueryWordSpan? word) {
    final options = _enabled(optionsOf(word));
    return words.any(
      (other) => !setEquals(_enabled(optionsOf(other)), options),
    );
  }

  /// האפשרויות שחלות על [word], או על כל המילים כשהוא null.
  Map<String, bool> optionsOf(QueryWordSpan? word) =>
      word == null || usesSharedOptions.value
      ? sharedOptions
      : wordOptions[_keyOf(word)] ?? sharedOptions;

  bool isCustomized(QueryWordSpan word) =>
      alternativesOf(word).isNotEmpty ||
      spacingAfter(word) != null ||
      !setEquals(_enabled(optionsOf(word)), _enabled(sharedOptions));

  static Set<String> _enabled(Map<String, bool> options) => {
    for (final entry in options.entries)
      if (entry.value) entry.key,
  };

  /// משנה אפשרות למילה אחת, או לכל המילים, גם אלה שיש להן הגדרות משלהן.
  void setOption(QueryWordSpan? word, String option, bool value) {
    if (word == null) {
      sharedOptions[option] = value;
      for (final options in wordOptions.values) {
        options[option] = value;
      }
    } else {
      if (usesSharedOptions.value) {
        wordOptions.clear();
        usesSharedOptions.value = false;
      }
      wordOptions.putIfAbsent(
        _keyOf(word),
        () => {...sharedOptions},
      )[option] = value;
    }
    optionsChanged.value++;
  }

  /// האפשרויות של [word] (או המשותפות) הופכות לאפשרויות של כל המילים.
  void applyToAllWords(QueryWordSpan? word) {
    final options = Map<String, bool>.of(optionsOf(word));
    sharedOptions
      ..clear()
      ..addAll(options);
    useSharedOptions();
  }

  void useSharedOptions() {
    wordOptions.clear();
    usesSharedOptions.value = true;
    optionsChanged.value++;
  }

  /// מכין לעריכה הגדרות פר־מילה שנשמרו: מילה שחסרה בהן היא בלי אפשרויות,
  /// וכשכולן זהות הן פשוט ההגדרות של כל המילים.
  void openWordOptions() {
    if (usesSharedOptions.value) return;
    for (final word in words) {
      wordOptions.putIfAbsent(_keyOf(word), () => {});
    }
    final all = [for (final word in words) optionsOf(word)];
    if (all.isEmpty) return;
    final first = _enabled(all.first);
    if (all.every((options) => setEquals(_enabled(options), first))) {
      applyToAllWords(words.first);
    }
  }

  /// ההגדרות לשליחה: מילה בלי הגדרות משלה מקבלת את המשותפות.
  Map<String, Map<String, bool>> get completedWordOptions =>
      usesSharedOptions.value
      ? wordOptions
      : {
          for (final word in words)
            if (optionsOf(word) case final options
                // מפה ריקה נחוצה רק כשהיא שונה מההגדרות המשותפות.
                when options.isNotEmpty || sharedOptions.containsValue(true))
              _keyOf(word): options,
        };

  /// המילים החילופיות של [word], כולל השמורות כשהן מופעלות.
  List<String> alternativesOf(QueryWordSpan word) => {
    ...?alternatives[word.index],
    if (!negative && tab.useSavedAlternatives)
      for (final saved in SavedAlternativesStore.alternativesFor(word.word))
        if (saved != word.word) saved,
  }.toList();

  void addAlternative(QueryWordSpan word, String alternative) {
    final list = alternatives.putIfAbsent(word.index, () => []);
    if (!list.contains(alternative)) list.add(alternative);
    alternativesChanged.value++;
    SavedAlternativesStore.addAlternative(word.word, alternative);
  }

  void removeAlternative(QueryWordSpan word, String alternative) {
    final list = alternatives[word.index]?..remove(alternative);
    if (list != null && list.isEmpty) alternatives.remove(word.index);
    alternativesChanged.value++;
    SavedAlternativesStore.removeAlternative(word.word, alternative);
  }

  /// המרווח המיוחד בין [word] למילה שאחריה, או null כשאין.
  int? spacingAfter(QueryWordSpan word) =>
      int.tryParse(spacing[_gapAfter(word)]?.trim() ?? '');

  void setSpacingAfter(QueryWordSpan word, int? value) {
    if (value == null) {
      spacing.remove(_gapAfter(word));
    } else {
      spacing[_gapAfter(word)] = '$value';
    }
    spacingChanged.value++;
  }

  Iterable<QueryWordSpan> get _wordsBeforeGaps {
    final words = this.words;
    return words.take(max(0, words.length - 1));
  }

  /// מכין לעריכה מרווחים שנשמרו: המנוע נותן למילים שחסר להן מרווח את הגדול
  /// מבין השמורים, ורק מה ששונה מ-[general] מוצג כמרווח מיוחד.
  void openSpacing(int general, {required bool anyOrder}) {
    final saved = [
      for (final value in spacing.values) ?int.tryParse(value.trim()),
    ];
    if (saved.isEmpty) return;
    final largest = saved.reduce(max);
    final special = {
      for (final word in _wordsBeforeGaps)
        _gapAfter(word): spacingAfter(word) ?? largest,
    }..removeWhere((_, value) => value == general);
    // בלי מרווח מיוחד "בכל סדר" היה חוזר לחול ומשנה את החיפוש.
    if (special.isEmpty && anyOrder) return;
    spacing
      ..clear()
      ..addAll({for (final e in special.entries) e.key: '${e.value}'});
  }

  /// המרווחים לשליחה: מילה בלי מרווח מיוחד מקבלת את [general].
  Map<String, String> completedSpacing(int general) =>
      SearchQueryBuilder.hasCustomSpacing(spacing)
      ? {
          for (final word in _wordsBeforeGaps)
            _gapAfter(word): '${spacingAfter(word) ?? general}',
        }
      : spacing;

  bool get hasAnyCustomization =>
      _hasWordOptions || alternatives.isNotEmpty || spacing.isNotEmpty;

  /// מסיר חלופות, מרווחים והגדרות פר־מילה; האפשרויות המשותפות נשארות.
  void clearCustomizations() {
    alternatives.clear();
    spacing.clear();
    alternativesChanged.value++;
    spacingChanged.value++;
    useSharedOptions();
  }
}
