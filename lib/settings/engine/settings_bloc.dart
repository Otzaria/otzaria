import 'package:otzaria/book_common/models/book_sort_order.dart';

import 'dart:async';

import 'package:otzaria/core/download_network_policy.dart';

import 'package:otzaria/indexing/models/indexing_resource_policy.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/settings/engine/settings_event.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/engine/settings_state.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/settings/services/per_book_settings_service.dart';
import 'package:otzaria/plugins/services/plugin_network_policy.dart';

class SettingsBloc extends Bloc<SettingsEvent, SettingsState> {
  final SettingsRepository _repository;
  final Future<void> Function(String fontFamily) _ensureFontLoaded;
  StreamSubscription<String>? _externalChangesSubscription;

  /// [initialSettings] מונע קפיצה מברירות מחדל להגדרות השמורות במסך הראשון.
  /// [externalChanges] מסנכרן כתיבות חיצוניות; בלעדיו מתקבלים רק אירועי הבלוק.
  SettingsBloc({
    required SettingsRepository repository,
    Map<String, dynamic>? initialSettings,
    Stream<String>? externalChanges,
    @visibleForTesting
    Future<void> Function(String fontFamily)? ensureFontLoaded,
  }) : _repository = repository,
       _ensureFontLoaded = ensureFontLoaded ?? AppFonts.ensureFontLoaded,
       super(
         initialSettings == null
             ? SettingsState.initial()
             : _stateFromSettings(
                 initialSettings,
                 protectedModePasswordSet: repository
                     .hasProtectedModePassword(),
               ),
       ) {
    on<LoadSettings>(_onLoadSettings);
    on<UpdateDarkMode>(_onUpdateDarkMode);
    on<UpdateFollowSystemTheme>(_onUpdateFollowSystemTheme);
    on<UpdateThemeMode>(_onUpdateThemeMode);
    on<UpdateSeedColor>(_onUpdateSeedColor);
    on<UpdateDarkSeedColor>(_onUpdateDarkSeedColor);
    on<UpdateTextMaxWidth>(_onUpdateTextMaxWidth);
    on<UpdateFontSize>(_onUpdateFontSize);
    on<UpdateFontFamily>(_onUpdateFontFamily);
    on<UpdateCommentatorsFontFamily>(_onUpdateCommentatorsFontFamily);
    on<UpdateFontBold>(_onUpdateFontBold);
    on<UpdateCommentatorsFontBold>(_onUpdateCommentatorsFontBold);
    on<CommentatorsFontSizeEvent>(
      _onCommentatorsFontSizeChanged,
      transformer: sequential(),
    );
    on<UpdateSearchResultsFontSize>(_onUpdateSearchResultsFontSize);
    on<UpdateLineHeight>(_onUpdateLineHeight);
    on<UpdateShowOtzarHachochma>(_onUpdateShowOtzarHachochma);
    on<UpdateShowHebrewBooks>(_onUpdateShowHebrewBooks);
    on<UpdateShowLocalHebrewBooks>(_onUpdateShowLocalHebrewBooks);
    on<UpdateShowExternalBooks>(_onUpdateShowExternalBooks);
    on<UpdateIndexUpdateMode>(_onUpdateIndexUpdateMode);
    on<UpdateIndexPdfBooks>(_onUpdateIndexPdfBooks);
    on<UpdateIndexingResourceMode>(
      _onUpdateIndexingResourceMode,
      transformer: sequential(),
    );
    on<UpdateTextDisplayPolicy>(_onUpdateTextDisplayPolicy);
    on<UpdateDefaultContinuousReadingMode>(
      _onUpdateDefaultContinuousReadingMode,
    );
    on<UpdateMikraTraditionalLayout>(_onUpdateMikraTraditionalLayout);
    on<UpdateDefaultSidebarOpen>(_onUpdateDefaultSidebarOpen);
    on<UpdateDefaultCommentaryOpen>(_onUpdateDefaultCommentaryOpen);
    on<UpdateSidebarWidth>(_onUpdateSidebarWidth);
    on<UpdateFacetFilteringWidth>(_onUpdateFacetFilteringWidth);
    on<UpdateExternalResultsFirst>(_onUpdateExternalResultsFirst);
    on<UpdateCommentaryPaneWidth>(_onUpdateCommentaryPaneWidth);
    on<UpdateCopyWithHeaders>(_onUpdateCopyWithHeaders);
    on<UpdateCopyHeaderFormat>(_onUpdateCopyHeaderFormat);
    on<UpdateBookSortOrder>(_onUpdateBookSortOrder, transformer: sequential());
    on<UpdateTorahCopyCitation>(_onUpdateTorahCopyCitation);
    on<UpdateLibraryViewMode>(_onUpdateLibraryViewMode);
    on<UpdateLibraryShowPreview>(_onUpdateLibraryShowPreview);
    on<UpdateSearchShowPreview>(_onUpdateSearchShowPreview);
    on<ResetShortcuts>(_onResetShortcuts);
    on<UpdateShortcut>(_onUpdateShortcut);
    on<UpdateEnablePerBookSettings>(_onUpdateEnablePerBookSettings);
    on<UpdatePdfBookViewByDefault>(_onUpdatePdfBookViewByDefault);
    on<UpdateOfflineMode>(_onUpdateOfflineMode);
    on<UpdateDownloadsWifiOnly>(_onUpdateDownloadsWifiOnly);
    on<UpdateSoftwareAndBookUpdatesEnabled>(
      _onUpdateSoftwareAndBookUpdatesEnabled,
    );
    on<UpdatePersonalNotesCollapsedByDefault>(
      _onUpdatePersonalNotesCollapsedByDefault,
    );
    on<UpdateCompactMenuMode>(_onUpdateCompactMenuMode);
    on<UpdateFullscreenAutoHideToolbar>(_onUpdateFullscreenAutoHideToolbar);
    on<UpdateAutoSync>(_onUpdateAutoSync);
    on<UpdateUpdateCheckFrequency>(_onUpdateUpdateCheckFrequency);
    on<UpdateBackupPath>(_onUpdateBackupPath);
    on<UpdateAutoBackupFrequency>(_onUpdateAutoBackupFrequency);
    on<UpdateBackupRetentionProfile>(_onUpdateBackupRetentionProfile);
    on<UpdateBackupSection>(_onUpdateBackupSection, transformer: sequential());
    on<IncludeAllBackupSections>(
      _onIncludeAllBackupSections,
      transformer: sequential(),
    );
    on<UpdateSplitedView>(_onUpdateSplitedView);
    on<ExternalSettingChanged>(_onExternalSettingChanged);
    on<UpdateOpenBooksInNewTab>(_onUpdateOpenBooksInNewTab);
    on<UpdateReadingTabsPlacement>(_onUpdateReadingTabsPlacement);
    on<UpdateReadingTabsColumnWidth>(_onUpdateReadingTabsColumnWidth);
    on<UpdateReadingTabsColumnCollapsed>(_onUpdateReadingTabsColumnCollapsed);
    on<UpdateMergeUserBooksIntoLibrary>(_onUpdateMergeUserBooksIntoLibrary);
    on<UpdateProtectedModeEnabled>(_onUpdateProtectedModeEnabled);
    on<UpdateProtectedModePassword>(_onUpdateProtectedModePassword);
    on<ClearProtectedModePassword>(_onClearProtectedModePassword);
    on<UpdateHiddenBuiltInToolIds>(_onUpdateHiddenBuiltInToolIds);
    on<UpdateBuiltInToolsPinnedToNavRail>(_onUpdateBuiltInToolsPinnedToNavRail);
    on<UpdateBuiltInToolsOrder>(
      _onUpdateBuiltInToolsOrder,
      transformer: sequential(),
    );
    on<UpdateSettingsLanguageCode>(_onUpdateSettingsLanguageCode);
    _externalChangesSubscription = externalChanges?.listen(
      (key) => add(ExternalSettingChanged(key)),
    );
  }

