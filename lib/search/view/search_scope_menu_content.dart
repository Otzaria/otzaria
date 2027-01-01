part of 'search_scope_menu.dart';

/// תוכן הרשימה: הקבוצות והשורות של כל תצוגה (ראשית, קטגוריות, ספרי יסוד וחיפוש).
extension _ScopeMenuContent on _SearchScopeMenuState {
  // ── תוכן הרשימה ───────────────────────────────────────────────────────

  bool get _isLoading => _hasActiveSearch || _view == _View.categories
      ? _tree == null
      : _view == _View.base && _baseBooks == null;

  List<_ScopeGroup> _groups() {
    if (_isLoading) return const [];
    final groups = _hasActiveSearch
        ? _searchGroups(_tree!)
        : switch (_view) {
            _View.root => _rootGroups(),
            _View.categories => _categoryGroups(_tree!),
            _View.base => _baseGroups(_tree!),
          };
    return [
      for (final group in groups)
        if (group.rows.isNotEmpty) group,
    ];
  }

  List<_ScopeGroup> _rootGroups() {
    final hasCategories = !_selection.contains('/');
    return [
      _ScopeGroup([
        _ScopeRow(
          label: context.settingsText('כל הספרים'),
          icon: FluentIcons.library_24_regular,
          check: _isEverything ? true : (hasCategories ? null : false),
          onToggle: (_) => _clear(),
          onOpen: () => _enter(_View.categories),
        ),
        _ScopeRow(
          label: context.settingsText('ספרי יסוד'),
          icon: OtzariaIcons.book_star_24_regular,
          check: _selection.contains(FacetHelper.baseDimensionFacet),
          onToggle: (v) => _toggleDimension(FacetHelper.baseDimensionFacet, v),
          onOpen: () => _enter(_View.base),
        ),
      ]),
      _ScopeGroup([
        for (final facet in FacetHelper.dimensionFacetsOf(_selection))
          if (facet.startsWith(FacetHelper.authorDimensionPrefix))
            _ScopeRow(
              label: facet.substring(FacetHelper.authorDimensionPrefix.length),
              icon: OtzariaIcons.person_24_regular,
              check: true,
              onToggle: (v) => _toggleDimension(facet, v),
            ),
      ], title: context.settingsText('מחבר')),
      _ScopeGroup([
        for (final era in _eraNames)
          _ScopeRow(
            label: era,
            icon: OtzariaIcons.calendar_24_regular,
            check: _selection.contains(FacetHelper.buildEraFacet(era)),
            onToggle: (v) =>
                _toggleDimension(FacetHelper.buildEraFacet(era), v),
          ),
      ], title: context.settingsText('תקופה')),
      _ScopeGroup([
        for (final scope in _savedScopes) _savedScopeRow(scope),
        _ScopeRow(
          label: context.settingsText('שמור את הבחירה הנוכחית…'),
          subtitle: _isEverything
              ? context.settingsText(
                  'בחרו ספרים או מסנן כדי לשמור קבוצה בשם',
                )
              : '',
          icon: FluentIcons.save_24_regular,
          onTap: _isEverything ? null : () => unawaited(_saveCurrentScope()),
        ),
      ], title: context.settingsText('היקפים שמורים')),
    ];
  }

  _ScopeRow _savedScopeRow(SavedSearchScope scope) {
    final isCurrent = _isCurrentScope(scope);
    return _ScopeRow(
      label: scope.name,
      subtitle: searchScopeSummary(context, scope.facets, library: _library),
      icon: FluentIcons.bookmark_24_regular,
      check: isCurrent,
      onToggle: (v) => v ? _apply(scope.facets) : _clear(),
      onUpdate: isCurrent || _isEverything
          ? null
          : () => unawaited(_updateSavedScope(scope.name)),
      onDelete: () => unawaited(_deleteSavedScope(scope.name)),
    );
  }

  _ScopeRow _bookRow(BookScopeNode node) => _ScopeRow(
    label: node.title,
    subtitle: node.subtitle,
    icon: OtzariaIcons.book_24_regular,
    check: _tree!.isFacetCovered(node.facet, _checked),
    onToggle: (v) => _toggleFacet(node.facet, v),
    onOnly: () => _apply({node.facet}),
  );

  _ScopeRow _folderRow(ScopeNode node, {String subtitle = ''}) => _ScopeRow(
    label: node.title,
    subtitle: subtitle,
    icon: FluentIcons.folder_24_regular,
    check: _tree!.categoryCheckState(
      node.facet,
      _checked,
      selectedAncestors: _ancestors,
    ),
    onToggle: (v) => _toggleFacet(node.facet, v),
    onOpen: () => _open(node),
    onOnly: () => _apply({node.facet}),
  );

  /// תוכן התיקייה הפתוחה, עם קיפול שרשרת ילד-יחיד.
  List<_ScopeGroup> _categoryGroups(ScopeTree tree) {
    final folder = _stack.lastOrNull;
    final nodes = folder == null
        ? tree.visibleChildren(null)
        : tree.expandedChildren(folder);
    return [
      _ScopeGroup([
        _ScopeRow(
          label: context.settingsText('בחירת הכול'),
          subtitle: context.settingsText(
            'ואז אפשר לבטל את הסימון של מה שלא רוצים',
          ),
          icon: FluentIcons.select_all_on_24_regular,
          check: folder == null
              ? _checked.contains('/')
                    ? true
                    : (_checked.isEmpty ? false : null)
              : _folderRow(folder).check,
          onToggle: (v) => folder == null
              ? _setCategories(v ? {'/'} : {})
              : _toggleFacet(folder.facet, v),
        ),
      ]),
      _ScopeGroup([
        for (final node in nodes)
          switch (node is BookScopeNode ? node : tree.singleBookOf(node)) {
            final book? => _bookRow(book),
            null => _folderRow(node),
          },
      ]),
    ];
  }

