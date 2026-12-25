import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart' show kMiddleMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/windowing/app_window_keys.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/view/otzar_book_dialog.dart';
import 'package:otzaria/plugins/bloc/plugin_system_bloc.dart';
import 'package:otzaria/plugins/services/plugin_library_books_registry.dart';
import 'package:otzaria/settings/settings_exports.dart';
import 'package:otzaria/widgets/controls/app_icon_button.dart';
import 'package:otzaria/widgets/dialogs/dialog_teardown.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/library/models/library.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/search/utils/search_catalogue_order_helper.dart';
import 'package:otzaria/utils/navigation/open_book.dart';
import 'package:otzaria/utils/navigation/talmud_bavli_open_format.dart';
import 'package:otzaria/utils/ui/book_format_icon.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/dialogs/app_dialog_frame.dart';
import 'package:otzaria/widgets/feedback/loading_indicator.dart';
import 'package:otzaria/widgets/lists/nav_tree_tile.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';

/// הספרייה כחלונית צד: חיפוש ספר או מחבר ועץ תיקיות, בלי לעזוב את הכרטיסיות.
/// מוצגת תחת `DialogPanelScope`; מסך הספרייה המלא נשאר זמין מהתחתית.
class LibraryPanel extends StatefulWidget {
  const LibraryPanel({
    super.key,
    required this.onClose,
    required this.onOpenFullLibrary,
  });

  final VoidCallback onClose;
  final VoidCallback onOpenFullLibrary;

  @override
  State<LibraryPanel> createState() => _LibraryPanelState();
}

class _LibraryPanelState extends State<LibraryPanel> {
  static const _maxResults = 200;

