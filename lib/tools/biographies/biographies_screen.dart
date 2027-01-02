import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/core/messages/tools_messages.dart';
import 'package:otzaria/core/ui_snack.dart';
import 'package:otzaria/data/repository/data_repository.dart';
import 'package:otzaria/library/bloc/library_bloc.dart';
import 'package:otzaria/library/bloc/library_state.dart';
import 'package:otzaria/models/books.dart';
import 'package:otzaria/theme/theme_exports.dart';
import 'package:otzaria/tools/biographies/models/biographies_bundle.dart';
import 'package:otzaria/tools/biographies/models/biography.dart';
import 'package:otzaria/tools/biographies/repository/biographies_repository.dart';
import 'package:otzaria/tools/biographies/widgets/biographies_credit_line.dart';
import 'package:otzaria/tools/biographies/widgets/biography_card.dart';
import 'package:otzaria/tools/tool_query.dart';
import 'package:otzaria/utils/navigation/open_book.dart';
import 'package:otzaria/widgets/layout/tool_results_header.dart';
import 'package:otzaria/widgets/layout/tool_scaffold.dart';
import 'package:otzaria/widgets/navigation/app_top_bar.dart';
import 'package:otzaria/widgets/text/otzaria_search_field.dart';
import 'package:otzaria/widgets/controls/action_buttons.dart';
import 'package:otzaria/widgets/feedback/otzaria_empty_state.dart';
import 'package:otzaria/shortcuts/current_window_search_activator.dart';
import 'package:otzaria/widgets/feedback/scrollable_positioned_list_scrollbar.dart';
import 'package:otzaria_icons/otzaria_icons.dart';
import 'package:positioned_sliver_list/positioned_list.dart';

class BiographiesScreen extends StatefulWidget {
  const BiographiesScreen({super.key, this.repository, this.queryInbox});

  final BiographiesRepository? repository;
  final ToolQueryInbox? queryInbox;

  @override
  State<BiographiesScreen> createState() => _BiographiesScreenState();
}