  @override
  void onChange(Change<SettingsState> change) {
    super.onChange(change);
    if (change.currentState.isOfflineMode != change.nextState.isOfflineMode) {
      PluginNetworkPolicy.notifyChanged();
    }
  }

  @override
  Future<void> close() async {
    await _externalChangesSubscription?.cancel();
    return super.close();
  }

  /// כתיבה לקובץ ההגדרות, גם של הבלוק עצמו: קוראים הכל מחדש, כמו בטעינה.
  /// מצב זהה לא נפלט (Equatable), ולכן הכתיבות של הבלוק עצמו לא מרעננות.
  Future<void> _onExternalSettingChanged(
    ExternalSettingChanged event,
    Emitter<SettingsState> emit,
  ) async {
    final settings = _repository.readSettings();
    final fresh = _stateFromSettings(
      settings,
      protectedModePasswordSet: _repository.hasProtectedModePassword(),
    );
    if (fresh == state) return;
    final fontChanged =
        fresh.fontFamily != state.fontFamily ||
        fresh.commentatorsFontFamily != state.commentatorsFontFamily;
    emit(fresh);
    if (fontChanged) {
      await _ensureFontLoaded(fresh.fontFamily);
      await _ensureFontLoaded(fresh.commentatorsFontFamily);
    }
  }

