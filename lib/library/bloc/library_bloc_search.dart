part of 'library_bloc.dart';

/// חיפוש ספרים במסך הספרייה: השאילתה, התוצאות, ספרי מחבר, והסינון לפי
/// נושאים, מחבר וקטגוריה.
extension _LibraryBlocSearch on LibraryBloc {
  void _onUpdateSearchQuery(
    UpdateSearchQuery event,
    Emitter<LibraryState> emit,
  ) {
    emit(
      state.copyWith(
        searchQuery: event.query,
        clearAuthorFilter: event.query.isNotEmpty,
        searchScope: event.query.trim().isEmpty
            ? const LibrarySearchScope()
            : null,
        selectedMatchFilters: event.query == state.searchQuery
            ? null
            : const {},
        searchResults: state.searchResults,
        searchCategoryResults: state.searchCategoryResults,
      ),
    );
  }

  Future<void> _onSearchBooks(
    SearchBooks event,
    Emitter<LibraryState> emit,
  ) async {
    // חיפוש שנשלח לפני שחזור המחבר לא יכול להחליף את התצוגה ששוחזרה.
    if (_activeAuthorFilter != null) return;
    _lastSearch = event;
    final searchGeneration = ++_searchGeneration;
    if (state.searchQuery == null || state.searchQuery!.length < 3) {
      emit(
        state.copyWith(
          searchResults: null,
          clearAuthorFilter: true,
          searchScope: (state.searchQuery?.trim().isEmpty ?? true)
              ? const LibrarySearchScope()
              : null,
          isSearching: false,
        ),
      );
      return;
    }

    final query = state.searchQuery!;
    try {
      final includeOtzar = event.showOtzarHachochma ?? false;
      final includeHebrewBooks = event.showHebrewBooks ?? false;
      final includeLocalHebrewBooks =
          _localHebrewBooksPreference ?? event.showLocalHebrewBooks ?? true;

      emit(
        state.copyWith(
          isSearching: true,
          searchResults: state.searchResults,
          searchCategoryResults: state.searchCategoryResults,
          clearAuthorFilter: true,
        ),
      );

      // החיפוש מחזיר את כל ההתאמות; סינון הקטגוריות נעשה מקומית בתצוגה בלבד.
      final found = await _repository.findBooksAndCategories(
        query,
        state.library,
        includeOtzar: includeOtzar,
        includeHebrewBooks: includeHebrewBooks,
        includeLocalHebrewBooks: includeLocalHebrewBooks,
        extraBooks: event.extraBooks,
        extraBooksOnly: event.extraBooksOnly,
        hiddenHebrewBookIds: _hiddenHebrewBookIds,
        supersedeKey: this,
        reuseCatalog: true,
      );
      final results = found.books;

      if (searchGeneration != _searchGeneration || state.searchQuery != query) {
        // אם אין חיפוש חדש שעקף (אותה גנרציה), נאפס את דגל הטעינה
        // כדי שלא יישאר תקוע (למשל כשהשאילתה התחלפה ו-SearchBooks עוד לא נשלח).
        if (searchGeneration == _searchGeneration) {
          emit(
            state.copyWith(
              isSearching: false,
              searchResults: state.searchResults,
              searchCategoryResults: state.searchCategoryResults,
            ),
          );
        }
        return;
      }

      emit(
        state.copyWith(
          searchResults: results,
          searchCategoryResults: found.categories,
          searchMatchKinds: found.bookMatchKinds,
          selectedMatchFilters: state.selectedMatchFilters.intersection(
            LibraryMatchFilter.present(
              found.bookMatchKinds.values,
              hasFolders: found.categories.isNotEmpty,
            ),
          ),
          isSearching: false,
        ),
      );
    } on BookSearchSupersededException {
      // החיפוש החדש שהחליף אותו הוא שיעדכן את המצב.
    } catch (e, stackTrace) {
      // An outdated request must not clear a newer search, nor record a
      // misleading failure for a query the user is no longer viewing.
      if (searchGeneration != _searchGeneration || state.searchQuery != query) {
        if (searchGeneration == _searchGeneration) {
          emit(
            state.copyWith(
              isSearching: false,
              searchResults: state.searchResults,
              searchCategoryResults: state.searchCategoryResults,
            ),
          );
        }
        return;
      }
      // בלי רישום ליומן, כשל בחיפוש הספרייה (issue #1012) אינו משאיר
      // עקבות לאבחון — errors.txt נשאר ריק.
      try {
        ErrorLogFile.appendInBackground(
          title: 'כשל חיפוש בספרייה',
          error: e,
          stackTrace: stackTrace,
          details: {'query': query},
        );
      } catch (_) {}
      emit(
        state.copyWith(
          error: e.toString(),
          searchResults: null,
          isSearching: false,
        ),
      );
    }
  }

  void _onShowAuthorBooks(
    ShowAuthorBooks event,
    Emitter<LibraryState> emit,
  ) {
    final author = event.author?.trim() ?? '';
    final library = state.library;
    _searchGeneration++;
    if (author.isEmpty || library == null) {
      emit(
        state.copyWith(
          clearAuthorFilter: true,
          searchScope: const LibrarySearchScope(),
          isSearching: false,
        ),
      );
      return;
    }
    emit(_authorBooksState(library, author));
  }

  LibraryState _authorBooksState(
    Library library,
    String author,
  ) {
    final books = _booksByAuthor(library, author);
    return state.copyWith(
      searchQuery: '',
      searchResults: books,
      searchCategoryResults: const [],
      authorFilter: author,
      searchScope: const LibrarySearchScope(),
      selectedTopics: const [],
      selectedMatchFilters: const {},
      isSearching: false,
    );
  }

  List<Book> _booksByAuthor(Library library, String author) => library
      .getAllBooks()
      .where(
        (book) => book.authors.any(
          (name) => name == author || name.trim() == author,
        ),
      )
      .toList();

  void _onSelectSearchAuthor(
    SelectSearchAuthor event,
    Emitter<LibraryState> emit,
  ) => _emitSearchScope(emit, state.searchScope.withAuthor(event.author));

  void _onSelectSearchCategory(
    SelectSearchCategory event,
    Emitter<LibraryState> emit,
  ) => _emitSearchScope(emit, state.searchScope.withCategory(event.category));

  void _emitSearchScope(
    Emitter<LibraryState> emit,
    LibrarySearchScope scope,
  ) => emit(
    state.copyWith(
      searchScope: scope,
      searchResults: state.searchResults,
      searchCategoryResults: state.searchCategoryResults,
    ),
  );

  void _onSelectTopics(
    SelectTopics event,
    Emitter<LibraryState> emit,
  ) => _emitFilters(
    emit,
    topics: event.topics,
    filters: state.selectedMatchFilters,
  );

  void _onSelectMatchFilters(
    SelectMatchFilters event,
    Emitter<LibraryState> emit,
  ) => _emitFilters(
    emit,
    topics: state.selectedTopics ?? const [],
    filters: event.filters,
  );

  void _emitFilters(
    Emitter<LibraryState> emit, {
    required List<String> topics,
    required Set<LibraryMatchFilter> filters,
  }) => emit(
    state.copyWith(
      selectedTopics: topics,
      selectedMatchFilters: filters,
      searchResults: state.searchResults,
      searchCategoryResults: state.searchCategoryResults,
    ),
  );
}