  final _controller = TextEditingController();
  final _expanded = <Category>{};
  Timer? _debounce;
  List<Book>? _results;
  String _query = '';
  bool _showSettings = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final query = value.trim();
    _query = query;
    if (query.length < 2) {
      setState(() => _results = null);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      // כמו במסך הספרייה: גם אוצר החכמה, HebrewBooks וספרי תוספים, לפי
      // ההגדרות.
      final settings = context.read<SettingsBloc>().state;
      final pluginBooks = PluginLibraryBooksRegistry.instance;
      final library = context.read<LibraryBloc>();
      final found = await DataRepository.instance.findBooksAndCategories(
        query,
        // הספרייה המסוננת, כדי שספרים מוסתרים לא יופיעו.
        library.state.loadedLibrary,
        hiddenHebrewBookIds: library.hiddenHebrewBookIds,
        includeOtzar: settings.showExternalBooks && settings.showOtzarHachochma,
        includeHebrewBooks:
            settings.showExternalBooks && settings.showHebrewBooks,
        includeLocalHebrewBooks: settings.showLocalHebrewBooks,
        extraBooks: pluginBooks.filteredVisibleBooks,
        extraBooksOnly: pluginBooks.searchesExtraBooksOnly,
      );
      final books = found.books;
      if (!mounted || query != _query) return;
      setState(() => _results = books.take(_maxResults).toList());
    });
  }

  /// Ctrl/Cmd או לחצן אמצעי פותחים ומשאירים את החלונית פתוחה.
  Future<void> _open(Book book, {bool keepOpen = false}) async {
    if (book is ExternalLibraryBook) {
      _openExternal(book);
      return;
    }
    final keyboard = HardwareKeyboard.instance;
    final stay =
        keepOpen || keyboard.isControlPressed || keyboard.isMetaPressed;
    final coordinator = bookOpenCoordinatorOf(context, fromLibrary: true);
    final opener = context;
    final handled = await openLibraryBookPerTalmudBavliFormat(
      opener,
      book,
      0,
      navigate: !stay,
      bookOpener: coordinator,
    );
    if (!handled) coordinator.openBook(book, null, '', navigate: !stay);
    if (!stay && mounted) widget.onClose();
  }

  /// ספר מקטלוג חיצוני: תוסף שהוסיף אותו, או דיאלוג אוצר החכמה.
  void _openExternal(ExternalLibraryBook book) {
    PluginSystemBloc? plugins;
    try {
      plugins = context.read<PluginSystemBloc>();
    } on ProviderNotFoundException {
      plugins = null;
    }
    if (PluginLibraryBooksRegistry.instance.open(
      book,
      actionDispatcher: plugins?.declarativeHost?.dispatchLibraryBookAction,
      viewId: View.of(context).viewId,
      windowKeys: AppWindowKeys.of(context),
    )) {
      return;
    }
    // ספר של תוסף שהוסר בינתיים: אין לו קישור, ודיאלוג אוצר החכמה ריק.
    if (book.link.isEmpty) return;
    showDialogUntilTornDown<void>(
      context: context,
      builder: (_) => OtzarBookDialog(book: book),
    );
  }

  Widget _bookTile(Book book, int level, {String? subtitle}) {
    return Listener(
      onPointerDown: (event) {
        if (event.buttons == kMiddleMouseButton) {
          unawaited(_open(book, keepOpen: true));
        }
      },
      child: NavTreeTile.book(
        title: book.title,
        subtitle: subtitle,
        level: level,
        icon: bookFormatIcon(book),
        onTap: () => unawaited(_open(book)),
      ),
    );
  }

  void _addRows(Category category, int level, List<Widget Function()> rows) {
    final categories = [...category.subCategories]
      ..sort(SearchCatalogueOrderHelper.subCategoryOrder(category));
    for (final child in categories) {
      final open = _expanded.contains(child);
      void toggle() => setState(
        () => open ? _expanded.remove(child) : _expanded.add(child),
      );
      rows.add(
        () => NavTreeTile.category(
          title: child.title,
          level: level,
          hasChildren: true,
          isExpanded: open,
          onTap: toggle,
          onToggleExpand: toggle,
        ),
      );
      if (open) _addRows(child, level + 1, rows);
    }
    final books = [...category.books];
    mergeSort<Book>(books, compare: (a, b) => a.order.compareTo(b.order));
    for (final book in books) {
      rows.add(() => _bookTile(book, level));
    }
  }

  Widget _buildList(Library? library) {
    final results = _results;
    if (results != null) {
      if (results.isEmpty) {
        return Center(child: Text(context.settingsText('לא נמצאו תוצאות')));
      }
      return ListView.builder(
        padding: kNavTreeListPadding,
        itemCount: results.length,
        itemBuilder: (context, index) {
          final book = results[index];
          return _bookTile(book, 0, subtitle: book.author);
        },
      );
    }
    if (library == null) {
      return const LoadingIndicator();
    }
    final rows = <Widget Function()>[];
    _addRows(library, 0, rows);
    return ListView.builder(
      padding: kNavTreeListPadding,
      itemCount: rows.length,
      itemBuilder: (context, index) => rows[index](),
    );
  }

  void _toggleSettings() {
    setState(() => _showSettings = !_showSettings);
    // ההגדרות משנות אילו ספרים נמצאים.
    if (!_showSettings) _onQueryChanged(_controller.text);
  }

  /// אותן הגדרות שבכפתור "הגדרות ספרייה" של מסך הספרייה.
  Widget _buildSettings() => Directionality(
    textDirection: SettingsTextScope.languageOf(context).textDirection,
    child: const SingleChildScrollView(
      padding: EdgeInsets.all(16),
      child: LibrarySettingsPanel(hebrewBooksPathWidget: null),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return AppDialogFrame(
      icon: FluentIcons.library_24_filled,
      title: context.settingsText('ספרייה'),
      padding: EdgeInsets.zero,
      panelActions: [
        AppIconButton(
          key: const ValueKey('library-panel-settings'),
          icon: Icon(
            _showSettings
                ? FluentIcons.settings_24_filled
                : FluentIcons.settings_24_regular,
          ),
          isSelected: _showSettings,
          tooltip: context.settingsText(
            _showSettings ? 'סגור הגדרות ספרייה' : 'הגדרות ספרייה',
          ),
          onPressed: _toggleSettings,
        ),
      ],
      child: _showSettings
          ? _buildSettings()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: OtzariaSearchField(
                    controller: _controller,
                    autofocus: true,
                    hintText: context.settingsText('חיפוש ספר או מחבר'),
                    onChanged: _onQueryChanged,
                    onSubmitted: (_) {
                      final first = _results?.firstOrNull;
                      if (first != null) unawaited(_open(first));
                    },
                    onClear: () => _onQueryChanged(''),
                  ),
                ),
                Expanded(
                  child: BlocBuilder<LibraryBloc, LibraryState>(
                    builder: (context, state) =>
                        _buildList(state.loadedLibrary),
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ActionButton.ghost(
                      key: const ValueKey('library-panel-full-screen'),
                      text: context.settingsText('מסך הספרייה המלא'),
                      icon: FluentIcons.full_screen_maximize_24_regular,
                      onPressed: widget.onOpenFullLibrary,
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
