import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:otzaria/book_common/utils/category_settings_utils.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:otzaria/models/book_source.dart';
import 'package:otzaria/theme/app_tokens.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:otzaria/settings/engine/app_settings_store.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/l10n/settings_l10n_exports.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_commentary_selection.dart';
import 'package:otzaria/text_book/view/page_shape/page_shape_commentary_font_slider.dart';
import 'package:otzaria/text_book/view/page_shape/utils/page_shape_settings_manager.dart';
import 'package:otzaria/book_common/models/commentator_group.dart';
import 'package:otzaria/tabs/models/tab_page_shape_layout.dart';
import 'package:otzaria/book_common/utils/commentator_group_builder.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' show splitByEra;
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/dialogs/dialogs_exports.dart';
import 'package:otzaria/widgets/controls/segmented_control.dart';
import 'package:otzaria/widgets/misc/app_menu_exports.dart';
import 'package:otzaria/settings/widgets/settings_widgets_exports.dart';

/// סוג שמירת הגדרות מפרשים
enum CommentatorSaveScope {
  book, // לספר הנוכחי בלבד
  workspace, // לספר הנוכחי בשולחן העבודה הנוכחי בלבד
  category, // לכל הספרים בקטגוריה
  tab, // ללשונית הנוכחית בלבד, בלי לגעת בהגדרות המשותפות
}

/// ערך פנימי שמייצג "ללא מפרש" כפריט נבחר בתפריט (מומר ל-null בשמירה).
const String _noneCommentatorValue = '__NONE__';

/// תוכן פאנל הגדרות צורת הדף - בחירת מפרשים לכל מיקום.
/// מוצג בתוך [ContextOverlayPanel] (שמספק כותרת, כפתור סגירה וגלילה),
/// כדי שכל שינוי יוחל על המסך בעדכון חי.
class PageShapeSettingsPanel extends StatefulWidget {
  final List<String> availableCommentators;
  final Map<String, int> commentatorDeathYears;
  final String bookTitle;
  final String? heCategories; // קטגוריות הספר

  /// המקור של הספר — מפרשי מסד מצורף מסווגים לפי הדורות של המסד שלו.
  final BookSource bookSource;
  final String? currentLeft;
  final String? currentRight;
  final String? currentBottom;
  final String? currentBottomRight;

  /// טור שמוצגת בו ברירת המחדל במקום מפרש בלי קישורים לספר → המפרש השמור,
  /// שנשמר בחזרה כל עוד הטור לא שונה כאן (#7699).
  final Map<String, String> replacedCommentators;
  final String? currentWorkspaceId;
  final int configurationGeneration;
  final bool? applyTextMaxWidth;

  /// מפרשי-על שאפשר להציג בטור יחיד: מפרש-על ← המפרש שעליו הוא מפרש.
  final Map<String, String> superCommentatorParents;

  /// נקרא אחרי כל שמירת שינוי, כדי שהמסך יתעדכן מיידית (עדכון חי).
  final VoidCallback? onSettingsChanged;

  /// נקרא אחרי איפוס בחירת המפרשים, כדי שהמסך יטען מחדש את ברירות המחדל.
  final VoidCallback? onReset;

  /// בחירת הלשונית; כשהיא קיימת אפשר לשמור את המפרשים ללשונית זו בלבד.
  final TabPageShapeLayout? tabLayout;

  const PageShapeSettingsPanel({
    super.key,
    required this.availableCommentators,
    this.commentatorDeathYears = const {},
    required this.bookTitle,
    this.heCategories,
    this.bookSource = BookSource.official,
    this.currentLeft,
    this.currentRight,
    this.currentBottom,
    this.currentBottomRight,
    this.replacedCommentators = const {},
    this.currentWorkspaceId,
    this.configurationGeneration = 0,
    this.applyTextMaxWidth,
    this.superCommentatorParents = const {},
    this.onSettingsChanged,
    this.onReset,
    this.tabLayout,
  });

  @override
  State<PageShapeSettingsPanel> createState() => _PageShapeSettingsPanelState();
}