  /// ספרי היסוד: בשורש התיקיות הראשיות שיש בהן כאלה, ובתוך תיקייה כל ספרי
  /// היסוד שתחתיה ברשימה אחת.
  List<_ScopeGroup> _baseGroups(ScopeTree tree) {
    if (_stack.lastOrNull case final folder?) {
      return [
        _ScopeGroup([
          for (final book in _baseBooks!)
            if (book.facet.startsWith('${folder.facet}/')) _bookRow(book),
        ]),
      ];
    }
    return [
      _ScopeGroup([
        for (final top in tree.visibleChildren(null, onlyBooks: _baseFacets))
          switch (tree.singleBookOf(top, onlyBooks: _baseFacets)) {
            final book? => _bookRow(book),
            null => _baseFolderRow(top),
          },
      ]),
    ];
  }

  /// תיקייה ברשימת ספרי היסוד בוחרת את ספרי היסוד שבה, ולא את התיקייה כולה
  /// עם המפרשים שבה (#8451).
  _ScopeRow _baseFolderRow(ScopeNode node) {
    final tree = _tree!;
    final facets = [
      for (final book in _baseBooks!)
        if (book.facet.startsWith('${node.facet}/')) book.facet,
    ];
    final checked = _checked;
    final states = {
      for (final facet in facets) tree.isFacetCovered(facet, checked),
    };
    return _ScopeRow(
      label: node.title,
      icon: FluentIcons.folder_24_regular,
      check: states.length == 1 ? states.single : null,
      onToggle: (v) => _setCategories(
        v
            ? tree.selectFacets(facets, checked)
            : tree.deselectFacets(facets, checked),
      ),
      onOpen: () => _open(node),
      onOnly: () => _apply(tree.selectFacets(facets, <String>{})),
    );
  }

  List<_ScopeGroup> _searchGroups(ScopeTree tree) {
    final query = _query;
    final aliasRevision = AcronymsCache.instance.revision;
    var search = _treeSearch;
    if (search == null ||
        !identical(search.tree, tree) ||
        search.query != query ||
        search.aliasRevision != aliasRevision) {
      search = _treeSearch = (
        tree: tree,
        query: query,
        aliasRevision: aliasRevision,
        results: tree.search(query),
      );
    }
    _ScopeRow dimension(
      String name,
      String kind,
      IconData icon,
      String facet,
    ) => _ScopeRow(
      label: name,
      subtitle: context.settingsText(kind),
      icon: icon,
      check: _selection.contains(facet),
      onToggle: (v) => _toggleDimension(facet, v),
      onOnly: () => _apply({facet}),
    );
    final checked = _checked;
    return [
      if (search.results.length > 1)
        _ScopeGroup([_allFoundRow(tree, search.results)]),
      _ScopeGroup([
        for (final author in _authorResults)
          dimension(
            author,
            'מחבר',
            OtzariaIcons.person_24_regular,
            FacetHelper.buildAuthorFacet(author),
          ),
        for (final era in _eraNames)
          if (normalizeFindText(era).contains(query))
            dimension(
              era,
              'תקופה',
              OtzariaIcons.calendar_24_regular,
              FacetHelper.buildEraFacet(era),
            ),
        for (final item in search.results)
          if (item.isBook)
            _ScopeRow(
              label: item.title,
              subtitle: item.subtitle,
              icon: OtzariaIcons.book_24_regular,
              check: tree.isFacetCovered(item.facet, checked),
              onToggle: (v) => _toggleFacet(item.facet, v),
              onOnly: () => _apply({item.facet}),
            )
          else
            _folderRow(tree.nodesByFacet[item.facet]!, subtitle: item.subtitle),
      ]),
    ];
  }

  /// שורה אחת לכל מה שנמצא (#6944): כשמשהו מסומן היא מבטלת רק את מה שנמצא,
  /// ומה שסומן מחוץ לתוצאות נשאר.
  _ScopeRow _allFoundRow(
    ScopeTree tree,
    List<ScopeSearchResultItem> results,
  ) {
    final facets = [for (final item in results) item.facet];
    final checked = _checked;
    final states = {
      for (final facet in facets)
        tree.categoryCheckState(facet, checked, selectedAncestors: _ancestors),
    };
    final anySelected = states.contains(true) || states.contains(null);
    return _ScopeRow(
      label: context.settingsText(
        anySelected ? 'ביטול הסימון של מה שנמצא' : 'בחירת כל מה שנמצא',
      ),
      icon: FluentIcons.select_all_on_24_regular,
      check: states.length == 1 ? states.single : null,
      onToggle: (_) => _setCategories(
        anySelected
            ? tree.deselectFacets(facets, checked)
            : tree.selectFacets(facets, checked),
      ),
    );
  }
}
