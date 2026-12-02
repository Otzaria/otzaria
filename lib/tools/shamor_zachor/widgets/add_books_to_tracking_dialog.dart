import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:positioned_sliver_list/positioned_sliver_list.dart'
    show SuperListView;
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/widgets/layout/meta_chip.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/messages/tools_messages.dart';
import 'package:otzaria/data/constants/database_constants.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/settings/dialogs/list_dialog_frame.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/misc/rtl_icon.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';

import '../providers/shamor_zachor_data_provider.dart';

import 'package:otzaria/widgets/layout/app_card.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';

/// פותח דיאלוג לבחירת ספרים מעץ הספרייה והוספתם למעקב בשמור וזכור.
///
/// [dataProvider] מועבר במפורש, כך שהדיאלוג אינו תלוי ב־Provider שמעליו.
Future<void> showAddBooksToTrackingDialog({
  required BuildContext context,
  required ShamorZachorDataProvider dataProvider,
}) {
  return showDialogUntilTornDown<void>(
    context: context,
    builder: (_) => AddBooksToTrackingDialog(dataProvider: dataProvider),
  );
}

/// דיאלוג בחירת ספרים מעץ הספרייה להוספה לרשימת "בתהליך" בשמור וזכור.
class AddBooksToTrackingDialog extends StatefulWidget {
  final ShamorZachorDataProvider dataProvider;

  const AddBooksToTrackingDialog({super.key, required this.dataProvider});

  @override
  State<AddBooksToTrackingDialog> createState() =>
      _AddBooksToTrackingDialogState();
}

class _AddBooksToTrackingDialogState extends State<AddBooksToTrackingDialog> {
  static const int _minSearchQueryLength = 2;

  final TextEditingController _searchController = TextEditingController();
  final Map<String, bool> _expansionState = {};
  final Map<Object, Book> _selectedBooks = {};
  bool _isAdding = false;

  String get _query => _searchController.text.trim();
  bool get _hasActiveSearch => _query.length >= _minSearchQueryLength;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Category? _talmudTextTitlesLibrary;
  Set<String>? _talmudTextTitlesCache;

  /// כותרות מהדורות הטקסט של מסכתות הבבלי, ממוטמנות פר-מופע ספרייה.
  Set<String> _talmudTextTitles(Library library) {
    if (!identical(library, _talmudTextTitlesLibrary)) {
      _talmudTextTitlesLibrary = library;
      _talmudTextTitlesCache = talmudBavliTextTitles(library);
      _loadTrackedPdfs(library);
    }
    return _talmudTextTitlesCache!;
  }

  /// ספרי ה-PDF בספרייה שכבר במעקב. זהותם נגזרת מתוכן הקובץ, ולכן נטענת
  /// ברקע ומסמנת אותם כשהיא מוכנה.
  Set<PdfBook> _trackedPdfs = const {};

  Future<void> _loadTrackedPdfs(Library library) async {
    final tracked = await widget.dataProvider.trackedPdfBooksAmong(
      library.getAllBooks().whereType<PdfBook>(),
    );
    if (mounted && identical(library, _talmudTextTitlesLibrary)) {
      setState(() => _trackedPdfs = tracked);
    }
  }

  /// מסתיר מהרשימה מהדורת PDF מצורפת של מסכת בבלי — היא שואלת את מזהה ספר
  /// הטקסט, ולכן מעקב עליה היה כפילות של אותה שורה בדיוק.
  List<Book> _visibleBooks(List<Book> books, Set<String> talmudTextTitles) =>
      books
          .where((b) => !isTalmudBavliPdfLibraryDuplicate(b, talmudTextTitles))
          .toList();

  bool _isTracked(Book book) => _isOfficialSeforimBook(book)
      ? widget.dataProvider.isBookTrackedById(book.id!)
      : _trackedPdfs.contains(book);

  /// שמור וזכור נשען על מזהי seforim.db בלבד; ספר אישי/חיצוני מחזיק מזהה
  /// ממרחב אחר שעלול להתנגש עם ספר רשמי אקראי, ולכן אינו נתמך.
  bool _isOfficialSeforimBook(Book book) =>
      book.id != null &&
      book.isOfficialLibraryBook &&
      !DatabaseConstants.isTalmudBavliPdfExternalLibraryId(
        book.externalLibraryId,
      );

  /// ספר PDF שאינו ב-seforim.db נשמר במעקב לפי זהות משלו.
  bool _isSelectable(Book book) =>
      _isOfficialSeforimBook(book) ||
      (book is PdfBook &&
          !DatabaseConstants.isTalmudBavliPdfExternalLibraryId(
            book.externalLibraryId,
          ));

  Object _selectionKey(Book book) =>
      _isOfficialSeforimBook(book) ? book.id! : (book as PdfBook).path;