class _PageShapeSettingsPanelState extends State<PageShapeSettingsPanel> {
  String? _leftCommentator;
  String? _rightCommentatorSelection;
  String? _rightSingleCommentator;
  String? _bottomCommentator;
  String? _bottomRightCommentator;
  String _bottomFontFamily = AppFonts.defaultFont;
  bool _applyTextMaxWidth = PageShapeSettingsManager.getApplyTextMaxWidth();
  List<CommentatorGroup> _groups = [];
  bool _isLoadingGroups = true;
  int _groupsLoadGeneration = 0;
  StreamSubscription<String>? _bookSortOrderSubscription;
  bool _highlightRelatedCommentators = false;
  Map<String, bool> _columnVisibility = {
    'left': true,
    'right': true,
    'bottom': true,
    'bottomRight': true,
  };

  PageShapeDisplaySettingsScope _displaySettingsScope =
      PageShapeDisplaySettingsScope.global;

  // הגדרה: היכן לשמור את בחירת המפרשים
  CommentatorSaveScope _commentatorSaveScope = CommentatorSaveScope.book;
  String? _selectedCategory; // הקטגוריה שנבחרה לשמירה
  List<String> _availableCategories = []; // רשימת הקטגוריות הזמינות

  @override
  void initState() {
    super.initState();
    _loadCurrentSettings();
    _loadCommentatorGroups();
    _bookSortOrderSubscription = Settings.changes
        .where((key) => key == SettingsRepository.keyBookSortOrder)
        .listen((_) {
          if (mounted) setState(() {});
        });
  }

  @override
  void dispose() {
    _bookSortOrderSubscription?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant PageShapeSettingsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.configurationGeneration != widget.configurationGeneration) {
      _loadCurrentSettings();
    }
    if (oldWidget.applyTextMaxWidth != widget.applyTextMaxWidth) {
      _applyTextMaxWidth =
          widget.applyTextMaxWidth ??
          PageShapeSettingsManager.getApplyTextMaxWidth();
    }
    if (oldWidget.currentLeft != widget.currentLeft) {
      _leftCommentator = widget.currentLeft;
    }
    if (oldWidget.currentRight != widget.currentRight) {
      _rightCommentatorSelection = widget.currentRight;
    }
    if (oldWidget.currentBottom != widget.currentBottom) {
      _bottomCommentator = widget.currentBottom;
    }
    if (oldWidget.currentBottomRight != widget.currentBottomRight) {
      _bottomRightCommentator = widget.currentBottomRight;
    }

