import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' hide Category;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show SuperListView;
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/data/cache/acronyms_cache.dart';
import 'package:otzaria/data/data_providers/sqlite_data_provider.dart';
import 'package:otzaria/indexing/utils/book_facet_metadata_cache.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/search_scope_preferences.dart';
import 'package:otzaria/search/utils/facet_helper.dart';
import 'package:otzaria/search/utils/find_match_utils.dart';
import 'package:otzaria/search/utils/foundational_book_classifier.dart';
import 'package:otzaria/search/utils/scope_tree.dart';
import 'package:otzaria/services/commentary_service.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/core/messages/library_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/theme/app_surfaces.dart';
import 'package:otzaria/theme/app_density.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/dialogs/input_dialog.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';
import 'package:otzaria/widgets/text/rtl_text_field.dart';
import 'package:otzaria/theme/app_shadows.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/theme/app_motion.dart';

/// כפתור-שדה אחד המרכז את כל סינון היקף החיפוש: הקלדה מסננת בזמן אמת, ותפריט
/// עם ניווט drill-down פנימי (עץ הקטגוריות/ספרים, ספרי יסוד, תקופה, מחבר).
/// נשלט (controlled): מקבל את הבחירה הנוכחית ([selected], כולל facets
/// קטגוריאליים וממדיים יחד) ומדווח כל שינוי ב-[onChanged].
class SearchScopeMenuButton extends StatefulWidget {
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;

  /// בחיפוש החכם: רק ספרים עם וקטורים ([coveredFilePaths]), ועד שהם ידועים
  /// רק ספרים מהספרייה הרשמית.
  final bool officialBooksOnly;
  final Set<String>? coveredFilePaths;

  /// מסתיר ספרים אישיים כשאינם באינדקס ("בלי ספרים אישיים").
  final bool excludeUserBooks;

  /// התפריט פרוש במקום (בתוך חלונית החיפוש) ולא צף מתחת לשדה. דורש גובה
  /// חסום; [onInlineDone] נקרא ב-Escape כשאין לאן לחזור.
  final bool inline;
  final VoidCallback? onInlineDone;

  const SearchScopeMenuButton({
    super.key,
    this.inline = false,
    this.onInlineDone,
    required this.selected,
    required this.onChanged,
    this.officialBooksOnly = false,
    this.coveredFilePaths,
    this.excludeUserBooks = false,
  });

  @override
  State<SearchScopeMenuButton> createState() => _SearchScopeMenuButtonState();
}

class _SearchScopeMenuButtonState extends State<SearchScopeMenuButton> {
  final GlobalKey _anchorKey = GlobalKey();
  final OverlayPortalController _portal = OverlayPortalController();

  int? _fieldPointer;
  // בשולחן העבודה הפוקוס עשוי לפתוח את התפריט לפני שהלחיצה מסתיימת.
  bool _openAtPointerDown = false;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _fieldFocus = FocusNode();
  final GlobalKey<_ScopeMenuPanelState> _panelKey = GlobalKey();
  final Object _tapGroup = Object();

  Set<int> _baseBookIds = const {};
  Set<int> _baseUserBookIds = const {};
  List<SavedSearchScope> _savedScopes = const [];

  Library? _library;
  ScopeTree? _treeCache;
  Future<ScopeTree>? _treeFuture;
  List<BookScopeNode>? _baseBookNodesCache;
  Future<void>? _baseBookNodesFuture;
  int _baseBookGeneration = 0;

  ScopeTree _visibleTree(ScopeTree tree) => widget.officialBooksOnly
      ? switch (widget.coveredFilePaths) {
          final covered? => tree.coveredOnly(covered),
          null => tree.officialOnly(),
        }
      : widget.excludeUserBooks
      ? tree.withoutUserBooks()
      : tree;

  Future<ScopeTree?> _ensureTree() async {
    final library = _library;
    if (library == null) return null;
    final cached = _treeCache;
    if (cached != null) return cached;

    final pending = _treeFuture;
    if (pending != null) {
      final tree = await pending;
      return identical(library, _library) ? _visibleTree(tree) : null;
    }

    final future = ScopeTree.fromLibraryAsync(library);
    _treeFuture = future;
    try {
      final fullTree = await future;
      if (!mounted || !identical(library, _library)) return null;
      final tree = _visibleTree(fullTree);
      setState(() => _treeCache = tree);
      return tree;
    } finally {
      if (identical(_treeFuture, future)) _treeFuture = null;
    }
  }

  Future<void> _ensureBaseBookNodes() async {
    if (_baseBookNodesCache != null) return;
    if (_baseBookNodesFuture != null) return;

    final library = _library;
    if (library == null) return;
    final generation = _baseBookGeneration;
    final future = _classifyBaseBooks(library);
    _baseBookNodesFuture = future;
    try {
      await future;
    } finally {
      if (identical(_baseBookNodesFuture, future)) {
        _baseBookNodesFuture = null;
      }
    }
    if (mounted &&
        identical(library, _library) &&
        generation != _baseBookGeneration) {
      await _ensureBaseBookNodes();
    }
  }

  Future<void> _classifyBaseBooks(Library library) async {
    final generation = _baseBookGeneration;
    final tree = await _ensureTree();
    if (tree == null || !identical(library, _library)) return;

    final result = <BookScopeNode>[];
    final books = tree.allBookNodes();
    for (var i = 0; i < books.length; i++) {
      final node = books[i];
      if (_isBaseBook(node.book)) result.add(node);
      if ((i + 1) % 200 == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    if (!mounted ||
        !identical(library, _library) ||
        generation != _baseBookGeneration) {
      return;
    }
    setState(() => _baseBookNodesCache = result);
  }

  @override
  void initState() {
    super.initState();
    _loadBaseBookIds();
    _savedScopes = SearchScopePreferences.loadSavedScopes();
    if (widget.inline) {
      unawaited(_refreshAliases());
      // הפוקוס בשדה: חיצים, רווח ו-Escape עובדים מיד בתוך החלונית.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fieldFocus.requestFocus();
      });
    }
    _fieldFocus.addListener(_onFocusChanged);
    _searchController.addListener(_onTextChanged);
  }

