part of 'full_text_settings_widgets.dart';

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