    final availableChanged =
        !listEquals(
          oldWidget.availableCommentators,
          widget.availableCommentators,
        ) ||
        oldWidget.bookSource != widget.bookSource;
    if (oldWidget.currentRight != widget.currentRight || availableChanged) {
      _rightSingleCommentator = resolvePageShapeSingleCommentatorSelection(
        selection: _rightCommentatorSelection,
        availableCommentators: widget.availableCommentators,
        commentedBookTitle: widget.bookTitle,
      );
    }
    if (availableChanged) {
      _isLoadingGroups = true;
      _groups = [];
      _loadCommentatorGroups();
    }
  }

  void _loadCurrentSettings() {
    _displaySettingsScope = PageShapeSettingsManager.getDisplaySettingsScope(
      widget.bookTitle,
      workspaceId: widget.currentWorkspaceId,
    );

    // טעינת קטגוריות זמינות
    _availableCategories = PageShapeSettingsManager.parseCategories(
      widget.heCategories,
    );

    // בדיקה מאיפה נטענו הגדרות המפרשים
    final activeCategory = PageShapeSettingsManager.getActiveCategory(
      widget.heCategories,
    );
    _selectedCategory =
        activeCategory ??
        (_availableCategories.isNotEmpty ? _availableCategories.first : null);
    final tabOverride = widget.tabLayout?.localLayout;
    if (tabOverride != null) {
      _commentatorSaveScope = CommentatorSaveScope.tab;
    } else if (PageShapeSettingsManager.hasWorkspaceCommentatorConfig(
      widget.currentWorkspaceId,
      widget.bookTitle,
    )) {
      _commentatorSaveScope = CommentatorSaveScope.workspace;
    } else if (activeCategory != null &&
        PageShapeSettingsManager.loadConfiguration(widget.bookTitle) == null) {
      _commentatorSaveScope = CommentatorSaveScope.category;
    } else {
      _commentatorSaveScope = CommentatorSaveScope.book;
    }

    setState(() {
      _leftCommentator = widget.currentLeft;
      _rightCommentatorSelection = widget.currentRight;
      _rightSingleCommentator = resolvePageShapeSingleCommentatorSelection(
        selection: widget.currentRight,
        availableCommentators: widget.availableCommentators,
        commentedBookTitle: widget.bookTitle,
      );
      _bottomCommentator = widget.currentBottom;
      _bottomRightCommentator = widget.currentBottomRight;
      _bottomFontFamily =
          Settings.getValue<String>(
            SettingsRepository.keyPageShapeBottomFont,
          ) ??
          AppFonts.defaultFont;
      _applyTextMaxWidth =
          widget.applyTextMaxWidth ??
          PageShapeSettingsManager.getApplyTextMaxWidth();
      _highlightRelatedCommentators =
          PageShapeSettingsManager.getHighlightSetting(
            widget.bookTitle,
            workspaceId: widget.currentWorkspaceId,
          );
      _columnVisibility = Map.of(
        widget.tabLayout?.shown?.visibility ??
            tabOverride?.visibility ??
            PageShapeSettingsManager.getColumnVisibility(
              widget.bookTitle,
              heCategories: widget.heCategories,
              workspaceId: widget.currentWorkspaceId,
            ),
      );
    });
  }

  Future<void> _loadCommentatorGroups() async {
    final generation = ++_groupsLoadGeneration;
    final available = widget.availableCommentators;
    final eras = await splitByEra(available, source: widget.bookSource);
    final groups = buildCommentatorGroups(eras, available);

    if (mounted && generation == _groupsLoadGeneration) {
      setState(() {
        _groups = groups;
        _isLoadingGroups = false;
      });
    }
  }

  Future<void> _saveCommentatorSettings({String? changedColumn}) async {
    await _writeCommentatorSettings(changedColumn: changedColumn);
    if (mounted) widget.onSettingsChanged?.call();
  }

  Future<void> _writeCommentatorSettings({String? changedColumn}) async {
    String? stored(String column, String? value, String? shown) =>
        column != changedColumn && value == shown
        ? widget.replacedCommentators[column] ?? value
        : value;
    final config = {
      'left': stored('left', _leftCommentator, widget.currentLeft),
      'right': stored(
        'right',
        _rightCommentatorSelection,
        widget.currentRight,
      ),
      'bottom': stored('bottom', _bottomCommentator, widget.currentBottom),
      'bottomRight': stored(
        'bottomRight',
        _bottomRightCommentator,
        widget.currentBottomRight,
      ),
    };

    if (_commentatorSaveScope == CommentatorSaveScope.tab &&
        widget.tabLayout != null) {
      widget.tabLayout!.setOverride(
        PageShapeTabLayout(
          commentators: config,
          visibility: _columnVisibility,
        ),
      );
    } else if (_commentatorSaveScope == CommentatorSaveScope.workspace &&
        _hasWorkspace) {
      // שמירה לספר בשולחן העבודה הנוכחי - בלי לגעת בהגדרת הספר, כדי
      // ששולחנות עבודה אחרים ימשיכו לראות את הבחירה שלהם.
      await PageShapeSettingsManager.saveConfiguration(
        widget.bookTitle,
        config,
        saveToWorkspaceId: widget.currentWorkspaceId,
        columnVisibility: _columnVisibility,
      );
    } else if (_commentatorSaveScope == CommentatorSaveScope.category &&
        _selectedCategory != null) {
      // שמירה לקטגוריה
      await PageShapeSettingsManager.saveConfiguration(
        widget.bookTitle,
        config,
        saveToCategory: _selectedCategory,
        columnVisibility: _columnVisibility,
      );
      // מחיקת הגדרות מפרשים ספציפיות לספר אם יש
      await PageShapeSettingsManager.resetBookCommentatorConfig(
        widget.bookTitle,
      );
    } else {
      // שמירה לספר ספציפי
      await PageShapeSettingsManager.saveConfiguration(
        widget.bookTitle,
        config,
        columnVisibility: _columnVisibility,
      );
    }
  }

  Future<void> _saveHighlightSetting() async {
    final highlight = _highlightRelatedCommentators;
    final scope = _displaySettingsScope;
    if (_commentatorSaveScope != CommentatorSaveScope.tab) {
      await _writeCommentatorSettings();
    }
    await PageShapeSettingsManager.saveHighlightSetting(
      widget.bookTitle,
      highlight,
      scope: scope,
      workspaceId: widget.currentWorkspaceId,
    );

    if (mounted) widget.onSettingsChanged?.call();
  }

  void _onCommentatorChanged(
    String? value,
    void Function(String?) setter, {
    String? visibilityKey,
  }) {
    if (value != null &&
        !widget.availableCommentators.contains(value) &&
        !widget.superCommentatorParents.containsKey(value)) {
      return;
    }
    setState(() {
      setter(value);
      // אם בחרו מפרש והטור מוסתר - הצג אותו אוטומטית
      if (value != null &&
          visibilityKey != null &&
          _columnVisibility[visibilityKey] == false) {
        _columnVisibility[visibilityKey] = true;
      }
    });
    _saveCommentatorSettings(changedColumn: visibilityKey);
  }

  Future<void> _onFontChanged(String value) async {
    setState(() {
      _bottomFontFamily = value;
    });
    // גופן מערכת (שאינו מוטמע באפליקציה) חייב להיטען לפני השמירה,
    // אחרת העדכון החי יציג fallback במקום הגופן שנבחר.
    await AppFonts.ensureFontLoaded(value);
    if (_bottomFontFamily != value) return;
    if (_commentatorSaveScope != CommentatorSaveScope.tab) {
      await _writeCommentatorSettings();
    }
    if (_bottomFontFamily != value) return;
    await Settings.setValue<String>(
      SettingsRepository.keyPageShapeBottomFont,
      value,
    );
    if (mounted) widget.onSettingsChanged?.call();
  }

  Future<void> _onApplyTextMaxWidthChanged(bool value) async {
    setState(() {
      _applyTextMaxWidth = value;
    });
    await PageShapeSettingsManager.saveApplyTextMaxWidth(value);
    if (mounted) widget.onSettingsChanged?.call();
  }

  void _toggleColumnVisibility(String column, bool visible) {
    setState(() {
      _columnVisibility[column] = visible;
    });
    _saveCommentatorSettings();
  }

  Future<void> _onDisplayScopeChanged(
    PageShapeDisplaySettingsScope scope,
  ) async {
    if (scope == _displaySettingsScope) return;

    if (scope == PageShapeDisplaySettingsScope.global) {
      final confirm = await showWarningDialog(
        context: context,
        title: 'חזרה להגדרות גלובליות',
        content: 'האם לאפס את הגדרות התצוגה המקומיות ולחזור להגדרות הגלובליות?',
        confirmText: 'אפס',
      );
      if (mounted && confirm == true) {
        await _resetDisplaySettingsToGlobal();
      }
      return;
    }

    if (scope == PageShapeDisplaySettingsScope.workspace) {
      await PageShapeSettingsManager.resetBookDisplaySettings(
        widget.bookTitle,
      );
    }

    if (!mounted) return;
    setState(() {
      _displaySettingsScope = scope;
    });
    await _saveHighlightSetting();
  }

  /// איפוס הגדרות תצוגה מקומיות וחזרה לגלובלי (לא משפיע על בחירת מפרשים)
  Future<void> _resetDisplaySettingsToGlobal() async {
    await PageShapeSettingsManager.resetBookDisplaySettings(widget.bookTitle);
    await PageShapeSettingsManager.resetWorkspaceDisplaySettings(
      widget.currentWorkspaceId,
    );
    final highlight = PageShapeSettingsManager.getHighlightSetting(
      widget.bookTitle,
    );
    if (!mounted) return;
    setState(() {
      _displaySettingsScope = PageShapeDisplaySettingsScope.global;
      _highlightRelatedCommentators = highlight;
    });
    widget.onSettingsChanged?.call();
  }

  String get _displaySettingsTitle {
    switch (_displaySettingsScope) {
      case PageShapeDisplaySettingsScope.book:
        return 'הגדרות תצוגה לספר זה';
      case PageShapeDisplaySettingsScope.workspace:
        return 'הגדרות תצוגה לשולחן עבודה זה';
      case PageShapeDisplaySettingsScope.global:
        return 'הגדרות תצוגה גלובליות';
    }
  }

  String get _displaySettingsSubtitle {
    switch (_displaySettingsScope) {
      case PageShapeDisplaySettingsScope.book:
        return 'הדגשת פרשנים קשורים תחול רק על "${widget.bookTitle}"';
      case PageShapeDisplaySettingsScope.workspace:
        return 'הדגשת פרשנים קשורים תחול רק בשולחן העבודה הנוכחי';
      case PageShapeDisplaySettingsScope.global:
        return 'הדגשת פרשנים קשורים תחול על כל הספרים';
    }
  }

  IconData get _displaySettingsIcon {
    switch (_displaySettingsScope) {
      case PageShapeDisplaySettingsScope.book:
        return OtzariaIcons.book_24_regular;
      case PageShapeDisplaySettingsScope.workspace:
        return FluentIcons.window_24_regular;
      case PageShapeDisplaySettingsScope.global:
        return FluentIcons.globe_24_regular;
    }
  }

  List<SegmentOption<CommentatorSaveScope>> get _commentatorSaveScopeOptions {
    return [
      // תמיד לספר הנוכחי — בבורר התצוגה "שולחן עבודה" חל על כל ספרי השולחן.
      SegmentOption(
        value: CommentatorSaveScope.book,
        label: context.settingsText('ספר זה'),
      ),
      if (_hasWorkspace)
        SegmentOption(
          value: CommentatorSaveScope.workspace,
          label: context.settingsText('ספר זה בשולחן'),
        ),
      if (_availableCategories.isNotEmpty)
        const SegmentOption(
          value: CommentatorSaveScope.category,
          label: 'קטגוריה',
        ),
      if (widget.tabLayout != null)
        SegmentOption(
          value: CommentatorSaveScope.tab,
          label: context.settingsText('לשונית זו'),
        ),
    ];
  }

  bool get _hasWorkspace =>
      widget.currentWorkspaceId != null &&
      widget.currentWorkspaceId!.isNotEmpty;

  String get _commentatorSaveScopeSubtitle {
    if (_commentatorSaveScope == CommentatorSaveScope.tab) {
      return context.settingsText(
        'המפרשים והטורים המוסתרים יחולו על לשונית זו בלבד',
      );
    }
    if (_commentatorSaveScope == CommentatorSaveScope.workspace) {
      return context.settingsText(
        'המפרשים והטורים המוסתרים יחולו על "{book}" בשולחן העבודה הנוכחי בלבד',
        args: {'book': widget.bookTitle},
      );
    }
    if (_commentatorSaveScope == CommentatorSaveScope.category &&
        _selectedCategory != null) {
      return context.settingsText(
        'המפרשים והטורים המוסתרים יחולו על כל ספרי "{category}"',
        args: {'category': categoryDisplayName(_selectedCategory!)},
      );
    }
    return context.settingsText(
      'המפרשים והטורים המוסתרים יחולו על "{book}" בכל שולחנות העבודה',
      args: {'book': widget.bookTitle},
    );
  }

  Future<void> _onCommentatorScopeChanged(CommentatorSaveScope scope) async {
    if (scope == _commentatorSaveScope) return;
    final tabLayout = widget.tabLayout;
    final leavingTab =
        tabLayout?.isSet == true && scope != CommentatorSaveScope.tab;
    final clearWorkspace =
        (_commentatorSaveScope == CommentatorSaveScope.workspace ||
            leavingTab) &&
        (scope == CommentatorSaveScope.book ||
            scope == CommentatorSaveScope.category);

    setState(() {
      _commentatorSaveScope = scope;
    });
    final saved = Future.wait<void>([
      _saveCommentatorSettings(),
      if (clearWorkspace)
        PageShapeSettingsManager.resetWorkspaceCommentatorConfig(
          widget.currentWorkspaceId,
          widget.bookTitle,
        ),
    ]);
    if (leavingTab) {
      await tabLayout!.inheritAfter(saved);
    } else {
      await saved;
    }
  }

  Future<void> _resetCommentators() async {
    final confirm = await showWarningDialog(
      context: context,
      title: 'איפוס הגדרות מפרשים',
      content: 'האם לאפס את הגדרות המפרשים לברירות המחדל?',
      subtitle:
          'פעולה זו תמחק את ההגדרות השמורות ותטען את המפרשים '
          'המתאימים לפי סוג הספר.',
      confirmText: 'אפס',
    );

    if (!mounted || confirm != true) return;

    if (_commentatorSaveScope == CommentatorSaveScope.tab) {
      widget.tabLayout?.setOverride(null);
    } else {
      await PageShapeSettingsManager.resetBookCommentatorConfig(
        widget.bookTitle,
      );
      await PageShapeSettingsManager.resetWorkspaceCommentatorConfig(
        widget.currentWorkspaceId,
        widget.bookTitle,
      );
    }
    if (!mounted) return;
    setState(() {
      _commentatorSaveScope = CommentatorSaveScope.book;
    });
    widget.onReset?.call();
  }

  @override
  Widget build(BuildContext context) {
    // הגלילה, הכותרת והריפוד מסופקים ע"י ContextOverlayPanel העוטף. המבנה זהה
    // ל"הגדרות תצוגת הספרים": כרטיסי SettingsCard עם שורות הגדרה.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildDisplayCard(context),
        _buildCommentatorsCard(context),
        _buildFontCard(context),
        const SizedBox(height: AppTokens.spaceLG),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: ActionButton.warningSoft(
            onPressed: _resetCommentators,
            icon: FluentIcons.arrow_reset_24_regular,
            text: 'איפוס מפרשים',
          ),
        ),
      ],
    );
  }

  /// תחום ההגדרות של התצוגה, והדגשת פרשנים ורוחב הטקסט.
  Widget _buildDisplayCard(BuildContext context) {
    return SettingsCard(
      children: [
        SettingsSegmentedTile<PageShapeDisplaySettingsScope>(
          icon: _displaySettingsIcon,
          title: _displaySettingsTitle,
          subtitle: _displaySettingsSubtitle,
          options: const [
            SegmentOption(
              value: PageShapeDisplaySettingsScope.book,
              label: 'ספר זה',
            ),
            SegmentOption(
              value: PageShapeDisplaySettingsScope.workspace,
              label: 'שולחן עבודה זה',
            ),
            SegmentOption(
              value: PageShapeDisplaySettingsScope.global,
              label: 'גלובלי',
            ),
          ],
          currentValue: _displaySettingsScope,
          onChanged: _onDisplayScopeChanged,
        ),
        SettingsSwitchTile(
          icon: OtzariaIcons.book_alef_rashi_24_regular,
          title: 'הדגש פרשנים קשורים',
          subtitle: 'הדגשת קטעים בפרשנים הקשורים לשורה שנבחרה',
          value: _highlightRelatedCommentators,
          onChanged: (value) {
            setState(() {
              _highlightRelatedCommentators = value;
            });
            _saveHighlightSetting();
          },
        ),
        SettingsSwitchTile(
          icon: FluentIcons.text_align_distributed_24_regular,
          title: context.settingsText('החל את רוחב העמוד'),
          subtitle: context.settingsText(
            'הגבלת רוחב העמוד שבהגדרות תחול גם על הדף כולו',
          ),
          value: _applyTextMaxWidth,
          onChanged: _onApplyTextMaxWidthChanged,
        ),
      ],
    );
  }

  /// היכן נשמרת בחירת המפרשים, ובחירת המפרש לכל טור.
  Widget _buildCommentatorsCard(BuildContext context) {
    final showScopeChoice = _commentatorSaveScopeOptions.length > 1;
    return SettingsCard(
      title: 'בחר מפרשים להצגה',
      subtitle: 'לחץ על סמל העין כדי להציג או להסתיר טור',
      children: [
        if (showScopeChoice)
          SettingsSegmentedTile<CommentatorSaveScope>(
            icon: FluentIcons.save_24_regular,
            title: 'שמירת בחירת מפרשים',
            subtitle: _commentatorSaveScopeSubtitle,
            options: _commentatorSaveScopeOptions,
            currentValue: _commentatorSaveScope,
            onChanged: _onCommentatorScopeChanged,
          )
        else
          SettingsActionTile.text(
            icon: FluentIcons.save_24_regular,
            title: 'שמירת בחירת מפרשים',
            subtitle: _commentatorSaveScopeSubtitle,
          ),
        if (_commentatorSaveScope == CommentatorSaveScope.category &&
            _availableCategories.isNotEmpty)
          SettingsDropdownTile<String>(
            icon: FluentIcons.folder_24_regular,
            title: 'בחר קטגוריה',
            value: _selectedCategory,
            entries: _availableCategories
                .map(
                  (category) => AppMenuEntry<String>(
                    value: category,
                    label: categoryDisplayName(category),
                  ),
                )
                .toList(),
            onSelected: (value) {
              if (value != null) {
                setState(() {
                  _selectedCategory = value;
                });
                _saveCommentatorSettings();
              }
            },
          ),
        _buildCommentatorDropdown(
          label: 'מפרש ימני',
          includeSuperCommentators: true,
          value: _leftCommentator,
          onChanged: (value) => _onCommentatorChanged(
            value,
            (v) => _leftCommentator = v,
            visibilityKey: 'left',
          ),
          visibilityKey: 'left',
        ),
        _buildCommentatorDropdown(
          label: 'מפרש שמאלי',
          value: _rightSingleCommentator,
          onChanged: (value) {
            _onCommentatorChanged(
              value,
              (v) {
                _rightSingleCommentator = v;
                _rightCommentatorSelection = v;
              },
              visibilityKey: 'right',
            );
          },
          visibilityKey: 'right',
        ),
        _buildCommentatorDropdown(
          label: 'מפרש תחתון',
          includeSuperCommentators: true,
          value: _bottomCommentator,
          onChanged: (value) => _onCommentatorChanged(
            value,
            (v) => _bottomCommentator = v,
            visibilityKey: 'bottom',
          ),
          visibilityKey: 'bottom',
        ),
        _buildCommentatorDropdown(
          label: 'מפרש תחתון נוסף',
          includeSuperCommentators: true,
          value: _bottomRightCommentator,
          onChanged: (value) => _onCommentatorChanged(
            value,
            (v) => _bottomRightCommentator = v,
            visibilityKey: 'bottomRight',
          ),
          visibilityKey: 'bottomRight',
        ),
      ],
    );
  }

  /// גודל וגופן המפרשים, באותן שורות כמו "הגדרות גופן ועיצוב" בהגדרות התצוגה.
  Widget _buildFontCard(BuildContext context) {
    return SettingsCard(
      title: 'גופן ועיצוב מפרשים',
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppTokens.spaceMD,
            vertical: AppTokens.spaceSMD,
          ),
          child: PageShapeCommentaryFontSizeSlider(
            title: 'גודל גופן מפרשים',
            onSaved: widget.onSettingsChanged,
          ),
        ),
        SettingsActionTile.text(
          icon: OtzariaIcons.beit_behind_alef_24_filled,
          title: 'גופן מפרשים תחתונים',
          stacked: true,
          actions: [
            SizedBox(
              width: double.infinity,
              child: FontDropdownField(
                value: _bottomFontFamily,
                onChanged: _onFontChanged,
              ),
            ),
          ],
        ),
      ],
    );
  }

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