  Future<void> _onLoadSettings(
    LoadSettings event,
    Emitter<SettingsState> emit,
  ) async {
    final settings = await _repository.loadSettings();

    emit(
      _stateFromSettings(
        settings,
        protectedModePasswordSet: _repository.hasProtectedModePassword(),
      ),
    );

    // גופן מערכת דורש סריקת כל גופני המערכת — לכן טוענים אחרי הפליטה, אחרת
    // החלון נחשף בעיצוב ברירת המחדל עד סיום הסריקה (issue #1245).
    await _ensureFontLoaded(settings['fontFamily'] as String);
    await _ensureFontLoaded(settings['commentatorsFontFamily'] as String);
    // גופן "מפרשים תחתונים" בצורת הדף נשמר מחוץ ל-state — בלי טעינה כאן
    // גופן מערכת מתאפס ל-fallback אחרי הפעלה מחדש (issue #849).
    await _ensureFontLoaded(
      settings['pageShapeBottomFont'] as String? ?? AppFonts.defaultFont,
    );
  }

  static SettingsState _stateFromSettings(
    Map<String, dynamic> settings, {
    required bool protectedModePasswordSet,
  }) {
    return SettingsState(
      isDarkMode: settings['isDarkMode'],
      followSystemTheme: settings['followSystemTheme'] ?? false,
      seedColor: settings['seedColor'],
      darkSeedColor: settings['darkSeedColor'],
      textMaxWidth: settings['textMaxWidth'],
      fontSize: settings['fontSize'],
      fontFamily: settings['fontFamily'],
      commentatorsFontFamily: settings['commentatorsFontFamily'],
      fontBold: settings['fontBold'] ?? false,
      commentatorsFontBold: settings['commentatorsFontBold'] ?? false,
      commentatorsFontSize: settings['commentatorsFontSize'],
      searchResultsFontSize: settings['searchResultsFontSize'],
      lineHeight: settings['lineHeight'],
      showOtzarHachochma: settings['showOtzarHachochma'],
      showHebrewBooks: settings['showHebrewBooks'],
      showLocalHebrewBooks: settings['showLocalHebrewBooks'] ?? true,
      showExternalBooks: settings['showExternalBooks'],
      indexUpdateMode: settings['indexUpdateMode'],
      indexingResourceMode:
          settings['indexingResourceMode'] ?? IndexingResourceMode.automatic,
      indexPdfBooks: settings['indexPdfBooks'] ?? true,
      textDisplayPolicy: settings['textDisplayPolicy'] as TextDisplayPolicy?,
      defaultContinuousReadingMode:
          settings['defaultContinuousReadingMode'] ?? false,
      mikraTraditionalLayout: settings['mikraTraditionalLayout'] ?? true,
      defaultSidebarOpen: settings['defaultSidebarOpen'],
      defaultCommentaryOpen: settings['defaultCommentaryOpen'],
      sidebarWidth: settings['sidebarWidth'],
      facetFilteringWidth: settings['facetFilteringWidth'],
      externalResultsFirst: settings['externalResultsFirst'] ?? false,
      commentaryPaneWidth: settings['commentaryPaneWidth'],
      copyWithHeaders: settings['copyWithHeaders'],
      copyHeaderFormat: settings['copyHeaderFormat'],
      torahCopyCitation: settings['torahCopyCitation'] ?? 'chapter',
      libraryViewMode: settings['libraryViewMode'],
      bookSortOrder: settings['bookSortOrder'] ?? BookSortOrder.catalog,
      libraryShowPreview: settings['libraryShowPreview'],
      libraryShowPreviewShortWindow: settings['libraryShowPreviewShortWindow'],
      searchShowPreview: settings['searchShowPreview'] ?? true,
      shortcuts: Map<String, String>.unmodifiable(
        Map<String, String>.from(settings['shortcuts'] as Map),
      ),
      enablePerBookSettings: settings['enablePerBookSettings'],
      pdfBookViewByDefault: settings['pdfBookViewByDefault'] ?? false,
      isOfflineMode: settings['isOfflineMode'] ?? false,
      downloadsWifiOnly: settings['downloadsWifiOnly'] ?? false,
      softwareAndBookUpdatesEnabled:
          settings['softwareAndBookUpdatesEnabled'] ?? true,
      personalNotesCollapsedByDefault:
          settings['personalNotesCollapsedByDefault'] ?? true,
      compactMenuMode: settings['compactMenuMode'] ?? false,
      compactMenuModeIsSet: settings['compactMenuMode'] != null,
      fullscreenAutoHideToolbar: settings['fullscreenAutoHideToolbar'] ?? true,
      autoSync: settings['autoSync'] ?? true,
      updateCheckFrequency: settings['updateCheckFrequency'] ?? '',
      backupPath: settings['backupPath'] ?? '',
      autoBackupFrequency: settings['autoBackupFrequency'] ?? 'weekly',
      backupRetentionProfile: settings['backupRetentionProfile'] ?? '',
      backupSections: Map<String, bool>.unmodifiable(
        settings['backupSections'] as Map<String, bool>? ?? const {},
      ),
      splitedView: settings['splitedView'] ?? true,
      libraryPath: settings['libraryPath'] ?? '',
      hebrewBooksPath: settings['hebrewBooksPath'] ?? '',
      openBooksInNewTab: settings['openBooksInNewTab'] ?? false,
      readingTabsPlacement:
          settings['readingTabsPlacement'] ??
          SettingsRepository.readingTabsPlacementTop,
      readingTabsColumnWidth:
          settings['readingTabsColumnWidth'] ??
          SettingsRepository.defaultReadingTabsColumnWidth,
      readingTabsColumnCollapsed:
          settings['readingTabsColumnCollapsed'] ?? false,
      mergeUserBooksIntoLibrary: settings['mergeUserBooksIntoLibrary'] ?? false,
      protectedModeEnabled: settings['protectedModeEnabled'] ?? false,
      protectedModePasswordSet: protectedModePasswordSet,
      hiddenBuiltInToolIds:
          (settings['hiddenBuiltInToolIds'] as Set<String>?) ?? <String>{},
      builtInToolsPinnedToNavRail:
          (settings['builtInToolsPinnedToNavRail'] as Set<String>?) ??
          <String>{},
      builtInToolsOrder:
          (settings['builtInToolsOrder'] as List<String>?) ?? <String>[],
      settingsLanguageCode:
          (settings['settingsLanguageCode'] as String?) ??
          kDefaultSettingsLanguageCode,
    );
  }

