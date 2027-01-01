import 'package:otzaria/indexing/models/indexing_resource_policy.dart';
import 'package:otzaria/book_common/models/book_sort_order.dart';
import 'package:flutter/material.dart';
import 'package:equatable/equatable.dart';
import 'package:otzaria/indexing/models/index_update_mode.dart';
import 'package:otzaria/settings/engine/settings_repository.dart';
import 'package:otzaria/settings/l10n/settings_language.dart';
import 'package:otzaria/text_display/text_display_exports.dart';
import 'package:otzaria/theme/app_fonts.dart';
import 'package:otzaria/theme/app_seed_colors.dart';
import 'package:otzaria/theme/layout_tokens.dart';
import 'package:otzaria/utils/text/text_manipulation.dart' show HolyNameStyle;

class SettingsState extends Equatable {
  final bool isDarkMode;
  final bool followSystemTheme;
  final Color seedColor;
  final Color darkSeedColor;
  // רוחב מקסימלי לטקסט: שלילי = רמה באחוזים (-2 = 90%), 0 = ללא הגבלה,
  // חיובי = פיקסלים (פורמט ישן, נשמר לתאימות)
  final double textMaxWidth;
  final double fontSize;
  final String fontFamily;
  final String commentatorsFontFamily;

  /// הצגת גופן הטקסט הראשי במשקל מודגש (בולד).
  final bool fontBold;

  /// הצגת גופן המפרשים במשקל מודגש (בולד).
  final bool commentatorsFontBold;
  final double commentatorsFontSize;

  /// גודל הטקסט בקטעי תוצאות החיפוש, נפרד מגודל הספר (#2826). כשלא נשמר
  /// ערך, שווה ל-[fontSize]: כך התוצאות נראו לפני ההפרדה.
  final double searchResultsFontSize;
  final double
  lineHeight; // מרווח בין שורות (1.0 = רגיל, 1.5 = מרווח וחצי, וכו')
  final bool showOtzarHachochma;
  final bool showHebrewBooks;

  /// הצגת ספרי היברובוקס שירדו לתיקייה המקומית בתוצאות איתור הספר, גם
  /// כשהצגת הקטלוג החיצוני כבויה (issue #1143).
  final bool showLocalHebrewBooks;
  final bool showExternalBooks;

  /// המדיניות הגלובלית של תצוגת הטקסט (ניקוד, טעמים, פיסוק, שם הוי"ה,
  /// ציונים) — מקור האמת היחיד. הגטרים שאחריה הם תאימות למפתחות הישנים.
  final TextDisplayPolicy textDisplayPolicy;
  bool get showTeamim => textDisplayPolicy.showTeamim;
  bool get replaceHolyNames => textDisplayPolicy.replaceHolyNames;
  HolyNameStyle get holyNameStyle => textDisplayPolicy.holyNameStyle;
  bool get defaultRemoveNikud => textDisplayPolicy.defaultRemoveNikud;
  bool get removeNikudFromTanach => textDisplayPolicy.removeNikudFromTanach;
  bool get defaultRemovePunctuation =>
      textDisplayPolicy.defaultRemovePunctuation;
  final IndexUpdateMode indexUpdateMode;
  final IndexingResourceMode indexingResourceMode;

  /// האם ספרי PDF נכנסים לאינדקס החיפוש.
  final bool indexPdfBooks;

  /// ברירת מחדל להצגת הטקסט ברצף (מצב "קריאה רציפה"). חלה בפתיחת ספר על
  /// ספרים שתומכים בכך בלבד (תנ"ך ותלמוד); בשאר הספרים אין לה השפעה.
  final bool defaultContinuousReadingMode;
  final bool defaultSidebarOpen;
  final bool defaultCommentaryOpen;
  final double sidebarWidth;
  final double facetFilteringWidth;

