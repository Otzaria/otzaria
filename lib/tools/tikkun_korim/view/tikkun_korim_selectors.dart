// בוררי הפרשה, העלייה, הספר, הפרק וההפטרה בסרגל של תיקון קוראים.
// הועבר מ-tikkun_korim_screen.dart.
part of 'tikkun_korim_screen.dart';

extension _TikkunKorimSelectors on _TikkunKorimViewState {
  /// הבוררים וניווט העמודים במסך צר — ברוחבם המלא, נשברים לכמה שורות.
  Widget _selectorsRow(
    List<Widget> selectors,
    List<Widget> pageNav,
    bool isCompact,
  ) => Padding(
    padding: EdgeInsets.symmetric(
      horizontal: AppTopBar.horizontalPadding(isCompact),
      vertical: 4,
    ),
    child: Wrap(
      runSpacing: 4,
      children: [
        for (final selector in selectors)
          SizedBox(
            width: _kSelectorWidth + 2 * _kSelectorPadding,
            child: selector,
          ),
        if (pageNav.isNotEmpty)
          Row(mainAxisSize: MainAxisSize.min, children: pageNav),
      ],
    ),
  );

  Widget _selector<T>({
    required T? value,
    required List<AppMenuEntry<T>> entries,
    required ValueChanged<T?> onSelected,
    bool enableSearch = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: _kSelectorPadding),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _kSelectorWidth),
      child: AppDropdownField<T>(
        value: value,
        entries: entries,
        enableSearch: enableSearch,
        onSelected: onSelected,
      ),
    ),
  );

  Widget _parashaSelector(TikkunKorimBloc bloc, TikkunKorimState state) {
    final book = widget.data.chumashim.firstWhere(
      (b) => b.id == state.nav.bookId,
      orElse: () => widget.data.chumashim.first,
    );
    return _selector<String>(
      value: book.parashot.contains(state.nav.parashaName)
          ? state.nav.parashaName
          : (book.parashot.isEmpty ? null : book.parashot.first),
      entries: [
        for (final parasha in book.parashot)
          AppMenuEntry(value: parasha, label: parasha),
      ],
      onSelected: (value) =>
          value == null ? null : bloc.add(TikkunParashaChanged(value)),
    );
  }

  Widget _aliyaSelector(TikkunKorimBloc bloc, TikkunKorimState state) {
    final book = widget.data.chumashim.firstWhere(
      (b) => b.id == state.nav.bookId,
      orElse: () => widget.data.chumashim.first,
    );
    final aliyot = widget.data.aliyotOf(book.name, state.nav.parashaName);
    return _selector<int>(
      value: state.aliyaIdx ?? -1,
      entries: [
        const AppMenuEntry(value: -1, label: 'כל הפרשה'),
        for (var i = 0; i < aliyot.length; i++)
          AppMenuEntry(
            value: i,
            label: widget.data.aliyaDisplayName(aliyot[i].aliya),
          ),
      ],
      onSelected: (value) => bloc.add(
        TikkunAliyaSelected(value == null || value < 0 ? null : value),
      ),
    );
  }

  Widget _tanachBookSelector(TikkunKorimBloc bloc, TikkunKorimState state) {
    final books = widget.data.booksOfSection(state.nav.section);
    return _selector<String>(
      value: books.any((b) => b.id == state.nav.tanachBookId)
          ? state.nav.tanachBookId
          : (books.isEmpty ? null : books.first.id),
      enableSearch: true,
      entries: [
        for (final book in books)
          AppMenuEntry(value: book.id, label: book.name),
      ],
      onSelected: (value) =>
          value == null ? null : bloc.add(TikkunBookChanged(value)),
    );
  }

  Widget _chapterSelector(TikkunKorimBloc bloc, TikkunKorimState state) {
    final books = widget.data.booksOfSection(state.nav.section);
    final book = books.isEmpty
        ? null
        : books.firstWhere(
            (b) => b.id == state.nav.tanachBookId,
            orElse: () => books.first,
          );
    final chapters = book?.chapters ?? 0;
    return _selector<int>(
      value: state.nav.tanachChapter.clamp(1, chapters == 0 ? 1 : chapters),
      enableSearch: true,
      entries: [
        for (var i = 1; i <= chapters; i++)
          AppMenuEntry(value: i, label: 'פרק ${toHebrewNumeral(i)}'),
      ],
      onSelected: (value) =>
          value == null ? null : bloc.add(TikkunChapterSelected(value)),
    );
  }

  Widget _haftarahSelector(TikkunKorimBloc bloc, TikkunKorimState state) {
    final list = bloc.haftarotForCurrentLand();
    return _selector<String>(
      value: list.any((h) => h.id == state.nav.haftarahId)
          ? state.nav.haftarahId
          : (list.isEmpty ? null : list.first.id),
      enableSearch: true,
      entries: [
        for (final haftarah in list)
          AppMenuEntry(
            value: haftarah.id,
            label: haftarah.name,
            subtitle: haftarah.category == 'parasha'
                ? 'הפטרות פרשיות'
                : 'שבתות מיוחדות וחגים',
          ),
      ],
      onSelected: (value) =>
          value == null ? null : bloc.add(TikkunHaftarahChanged(value)),
    );
  }

  Widget _readingSelector(TikkunKorimBloc bloc, TikkunKorimState state) {
    final list = bloc.readingsForCurrentLand();
    final categories = widget.data.readingCategoryNames;
    return _selector<String>(
      value: list.any((r) => r.id == state.nav.torahReadingId)
          ? state.nav.torahReadingId
          : (list.isEmpty ? null : list.first.id),
      enableSearch: true,
      entries: [
        for (final reading in list)
          AppMenuEntry(
            value: reading.id,
            label: reading.name,
            subtitle: categories[reading.category] ?? reading.category,
          ),
      ],
      onSelected: (value) =>
          value == null ? null : bloc.add(TikkunReadingChanged(value)),
    );
  }
}