  Future<void> _onUpdateSettingsLanguageCode(
    UpdateSettingsLanguageCode event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateSettingsLanguageCode(event.settingsLanguageCode);
    emit(state.copyWith(settingsLanguageCode: event.settingsLanguageCode));
  }

  Future<void> _onUpdateEnablePerBookSettings(
    UpdateEnablePerBookSettings event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateEnablePerBookSettings(event.enablePerBookSettings);
    emit(state.copyWith(enablePerBookSettings: event.enablePerBookSettings));
  }

  Future<void> _onUpdatePdfBookViewByDefault(
    UpdatePdfBookViewByDefault event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updatePdfBookViewByDefault(event.pdfBookViewByDefault);
    emit(state.copyWith(pdfBookViewByDefault: event.pdfBookViewByDefault));
  }

  Future<void> _onUpdateDownloadsWifiOnly(
    UpdateDownloadsWifiOnly event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateDownloadsWifiOnly(event.enabled);
    emit(state.copyWith(downloadsWifiOnly: event.enabled));
    unawaited(DownloadNetworkPolicy.instance.refresh());
  }

  Future<void> _onUpdateOfflineMode(
    UpdateOfflineMode event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateOfflineMode(event.isOfflineMode);
    emit(state.copyWith(isOfflineMode: event.isOfflineMode));
  }

  Future<void> _onUpdateSoftwareAndBookUpdatesEnabled(
    UpdateSoftwareAndBookUpdatesEnabled event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateSoftwareAndBookUpdatesEnabled(event.enabled);
    emit(state.copyWith(softwareAndBookUpdatesEnabled: event.enabled));
  }

  Future<void> _onUpdatePersonalNotesCollapsedByDefault(
    UpdatePersonalNotesCollapsedByDefault event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updatePersonalNotesCollapsedByDefault(
      event.collapsedByDefault,
    );
    emit(
      state.copyWith(personalNotesCollapsedByDefault: event.collapsedByDefault),
    );
  }

  Future<void> _onUpdateAutoSync(
    UpdateAutoSync event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateAutoSync(event.enabled);
    emit(state.copyWith(autoSync: event.enabled));
  }

  Future<void> _onUpdateUpdateCheckFrequency(
    UpdateUpdateCheckFrequency event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateUpdateCheckFrequency(event.value);
    emit(state.copyWith(updateCheckFrequency: event.value));
  }

  Future<void> _onUpdateBackupPath(
    UpdateBackupPath event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateBackupPath(event.path);
    emit(state.copyWith(backupPath: event.path));
  }