  /// מיקום בלוק התוצאות ממקור חיצוני (תוסף) במסך החיפוש: true — קודמות
  /// (בראש הרשימה והעץ), false — מאוחרות (בסופם; ברירת המחדל).
  final bool externalResultsFirst;
  final double commentaryPaneWidth;
  final String copyWithHeaders;
  final String copyHeaderFormat;
  final BookSortOrder bookSortOrder;

  final bool searchShowPreview;
  final Map<String, String> shortcuts;
  final bool enablePerBookSettings;
  final bool pdfBookViewByDefault;
  final bool isOfflineMode;
  final bool downloadsWifiOnly;
  final bool personalNotesCollapsedByDefault;
  final bool protectedModeEnabled;

  /// האם הוגדרה סיסמה למצב סייפר. נגזר מה-repository בטעינה ומעודכן בעת שמירה,
  /// כדי שה-UI יתרענן ריאקטיבית גם כשהמצב המוגן עצמו לא מופעל.
  final bool protectedModePasswordSet;

  /// "צפיפות ממשק" שנשמרה. בלי בחירה ([compactMenuModeIsSet] כבוי) זה
  /// false, והצפיפות בפועל לפי החלון: [compactMenuModeFor].
  final bool compactMenuMode;

  /// האם המשתמש בחר "צפיפות ממשק" (יש ערך שמור, גם "רגיל").
  final bool compactMenuModeIsSet;

  /// במסך מלא בדסקטופ סרגל הקורא מוסתר ומוצג בריחוף בראש החלונית.
  final bool fullscreenAutoHideToolbar;
  final bool autoSync;

  /// `UpdateCheckFrequency.storageValue`; ריק = ברירת המחדל.
  final String updateCheckFrequency;

  /// תיקיית הגיבוי שנבחרה; ריק = ברירת המחדל.
  final String backupPath;
  final String autoBackupFrequency;

  /// `RetentionProfile.name`; ריק = ברירת המחדל.
  final String backupRetentionProfile;

  /// מתגי סעיפי הגיבוי לפי מפתח; מפתח חסר = כלול.
  final Map<String, bool> backupSections;

  /// הצגת המפרשים בחלונית בצד ([SettingsRepository.keySplitedView]).
  final bool splitedView;

  /// תיקיית הספרים ([SettingsRepository.keyLibraryPath]); ריק = לא הוגדרה.
  /// נכתבת מחוץ לבלוק (הגדרת הספרייה, LibraryBloc) ומגיעה דרך externalChanges.
  final String libraryPath;

  /// תיקיית ספרי היברובוקס ([SettingsRepository.keyHebrewBooksPath]); ריק = אין.
  final String hebrewBooksPath;

  bool backupIncludes(String key) => backupSections[key] ?? true;

  bool get backupIncludesAllSections => backupSections.values.every((v) => v);

  final bool openBooksInNewTab;

  /// הודעה על תוספים והרחבות שלא היו בשימוש לאורך זמן.
  final bool unusedPluginsNotice;

  /// מיקום כרטיסיות העיון: `top` ברצועת הכותרת, `side` בעמודה אנכית.
  final String readingTabsPlacement;
  final double readingTabsColumnWidth;
  final bool readingTabsColumnCollapsed;

  /// מיזוג תיקיות מותאמות אישית לתוך עץ הספרייה הראשי לפי שם.
  final bool mergeUserBooksIntoLibrary;

  /// מזהי כלים מובנים שהמשתמש בחר להסתיר מהממשק.
  final Set<String> hiddenBuiltInToolIds;

  /// מזהי כלים מובנים שהמשתמש הצמיד לסרגל הניווט הראשי.
  final Set<String> builtInToolsPinnedToNavRail;

  /// סדר הכלים המובנים שהמשתמש קבע (מזהים, לפי הסדר). ריק = סדר הקטלוג.
  final List<String> builtInToolsOrder;

  /// בחירת שפת מסך ההגדרות בלבד: קוד שפה, או `system` להתאמה אוטומטית.
  /// אינה משפיעה על שאר האפליקציה. ראה [resolveSettingsLanguage].
  final String settingsLanguageCode;
  final bool? _softwareAndBookUpdatesEnabled;