  void _toggleBook(Book book, bool selected) {
    if (!_isSelectable(book)) return;
    setState(() {
      if (selected) {
        _selectedBooks[_selectionKey(book)] = book;
      } else {
        _selectedBooks.remove(_selectionKey(book));
      }
    });
  }

  Future<void> _addSelected() async {
    if (_selectedBooks.isEmpty) {
      UiSnack.show(ToolsMessages.noBooksSelectedToAdd);
      return;
    }

    setState(() => _isAdding = true);

    try {
      final official = _selectedBooks.values.where(_isOfficialSeforimBook);
      final pdfs = _selectedBooks.values
          .whereNot(_isOfficialSeforimBook)
          .cast<PdfBook>();
      final officialResult = official.isEmpty
          ? (added: 0, failed: 0)
          : await widget.dataProvider.addCustomBooks(
              official
                  .map(
                    (b) =>
                        (id: b.id, bookName: b.title, categoryId: b.categoryId),
                  )
                  .toList(),
            );
      final pdfResult = pdfs.isEmpty
          ? (added: 0, failed: 0)
          : await widget.dataProvider.addPdfBooks(pdfs.toList());
      final result = (
        added: officialResult.added + pdfResult.added,
        failed: officialResult.failed + pdfResult.failed,
      );

      if (!mounted) return;
      Navigator.of(context).pop();

      if (result.added > 0) {
        UiSnack.show(ToolsMessages.booksAddedToTracking(result.added));
      }
      if (result.failed > 0) {
        UiSnack.showError(ToolsMessages.booksAddFailed(result.failed));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isAdding = false);
      UiSnack.showError(ToolsMessages.booksAddError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    final selectedCount = _selectedBooks.length;
    return AppDialogFrame(
      size: AppDialogSize.large,
      // רשימה עם שורת חיפוש: גובה קבוע, כדי שהשדה לא יזוז בזמן ההקלדה.
      height: MediaQuery.sizeOf(context).height * AppDialogSize.maxHeightFactor,
      icon: FluentIcons.library_24_regular,
      title: 'הוספת ספרים למעקב',
      subtitle:
          'בחר ספרים מעץ הספרייה. הספרים שייבחרו יתווספו לרשימת "בתהליך".',
      closeEnabled: !_isAdding,
      // ברוחב טלפון המספר מופיע בכפתור ההוספה עצמו.
      trailing: selectedCount == 0 || WindowClass.of(context).isCompact
          ? null
          : MetaChip(
              tone: MetaChipTone.success,
              icon: FluentIcons.checkmark_circle_24_regular,
              label: 'נבחרו $selectedCount',
            ),
      padding: const EdgeInsets.fromLTRB(
        AppTokens.spaceLG,
        AppTokens.spaceMD,
        AppTokens.spaceLG,
        AppTokens.spaceMD,
      ),
      actions: [
        ActionButton.neutral(
          text: 'ביטול',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        ActionButton.recommended(
          text: selectedCount == 0 ? 'הוסף' : 'הוסף ($selectedCount)',
          icon: FluentIcons.add_24_regular,
          isLoading: _isAdding,
          onPressed: _addSelected,
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildSearchField(),
          const SizedBox(height: AppTokens.spaceMD),
          Expanded(child: _buildBody(colorScheme)),
        ],
      ),
    );
  }

  Widget _buildSearchField() {
    return OtzariaSearchField(
      controller: _searchController,
      autofocus: true,
      // מחפש בספרייה כולה, לא מסנן את הרשימה שעל המסך — ולכן העדשה
      // הממוקדת, אותה אחת שנושא שדה החיפוש של מסך הספרייה.
      icon: OtzariaIcons.search_in_library_24_regular,
      hintText: 'חיפוש ספר...',
      onChanged: (_) => setState(() {}),
      onClear: () => setState(() {}),
    );
  }

  Widget _buildBody(ColorScheme colorScheme) {
    return BlocBuilder<LibraryBloc, LibraryState>(
      builder: (context, state) {
        final library = state.library;
        final hasContent =
            library != null &&
            library.subCategories.any(
              (c) => c.books.isNotEmpty || c.subCategories.isNotEmpty,
            );

        if (!hasContent) {
          return const LoadingIndicator();
        }

        return AppCard(
          child: _hasActiveSearch
              ? _buildSearchResults(library, colorScheme)
              : _buildTree(library, colorScheme),
        );
      },
    );
  }

  Widget _buildTree(Library library, ColorScheme colorScheme) {
    final topCategories = [...library.subCategories]
      ..sort((a, b) => a.order.compareTo(b.order));

    final talmudTextTitles = _talmudTextTitles(library);

    return ListView(
      padding: EdgeInsets.zero,
      children: [
        for (final category in topCategories)
          _buildCategoryNode(category, colorScheme, 0, talmudTextTitles),
      ],
    );
  }

  Widget _buildCategoryNode(
    Category category,
    ColorScheme colorScheme,
    int level,
    Set<String> talmudTextTitles,
  ) {
    final hasChildren =
        category.subCategories.isNotEmpty || category.books.isNotEmpty;
    if (!hasChildren) return const SizedBox.shrink();

    final isExpanded = _expansionState[category.path] ?? false;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: () => setState(() {
            _expansionState[category.path] = !isExpanded;
          }),
          child: Container(
            decoration: BoxDecoration(
              border: Border(bottom: listDialogRowDivider(context)),
            ),
            padding: EdgeInsetsDirectional.only(
              start: AppTokens.spaceMD + (level * AppTokens.spaceLG),
              end: AppTokens.spaceMD,
              top: AppTokens.spaceSMD,
              bottom: AppTokens.spaceSMD,
            ),
            child: Row(
              children: [
                Icon(
                  isExpanded
                      ? FluentIcons.chevron_down_24_regular
                      : FluentIcons.chevron_right_24_regular,
                  size: 16,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: AppTokens.spaceSM),
                RtlIcon(
                  isExpanded
                      ? FluentIcons.folder_open_24_regular
                      : FluentIcons.folder_24_regular,
                  size: 20,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: AppTokens.spaceSMD),
                Expanded(
                  child: Text(
                    category.title,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: level == 0
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: colorScheme.onSurface,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (isExpanded) ...[
          for (final sub in [
            ...category.subCategories,
          ]..sort((a, b) => a.order.compareTo(b.order)))
            _buildCategoryNode(sub, colorScheme, level + 1, talmudTextTitles),
          for (final book in _visibleBooks(
            category.books,
            talmudTextTitles,
          )..sort((a, b) => a.order.compareTo(b.order)))
            _buildBookTile(book, colorScheme, level + 1),
        ],
      ],
    );
  }

  Widget _buildBookTile(Book book, ColorScheme colorScheme, int level) {
    final isSelectable = _isSelectable(book);
    final alreadyTracked = isSelectable && _isTracked(book);
    final isSelected =
        isSelectable && _selectedBooks.containsKey(_selectionKey(book));
    final external = book.externalLibraryId;
    final isExternalCatalog =
        external != null &&
        external.isNotEmpty &&
        !DatabaseConstants.isBundledLibrarySource(external);
    final disabledReason = isSelectable
        ? null
        : book.isUserBook
        ? 'ספר אישי — לא נתמך במעקב'
        : isExternalCatalog
        ? 'ספר חיצוני — לא נתמך במעקב'
        : 'ספר ללא מזהה — לא נתמך במעקב';

    // The indent lives in contentPadding so the divider spans the full width.
    return CheckboxListTile(
      shape: Border(bottom: listDialogRowDivider(context)),
      dense: true,
      value: alreadyTracked || isSelected,
      onChanged: alreadyTracked || !isSelectable
          ? null
          : (v) => _toggleBook(book, v ?? false),
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: EdgeInsetsDirectional.only(
        start: AppTokens.spaceSM + level * AppTokens.spaceLG,
        end: AppTokens.spaceMD,
      ),
      title: Row(
        children: [
          Icon(
            book is PdfBook
                ? OtzariaIcons.book_pdf_24_regular
                : OtzariaIcons.book_24_regular,
            size: AppTokens.iconSM,
            color: colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: AppTokens.spaceSM),
          Expanded(
            child: Text(
              book.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
      subtitle: alreadyTracked || disabledReason != null
          ? Padding(
              padding: const EdgeInsetsDirectional.only(
                start: AppTokens.iconSM + AppTokens.spaceSM,
              ),
              child: Text(
                alreadyTracked ? 'כבר במעקב' : disabledReason!,
                style: TextStyle(
                  fontSize: AppTokens.fontSM,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            )
          : null,
    );
  }

  Widget _buildSearchResults(Library library, ColorScheme colorScheme) {
    final query = _query;
    final matches = _visibleBooks(
      library.getAllBooks().where((b) => b.title.contains(query)).toList(),
      _talmudTextTitles(library),
    )..sort((a, b) => a.title.compareTo(b.title));

    if (matches.isEmpty) {
      return const OtzariaEmptyState(
        icon: OtzariaIcons.search_in_library_24_regular,
        title: 'לא נמצאו ספרים תואמים',
      );
    }

    return SuperListView.builder(
      padding: EdgeInsets.zero,
      itemCount: matches.length,
      itemBuilder: (context, index) =>
          _buildBookTile(matches[index], colorScheme, 0),
    );
  }
}