  Future<void> _onUpdateAutoBackupFrequency(
    UpdateAutoBackupFrequency event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateAutoBackupFrequency(event.frequency);
    emit(state.copyWith(autoBackupFrequency: event.frequency));
  }

  Future<void> _onUpdateBackupRetentionProfile(
    UpdateBackupRetentionProfile event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateBackupRetentionProfile(event.profile);
    emit(state.copyWith(backupRetentionProfile: event.profile));
  }

  Future<void> _onUpdateBackupSection(
    UpdateBackupSection event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateBackupSection(event.key, event.include);
    emit(
      state.copyWith(
        backupSections: Map.unmodifiable({
          ...state.backupSections,
          event.key: event.include,
        }),
      ),
    );
  }

  Future<void> _onIncludeAllBackupSections(
    IncludeAllBackupSections event,
    Emitter<SettingsState> emit,
  ) async {
    await Future.wait(
      SettingsRepository.backupSectionKeys.map(
        (key) => _repository.updateBackupSection(key, true),
      ),
    );
    emit(
      state.copyWith(
        backupSections: Map.unmodifiable({
          for (final key in SettingsRepository.backupSectionKeys) key: true,
        }),
      ),
    );
  }

  Future<void> _onUpdateSplitedView(
    UpdateSplitedView event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateSplitedView(event.splitedView);
    emit(state.copyWith(splitedView: event.splitedView));
    _cleanupRedundantPerBookSettings();
  }

  Future<void> _onUpdateCompactMenuMode(
    UpdateCompactMenuMode event,
    Emitter<SettingsState> emit,
  ) async {
    final value = event.compactMenuMode;
    await _repository.updateCompactMenuMode(value);
    emit(
      state.copyWith(
        compactMenuMode: value ?? false,
        compactMenuModeIsSet: value != null,
      ),
    );
  }

  Future<void> _onUpdateFullscreenAutoHideToolbar(
    UpdateFullscreenAutoHideToolbar event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateFullscreenAutoHideToolbar(event.autoHide);
    emit(state.copyWith(fullscreenAutoHideToolbar: event.autoHide));
  }

  Future<void> _onUpdateOpenBooksInNewTab(
    UpdateOpenBooksInNewTab event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateOpenBooksInNewTab(event.enabled);
    emit(state.copyWith(openBooksInNewTab: event.enabled));
  }

  Future<void> _onUpdateReadingTabsPlacement(
    UpdateReadingTabsPlacement event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateReadingTabsPlacement(event.placement);
    emit(state.copyWith(readingTabsPlacement: event.placement));
  }

  Future<void> _onUpdateReadingTabsColumnWidth(
    UpdateReadingTabsColumnWidth event,
    Emitter<SettingsState> emit,
  ) async {
    final width = event.width.clamp(
      SettingsRepository.minReadingTabsColumnWidth,
      SettingsRepository.maxReadingTabsColumnWidth,
    );
    await _repository.updateReadingTabsColumnWidth(width);
    emit(state.copyWith(readingTabsColumnWidth: width));
  }

  Future<void> _onUpdateReadingTabsColumnCollapsed(
    UpdateReadingTabsColumnCollapsed event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateReadingTabsColumnCollapsed(event.collapsed);
    emit(state.copyWith(readingTabsColumnCollapsed: event.collapsed));
  }

  Future<void> _onUpdateMergeUserBooksIntoLibrary(
    UpdateMergeUserBooksIntoLibrary event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateMergeUserBooksIntoLibrary(
      event.mergeUserBooksIntoLibrary,
    );
    emit(
      state.copyWith(
        mergeUserBooksIntoLibrary: event.mergeUserBooksIntoLibrary,
      ),
    );
  }

  Future<void> _onUpdateProtectedModeEnabled(
    UpdateProtectedModeEnabled event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateProtectedModeEnabled(event.enabled);
    emit(state.copyWith(protectedModeEnabled: event.enabled));
  }

  Future<void> _onUpdateProtectedModePassword(
    UpdateProtectedModePassword event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateProtectedModePassword(event.password);
    emit(state.copyWith(protectedModePasswordSet: true));
  }

  Future<void> _onClearProtectedModePassword(
    ClearProtectedModePassword event,
    Emitter<SettingsState> emit,
  ) async {
    // אי אפשר להסיר סיסמה כשמצב הסייפר פעיל - יש להשבית אותו קודם.
    if (state.protectedModeEnabled) return;
    await _repository.clearProtectedModePassword();
    emit(state.copyWith(protectedModePasswordSet: false));
  }