  SettingsState({
    required this.isDarkMode,
    required this.followSystemTheme,
    required this.seedColor,
    required this.darkSeedColor,
    required this.textMaxWidth,
    required this.fontSize,
    required this.fontFamily,
    required this.commentatorsFontFamily,
    this.fontBold = false,
    this.commentatorsFontBold = false,
    required this.commentatorsFontSize,
    double? searchResultsFontSize,
    required this.lineHeight,
    required this.showOtzarHachochma,
    required this.showHebrewBooks,
    this.showLocalHebrewBooks = true,
    required this.showExternalBooks,
    TextDisplayPolicy? textDisplayPolicy,
    required this.indexUpdateMode,
    this.indexingResourceMode = IndexingResourceMode.automatic,
    this.indexPdfBooks = true,
    this.defaultContinuousReadingMode = false,
    required this.defaultSidebarOpen,
    required this.defaultCommentaryOpen,
    required this.sidebarWidth,
    required this.facetFilteringWidth,
    required this.externalResultsFirst,
    required this.commentaryPaneWidth,
    required this.copyWithHeaders,
    required this.copyHeaderFormat,
    this.bookSortOrder = BookSortOrder.catalog,
    required this.searchShowPreview,
    required this.shortcuts,
    required this.enablePerBookSettings,
    required this.pdfBookViewByDefault,
    required this.isOfflineMode,
    this.downloadsWifiOnly = false,
    required this.personalNotesCollapsedByDefault,
    required this.protectedModeEnabled,
    this.protectedModePasswordSet = false,
    this.compactMenuMode = false,
    this.compactMenuModeIsSet = false,
    this.fullscreenAutoHideToolbar = true,
    this.autoSync = true,
    this.updateCheckFrequency = '',
    this.backupPath = '',
    this.autoBackupFrequency = 'weekly',
    this.backupRetentionProfile = '',
    this.backupSections = const {},
    this.splitedView = true,
    this.libraryPath = '',
    this.hebrewBooksPath = '',
    this.openBooksInNewTab = false,
    this.unusedPluginsNotice = true,
    this.readingTabsPlacement = SettingsRepository.readingTabsPlacementTop,
    this.readingTabsColumnWidth =
        SettingsRepository.defaultReadingTabsColumnWidth,
    this.readingTabsColumnCollapsed = false,
    this.mergeUserBooksIntoLibrary = false,
    this.hiddenBuiltInToolIds = const <String>{},
    this.builtInToolsPinnedToNavRail = const <String>{},
    this.builtInToolsOrder = const <String>[],
    this.settingsLanguageCode = kDefaultSettingsLanguageCode,
    this._softwareAndBookUpdatesEnabled,
  }) : textDisplayPolicy = textDisplayPolicy ?? TextDisplayPolicy.empty,
       searchResultsFontSize = searchResultsFontSize ?? fontSize;

  /// מרווח השורות בפועל, לפי מצב השמירה לכל ספר.
  double lineHeightForBook(double? bookValue) =>
      (enablePerBookSettings ? bookValue : null) ?? lineHeight;

  /// הזום המקומי נשאר פעיל גם כששמירתו לפתיחה הבאה כבויה.
  double commentatorsFontSizeForBook(double? bookValue) =>
      bookValue ?? commentatorsFontSize;