  @override
  void didUpdateWidget(covariant SearchScopeMenuButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.officialBooksOnly == widget.officialBooksOnly &&
        identical(oldWidget.coveredFilePaths, widget.coveredFilePaths) &&
        oldWidget.excludeUserBooks == widget.excludeUserBooks) {
      return;
    }
    final library = _library;
    final fullTree = library == null ? null : ScopeTree.cachedFor(library);
    _treeCache = fullTree == null ? null : _visibleTree(fullTree);
    _baseBookGeneration++;
    _baseBookNodesCache = null;
  }

  @override
  void dispose() {
    _fieldFocus.removeListener(_onFocusChanged);
    _fieldFocus.dispose();
    _searchController.removeListener(_onTextChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    // פתיחה בלבד בעת קבלת פוקוס. סגירה אינה תלויה בפוקוס — לחיצה על פריט
    // בתפריט מאבדת את פוקוס השדה (התנהגות EditableText), והסגירה מתבצעת רק
    // בלחיצה מחוץ לתפריט או ב-Escape.
    if (widget.inline) return;
    if (_fieldFocus.hasFocus && _library != null && !_portal.isShowing) {
      _portal.show();
      unawaited(_refreshAliases());
    }
  }

  Future<void> _refreshAliases() async {
    if (!Settings.isInitialized) return;
    final cache = AcronymsCache.instance;
    final revision = cache.revision;
    await Future.wait([cache.warmUp(), cache.warmUpAttached()]);
    if (mounted && revision != cache.revision) setState(() {});
  }

  void _close() {
    if (_portal.isShowing) _portal.hide();
    if (_fieldFocus.hasFocus) _fieldFocus.unfocus();
  }

  void _onTextChanged() {
    // אחרי סגירה בלחיצה השדה נשאר בפוקוס; הקלדה מציגה שוב את תוצאות הסינון.
    if (!widget.inline &&
        _searchController.text.isNotEmpty &&
        _fieldFocus.hasFocus &&
        _library != null &&
        !_portal.isShowing) {
      _portal.show();
    }
    setState(() {});
  }

  void _onFieldPointerDown(PointerDownEvent event) {
    if (_fieldPointer != null || event.buttons != kPrimaryButton) return;
    _fieldPointer = event.pointer;
    _openAtPointerDown = _portal.isShowing;
  }

  void _onFieldPointerEnd(PointerEvent event) {
    if (event.pointer == _fieldPointer) _fieldPointer = null;
  }

  void _onFieldTap() {
    if (widget.inline) return;
    if (_portal.isShowing) {
      if (_openAtPointerDown && _searchController.text.isEmpty) _portal.hide();
    } else if (_fieldFocus.hasFocus && _library != null) {
      _portal.show();
    }
  }

  Future<void> _saveCurrentScope() async {
    // התפריט נסגר לפני הדיאלוג — לחיצה בדיאלוג נחשבת "מחוץ לתפריט".
    _close();
    final facets = Set<String>.from(widget.selected);
    final name = await showInputDialog(
      context: context,
      title: context.settingsText('שמירת היקף החיפוש'),
      subtitle: context.settingsText(
        'הבחירה הנוכחית תישמר ותוכל לחזור אליה בלחיצה אחת',
      ),
      labelText: context.settingsText('שם ההיקף'),
      cancelText: context.settingsText('ביטול'),
      confirmText: context.settingsText('שמור'),
    );
    if (name == null || name.isEmpty) return;
    final next = await SearchScopePreferences.addSavedScope(name, facets);
    if (mounted) setState(() => _savedScopes = next);
  }

  Future<void> _updateSavedScope(String name) async {
    final next = await SearchScopePreferences.addSavedScope(
      name,
      Set<String>.from(widget.selected),
    );
    if (mounted) setState(() => _savedScopes = next);
  }

  Future<void> _deleteSavedScope(String name) async {
    final before = SearchScopePreferences.loadSavedScopes();
    final index = before.indexWhere((scope) => scope.name == name);
    if (index < 0) return;
    final deleted = before[index];
    final next = await SearchScopePreferences.removeSavedScope(name);
    if (!mounted) return;
    setState(() => _savedScopes = next);
    UiSnack.showWithAction(
      message: LibraryMessages.savedScopeDeleted(name),
      actionLabel: context.settingsText('בטל'),
      onAction: () async {
        final restored = SearchScopePreferences.loadSavedScopes().toList();
        // שמירה חדשה באותו שם קודמת לביטול המחיקה הישנה.
        if (!restored.any((scope) => scope.name == name)) {
          restored.insert(index.clamp(0, restored.length), deleted);
          await SearchScopePreferences.saveSavedScopes(restored);
        }
        if (mounted) setState(() => _savedScopes = restored);
      },
    );
  }

  Future<void> _loadBaseBookIds() async {
    // מהמטמון שנקרא ב-isolate: סריקת טבלת book על חיבור ה-UI חוסמת בדיסק איטי.
    final cache = BookFacetMetadataCache.instance;
    await cache.warmUp();
    if (mounted) {
      setState(() {
        _baseBookIds = cache.baseBookIds;
        _baseUserBookIds = cache.baseUserBookIds;
        _baseBookGeneration++;
        _baseBookNodesCache = null;
      });
    }
  }

  bool _isBaseBook(Book book) {
    if (FoundationalBookClassifier.classify(
          FacetHelper.resolveCategoryPath(book),
          book.title,
        ) !=
        null) {
      return true;
    }
    final id = book.id;
    if (id == null) return false;
    return switch (book.source) {
      OfficialBookSource() => _baseBookIds.contains(id),
      UserBookSource() => _baseUserBookIds.contains(id),
      AttachedBookSource() => false,
    };
  }

  KeyEventResult _handleFieldKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final panel = _panelKey.currentState;
    if (panel == null) return KeyEventResult.ignored;

    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        panel.moveHighlight(1);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        panel.moveHighlight(-1);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.enter:
      case LogicalKeyboardKey.numpadEnter:
        panel.activateHighlight();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.space:
        if (_searchController.text.isEmpty) {
          panel.toggleHighlight();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      case LogicalKeyboardKey.escape:
        if (!panel.goBack()) {
          _close();
          widget.onInlineDone?.call();
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.backspace:
        if (_searchController.text.isEmpty && panel.goBack()) {
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<LibraryBloc, LibraryState>(
      builder: (context, libraryState) {
        final library = libraryState.library;
        final enabled = library != null;
        if (!identical(library, _library)) {
          _library = library;
          _treeCache = null;
          _treeFuture = null;
          _baseBookGeneration++;
          _baseBookNodesCache = null;
          _baseBookNodesFuture = null;
        }

        if (widget.inline) return _buildInline(context, enabled: enabled);

        return OverlayPortal(
          controller: _portal,
          overlayChildBuilder: _buildOverlay,
          child: SizedBox(
            width: 300,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // העוגן הוא השדה בלבד — כך התפריט לא זז כשה-chips משתנים.
                KeyedSubtree(
                  key: _anchorKey,
                  child: _buildField(context, enabled: enabled),
                ),
                _buildActiveChips(context),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildField(BuildContext context, {required bool enabled}) {
    final colorScheme = Theme.of(context).colorScheme;

    return TapRegion(
      groupId: _tapGroup,
      onTapOutside: (_) => _close(),
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: _handleFieldKey,
        child: Listener(
          onPointerDown: _onFieldPointerDown,
          onPointerUp: _onFieldPointerEnd,
          onPointerCancel: _onFieldPointerEnd,
          child: RtlTextField(
            controller: _searchController,
            focusNode: _fieldFocus,
            onTap: _onFieldTap,
            onTapAlwaysCalled: _searchController.text.isEmpty,
            enabled: enabled,
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: colorScheme.surfaceContainerHigh,
              hintText: context.settingsText('חפש ספר או מחבר...'),
              hintStyle: TextStyle(
                fontSize: 14,
                color: colorScheme.onSurfaceVariant,
              ),
              prefixIcon: Icon(
                FluentIcons.filter_24_regular,
                size: 20,
                color: colorScheme.onSurfaceVariant,
              ),
              suffixIcon: _searchController.text.isNotEmpty
                  ? OtzariaSearchClearButton(controller: _searchController)
                  : Icon(
                      FluentIcons.chevron_down_16_regular,
                      size: 16,
                      color: colorScheme.onSurfaceVariant,
                    ),
              border: OutlineInputBorder(
                borderRadius: AppTokens.borderRadiusAll,
                borderSide: BorderSide(color: colorScheme.outlineVariant),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: AppTokens.borderRadiusAll,
                borderSide: BorderSide(color: colorScheme.outlineVariant),
              ),
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildActiveChips(BuildContext context) {
    final filters = _activeFilters();
    if (filters.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: AppTokens.spaceSM,
        runSpacing: 4,
        children: [
          for (final f in filters)
            InputChip(
              avatar: f.partial
                  ? Icon(
                      FluentIcons.checkbox_indeterminate_24_regular,
                      size: 16,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    )
                  : null,
              label: Text(f.label, style: const TextStyle(fontSize: 12)),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onDeleted: f.onRemove,
            ),
        ],
      ),
    );
  }

  /// שם הפריט הנבחר ל-chip, בלי לבנות את העץ: מהעץ אם כבר נבנה, אחרת
  /// מהמקטע האחרון של ה-facet (מפתח ספר אטום כמו 'id:5' אינו שם).
  String? _categoryFacetName(String facet) {
    final library = _library;
    final tree =
        _treeCache ?? (library == null ? null : ScopeTree.cachedFor(library));
    return ScopeTree.facetDisplayName(facet, tree: tree);
  }

  /// הסינונים הפעילים ל-chips. בחירת קטגוריות/ספרים ספציפיים
  /// מיוצגת בפריט *אחד*: שם הפריט כשהוא יחיד, אחרת מונה. בחירת "ספרי יסוד"
  /// ככלל אינה מגיעה לכאן — היא facet ממדי (`/base`) ומתויגת בלופ שמתחת.
  List<({String label, bool partial, VoidCallback onRemove})> _activeFilters() {
    final result = <({String label, bool partial, VoidCallback onRemove})>[];
    final categories = FacetHelper.categoryFacetsOf(
      widget.selected,
    ).where((f) => f != '/').toList();
    final dimensions = FacetHelper.dimensionFacetsOf(widget.selected).toList();

    if (categories.isNotEmpty) {
      final single = categories.length == 1
          ? _categoryFacetName(categories.first)
          : null;
      result.add((
        label:
            single ??
            (categories.length == 1
                ? 'כל הספרים'
                : context.settingsText(
                    '{count} פריטים',
                    args: {'count': categories.length},
                  )),
        partial: true,
        onRemove: () => widget.onChanged(dimensions.toSet()),
      ));
    }

    for (final facet in dimensions) {
      final String label;
      if (facet == FacetHelper.baseDimensionFacet) {
        label = 'ספרי יסוד';
      } else if (facet.startsWith(FacetHelper.eraDimensionPrefix)) {
        label = facet.substring(FacetHelper.eraDimensionPrefix.length);
      } else if (facet.startsWith(FacetHelper.authorDimensionPrefix)) {
        label = facet.substring(FacetHelper.authorDimensionPrefix.length);
      } else {
        label = facet;
      }
      result.add((
        label: label,
        partial: false,
        onRemove: () {
          final next = Set<String>.from(widget.selected)..remove(facet);
          widget.onChanged(next);
        },
      ));
    }
    return result;
  }

  Widget _buildOverlay(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    final anchorBox =
        _anchorKey.currentContext?.findRenderObject() as RenderBox?;
    final overlayBox =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (anchorBox == null ||
        overlayBox == null ||
        !anchorBox.hasSize ||
        !overlayBox.hasSize) {
      return const SizedBox.shrink();
    }
    final anchorRect = MatrixUtils.transformRect(
      anchorBox.getTransformTo(overlayBox),
      Offset.zero & anchorBox.size,
    );

    return CustomSingleChildLayout(
      delegate: _MenuLayoutDelegate(anchorRect: anchorRect),
      child: TapRegion(
        groupId: _tapGroup,
        child: Material(
          elevation: AppTokens.elevation2,
          shadowColor: AppShadows.color(colorScheme),
          color: colorScheme.surfaceContainerHigh,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: AppTokens.borderRadiusAll,
            side: BorderSide(
              color:
                  AppSurfaces.regionBorder(context) ??
                  colorScheme.outlineVariant,
            ),
          ),
          // הפוקוס נשמר בשדה לאחר כל פעולה (onKeepFocus) כדי לאפשר הקלדה
          // וניווט מקלדת רציפים גם אחרי לחיצה בעכבר על פריט בתפריט.
          child: ExcludeFocus(child: _buildMenuPanel()),
        ),
      ),
    );
  }

  Widget _buildInline(BuildContext context, {required bool enabled}) {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildField(context, enabled: enabled),
        _buildActiveChips(context),
        const SizedBox(height: AppTokens.spaceSM),
        Expanded(
          child: TapRegion(
            groupId: _tapGroup,
            child: Material(
              color: AppSurfaces.card(context),
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: AppTokens.borderRadiusAll,
                side: BorderSide(color: colorScheme.outlineVariant),
              ),
              child: Align(
                alignment: Alignment.topCenter,
                child: ExcludeFocus(child: _buildMenuPanel()),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMenuPanel() {
    return _ScopeMenuPanel(
      key: _panelKey,
      tree: _treeCache,
      baseBookNodes: _baseBookNodesCache,
      onRequireTree: () => unawaited(_ensureTree()),
      onRequireBaseBooks: () => unawaited(_ensureBaseBookNodes()),
      searchController: _searchController,
      selected: widget.selected,
      onChanged: widget.onChanged,
      onKeepFocus: () => _fieldFocus.requestFocus(),
      savedScopes: _savedScopes,
      onSaveCurrent: () => unawaited(_saveCurrentScope()),
      onUpdateSaved: (name) => unawaited(_updateSavedScope(name)),
      onDeleteSaved: (name) => unawaited(_deleteSavedScope(name)),
    );
  }
}

/// ממקם את התפריט מתחת לשדה (או מעליו כשאין מקום), מוצמד לגבולות המסך
/// כדי שלא יחרוג מהחלון. הרוחב שווה לרוחב השדה (סגנון תפריט סינון M3).
class _MenuLayoutDelegate extends SingleChildLayoutDelegate {
  final Rect anchorRect;

  const _MenuLayoutDelegate({required this.anchorRect});

  static const double _gap = 4;
  static const double _margin = 8;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final spaceBelow =
        constraints.maxHeight - anchorRect.bottom - _gap - _margin;
    final spaceAbove = anchorRect.top - _gap - _margin;
    final maxHeight = math.min(440.0, math.max(spaceBelow, spaceAbove));
    return BoxConstraints(
      minWidth: anchorRect.width,
      maxWidth: anchorRect.width,
      maxHeight: math.max(0.0, maxHeight),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final maxLeft = size.width - childSize.width - _margin;
    final left = (anchorRect.right - childSize.width)
        .clamp(_margin, math.max(_margin, maxLeft))
        .toDouble();

    final below = anchorRect.bottom + _gap;
    final double top;
    if (below + childSize.height <= size.height - _margin) {
      top = below;
    } else {
      final above = anchorRect.top - _gap - childSize.height;
      top = above >= _margin
          ? above
          : (size.height - childSize.height - _margin)
                .clamp(_margin, size.height)
                .toDouble();
    }
    return Offset(left, top);
  }

  @override
  bool shouldRelayout(_MenuLayoutDelegate oldDelegate) =>
      oldDelegate.anchorRect != anchorRect;
}

/// התקופות המוצגות לסינון. 'שאר מפרשים' לעולם לא מוטבעת, ו'תורה שבכתב'
/// אינה תקופת פרשנות רלוונטית לסינון.
final List<String> _eraNames = [
  for (final era in CommentaryEra.values)
    if (era != CommentaryEra.other && era != CommentaryEra.torahShebichtav)
      era.hebrewName,
];

enum _View { root, categories, base }

/// פריט בתפריט. [isHeader] = כותרת-קבוצה לא-אינטראקטיבית (מדולגת בניווט
/// המקלדת). [onDrill] — אם קיים, השורה מובילה למעבר מסך פנימי (drill-down).
class _MenuItem {
  final String label;
  final String subtitle;
  final IconData? icon;
  final bool useRtlIcon;
  final bool? check;
  final ValueChanged<bool>? onToggle;
  final VoidCallback? onTap;
  final VoidCallback? onDrill;

  /// פעולת "רק" — בחירת השורה הזו בלבד תוך ניקוי כל שאר הבחירה.
  final VoidCallback? onOnly;
  final VoidCallback? onUpdate;
  final VoidCallback? onDelete;
  final bool isHeader;

  bool get isDrill => onDrill != null;
  bool get isEnabled => onTap != null || onToggle != null || onDrill != null;

  const _MenuItem({
    required this.label,
    this.subtitle = '',
    required this.icon,
    this.useRtlIcon = false,
    required this.check,
    this.onToggle,
    this.onTap,
    this.onDrill,
    this.onOnly,
    this.onUpdate,
    this.onDelete,
  }) : isHeader = false;

  const _MenuItem.header(this.label)
    : subtitle = '',
      icon = null,
      useRtlIcon = false,
      check = null,
      onToggle = null,
      onTap = null,
      onDrill = null,
      onOnly = null,
      onUpdate = null,
      onDelete = null,
      isHeader = true;
}

class _ScopeMenuPanel extends StatefulWidget {
  final ScopeTree? tree;
  final List<BookScopeNode>? baseBookNodes;
  final VoidCallback onRequireTree;
  final VoidCallback onRequireBaseBooks;
  final TextEditingController searchController;
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;
  final VoidCallback onKeepFocus;
  final List<SavedSearchScope> savedScopes;
  final VoidCallback onSaveCurrent;
  final ValueChanged<String> onUpdateSaved;
  final ValueChanged<String> onDeleteSaved;

  const _ScopeMenuPanel({
    super.key,
    required this.tree,
    required this.baseBookNodes,
    required this.onRequireTree,
    required this.onRequireBaseBooks,
    required this.searchController,
    required this.selected,
    required this.onChanged,
    required this.onKeepFocus,
    required this.savedScopes,
    required this.onSaveCurrent,
    required this.onUpdateSaved,
    required this.onDeleteSaved,
  });

  @override
  State<_ScopeMenuPanel> createState() => _ScopeMenuPanelState();
}

class _ScopeMenuPanelState extends State<_ScopeMenuPanel> {
  static const int _minSearchQueryLength = 2;
  static const int _authorSuggestionsLimit = 15;
  static const double _rowHeight = 44;
  static const int _saveRowIndex = -2;

  final ScrollController _scrollController = ScrollController();

  /// כמה הרשימה צרה מהתפריט בכל צד (רצועת פס הגלילה, כשיש מה לגלול).
  /// שורת השמירה שמתחתיה מקבלת אותו ריווח, כדי שתתיישר לשורות שמעליה.
  EdgeInsetsDirectional _listInset = EdgeInsetsDirectional.zero;

  bool _onListMetrics(ScrollMetricsNotification notification) {
    if (notification.depth != 0) return false;
    final panel = context.findRenderObject();
    final viewport = notification.context.findRenderObject();
    if (panel is! RenderBox || viewport is! RenderBox) return false;
    final panelLeft = panel.localToGlobal(Offset.zero).dx;
    final viewportLeft = viewport.localToGlobal(Offset.zero).dx;
    final left = math.max(0.0, viewportLeft - panelLeft);
    final right = math.max(
      0.0,
      panelLeft + panel.size.width - viewportLeft - viewport.size.width,
    );
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final inset = EdgeInsetsDirectional.only(
      start: rtl ? right : left,
      end: rtl ? left : right,
    );
    if (inset != _listInset) setState(() => _listInset = inset);
    return false;
  }

  late Set<String> _selection;
  Set<String>? _cachedCategoryPart;
  Set<String>? _cachedCategoryAncestors;
  _View _view = _View.root;
  final List<ScopeNode> _stack = [];
  int _highlight = 0;
  // ריחוף משנה רק את כפתור "רק" בשורה, בלי לבנות מחדש את כל שורות התפריט.
  final ValueNotifier<int> _hoveredRow = ValueNotifier<int>(-1);

  /// מגע (או עט) בלי ריחוף: "רק" מוצג בכל השורות. לפי המצביע האחרון בתפריט;
  /// לפני הראשון — מכשיר נייד, או שאין עכבר מחובר.
  final ValueNotifier<bool> _touchInput = ValueNotifier<bool>(
    defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS ||
        !RendererBinding.instance.mouseTracker.mouseIsConnected,
  );

  void _onPointer(PointerEvent event) => _touchInput.value =
      event.kind != PointerDeviceKind.mouse &&
      event.kind != PointerDeviceKind.trackpad;

  // חיצים, סימון ותוצאות המחברים בונים את התפריט מחדש עם אותה שאילתה.
  ({
    ScopeTree tree,
    String query,
    int aliasRevision,
    List<ScopeSearchResultItem> results,
  })?
  _treeSearch;

  List<String> _authorResults = const [];
  int _authorRequestId = 0;
  Set<String> _baseFacetSet = const {};

  @override
  void initState() {
    super.initState();
    _selection = Set<String>.from(widget.selected);
    _syncBaseFacetSet();
    widget.searchController.addListener(_onQueryChanged);
    if (_hasActiveSearch) {
      widget.onRequireTree();
      unawaited(_fetchAuthors());
    }
  }

  @override
  void didUpdateWidget(covariant _ScopeMenuPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.baseBookNodes, widget.baseBookNodes)) {
      _syncBaseFacetSet();
    }
    if (oldWidget.tree != null && widget.tree == null) {
      _view = _View.root;
      _stack.clear();
      _highlight = 0;
    }
    final tree = widget.tree;
    if (tree != null && !identical(oldWidget.tree, tree)) {
      for (var i = 0; i < _stack.length; i++) {
        final node = tree.nodesByFacet[_stack[i].facet];
        if (node == null) {
          _stack.removeRange(i, _stack.length);
          _highlight = 0;
          break;
        }
        _stack[i] = node;
      }
    }
    final incoming = widget.selected;
    if (incoming.length != _selection.length ||
        !incoming.containsAll(_selection)) {
      _replaceSelection(Set<String>.from(incoming));
    }
    if (_hasActiveSearch) {
      widget.onRequireTree();
    } else if (_view == _View.base && widget.baseBookNodes == null) {
      widget.onRequireBaseBooks();
    } else if (_view == _View.categories && widget.tree == null) {
      widget.onRequireTree();
    }
  }

  void _syncBaseFacetSet() {
    _baseFacetSet = {
      for (final node in widget.baseBookNodes ?? const <BookScopeNode>[])
        node.facet,
    };
  }

  @override
  void dispose() {
    widget.searchController.removeListener(_onQueryChanged);
    _scrollController.dispose();
    _hoveredRow.dispose();
    _touchInput.dispose();
    super.dispose();
  }

  String get _normalizedQuery =>
      normalizeFindQuery(widget.searchController.text);
  bool get _hasActiveSearch => _normalizedQuery.length >= _minSearchQueryLength;

  Set<String> get _categoryPart => _cachedCategoryPart ??= _selection
      .where((facet) => !FacetHelper.isDimensionFacet(facet))
      .toSet();

  Set<String> get _categoryAncestors => _cachedCategoryAncestors ??=
      ScopeTree.ancestorsOfSelectedFacets(_categoryPart);

  void _replaceSelection(Set<String> next) {
    _selection = next;
    _cachedCategoryPart = null;
    _cachedCategoryAncestors = null;
  }

  Set<String> get _dimensionPart =>
      FacetHelper.dimensionFacetsOf(_selection).toSet();

  void _onQueryChanged() {
    setState(() => _highlight = 0);
    if (_hasActiveSearch) widget.onRequireTree();
    _fetchAuthors();
  }

  Future<void> _fetchAuthors() async {
    if (!_hasActiveSearch) {
      if (_authorResults.isNotEmpty) setState(() => _authorResults = const []);
      return;
    }
    final requestId = ++_authorRequestId;
    final repo = SqliteDataProvider.instance.repository;
    if (repo == null) return;
    try {
      final names = await repo.searchAuthorNames(
        widget.searchController.text.trim(),
        limit: _authorSuggestionsLimit,
      );
      if (!mounted || requestId != _authorRequestId) return;
      setState(() => _authorResults = names);
    } catch (_) {
      if (!mounted || requestId != _authorRequestId) return;
      setState(() => _authorResults = const []);
    }
  }

  void _apply(Set<String> next) {
    setState(() => _replaceSelection(next));
    widget.onChanged(Set<String>.from(next));
    widget.onKeepFocus();
  }

  void _setCategorySelection(Set<String> nextCategory) {
    _apply({...nextCategory, ..._dimensionPart});
  }

  void _toggleCategoryFacet(String facet, bool select) {
    final tree = widget.tree;
    if (tree == null) return;
    final categoryPart = Set<String>.of(_categoryPart);
    final nextCategory = select
        ? tree.selectFacet(facet, categoryPart)
        : tree.deselectFacet(facet, categoryPart);
    _setCategorySelection(nextCategory);
  }

  void _toggleDimension(String facet, bool select) {
    final next = Set<String>.from(_selection);
    if (select) {
      next.add(facet);
    } else {
      next.remove(facet);
    }
    _apply(next);
  }

  /// מסיר את כל הסימונים (כולל "כל הספרים") — מאפשר לבחור למשל רק ספר יסוד אחד.
  void _clearAll() => _apply(<String>{});

  /// בחירת "רק" — הבחירה מוחלפת ב-[facet] בלבד.
  void _selectOnly(String facet) => _apply({facet});

  /// כל ספרי היסוד תחת [folderFacet], בסדר הספרייה.
  List<BookScopeNode> _baseUnder(String folderFacet) => [
    for (final n in widget.baseBookNodes ?? const <BookScopeNode>[])
      if (n.facet.startsWith('$folderFacet/')) n,
  ];

  // ── ניווט drill-down ─────────────────────────────────────────────────────

  void _drillInto(ScopeNode node) {
    setState(() {
      _stack.add(node);
      _highlight = 0;
    });
  }

  void _enterView(_View view) {
    if (view == _View.base) {
      widget.onRequireBaseBooks();
    } else if (view == _View.categories) {
      widget.onRequireTree();
    }
    setState(() {
      _view = view;
      _stack.clear();
      _highlight = 0;
    });
  }

  void _goToDepth(int depth) {
    setState(() {
      _stack.removeRange(depth, _stack.length);
      _highlight = 0;
    });
  }

  /// חזרה רמה אחת. מחזיר false אם כבר בשורש (הכפתור יסגור אז את התפריט).
  bool goBack() {
    if (_view == _View.root) return false;
    setState(() {
      if (_stack.isNotEmpty) {
        _stack.removeLast();
      } else {
        _view = _View.root;
      }
      _highlight = 0;
    });
    return true;
  }

  // ── ניווט מקלדת ──────────────────────────────────────────────────────────

  List<int> _selectableIndices(List<_MenuItem> items) => [
    for (var i = 0; i < items.length; i++)
      if (items[i].isEnabled) i,
    if (_canSaveCurrent) _saveRowIndex,
  ];

  void moveHighlight(int delta) {
    final selectable = _selectableIndices(_currentContentItems());
    if (selectable.isEmpty) return;
    final pos = selectable.indexOf(_highlight);
    final nextPos = (pos < 0 ? 0 : pos + delta).clamp(0, selectable.length - 1);
    setState(() => _highlight = selectable[nextPos]);
    _scrollToHighlight();
  }

  _MenuItem? _highlightedItem() {
    if (_highlight == _saveRowIndex) return _saveItem();
    final items = _currentContentItems();
    return _highlight >= 0 && _highlight < items.length
        ? items[_highlight]
        : null;
  }

  void activateHighlight() {
    final item = _highlightedItem();
    if (item == null) return;
    if (item.isDrill) {
      item.onDrill!();
    } else if (item.check == null && item.onTap != null) {
      item.onTap!();
    } else {
      item.onToggle?.call(!(item.check ?? false));
    }
  }

  void toggleHighlight() {
    final item = _highlightedItem();
    if (item == null) return;
    if (_highlight == _saveRowIndex) {
      item.onTap?.call();
    } else {
      item.onToggle?.call(!(item.check ?? false));
    }
  }

  void _scrollToHighlight() {
    if (!_scrollController.hasClients || _highlight == _saveRowIndex) {
      return;
    }
    final target = _highlight * _rowHeight;
    final min = _scrollController.position.minScrollExtent;
    final max = _scrollController.position.maxScrollExtent;
    AppMotion.scrollPosition(
      _scrollController.position,
      (target - _rowHeight).clamp(min, max),
      AppTokens.animFast,
      curve: Curves.easeOut,
    );
  }

  // ── בניית הפריטים לפי המצב ────────────────────────────────────────────────

  bool get _canSaveCurrent {
    final categories = _categoryPart;
    return _selection.length > categories.length ||
        (categories.isNotEmpty && !categories.contains('/'));
  }

  _MenuItem _saveItem() {
    final canSave = _canSaveCurrent;
    return _MenuItem(
      label: context.settingsText('שמור את הבחירה הנוכחית…'),
      subtitle: canSave
          ? ''
          : context.settingsText('בחרו ספרים או מסנן כדי לשמור קבוצה בשם'),
      icon: FluentIcons.save_24_regular,
      check: null,
      onTap: canSave ? widget.onSaveCurrent : null,
    );
  }

  List<_MenuItem> _currentContentItems() {
    if (_hasActiveSearch) {
      return widget.tree == null ? const [] : _searchItems();
    }
    switch (_view) {
      case _View.root:
        return _rootItems();
      case _View.categories:
        return widget.tree == null ? const [] : _categoryLevelItems();
      case _View.base:
        return widget.tree == null || widget.baseBookNodes == null
            ? const []
            : _baseLevelItems();
    }
  }

  _MenuItem _bookItem(BookScopeNode node) {
    final tree = widget.tree!;
    return _MenuItem(
      label: node.title,
      subtitle: node.subtitle,
      icon: OtzariaIcons.book_24_regular,
      useRtlIcon: true,
      check: tree.isFacetCovered(node.facet, _categoryPart),
      onToggle: (v) => _toggleCategoryFacet(node.facet, v),
    );
  }

  _MenuItem _folderItem(ScopeNode node) {
    final tree = widget.tree!;
    return _MenuItem(
      label: node.title,
      icon: FluentIcons.folder_24_regular,
      // סימון תיקיה בוחר את התיקיה כולה; לחיצה על השורה נכנסת פנימה (מעבר מסך).
      check: tree.categoryCheckState(
        node.facet,
        _categoryPart,
        selectedAncestors: _categoryAncestors,
      ),
      onToggle: (v) => _toggleCategoryFacet(node.facet, v),
      onDrill: () => _drillInto(node),
    );
  }

  /// רמת "כל הספרים": ילדי הרמה הנוכחית, עם קיפול שרשרת ילד-יחיד.
  List<_MenuItem> _categoryLevelItems() {
    final tree = widget.tree!;
    final nodes = _stack.isEmpty
        ? tree.visibleChildren(null)
        : tree.expandedChildren(_stack.last);
    final out = <_MenuItem>[];
    for (final node in nodes) {
      if (node is BookScopeNode) {
        out.add(_bookItem(node));
        continue;
      }
      final single = tree.singleBookOf(node);
      out.add(single != null ? _bookItem(single) : _folderItem(node));
    }
    return out;
  }

  /// רמת "ספרי יסוד": בשורש — תיקיות ראשיות עם ספרי יסוד; בתוך תיקיה — רשימה
  /// שטוחה של *כל* ספרי היסוד שתחתיה (ללא ירידה לתת-תיקיות).
  List<_MenuItem> _baseLevelItems() {
    final tree = widget.tree!;
    if (_stack.isNotEmpty) {
      return [
        for (final book in _baseUnder(_stack.last.facet)) _bookItem(book),
      ];
    }
    final out = <_MenuItem>[];
    for (final top in tree.visibleChildren(
      null,
      onlyBooks: _baseFacetSet,
    )) {
      final single = tree.singleBookOf(top, onlyBooks: _baseFacetSet);
      out.add(single != null ? _bookItem(single) : _folderItem(top));
    }
    return out;
  }

  _MenuItem _savedScopeItem(SavedSearchScope scope, {required bool canUpdate}) {
    final isCurrent =
        scope.facets.length == _selection.length &&
        scope.facets.containsAll(_selection);
    return _MenuItem(
      label: scope.name,
      icon: FluentIcons.bookmark_24_regular,
      check: isCurrent,
      onToggle: (v) => v ? _apply(Set.of(scope.facets)) : _clearAll(),
      onUpdate: canUpdate && !isCurrent
          ? () => widget.onUpdateSaved(scope.name)
          : null,
      onDelete: () => widget.onDeleteSaved(scope.name),
    );
  }

  List<_MenuItem> _rootItems() {
    final categoryPart = _categoryPart;
    // "נקה הכל" פעיל רק כשיש צמצום כלשהו (קטגוריה או ממד). השורה קיימת
    // תמיד: הופעתה בסימון הראשון דחפה את כל השורות מתחת לסמן (issue #7117).
    final isEverything = !_canSaveCurrent;
    // התיבה משקפת את חלק הקטגוריות בלבד, בעקביות עם התיקיות שבמסך הפנימי:
    // סט ריק = לא מסומן (אף שחיפוש בלי שום סינון עדיין רץ על הכול).
    final hasAllCategories = categoryPart.contains('/');
    final hasPartialCategories = categoryPart.isNotEmpty && !hasAllCategories;
    final baseSelected = _selection.contains(FacetHelper.baseDimensionFacet);

    return [
      _MenuItem(
        label: 'נקה הכל',
        icon: FluentIcons.arrow_reset_24_regular,
        check: null,
        onTap: isEverything ? null : _clearAll,
      ),
      _MenuItem(
        label: 'כל הספרים',
        icon: FluentIcons.library_24_regular,
        check: hasAllCategories ? true : (hasPartialCategories ? null : false),
        onToggle: (v) => _setCategorySelection(v ? {'/'} : {}),
        onDrill: () => _enterView(_View.categories),
      ),
      _MenuItem(
        label: 'ספרי יסוד',
        icon: OtzariaIcons.book_star_24_regular,
        useRtlIcon: true,
        check: baseSelected,
        onToggle: (v) => _toggleDimension(FacetHelper.baseDimensionFacet, v),
        onDrill: () => _enterView(_View.base),
      ),
      const _MenuItem.header('תקופה'),
      for (final era in _eraNames)
        _MenuItem(
          label: era,
          icon: OtzariaIcons.calendar_24_regular,
          useRtlIcon: true,
          check: _selection.contains(FacetHelper.buildEraFacet(era)),
          onToggle: (v) => _toggleDimension(FacetHelper.buildEraFacet(era), v),
        ),
      if (widget.savedScopes.isNotEmpty)
        _MenuItem.header(context.settingsText('היקפים שמורים')),
      for (final scope in widget.savedScopes)
        _savedScopeItem(scope, canUpdate: !isEverything),
    ];
  }

  List<_MenuItem> _searchItems() {
    final tree = widget.tree!;
    final query = _normalizedQuery;
    final aliasRevision = AcronymsCache.instance.revision;
    final categoryPart = _categoryPart;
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
    final treeResults = search.results;
    final eraMatches = [
      for (final era in _eraNames)
        if (normalizeFindText(era).contains(query)) era,
    ];
    return [
      // ברירת המחדל ("כל הספרייה") מסמנת את כל התוצאות — בלי שורה זו הדרך
      // היחידה לצמצם היא הורדת סימון שורה-שורה (issue #933).
      if (treeResults.isEmpty && _selection.isNotEmpty)
        _MenuItem(
          label: 'נקה הכל',
          icon: FluentIcons.arrow_reset_24_regular,
          check: null,
          onTap: _clearAll,
        ),
      if (treeResults.isNotEmpty) ?_matchesToggleItem(tree, treeResults),
      for (final author in _authorResults)
        _MenuItem(
          label: author,
          subtitle: 'מחבר',
          icon: OtzariaIcons.person_24_regular,
          check: _selection.contains(FacetHelper.buildAuthorFacet(author)),
          onToggle: (v) =>
              _toggleDimension(FacetHelper.buildAuthorFacet(author), v),
          onOnly: () => _selectOnly(FacetHelper.buildAuthorFacet(author)),
        ),
      for (final era in eraMatches)
        _MenuItem(
          label: era,
          subtitle: 'תקופה',
          icon: OtzariaIcons.calendar_24_regular,
          useRtlIcon: true,
          check: _selection.contains(FacetHelper.buildEraFacet(era)),
          onToggle: (v) => _toggleDimension(FacetHelper.buildEraFacet(era), v),
          onOnly: () => _selectOnly(FacetHelper.buildEraFacet(era)),
        ),
      for (final item in treeResults)
        _MenuItem(
          label: item.title,
          subtitle: item.subtitle,
          icon: item.isBook
              ? OtzariaIcons.book_24_regular
              : FluentIcons.folder_24_regular,
          useRtlIcon: item.isBook,
          check: tree.isFacetCovered(item.facet, categoryPart),
          onToggle: (v) => _toggleCategoryFacet(item.facet, v),
          onOnly: () => _selectOnly(item.facet),
        ),
    ];
  }

  /// שורה אחת לכל הספרים והתיקיות שנמצאו (#6944, Nathaniel-260): כשאחד
  /// מהם מסומן — "נקה הכל", שמנקה רק אותם והשאר נשאר מסומן; כשאף אחד לא —
  /// "בחר הכל" (רק כשיש יותר מתוצאה אחת: לאחת יש תיבה משלה).
  _MenuItem? _matchesToggleItem(
    ScopeTree tree,
    List<ScopeSearchResultItem> matches,
  ) {
    final facets = [for (final item in matches) item.facet];
    final categoryPart = _categoryPart;
    final ancestors = _categoryAncestors;
    final anySelected = facets.any(
      (facet) =>
          tree.categoryCheckState(
            facet,
            categoryPart,
            selectedAncestors: ancestors,
          ) !=
          false,
    );
    if (anySelected) {
      return _MenuItem(
        label: 'נקה הכל',
        icon: FluentIcons.arrow_reset_24_regular,
        check: null,
        onTap: () => _setCategorySelection(
          tree.deselectFacets(facets, Set<String>.of(categoryPart)),
        ),
      );
    }
    if (facets.length < 2) return null;
    return _MenuItem(
      label: 'בחר הכל',
      icon: FluentIcons.checkbox_checked_24_regular,
      check: null,
      onTap: () => _setCategorySelection(
        tree.selectFacets(facets, Set<String>.of(categoryPart)),
      ),
    );
  }

  // ── בנייה ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final items = _currentContentItems();
    final waitingForTree =
        (_hasActiveSearch || _view != _View.root) && widget.tree == null;
    final waitingForBaseBooks =
        !_hasActiveSearch &&
        _view == _View.base &&
        widget.baseBookNodes == null;
    final selectable = _selectableIndices(items);
    if (selectable.isNotEmpty && !selectable.contains(_highlight)) {
      _highlight = selectable.first;
    }

    final showBreadcrumb = !_hasActiveSearch && _view != _View.root;
    final showsList =
        !waitingForTree && !waitingForBaseBooks && items.isNotEmpty;

    return Listener(
      onPointerDown: _onPointer,
      onPointerHover: _onPointer,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showBreadcrumb) _buildBreadcrumb(context),
          Flexible(
            child: waitingForTree || waitingForBaseBooks
                ? const Center(child: CircularProgressIndicator())
                : items.isEmpty
                ? _buildEmpty(context)
                : NotificationListener<ScrollMetricsNotification>(
                    onNotification: _onListMetrics,
                    child: SuperListView.builder(
                      controller: _scrollController,
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: items.length,
                      itemBuilder: (context, index) =>
                          _buildRow(context, items[index], index),
                    ),
                  ),
          ),
          const Divider(height: 1),
          Padding(
            padding: showsList ? _listInset : EdgeInsetsDirectional.zero,
            child: _buildRow(
              context,
              _saveItem(),
              _saveRowIndex,
              isFooter: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Text(
        _hasActiveSearch ? 'לא נמצאו תוצאות' : 'אין פריטים',
        style: TextStyle(color: colorScheme.onSurfaceVariant),
      ),
    );
  }

  Widget _buildBreadcrumb(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final root = _view == _View.base ? 'ספרי יסוד' : 'כל הספרים';
    final trail = [root, for (final node in _stack) node.title];

    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colorScheme.outlineVariant)),
      ),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(FluentIcons.arrow_left_24_regular, size: 20),
            tooltip: 'חזרה',
            visualDensity: VisualDensity.compact,
            onPressed: goBack,
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: Row(
                children: [
                  for (var i = 0; i < trail.length; i++) ...[
                    if (i > 0)
                      Icon(
                        FluentIcons.chevron_left_16_regular,
                        size: 14,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    // הקודמים קישורים; המיקום הנוכחי טקסט, לא כפתור.
                    if (i == trail.length - 1)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppTokens.spaceSM,
                          vertical: AppTokens.spaceXS,
                        ),
                        child: Text(
                          trail[i],
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: colorScheme.onSurface,
                              ),
                        ),
                      )
                    else
                      ActionButton.inline(
                        text: trail[i],
                        onPressed: () => _goToDepth(i),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(BuildContext context, String text) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(
        children: [
          Text(
            text,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: colorScheme.primary,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Divider(height: 1, color: colorScheme.outlineVariant),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(
    BuildContext context,
    _MenuItem item,
    int index, {
    bool isFooter = false,
  }) {
    if (item.isHeader) return _buildSectionHeader(context, item.label);
    final colorScheme = Theme.of(context).colorScheme;
    final highlighted = item.isEnabled && index == _highlight;
    final isFolder =
        item.icon == FluentIcons.folder_24_regular ||
        item.icon == FluentIcons.library_24_regular ||
        item.icon == OtzariaIcons.book_star_24_regular;
    final iconColor = !item.isEnabled
        ? Theme.of(context).disabledColor
        : isFolder
        ? colorScheme.primary
        : colorScheme.onSurfaceVariant;
    final icon = item.icon == null
        ? null
        : item.useRtlIcon
        ? RtlIcon(item.icon!, size: AppTokens.iconSM, color: iconColor)
        : Icon(item.icon, size: AppTokens.iconSM, color: iconColor);

    void onRowTap() {
      if (item.isDrill) {
        item.onDrill!();
      } else if (item.check == null && item.onTap != null) {
        item.onTap!();
      } else {
        item.onToggle?.call(!(item.check ?? false));
      }
    }

    // במגע אין hover — "רק" מוצג תמיד; בעכבר הוא נחשף בריחוף או בניווט מקלדת.

    final row = InkWell(
      canRequestFocus: false,
      onTap: item.isEnabled ? onRowTap : null,
      onHover: (hovering) {
        if (hovering) {
          _hoveredRow.value = index;
        } else if (_hoveredRow.value == index) {
          _hoveredRow.value = -1;
        }
      },
      child: Container(
        constraints: BoxConstraints(
          minHeight: isFooter
              ? math.max(_rowHeight, AppDensity.minTapTarget(context))
              : _rowHeight,
        ),
        decoration: highlighted
            ? BoxDecoration(color: AppSurfaces.focusedRow(colorScheme))
            : null,
        foregroundDecoration: highlighted
            ? AppSurfaces.focusRingDecoration(colorScheme)
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Row(
          children: [
            // check==null עם onToggle = מצב ביניים (tristate); בלי onToggle
            // זו שורת פעולה (כמו "נקה הכל") שאין לה תיבה.
            if (item.onToggle != null)
              SizedBox(
                width: 28,
                height: 28,
                child: Checkbox(
                  value: item.check,
                  tristate: true,
                  onChanged: (_) {
                    item.onToggle?.call(!(item.check ?? false));
                    widget.onKeepFocus();
                  },
                ),
              )
            else if (isFooter)
              SizedBox(width: 28, child: Center(child: icon))
            else
              const SizedBox(width: 28),
            const SizedBox(width: 2),
            if (icon != null) ...[
              isFooter ? const SizedBox(width: AppTokens.iconSM) : icon,
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.label,
                    style: isFooter
                        ? Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: item.isEnabled
                                ? colorScheme.onSurface
                                : Theme.of(context).disabledColor,
                          )
                        : TextStyle(
                            fontSize: 14,
                            color: item.isEnabled
                                ? colorScheme.onSurface
                                : Theme.of(context).disabledColor,
                          ),
                    maxLines: isFooter ? null : 1,
                    overflow: isFooter
                        ? TextOverflow.clip
                        : TextOverflow.ellipsis,
                  ),
                  if (item.subtitle.isNotEmpty)
                    Text(
                      item.subtitle,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                      maxLines: isFooter ? null : 1,
                      overflow: isFooter
                          ? TextOverflow.clip
                          : TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            if (item.onOnly != null)
              ListenableBuilder(
                listenable: Listenable.merge([_hoveredRow, _touchInput]),
                builder: (context, onlyButton) =>
                    highlighted ||
                        _touchInput.value ||
                        _hoveredRow.value == index
                    ? onlyButton!
                    : const SizedBox.shrink(),
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: 4),
                  child: ActionButton.inline(
                    text: 'רק',
                    tooltip: 'בחר רק את זה',
                    onPressed: () {
                      item.onOnly!();
                      widget.onKeepFocus();
                    },
                  ),
                ),
              ),
            if (item.onUpdate != null)
              AppIconButton(
                size: AppIconButtonSize.small,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                icon: const Icon(FluentIcons.arrow_sync_24_regular),
                tooltip: context.settingsText('עדכן לפי הבחירה הנוכחית'),
                onPressed: () {
                  item.onUpdate!();
                  widget.onKeepFocus();
                },
              ),
            if (item.onDelete != null)
              AppIconButton(
                size: AppIconButtonSize.small,
                // בגובה השורה (_rowHeight), כמו שאר השורות בתפריט.
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                icon: const Icon(FluentIcons.delete_24_regular),
                tooltip: context.settingsText('מחק היקף שמור'),
                onPressed: () {
                  item.onDelete!();
                  widget.onKeepFocus();
                },
              ),
            if (item.isDrill) ...[
              const SizedBox(width: 4),
              // בכיוון RTL מתהפך ומצביע שמאלה — כיוון הכניסה פנימה.
              Icon(
                FluentIcons.chevron_right_24_regular,
                size: AppTokens.iconSM,
                color: colorScheme.onSurfaceVariant,
              ),
            ],
          ],
        ),
      ),
    );
    return isFooter
        ? Semantics(button: true, enabled: item.isEnabled, child: row)
        : row;
  }
}