  Future<void> _onUpdateHiddenBuiltInToolIds(
    UpdateHiddenBuiltInToolIds event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateHiddenBuiltInToolIds(event.hiddenBuiltInToolIds);
    emit(state.copyWith(hiddenBuiltInToolIds: event.hiddenBuiltInToolIds));
  }

  Future<void> _onUpdateBuiltInToolsPinnedToNavRail(
    UpdateBuiltInToolsPinnedToNavRail event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateBuiltInToolsPinnedToNavRail(
      event.builtInToolsPinnedToNavRail,
    );
    emit(
      state.copyWith(
        builtInToolsPinnedToNavRail: event.builtInToolsPinnedToNavRail,
      ),
    );
  }

  Future<void> _onUpdateBuiltInToolsOrder(
    UpdateBuiltInToolsOrder event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateBuiltInToolsOrder(event.builtInToolsOrder);
    emit(state.copyWith(builtInToolsOrder: event.builtInToolsOrder));
  }

  Future<void> _onUpdateDarkMode(
    UpdateDarkMode event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateDarkMode(event.isDarkMode);
    emit(state.copyWith(isDarkMode: event.isDarkMode));
  }

  Future<void> _onUpdateFollowSystemTheme(
    UpdateFollowSystemTheme event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateFollowSystemTheme(event.followSystemTheme);
    emit(state.copyWith(followSystemTheme: event.followSystemTheme));
  }

  Future<void> _onUpdateThemeMode(
    UpdateThemeMode event,
    Emitter<SettingsState> emit,
  ) async {
    final followSystem = event.mode == ThemeMode.system;
    await _repository.updateFollowSystemTheme(followSystem);
    if (followSystem) {
      emit(state.copyWith(followSystemTheme: true));
      return;
    }
    final isDark = event.mode == ThemeMode.dark;
    await _repository.updateDarkMode(isDark);
    emit(state.copyWith(followSystemTheme: false, isDarkMode: isDark));
  }

  Future<void> _onUpdateSeedColor(
    UpdateSeedColor event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateSeedColor(event.seedColor);
    emit(state.copyWith(seedColor: event.seedColor));
  }

  Future<void> _onUpdateDarkSeedColor(
    UpdateDarkSeedColor event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateDarkSeedColor(event.darkSeedColor);
    emit(state.copyWith(darkSeedColor: event.darkSeedColor));
  }

  Future<void> _onUpdateTextMaxWidth(
    UpdateTextMaxWidth event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateTextMaxWidth(event.textMaxWidth);
    emit(state.copyWith(textMaxWidth: event.textMaxWidth));
  }

  Future<void> _onUpdateFontSize(
    UpdateFontSize event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateFontSize(event.fontSize);
    emit(state.copyWith(fontSize: event.fontSize));

    // ניקוי קבצי per_book_settings מיותרים
    _cleanupRedundantPerBookSettings();
  }

  Future<void> _onUpdateFontFamily(
    UpdateFontFamily event,
    Emitter<SettingsState> emit,
  ) async {
    await AppFonts.ensureFontLoaded(event.fontFamily);
    await _repository.updateFontFamily(event.fontFamily);
    emit(state.copyWith(fontFamily: event.fontFamily));
  }

  Future<void> _onUpdateCommentatorsFontFamily(
    UpdateCommentatorsFontFamily event,
    Emitter<SettingsState> emit,
  ) async {
    await AppFonts.ensureFontLoaded(event.commentatorsFontFamily);
    await _repository.updateCommentatorsFontFamily(
      event.commentatorsFontFamily,
    );
    emit(state.copyWith(commentatorsFontFamily: event.commentatorsFontFamily));
  }

  Future<void> _onUpdateFontBold(
    UpdateFontBold event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateFontBold(event.fontBold);
    emit(state.copyWith(fontBold: event.fontBold));
  }

  Future<void> _onUpdateCommentatorsFontBold(
    UpdateCommentatorsFontBold event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateCommentatorsFontBold(event.commentatorsFontBold);
    emit(state.copyWith(commentatorsFontBold: event.commentatorsFontBold));
  }

  Future<void> _onCommentatorsFontSizeChanged(
    CommentatorsFontSizeEvent event,
    Emitter<SettingsState> emit,
  ) async {
    final next = switch (event) {
      UpdateCommentatorsFontSize(:final commentatorsFontSize) =>
        commentatorsFontSize,
      AdjustCommentatorsFontSize(:final delta) =>
        (state.commentatorsFontSize + delta).clamp(10.0, 40.0),
    };
    if (next == state.commentatorsFontSize) return;
    await _repository.updateCommentatorsFontSize(next);
    emit(state.copyWith(commentatorsFontSize: next));
  }