  factory SettingsState.initial() {
    return SettingsState(
      isDarkMode: false,
      followSystemTheme: false,
      seedColor: AppSeedColors.defaultLight,
      darkSeedColor: AppSeedColors.defaultDark,
      textMaxWidth: 0, // 0 = רוחב מלא; חיובי = רוחב יעד בפיקסלים לוגיים
      fontSize: AppFonts.defaultReadingSize,
      fontFamily: AppFonts.defaultFont,
      commentatorsFontFamily: AppFonts.defaultCommentatorsFont,
      commentatorsFontSize: 22,
      lineHeight: 1.5,
      showOtzarHachochma: false,
      showHebrewBooks: false,
      showLocalHebrewBooks: true,
      showExternalBooks: false,
      indexUpdateMode: IndexUpdateMode.all,
      defaultContinuousReadingMode: false,
      defaultSidebarOpen: false,
      defaultCommentaryOpen: false,
      sidebarWidth: 300,
      facetFilteringWidth: 235,
      externalResultsFirst: false,
      commentaryPaneWidth: LayoutConstraints.commentaryPaneDefaultWidth,

      copyWithHeaders: 'none',
      copyHeaderFormat: 'same_line_after_brackets',
      searchShowPreview: true,
      shortcuts: {},
      enablePerBookSettings: false,
      pdfBookViewByDefault: false,
      isOfflineMode: false,
      personalNotesCollapsedByDefault: true,
      protectedModeEnabled: false,
      softwareAndBookUpdatesEnabled: true,
      mergeUserBooksIntoLibrary: false,
    );
  }

  /// האם השתנה משהו מלבד רוחבי החלוניות וקיפול עמודת הכרטיסיות. אלה נשמרים
  /// בסוף גרירה במסך הקריאה, ואף לשונית הגדרות אינה מציגה אותם; מסך ההגדרות
  /// נשאר חי ברקע אחרי הביקור הראשון, ובלי הבדיקה הלשונית שלו נבנית מחדש.
  static bool changedBesidesPaneLayout(
    SettingsState previous,
    SettingsState current,
  ) =>
      previous.copyWith(
        sidebarWidth: current.sidebarWidth,
        facetFilteringWidth: current.facetFilteringWidth,
        commentaryPaneWidth: current.commentaryPaneWidth,
        readingTabsColumnWidth: current.readingTabsColumnWidth,
        readingTabsColumnCollapsed: current.readingTabsColumnCollapsed,
      ) !=
      current;

  /// האם השתנתה הגדרה שספר פתוח יכול להציג. גיבוי, עדכונים, הורדות,
  /// אינדקס, כלים ומקורות הספרייה לא מוצגים באף קורא; בלי הבדיקה כל שמירה
  /// כזו במסך ההגדרות בונה מחדש את הקורא בכל טאב פתוח.
  static bool changedForReader(SettingsState previous, SettingsState current) =>
      previous.copyWith(
        showOtzarHachochma: current.showOtzarHachochma,
        showHebrewBooks: current.showHebrewBooks,
        showLocalHebrewBooks: current.showLocalHebrewBooks,
        showExternalBooks: current.showExternalBooks,
        indexUpdateMode: current.indexUpdateMode,
        indexingResourceMode: current.indexingResourceMode,
        indexPdfBooks: current.indexPdfBooks,
        downloadsWifiOnly: current.downloadsWifiOnly,
        softwareAndBookUpdatesEnabled: current.softwareAndBookUpdatesEnabled,
        autoSync: current.autoSync,
        updateCheckFrequency: current.updateCheckFrequency,
        backupPath: current.backupPath,
        autoBackupFrequency: current.autoBackupFrequency,
        backupRetentionProfile: current.backupRetentionProfile,
        backupSections: current.backupSections,
        hebrewBooksPath: current.hebrewBooksPath,
        unusedPluginsNotice: current.unusedPluginsNotice,
        mergeUserBooksIntoLibrary: current.mergeUserBooksIntoLibrary,
        protectedModePasswordSet: current.protectedModePasswordSet,
        hiddenBuiltInToolIds: current.hiddenBuiltInToolIds,
        builtInToolsPinnedToNavRail: current.builtInToolsPinnedToNavRail,
        builtInToolsOrder: current.builtInToolsOrder,
      ) !=
      current;