class _BiographiesScreenState extends State<BiographiesScreen>
    with ToolQueryConsumer {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final FocusNode _backFocusNode = FocusNode();

  /// הקישור שממנו יצאו מהרשימה; אליו חוזרים כשהיא מוצגת שוב.
  FocusNode? _listFocusBeforeEntry;
  late final BiographiesRepository _repository =
      widget.repository ?? BiographiesRepository.instance;
  final ItemScrollController _itemScrollController = ItemScrollController();
  final ScrollController _eraScroll = ScrollController();
  BiographiesBundle? _bundle;
  int? _displayedRevision;
  Map<String, Biography> _byId = const {};
  Map<String, Book> _libraryBooks = const {};
  Object? _libraryIdentity;
  Future<Map<String, Book>>? _libraryBooksRequest;
  bool _hasMappedWorks = false;
  List<Biography> _filteredResults = [];
  String? _era;
  bool _isLoading = true;
  bool _loadFailed = false;

  /// Entries opened through links, the last one shown over the list.
  final List<Biography> _opened = [];

  List<Biography> get _allBiographies => _bundle?.entries ?? const [];

  @override
  ToolQueryInbox? get toolQueryInbox => widget.queryInbox;

  @override
  bool get canApplyToolQuery => _displayedRevision == _repository.revision;

  @override
  void applyToolQuery(ToolQuery query) {
    if (query.biographyId case final String id) {
      final bio = _byId[id];
      if (bio != null) {
        setState(() {
          _opened
            ..clear()
            ..add(bio);
        });
      }
      return;
    }
    fillSearchField(_searchController, query.text);
    _performSearch(query.text);
  }

  @override
  void initState() {
    super.initState();
    _repository.addListener(_loadBiographies);
    _loadBiographies();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _searchFocusNode.requestFocus(),
    );
  }

  @override
  void dispose() {
    _repository.removeListener(_loadBiographies);
    _searchController.dispose();
    _searchFocusNode.dispose();
    _backFocusNode.dispose();
    _eraScroll.dispose();
    super.dispose();
  }

  Future<void> _loadBiographies() async {
    if (!_isLoading && (_bundle == null || _loadFailed)) {
      setState(() {
        _isLoading = true;
        _loadFailed = false;
      });
    }
    final revision = _repository.revision;
    try {
      final bundle = await _repository.loadBundle();
      if (!mounted || revision != _repository.revision) return;
      setState(() {
        _bundle = bundle;
        _displayedRevision = revision;
        _byId = {for (final bio in bundle.entries) bio.id: bio};
        if (_era != null && !bundle.presentEras.any((era) => era.key == _era)) {
          _era = null;
        }
        final opened = [
          for (final old in _opened)
            if (_byId[old.id] case final Biography current) current,
        ];
        _opened
          ..clear()
          ..addAll(opened);
        _filteredResults = _filterResults(_searchController.text);
        _isLoading = false;
      });
      _hasMappedWorks = bundle.entries.any(
        (bio) => bio.works.any((w) => w.books.isNotEmpty),
      );
      _refreshLibraryBooks(context.read<LibraryBloc?>()?.state);
    } catch (e) {
      if (!mounted || revision != _repository.revision) return;
      setState(() {
        _isLoading = false;
        _loadFailed = true;
      });
      UiSnack.showError(ToolsMessages.biographiesLoadError(e));
    }
    consumeToolQuery();
  }

  Future<void> _refreshLibraryBooks(LibraryState? state) async {
    if (!_hasMappedWorks) return;
    final repository = DataRepository.instance;
    final available = state?.isLoading != true && state?.error == null;
    if (available &&
        _libraryBooksRequest != null &&
        identical(_libraryIdentity, repository.libraryCacheIdentity)) {
      return;
    }
    _libraryBooksRequest = null;
    if (_libraryBooks.isNotEmpty) {
      setState(() => _libraryBooks = const {});
    }
    if (!available) return;

    final request = _repository.libraryBooksByTitle();
    final identity = repository.libraryCacheIdentity;
    _libraryBooksRequest = request;
    _libraryIdentity = identity;
    try {
      final books = await request;
      if (mounted &&
          identical(_libraryBooksRequest, request) &&
          identical(identity, repository.libraryCacheIdentity)) {
        setState(() => _libraryBooks = books);
      }
    } catch (e) {
      if (identical(_libraryBooksRequest, request)) _libraryBooksRequest = null;
      debugPrint('[Biographies] library books unavailable: $e');
    }
  }

  void _openLibraryBook(Book book) {
    final repository = DataRepository.instance;
    // חלון אחר יכול להחליף את הקטלוג לפני שמצב הספרייה המקומי מתעדכן.
    if (!identical(_libraryIdentity, repository.libraryCacheIdentity)) {
      _refreshLibraryBooks(context.read<LibraryBloc?>()?.state);
      return;
    }
    if (identical(_libraryBooks[book.title], book)) {
      openBook(context, book, null, '');
    }
  }

  BiographyCard _card(Biography bio, {Key? key, bool expanded = false}) =>
      BiographyCard(
        key: key,
        biography: bio,
        canOpen: _byId.containsKey,
        onOpen: _openEntry,
        bookForWork: (work) =>
            BiographiesRepository.bookForWork(work, _libraryBooks),
        onOpenBook: _openLibraryBook,
        initiallyExpanded: expanded,
      );

  List<Biography> _filterResults(String query) {
    final inEra = _era == null
        ? _allBiographies
        : _allBiographies.where((bio) => bio.era == _era).toList();
    return BiographiesRepository.filter(inEra, query);
  }

  void _performSearch(String query) {
    setState(() {
      _opened.clear();
      _filteredResults = _filterResults(query);
    });
  }

  void _resetFilters() {
    _searchController.clear();
    _era = null;
    _performSearch('');
  }

  void _selectEra(String? era) {
    _era = era;
    _performSearch(_searchController.text);
  }

  void _openEntry(String id) {
    final bio = _byId[id];
    if (bio == null) return;
    if (_opened.isEmpty) {
      _listFocusBeforeEntry = FocusManager.instance.primaryFocus;
    }
    setState(() => _opened.add(bio));
    _focusAfterEntryChange();
  }

  void _closeEntry() {
    setState(_opened.removeLast);
    _focusAfterEntryChange();
  }

  /// הקישור או הלחצן שהופעל הוסתר: הפוקוס עובר לתחילת מה שמוצג עכשיו.
  void _focusAfterEntryChange() {
    if (_searchFocusNode.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_opened.isNotEmpty) {
        _backFocusNode.requestFocus();
        return;
      }
      final link = _listFocusBeforeEntry;
      _listFocusBeforeEntry = null;
      (link?.context?.mounted ?? false ? link! : _searchFocusNode)
          .requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final bundle = _bundle;
    final hasEntries = bundle != null && bundle.entries.isNotEmpty;
    final scaffold = ToolScaffold(
      onSearchShortcut: _searchFocusNode.requestFocus,
      searchShortcut: currentWindowSearchActivator(context),
      loading: _isLoading,
      loadError: _loadFailed ? 'טעינת הביוגרפיות נכשלה' : null,
      onRetry: _loadBiographies,
      topBar: AppTopBar(
        center: AppTopBarField(
          child: OtzariaSearchField(
            controller: _searchController,
            focusNode: _searchFocusNode,
            hintText: 'חפש רב לפי שם, כינוי או חיבור...',
            icon: OtzariaIcons.search_in_person_24_regular,
            autofocus: true,
            onChanged: _performSearch,
            onClear: () => _performSearch(''),
          ),
        ),
      ),
      filters: hasEntries ? _buildEraChips(bundle) : null,
      footer: hasEntries ? BiographiesCreditLine(bundle: bundle) : null,
      body: Column(
        children: [
          if (hasEntries && _opened.isEmpty)
            ToolResultsHeader(
              label: _filteredResults.length == 1
                  ? 'ערך אחד'
                  : '${_filteredResults.length} ערכים',
            ),
          Expanded(
            // The list stays mounted under an opened entry, so going
            // back keeps its scroll position.
            child: Stack(
              children: [
                Offstage(
                  offstage: _opened.isNotEmpty,
                  child: ExcludeFocus(
                    excluding: _opened.isNotEmpty,
                    child: _buildResultsList(),
                  ),
                ),
                if (_opened.isNotEmpty) _buildOpenedEntry(),
              ],
            ),
          ),
        ],
      ),
    );
    final libraryBloc = context.read<LibraryBloc?>();
    if (libraryBloc == null) return scaffold;
    return BlocListener<LibraryBloc, LibraryState>(
      bloc: libraryBloc,
      listenWhen: LibraryState.catalogChanged,
      listener: (_, state) => _refreshLibraryBooks(state),
      child: scaffold,
    );
  }

  Widget _buildResultsList() {
    if (_allBiographies.isEmpty) {
      return const OtzariaEmptyState(
        icon: OtzariaIcons.person_24_regular,
        title: 'נתוני הביוגרפיות אינם זמינים',
      );
    }

    if (_filteredResults.isEmpty) return _buildNoResults();

    // ScrollablePositionedList: גובה הכרטיסים משתנה, ו-ListView בונה בקפיצה של
    // פס הגלילה את כל הכרטיסים שבדרך (אלפים); כאן נבנים רק כרטיסי היעד.
    return ScrollablePositionedListScrollbar(
      scrollController: _itemScrollController,
      itemCount: _filteredResults.length,
      child: ScrollablePositionedList.builder(
        itemScrollController: _itemScrollController,
        padding: const EdgeInsets.fromLTRB(
          AppTokens.spaceMD,
          AppTokens.spaceXS,
          AppTokens.spaceMD,
          AppTokens.spaceMD,
        ),
        itemCount: _filteredResults.length,
        itemBuilder: (context, index) {
          final bio = _filteredResults[index];
          return _card(bio, key: ValueKey(bio.id));
        },
      ),
    );
  }

  Widget _buildOpenedEntry() {
    final bio = _opened.last;
    final previous = _opened.length > 1 ? _opened[_opened.length - 2] : null;
    return ListView(
      padding: const EdgeInsets.all(AppTokens.spaceMD),
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: ActionButton.ghost(
            text: previous == null ? 'חזרה לרשימה' : 'חזרה אל ${previous.name}',
            iconWidget: const Icon(FluentIcons.arrow_left_24_regular),
            focusNode: _backFocusNode,
            onPressed: _closeEntry,
          ),
        ),
        const SizedBox(height: AppTokens.spaceXS),
        _card(
          bio,
          key: ValueKey('opened-${_opened.length}-${bio.id}'),
          expanded: true,
        ),
      ],
    );
  }

  Widget _buildNoResults() {
    final query = _searchController.text.trim();
    final eraLabel = _era == null
        ? null
        : _bundle?.eras.where((e) => e.key == _era).firstOrNull?.label;
    if (query.isEmpty && eraLabel == null) {
      return const OtzariaEmptyState(
        icon: OtzariaIcons.person_24_regular,
        title: 'לא נמצאו תוצאות',
      );
    }
    final both = query.isNotEmpty && eraLabel != null;
    final message = [
      query.isEmpty ? 'אין ערכים' : 'אין ערכים שמתאימים לחיפוש "$query"',
      if (eraLabel != null) 'בתקופת "$eraLabel"',
    ].join(' ');
    return OtzariaEmptyState(
      icon: OtzariaIcons.person_24_regular,
      title: 'לא נמצאו תוצאות',
      message: '$message.',
      actions: [
        if (both)
          ActionButton.neutral(
            text: 'חיפוש בכל התקופות',
            onPressed: () => _selectEra(null),
          ),
        ActionButton.recommended(
          text: both
              ? 'איפוס החיפוש והמסננים'
              : query.isNotEmpty
              ? 'ניקוי החיפוש'
              : 'הצגת כל התקופות',
          icon: FluentIcons.arrow_reset_24_regular,
          onPressed: _resetFilters,
        ),
      ],
    );
  }

  /// One row of era chips across the window, scrolled sideways with the
  /// wheel or by dragging when they do not all fit.
  Widget _buildEraChips(BiographiesBundle bundle) {
    Widget chip(String label, String? era) => Padding(
      padding: const EdgeInsetsDirectional.only(end: AppTokens.spaceSM),
      child: ChoiceChip(
        label: Text(label),
        selected: _era == era,
        onSelected: (_) => _selectEra(era),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
    return Listener(
      onPointerSignal: (event) {
        if (event is PointerScrollEvent && _eraScroll.hasClients) {
          final position = _eraScroll.position;
          _eraScroll.jumpTo(
            (position.pixels + event.scrollDelta.dy).clamp(
              0.0,
              position.maxScrollExtent,
            ),
          );
        }
      },
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(
          dragDevices: PointerDeviceKind.values.toSet(),
          scrollbars: false,
        ),
        child: SingleChildScrollView(
          controller: _eraScroll,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsetsDirectional.fromSTEB(
            AppTokens.spaceMD,
            AppTokens.spaceSM,
            AppTokens.spaceSM,
            AppTokens.spaceXS,
          ),
          child: Row(
            children: [
              chip('הכל', null),
              for (final era in bundle.presentEras) chip(era.label, era.key),
            ],
          ),
        ),
      ),
    );
  }
}