  Future<void> _onUpdateSearchResultsFontSize(
    UpdateSearchResultsFontSize event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateSearchResultsFontSize(event.searchResultsFontSize);
    emit(state.copyWith(searchResultsFontSize: event.searchResultsFontSize));
  }

  Future<void> _onUpdateLineHeight(
    UpdateLineHeight event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateLineHeight(event.lineHeight);
    emit(state.copyWith(lineHeight: event.lineHeight));
  }

  Future<void> _onUpdateShowOtzarHachochma(
    UpdateShowOtzarHachochma event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateShowOtzarHachochma(event.showOtzarHachochma);
    emit(state.copyWith(showOtzarHachochma: event.showOtzarHachochma));
  }

  Future<void> _onUpdateShowHebrewBooks(
    UpdateShowHebrewBooks event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateShowHebrewBooks(event.showHebrewBooks);
    emit(state.copyWith(showHebrewBooks: event.showHebrewBooks));
  }

  Future<void> _onUpdateShowLocalHebrewBooks(
    UpdateShowLocalHebrewBooks event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateShowLocalHebrewBooks(event.showLocalHebrewBooks);
    emit(state.copyWith(showLocalHebrewBooks: event.showLocalHebrewBooks));
  }

  Future<void> _onUpdateShowExternalBooks(
    UpdateShowExternalBooks event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateShowExternalBooks(event.showExternalBooks);
    emit(state.copyWith(showExternalBooks: event.showExternalBooks));
  }

  Future<void> _onUpdateIndexingResourceMode(
    UpdateIndexingResourceMode event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateIndexingResourceMode(event.mode);
    emit(state.copyWith(indexingResourceMode: event.mode));
  }

  Future<void> _onUpdateIndexPdfBooks(
    UpdateIndexPdfBooks event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateIndexPdfBooks(event.indexPdfBooks);
    emit(state.copyWith(indexPdfBooks: event.indexPdfBooks));
  }

  Future<void> _onUpdateIndexUpdateMode(
    UpdateIndexUpdateMode event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateIndexUpdateMode(event.indexUpdateMode);
    emit(state.copyWith(indexUpdateMode: event.indexUpdateMode));
  }

  Future<void> _onUpdateMikraTraditionalLayout(
    UpdateMikraTraditionalLayout event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateMikraTraditionalLayout(
      event.mikraTraditionalLayout,
    );
    emit(state.copyWith(mikraTraditionalLayout: event.mikraTraditionalLayout));

    // ספר שבחירתו שווה עכשיו לברירת המחדל יירש אותה מעתה.
    _cleanupRedundantPerBookSettings();
  }

  Future<void> _onUpdateDefaultContinuousReadingMode(
    UpdateDefaultContinuousReadingMode event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateDefaultContinuousReadingMode(
      event.defaultContinuousReadingMode,
    );
    emit(
      state.copyWith(
        defaultContinuousReadingMode: event.defaultContinuousReadingMode,
      ),
    );

    // ניקוי קבצי per_book_settings מיותרים
    _cleanupRedundantPerBookSettings();
  }

  Future<void> _onUpdateDefaultSidebarOpen(
    UpdateDefaultSidebarOpen event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateDefaultSidebarOpen(event.defaultSidebarOpen);
    emit(state.copyWith(defaultSidebarOpen: event.defaultSidebarOpen));
  }

  Future<void> _onUpdateDefaultCommentaryOpen(
    UpdateDefaultCommentaryOpen event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateDefaultCommentaryOpen(event.defaultCommentaryOpen);
    emit(state.copyWith(defaultCommentaryOpen: event.defaultCommentaryOpen));
  }

  Future<void> _onUpdateSidebarWidth(
    UpdateSidebarWidth event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateSidebarWidth(event.sidebarWidth);
    emit(state.copyWith(sidebarWidth: event.sidebarWidth));
  }

  Future<void> _onUpdateFacetFilteringWidth(
    UpdateFacetFilteringWidth event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateFacetFilteringWidth(event.facetFilteringWidth);
    emit(state.copyWith(facetFilteringWidth: event.facetFilteringWidth));
  }

  Future<void> _onUpdateExternalResultsFirst(
    UpdateExternalResultsFirst event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateExternalResultsFirst(event.externalResultsFirst);
    emit(state.copyWith(externalResultsFirst: event.externalResultsFirst));
  }