  SettingsState copyWith({
    bool? isDarkMode,
    bool? followSystemTheme,
    Color? seedColor,
    Color? darkSeedColor,
    double? textMaxWidth,
    double? fontSize,
    String? fontFamily,
    String? commentatorsFontFamily,
    bool? fontBold,
    bool? commentatorsFontBold,
    double? commentatorsFontSize,
    double? searchResultsFontSize,
    double? lineHeight,
    bool? showOtzarHachochma,
    bool? showHebrewBooks,
    bool? showLocalHebrewBooks,
    bool? showExternalBooks,
    TextDisplayPolicy? textDisplayPolicy,
    bool? showTeamim,
    bool? replaceHolyNames,
    HolyNameStyle? holyNameStyle,
    IndexUpdateMode? indexUpdateMode,
    IndexingResourceMode? indexingResourceMode,
    bool? indexPdfBooks,
    bool? defaultRemoveNikud,
    bool? removeNikudFromTanach,
    bool? defaultRemovePunctuation,
    bool? defaultContinuousReadingMode,
    bool? defaultSidebarOpen,
    bool? defaultCommentaryOpen,
    double? sidebarWidth,
    double? facetFilteringWidth,
    bool? externalResultsFirst,
    double? commentaryPaneWidth,
    String? copyWithHeaders,
    String? copyHeaderFormat,
    BookSortOrder? bookSortOrder,
    bool? searchShowPreview,
    Map<String, String>? shortcuts,
    bool? enablePerBookSettings,
    bool? pdfBookViewByDefault,
    bool? isOfflineMode,
    bool? downloadsWifiOnly,
    bool? personalNotesCollapsedByDefault,
    bool? protectedModeEnabled,
    bool? protectedModePasswordSet,
    bool? compactMenuMode,
    bool? compactMenuModeIsSet,
    bool? fullscreenAutoHideToolbar,
    bool? autoSync,
    String? updateCheckFrequency,
    String? backupPath,
    String? autoBackupFrequency,
    String? backupRetentionProfile,
    Map<String, bool>? backupSections,
    bool? splitedView,
    String? libraryPath,
    String? hebrewBooksPath,
    bool? openBooksInNewTab,
    bool? unusedPluginsNotice,
    String? readingTabsPlacement,
    double? readingTabsColumnWidth,
    bool? readingTabsColumnCollapsed,
    bool? mergeUserBooksIntoLibrary,
    Set<String>? hiddenBuiltInToolIds,
    Set<String>? builtInToolsPinnedToNavRail,
    List<String>? builtInToolsOrder,
    String? settingsLanguageCode,
    bool? softwareAndBookUpdatesEnabled,
  }) {
    var policy = textDisplayPolicy ?? this.textDisplayPolicy;
    if (defaultRemoveNikud != null) {
      policy = policy.withLegacyDefaultRemoveNikud(defaultRemoveNikud);
    }
    if (removeNikudFromTanach != null) {
      policy = policy.withLegacyNikudFromTanach(
        removeFromTanach: removeNikudFromTanach,
      );
    }
    if (defaultRemovePunctuation != null) {
      policy = policy.withLegacyPunctuation(defaultRemovePunctuation);
    }
    if (showTeamim != null) policy = policy.withLegacyShowTeamim(showTeamim);
    if (replaceHolyNames != null || holyNameStyle != null) {
      policy = policy.withLegacyHolyName(
        HolyNameDisplay.fromLegacy(
          replaceHolyNames: replaceHolyNames ?? this.replaceHolyNames,
          style: holyNameStyle ?? this.holyNameStyle,
        ),
      );
    }
    return SettingsState(
      textDisplayPolicy: policy,
      isDarkMode: isDarkMode ?? this.isDarkMode,
      followSystemTheme: followSystemTheme ?? this.followSystemTheme,
      seedColor: seedColor ?? this.seedColor,
      darkSeedColor: darkSeedColor ?? this.darkSeedColor,
      textMaxWidth: textMaxWidth ?? this.textMaxWidth,
      fontSize: fontSize ?? this.fontSize,
      fontFamily: fontFamily ?? this.fontFamily,
      commentatorsFontFamily:
          commentatorsFontFamily ?? this.commentatorsFontFamily,
      fontBold: fontBold ?? this.fontBold,
      commentatorsFontBold: commentatorsFontBold ?? this.commentatorsFontBold,
      commentatorsFontSize: commentatorsFontSize ?? this.commentatorsFontSize,
      searchResultsFontSize:
          searchResultsFontSize ?? this.searchResultsFontSize,
      lineHeight: lineHeight ?? this.lineHeight,
      showOtzarHachochma: showOtzarHachochma ?? this.showOtzarHachochma,
      showHebrewBooks: showHebrewBooks ?? this.showHebrewBooks,
      showLocalHebrewBooks: showLocalHebrewBooks ?? this.showLocalHebrewBooks,
      showExternalBooks: showExternalBooks ?? this.showExternalBooks,
      indexUpdateMode: indexUpdateMode ?? this.indexUpdateMode,
      indexingResourceMode: indexingResourceMode ?? this.indexingResourceMode,
      indexPdfBooks: indexPdfBooks ?? this.indexPdfBooks,
      defaultContinuousReadingMode:
          defaultContinuousReadingMode ?? this.defaultContinuousReadingMode,
      defaultSidebarOpen: defaultSidebarOpen ?? this.defaultSidebarOpen,
      defaultCommentaryOpen:
          defaultCommentaryOpen ?? this.defaultCommentaryOpen,
      sidebarWidth: sidebarWidth ?? this.sidebarWidth,
      facetFilteringWidth: facetFilteringWidth ?? this.facetFilteringWidth,
      externalResultsFirst: externalResultsFirst ?? this.externalResultsFirst,
      commentaryPaneWidth: commentaryPaneWidth ?? this.commentaryPaneWidth,
      copyWithHeaders: copyWithHeaders ?? this.copyWithHeaders,
      copyHeaderFormat: copyHeaderFormat ?? this.copyHeaderFormat,
      bookSortOrder: bookSortOrder ?? this.bookSortOrder,
      searchShowPreview: searchShowPreview ?? this.searchShowPreview,
      shortcuts: shortcuts ?? this.shortcuts,
      enablePerBookSettings:
          enablePerBookSettings ?? this.enablePerBookSettings,
      pdfBookViewByDefault: pdfBookViewByDefault ?? this.pdfBookViewByDefault,
      isOfflineMode: isOfflineMode ?? this.isOfflineMode,
      downloadsWifiOnly: downloadsWifiOnly ?? this.downloadsWifiOnly,
      personalNotesCollapsedByDefault:
          personalNotesCollapsedByDefault ??
          this.personalNotesCollapsedByDefault,
      protectedModeEnabled: protectedModeEnabled ?? this.protectedModeEnabled,
      protectedModePasswordSet:
          protectedModePasswordSet ?? this.protectedModePasswordSet,
      compactMenuMode: compactMenuMode ?? this.compactMenuMode,
      compactMenuModeIsSet: compactMenuModeIsSet ?? this.compactMenuModeIsSet,
      fullscreenAutoHideToolbar:
          fullscreenAutoHideToolbar ?? this.fullscreenAutoHideToolbar,
      autoSync: autoSync ?? this.autoSync,
      updateCheckFrequency: updateCheckFrequency ?? this.updateCheckFrequency,
      backupPath: backupPath ?? this.backupPath,
      autoBackupFrequency: autoBackupFrequency ?? this.autoBackupFrequency,
      backupRetentionProfile:
          backupRetentionProfile ?? this.backupRetentionProfile,
      backupSections: backupSections ?? this.backupSections,
      splitedView: splitedView ?? this.splitedView,
      libraryPath: libraryPath ?? this.libraryPath,
      hebrewBooksPath: hebrewBooksPath ?? this.hebrewBooksPath,
      openBooksInNewTab: openBooksInNewTab ?? this.openBooksInNewTab,
      unusedPluginsNotice: unusedPluginsNotice ?? this.unusedPluginsNotice,
      readingTabsPlacement: readingTabsPlacement ?? this.readingTabsPlacement,
      readingTabsColumnWidth:
          readingTabsColumnWidth ?? this.readingTabsColumnWidth,
      readingTabsColumnCollapsed:
          readingTabsColumnCollapsed ?? this.readingTabsColumnCollapsed,
      mergeUserBooksIntoLibrary:
          mergeUserBooksIntoLibrary ?? this.mergeUserBooksIntoLibrary,
      hiddenBuiltInToolIds: hiddenBuiltInToolIds ?? this.hiddenBuiltInToolIds,
      builtInToolsPinnedToNavRail:
          builtInToolsPinnedToNavRail ?? this.builtInToolsPinnedToNavRail,
      builtInToolsOrder: builtInToolsOrder ?? this.builtInToolsOrder,
      settingsLanguageCode: settingsLanguageCode ?? this.settingsLanguageCode,
      softwareAndBookUpdatesEnabled:
          softwareAndBookUpdatesEnabled ?? this.softwareAndBookUpdatesEnabled,
    );
  }

