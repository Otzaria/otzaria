part of 'semantic_search_results_screen.dart';

/// גוף המסך: מצבי הטעינה והשגיאה, רשימת התוצאות והכרטיסים, "טען עוד", חלונית התצוגה המקדימה והבאנרים שמעל הרשימה.
extension _ResultsBody on _SemanticSearchResultsScreenState {
  Widget _buildBody() {
    return BlocBuilder<SemanticResultsBloc, SemanticResultsState>(
      builder: (context, state) {
        switch (state.status) {
          case SemanticResultsStatus.initial:
            if (widget.tab.options.query.trim().isNotEmpty) {
              return _emptyState(
                icon: OtzariaIcons.search_in_library_24_regular,
                title: context.settingsText('החיפוש לא הורץ מחדש'),
                message: context.settingsText(
                  'כרטיסייה ששוחזרה או שוכפלה אינה מחפשת מעצמה. לחצו כדי לחפש שוב.',
                ),
                action: ActionButton.recommended(
                  key: const ValueKey('semantic-results-rerun'),
                  text: context.settingsText('לחץ לחיפוש מחדש'),
                  icon: FluentIcons.search_24_regular,
                  onPressed: _rerun,
                ),
              );
            }
            return _emptyState(
              icon: OtzariaIcons.search_in_library_24_regular,
              title: context.settingsText('לא בוצע חיפוש'),
              message: context.settingsText(
                'תארו את העניין שאתם מחפשים ולחצו על "חפש".',
              ),
            );
          case SemanticResultsStatus.loading:
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LoadingIndicator(
                    key: const ValueKey('semantic-results-stage'),
                    message: context.settingsText(switch (state.stage) {
                      SemanticSearchStage.preparing => 'מכין את החיפוש...',
                      SemanticSearchStage.searching => 'מחפש בספרייה...',
                    }),
                  ),
                  ActionButton.neutral(
                    key: const ValueKey('semantic-results-cancel'),
                    text: context.settingsText('עצור'),
                    icon: FluentIcons.dismiss_24_regular,
                    onPressed: () =>
                        _bloc.add(const SemanticSearchCancelRequested()),
                  ),
                ],
              ),
            );
          case SemanticResultsStatus.cancelled:
            return _emptyState(
              icon: FluentIcons.dismiss_circle_24_regular,
              title: context.settingsText('החיפוש הופסק'),
              action: ActionButton.recommended(
                text: context.settingsText('חפש שוב'),
                icon: FluentIcons.arrow_clockwise_24_regular,
                onPressed: _rerun,
              ),
            );
          case SemanticResultsStatus.failed:
            return _emptyState(
              icon: FluentIcons.warning_24_regular,
              title: context.settingsText('החיפוש נכשל'),
              message: _message(state.message),
              action: ActionButton.recommended(
                text: context.settingsText('נסה שוב'),
                icon: FluentIcons.arrow_clockwise_24_regular,
                onPressed: _rerun,
              ),
            );
          case SemanticResultsStatus.unavailable:
            return _emptyState(
              icon: FluentIcons.info_24_regular,
              title: context.settingsText('החיפוש אינו זמין כרגע'),
              message: _message(state.message),
            );
          case SemanticResultsStatus.loaded:
            if (state.items.isEmpty) {
              return _emptyState(
                icon: OtzariaIcons.search_not_found_24_regular,
                title: context.settingsText('אין תוצאות'),
                message: context.settingsText(
                  'נסו לתאר את העניין במילים אחרות או להרחיב את היקף החיפוש.',
                ),
              );
            }
            return _buildList(state);
        }
      },
    );
  }

  Widget _buildList(SemanticResultsState state) {
    final itemCount = state.items.length + (state.hasMore ? 1 : 0);
    return BlocBuilder<SettingsBloc, SettingsState>(
      builder: (context, settings) {
        final previewEnabled =
            searchPreviewAvailable(context) && settings.searchShowPreview;
        return ValueListenableBuilder<SearchPreviewTarget?>(
          valueListenable: widget.tab.previewTarget,
          builder: (context, previewTarget, _) => LayoutBuilder(
            builder: (context, listConstraints) {
              _anchor.onWidth(listConstraints.maxWidth);
              return Listener(
                onPointerDown: (_) => _anchor.clear(),
                onPointerSignal: (_) => _anchor.clear(),
                onPointerPanZoomStart: (_) => _anchor.clear(),
                child: SuperListView.builder(
                  controller: _scrollController,
                  listController: _listController,
                  padding: const EdgeInsets.all(16),
                  itemCount: itemCount,
                  itemBuilder: (context, index) {
                    if (index == state.items.length) {
                      return _buildLoadMore(state);
                    }
                    final card = _buildCard(
                      state,
                      index,
                      settings,
                      previewEnabled: previewEnabled,
                      previewTarget: previewTarget,
                    );
                    final trace = _bloc.paintTrace;
                    return trace != null && trace.searchId == state.searchId
                        ? SearchResultPaintProbe(trace: trace, child: card)
                        : card;
                  },
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildLoadMore(SemanticResultsState state) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 260),
          child: Column(
            children: [
              if (state.message != null) ...[
                Text(
                  _message(state.message)!,
                  key: const ValueKey('semantic-results-page-error'),
                ),
                const SizedBox(height: 8),
              ],
              ActionButton.neutral(
                key: const ValueKey('semantic-results-more'),
                text: state.message != null
                    ? context.settingsText('נסה שוב')
                    : state.isLoadingMore
                    ? context.settingsText('טוען...')
                    : context.settingsText('טען תוצאות נוספות'),
                isLoading: state.isLoadingMore,
                icon: state.isLoadingMore
                    ? null
                    : FluentIcons.arrow_download_24_regular,
                onPressed: () =>
                    _bloc.add(const SemanticMoreResultsRequested()),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCard(
    SemanticResultsState state,
    int index,
    SettingsState settings, {
    required bool previewEnabled,
    required SearchPreviewTarget? previewTarget,
  }) {
    final item = state.items[index];
    final colorScheme = Theme.of(context).colorScheme;
    var reference = item.reference;
    final shownHtml = state.passageHighlights[index] ?? item.snippetHtml;
    var html = shownHtml;
    if (settings.replaceHolyNames) {
      reference = utils.replaceHolyNames(
        reference,
        style: settings.holyNameStyle,
      );
      html = utils.replaceHolyNames(html, style: settings.holyNameStyle);
    }
    final cacheKey = [
      item.id,
      item.segment,
      html.hashCode,
      settings.searchResultsFontSize,
      settings.fontFamily,
      colorScheme.onSurface.toARGB32(),
    ].join('|');
    final spans = _snippetCache.putIfAbsent(cacheKey, () {
      if (_snippetCache.length > 300) _snippetCache.clear();
      final defaultStyle = TextStyle(
        fontSize: settings.searchResultsFontSize,
        fontFamily: AppFonts.renderFontFamily(settings.fontFamily),
        color: colorScheme.onSurface,
        height: 1.5,
      );
      return SnippetBuilder.fromHighlightedHtml(
        html: html,
        defaultStyle: defaultStyle,
        highlightStyle: TextStyle(
          fontWeight: FontWeight.bold,
          fontSize: settings.searchResultsFontSize + 2,
          fontFamily: AppFonts.renderFontFamily(settings.fontFamily),
          color: colorScheme.error,
        ),
        markStyle: defaultStyle.copyWith(
          backgroundColor: AppSurfaces.semanticPassageHighlight(colorScheme),
        ),
      );
    });
    final isPreviewed =
        previewEnabled &&
        previewTarget != null &&
        previewTarget.matchesResult(
          filePath: item.filePath,
          segment: item.segment,
          isPdf: item.isPdf,
        );
    return SemanticResultCard(
      key: ValueKey('semantic-result-$index'),
      item: item,
      rank: index + 1,
      titleText: reference,
      snippetSpans: spans,
      vote: state.votes[index],
      isPreviewed: isPreviewed,
      groupIdenticalText: state.options?.groupIdenticalText ?? true,
      showSource: state.options?.includeLexical ?? true,
      onTap: previewEnabled
          ? () => _togglePreviewOf(index, item)
          : () => _openItem(index, SearchFeedbackOpenVia.click),
      onDoubleTap: previewEnabled
          ? () => _openItem(index, SearchFeedbackOpenVia.click)
          : null,
      onKeyboardOpen: () => _openItem(index, SearchFeedbackOpenVia.keyboard),
      onOpenInBackground: () => _openItem(
        index,
        SearchFeedbackOpenVia.background,
        inBackground: true,
      ),
      onVote: (vote) => _bloc.add(
        SemanticVoteToggled(index, vote, searchId: state.searchId),
      ),
      onCopy: () => _copy(item, shownHtml, settings, reference),
      onOpenSibling: (sibling) =>
          _openItem(index, SearchFeedbackOpenVia.click, sibling: sibling),
      onOpenSiblingInBackground: (sibling) => _openItem(
        index,
        SearchFeedbackOpenVia.background,
        inBackground: true,
        sibling: sibling,
      ),
      onPreviewSibling: previewEnabled
          ? (sibling) => unawaited(
              _togglePreview(
                index: index,
                item: item,
                title: sibling.title,
                reference: sibling.reference,
                segment: sibling.segment.toInt(),
                isPdf: sibling.isPdf,
                filePath: sibling.filePath,
                recordSibling: sibling,
              ),
            )
          : null,
    );
  }

  Widget _wrapWithPreviewPane(Widget mainContent, BoxConstraints constraints) {
    return BlocBuilder<SettingsBloc, SettingsState>(
      buildWhen: (p, c) => p.searchShowPreview != c.searchShowPreview,
      builder: (context, settings) {
        return ValueListenableBuilder<SearchPreviewTarget?>(
          valueListenable: widget.tab.previewTarget,
          builder: (context, target, _) {
            final inBook = _inBookParameters;
            final available = constraints.maxWidth;
            const spec = SidePaneSpecs.searchPreview;
            final minWidth = available < spec.minPaneWidth
                ? available
                : spec.minPaneWidth;
            final maxWidth = (available - spec.dragLeavesForMain!).clamp(
              minWidth,
              available,
            );
            final paneWidth =
                (_previewPaneWidthOverride ??
                        available * spec.defaultPaneFraction!)
                    .clamp(minWidth, maxWidth);
            final isOpen = settings.searchShowPreview && target != null;
            return AdaptiveSidePane(
              isOpen: isOpen,
              alignment: AlignmentDirectional.centerStart,
              mainContent: mainContent,
              paneContent: BookPreviewPanel(
                isOpen: isOpen,
                book: target?.book,
                onClose: _closePreview,
                initialTextIndex: target != null && !target.isPdf
                    ? target.segment
                    : null,
                initialPdfPage: target != null && target.isPdf
                    ? target.segment + 1
                    : null,
                initialTextIsSearchResult: _marksResultLine(
                  _previewSelection?.item,
                ),
                searchText: widget.tab.options.query,
                searchMode: inBook.searchMode,
                searchDistance: inBook.distance,
                matchPolicy: inBook.matchPolicy,
                onOpenInReader: (_, {bool? forcePdf}) {
                  final openTarget = widget.tab.previewTarget.value;
                  if (openTarget == null) return;
                  unawaited(
                    _openLocation(
                      title: openTarget.title,
                      reference: openTarget.reference,
                      segment: openTarget.segment,
                      isPdf: openTarget.isPdf,
                      filePath: openTarget.filePath,
                      marksResultLine: _marksResultLine(
                        _previewSelection?.item,
                      ),
                    ),
                  );
                },
              ),
              paneWidth: paneWidth,
              minPaneWidth: minWidth,
              maxPaneWidth: maxWidth,
              minMainContentWidth:
                  SidePaneSpecs.searchPreview.minMainContentWidth,
              isResizable: true,
              autoHandleResponsiveVisibility: false,
              onPaneWidthChanged: (w) => _previewPaneWidthOverride = w,
              onClose: _closePreview,
            );
          },
        );
      },
    );
  }
}

/// המלצה לצמצם את ההיקף, כשהחיפוש רץ על כל הספרייה.
class _NarrowScopeBanner extends StatelessWidget {
  const _NarrowScopeBanner();

  @override
  Widget build(BuildContext context) => _SemanticResultsBanner(
    key: const ValueKey('semantic-narrow-scope-banner'),
    message: context.settingsText(
      'החיפוש מדויק יותר כשמצמצמים אותו לספרים או לקטגוריות מסוימות.',
    ),
  );
}

/// החלק הסמנטי נכשל, והתוצאות הן התאמות מילוליות בלבד.
class _OnlyLexicalBanner extends StatelessWidget {
  const _OnlyLexicalBanner();

  @override
  Widget build(BuildContext context) => _SemanticResultsBanner(
    key: const ValueKey('semantic-only-lexical-banner'),
    tone: AppInfoBannerTone.error,
    message: context.settingsText(SemanticSearchMessages.onlyLexicalShown),
  );
}

/// באנר מעל התוצאות, עם מרווח מהקצוות כמו כרטיסי התוצאות.
class _SemanticResultsBanner extends StatelessWidget {
  const _SemanticResultsBanner({
    super.key,
    required this.message,
    this.tone = AppInfoBannerTone.info,
  });

  final String message;
  final AppInfoBannerTone tone;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      AppTokens.spaceSM,
      AppTokens.spaceSM,
      AppTokens.spaceSM,
      0,
    ),
    child: AppInfoBanner(tone: tone, message: message),
  );
}