  Future<void> _onUpdateCommentaryPaneWidth(
    UpdateCommentaryPaneWidth event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateCommentaryPaneWidth(event.commentaryPaneWidth);
    emit(state.copyWith(commentaryPaneWidth: event.commentaryPaneWidth));
  }

  Future<void> _onUpdateCopyWithHeaders(
    UpdateCopyWithHeaders event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateCopyWithHeaders(event.copyWithHeaders);
    emit(state.copyWith(copyWithHeaders: event.copyWithHeaders));
  }

  Future<void> _onUpdateTorahCopyCitation(
    UpdateTorahCopyCitation event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateTorahCopyCitation(event.torahCopyCitation);
    emit(state.copyWith(torahCopyCitation: event.torahCopyCitation));
  }

  Future<void> _onUpdateCopyHeaderFormat(
    UpdateCopyHeaderFormat event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateCopyHeaderFormat(event.copyHeaderFormat);
    emit(state.copyWith(copyHeaderFormat: event.copyHeaderFormat));
  }

  Future<void> _onUpdateBookSortOrder(
    UpdateBookSortOrder event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateBookSortOrder(event.order);
    emit(state.copyWith(bookSortOrder: event.order));
  }

  Future<void> _onUpdateLibraryViewMode(
    UpdateLibraryViewMode event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateLibraryViewMode(event.libraryViewMode);
    emit(state.copyWith(libraryViewMode: event.libraryViewMode));
  }

  Future<void> _onUpdateLibraryShowPreview(
    UpdateLibraryShowPreview event,
    Emitter<SettingsState> emit,
  ) async {
    if (event.shortWindow) {
      await _repository.updateLibraryShowPreviewShortWindow(
        event.libraryShowPreview,
      );
      emit(
        state.copyWith(libraryShowPreviewShortWindow: event.libraryShowPreview),
      );
      return;
    }
    await _repository.updateLibraryShowPreview(event.libraryShowPreview);
    emit(state.copyWith(libraryShowPreview: event.libraryShowPreview));
  }

  Future<void> _onUpdateSearchShowPreview(
    UpdateSearchShowPreview event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateSearchShowPreview(event.searchShowPreview);
    emit(state.copyWith(searchShowPreview: event.searchShowPreview));
  }

  Future<void> _onResetShortcuts(
    ResetShortcuts event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.resetShortcuts();
    final shortcuts = await _repository.getShortcuts();
    emit(
      state.copyWith(
        shortcuts: Map<String, String>.unmodifiable(shortcuts),
      ),
    );
  }

  Future<void> _onUpdateShortcut(
    UpdateShortcut event,
    Emitter<SettingsState> emit,
  ) async {
    await _repository.updateShortcut(event.key, event.value);
    final shortcuts = await _repository.getShortcuts();
    emit(
      state.copyWith(
        shortcuts: Map<String, String>.unmodifiable(shortcuts),
      ),
    );
  }

  Future<void> _onUpdateTextDisplayPolicy(
    UpdateTextDisplayPolicy event,
    Emitter<SettingsState> emit,
  ) async {
    await _emitPolicy(
      emit,
      state.copyWith(textDisplayPolicy: event.textDisplayPolicy),
    );
    _cleanupRedundantPerBookSettings();
  }

  /// שומר את המדיניות של [next] ומשדר אותו — כל אירועי תצוגת הטקסט, הישנים
  /// והחדש, מסתיימים כאן.
  Future<void> _emitPolicy(
    Emitter<SettingsState> emit,
    SettingsState next,
  ) async {
    await _repository.updateTextDisplayPolicy(next.textDisplayPolicy);
    emit(next);
  }

  /// ניקוי קבצי per_book_settings שהפכו למיותרים
  void _cleanupRedundantPerBookSettings() {
    // הרצה אסינכרונית ללא המתנה כדי לא לחסום את ה-UI
    // בטסטים, זה עלול להיכשל בגלל חוסר פלאגין, אז נתפוס שגיאות
    try {
      PerBookSettings.cleanupRedundantSettings(
        defaultFontSize: state.fontSize,
        defaultRemoveNikud: state.defaultRemoveNikud,
        removeNikudFromTanach: state.removeNikudFromTanach,
        defaultRemovePunctuation: state.defaultRemovePunctuation,
        defaultShowSplitView: state.splitedView,
        defaultContinuousReadingMode: state.defaultContinuousReadingMode,
        defaultMikraTraditionalLayout: state.mikraTraditionalLayout,
      );
    } catch (e) {
      // בטסטים או בסביבות ללא פלאגין, זה בסדר להתעלם
      // השגיאה לא קריטית
    }
  }
}