  /// האם כרטיסיות העיון מוצגות כעמודה אנכית בצד ולא ברצועת הכותרת.
  /// "צפיפות ממשק" בפועל: הבחירה של המשתמש, ובלי בחירה מצומצמת בחלון קטן
  /// (`AppDensity.isSmallWindow`; הערת בעל הפרויקט ל-q12 Q8, 4.11).
  bool compactMenuModeFor({required bool isSmallWindow}) =>
      compactMenuModeIsSet ? compactMenuMode : isSmallWindow;

  bool get readingTabsOnSide =>
      readingTabsPlacement == SettingsRepository.readingTabsPlacementSide;

  bool get softwareAndBookUpdatesEnabled =>
      _softwareAndBookUpdatesEnabled ?? true;

  bool get canUseSoftwareAndBookUpdates =>
      !isOfflineMode && softwareAndBookUpdatesEnabled;

  @override
  List<Object?> get props => [
    isDarkMode,
    followSystemTheme,
    seedColor,
    darkSeedColor,
    textMaxWidth,
    fontSize,
    fontFamily,
    commentatorsFontFamily,
    fontBold,
    commentatorsFontBold,
    commentatorsFontSize,
    searchResultsFontSize,
    lineHeight,
    showOtzarHachochma,
    showHebrewBooks,
    showLocalHebrewBooks,
    showExternalBooks,
    textDisplayPolicy,
    indexUpdateMode,
    indexingResourceMode,
    indexPdfBooks,
    defaultContinuousReadingMode,
    defaultSidebarOpen,
    defaultCommentaryOpen,
    sidebarWidth,
    facetFilteringWidth,
    externalResultsFirst,
    commentaryPaneWidth,
    copyWithHeaders,
    copyHeaderFormat,
    bookSortOrder,
    searchShowPreview,
    shortcuts,
    enablePerBookSettings,
    pdfBookViewByDefault,
    isOfflineMode,
    downloadsWifiOnly,
    personalNotesCollapsedByDefault,
    protectedModeEnabled,
    protectedModePasswordSet,
    compactMenuMode,
    compactMenuModeIsSet,
    fullscreenAutoHideToolbar,
    autoSync,
    updateCheckFrequency,
    backupPath,
    autoBackupFrequency,
    backupRetentionProfile,
    backupSections,
    splitedView,
    libraryPath,
    hebrewBooksPath,
    openBooksInNewTab,
    unusedPluginsNotice,
    readingTabsPlacement,
    readingTabsColumnWidth,
    readingTabsColumnCollapsed,
    mergeUserBooksIntoLibrary,
    hiddenBuiltInToolIds,
    builtInToolsPinnedToNavRail,
    builtInToolsOrder,
    settingsLanguageCode,
    softwareAndBookUpdatesEnabled,
  ];
}
