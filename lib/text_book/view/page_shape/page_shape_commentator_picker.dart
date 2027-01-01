part of 'page_shape_settings_panel.dart';

/// בחירת מפרש לטור בצורת הדף: הרשימה הנפתחת, והקבוצות והמסננים שלה.
extension _PageShapeCommentatorPicker on _PageShapeSettingsPanelState {
  Widget _buildCommentatorDropdown({
    required String label,
    required String? value,
    required ValueChanged<String?> onChanged,
    required String visibilityKey,
    bool includeSuperCommentators = false,
  }) {
    final isVisible = _columnVisibility[visibilityKey] ?? true;
    final menuData = _buildCommentatorMenuData(
      includeSuperCommentators: includeSuperCommentators,
    );

    // שורה אחת קומפקטית: עין, תווית ושדה. כך ארבעת הטורים תופסים מעט מקום.
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTokens.spaceSM,
        vertical: AppTokens.spaceXS,
      ),
      child: Row(
        children: [
          // כפתור הצגה/הסתרה של הטור, בצד התווית.
          AppIconButton(
            size: AppIconButtonSize.medium,
            icon: Icon(
              isVisible
                  ? FluentIcons.eye_24_regular
                  : FluentIcons.eye_off_24_regular,
            ),
            isSelected: isVisible,
            tooltip: isVisible ? 'הסתר טור' : 'הצג טור',
            onPressed: () => _toggleColumnVisibility(visibilityKey, !isVisible),
          ),
          const SizedBox(width: AppTokens.spaceXS),
          Expanded(
            flex: 2,
            child: Text(
              context.settingsText(label),
              style: AppTextStyles.settingTitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: AppTokens.spaceSM),
          Expanded(
            flex: 3,
            child: AppDropdownField<String>(
              value: value ?? _noneCommentatorValue,
              entries: menuData.entries,
              enableSearch: true,
              decoration: const InputDecoration(
                hintText: 'חיפוש מפרש...',
              ),
              filterLabels: menuData.filterLabels,
              filterPredicates: menuData.filterPredicates,
              labelBuilder: (v) => v == _noneCommentatorValue
                  ? 'ללא מפרש'
                  : formatPageShapeCommentatorSelection(v),
              onSelected: (selected) => onChanged(
                selected == _noneCommentatorValue ? null : selected,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// בונה את פריטי התפריט וצ'יפי הסינון לפי הדורות.
  /// עד שהדורות נטענים מוחזרת רשימה ריקה כדי שהשדה יישאר מנוטרל.
  ({
    List<AppMenuEntry<String>> entries,
    List<String> filterLabels,
    List<bool Function(AppMenuEntry<String>)?> filterPredicates,
  })
  _buildCommentatorMenuData({bool includeSuperCommentators = false}) {
    if (_isLoadingGroups) {
      return (
        entries: const [],
        filterLabels: const [],
        filterPredicates: const [],
      );
    }

    final entries = <AppMenuEntry<String>>[
      const AppMenuEntry(
        value: _noneCommentatorValue,
        label: 'ללא מפרש',
      ),
    ];

    final eraOf = <String, String>{};
    final nonEmptyGroups = orderCommentatorGroups(
      _groups,
      BookSortOrder.fromName(
        Settings.getValue<String>(SettingsRepository.keyBookSortOrder),
      ),
      deathYears: widget.commentatorDeathYears,
    ).where((group) => group.commentators.isNotEmpty).toList();
    for (final group in nonEmptyGroups) {
      for (final commentator in group.commentators) {
        eraOf[commentator] = group.title;
        entries.add(AppMenuEntry(value: commentator, label: commentator));
      }
    }

    // מפרשי-על אינם מפרשי הספר: קבוצה לכל מפרש שעליו הם מפרשים, אחרי הדורות.
    final superGroups = <String>[];
    if (includeSuperCommentators) {
      for (final MapEntry(key: title, value: parent)
          in widget.superCommentatorParents.entries) {
        if (eraOf.containsKey(title)) continue;
        final group = context.settingsText(
          'על {parent}',
          args: {'parent': parent},
        );
        if (!superGroups.contains(group)) superGroups.add(group);
        eraOf[title] = group;
        entries.add(
          AppMenuEntry(
            value: title,
            label: context.settingsText(
              '{title} ({group})',
              args: {'title': title, 'group': group},
            ),
          ),
        );
      }
    }

    // "ללא מפרש" אינו משויך לדור — יופיע רק תחת "הכל".
    final groupTitles = [...nonEmptyGroups.map((g) => g.title), ...superGroups];
    final filterLabels = <String>['הכל', ...groupTitles];
    final filterPredicates = <bool Function(AppMenuEntry<String>)?>[
      null,
      for (final group in groupTitles) (entry) => eraOf[entry.value] == group,
    ];

    return (
      entries: entries,
      filterLabels: filterLabels,
      filterPredicates: filterPredicates,
    );
  }
}
