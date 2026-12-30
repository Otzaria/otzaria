/**
 * Otzaria Plugin SDK — TypeScript Definitions
 * Version: 1.1.0
 *
 * Provides full type-safety when writing Otzaria plugins in TypeScript.
 *
 * Usage:
 *   Add to tsconfig.json: "include": ["otzaria_plugin.d.ts"]
 *   Or: /// <reference path="./otzaria_plugin.d.ts" />
 *
 * The `Otzaria` global is injected automatically by the host.
 * You do NOT need to import or load any script.
 *
 * ---------------------------------------------------------------------------
 * HTML Layout Requirements
 * ---------------------------------------------------------------------------
 *
 * SCROLLING
 *   The plugin runs inside a WebView2 (Windows) / WKWebView (iOS/macOS) /
 *   WebView (Android/Linux). Scrolling is NOT automatic — you must explicitly
 *   allow overflow on the root elements, otherwise the page will be clipped
 *   with no scrollbar and no mouse-wheel response:
 *
 *     html, body {
 *       height: 100%;
 *       overflow-y: auto;   ← required for vertical scroll
 *       overflow-x: hidden; ← or auto, depending on your layout
 *     }
 *
 *   If you use a custom scroll container (e.g. a div that fills the viewport),
 *   apply overflow-y: auto / scroll to that container instead of body.
 *   Avoid `overflow: hidden` on any ancestor of scrollable content.
 *
 * TAB VISIBILITY (manifest: contributes.toolTab.defaultPinned)
 *   Set `defaultPinned: true` in your manifest if you want the plugin tab to
 *   appear automatically in the toolbar after installation.
 *   If `defaultPinned: false`, the user must manually pin the plugin from the
 *   plugin side panel (🧩 button) before it appears as a tab.
 *
 * HEADLESS PLUGINS (manifest: headless, since 0.9.98)
 *   `"headless": true` + `"entrypoint": "main.js"` runs the script in the
 *   background engine only — no tab, no tools-panel entry, no nav-rail pin.
 *   On Windows/macOS it loads as an ES module; on Linux/Android as a classic
 *   script (bundle to one file to run everywhere). Requires
 *   `app.run_on_startup` and a `contributes.startup` activation trigger.
 *
 * RTL SUPPORT
 *   Add `dir="rtl"` to the <html> element for Hebrew / Arabic content:
 *     <html dir="rtl" lang="he">
 */

// ---------------------------------------------------------------------------
// Shared types
// ---------------------------------------------------------------------------

/** Response envelope returned by non-streaming `Otzaria.call()` invocations. */
export interface OtzariaResponse<T = unknown> {
  success: boolean;
  data: T | null;
  error: ApiError | null;
}

export interface ResolveIconsResult {
  /** Transparent PNG data URLs keyed by the requested names, or null for a missing icon. */
  icons: Record<string, string | null>;
  /** Tools panel primary color when the request was handled, as #RRGGBB. */
  color: string;
  /** Width and height of each image in pixels. */
  size: number;
}

export interface ColorScheme {
  // ── שדות יסוד (SDK 1.0.0) — תמיד מוחזרים ──────────────────────────────
  primary: string;
  onPrimary: string;
  secondary: string;
  onSecondary: string;
  surface: string;
  onSurface: string;
  surfaceContainerHighest: string;
  error: string;
  onError: string;
  outline: string;

  // ── תפקידי צבע נוספים (נוספו ב-SDK 1.1.0) ─────────────────────────────
  // אופציונליים כדי לשמור תאימות לאחור: תוסף שרץ על גרסת אוצריא ישנה (1.0)
  // לא יקבל אותם. כשהם קיימים — מוחזרים יחד עם שדות היסוד מ-`app.getTheme`.
  primaryContainer?: string;
  onPrimaryContainer?: string;
  /** רקע כפתור ניווט פעיל בסרגל הצד (ה-pill) */
  secondaryContainer?: string;
  /** אייקון/טקסט מעל secondaryContainer */
  onSecondaryContainer?: string;
  tertiary?: string;
  onTertiary?: string;
  tertiaryContainer?: string;
  onTertiaryContainer?: string;
  onSurfaceVariant?: string;
  surfaceContainerLowest?: string;
  surfaceContainerLow?: string;
  surfaceContainer?: string;
  /** רקע הסרגל העליון (AppTopBar) במסכי הספרים */
  surfaceContainerHigh?: string;
  errorContainer?: string;
  onErrorContainer?: string;
  outlineVariant?: string;
  inverseSurface?: string;
  onInverseSurface?: string;
  inversePrimary?: string;
  shadow?: string;
  scrim?: string;
  surfaceTint?: string;
}

export interface Typography {
  /** גופן הקריאה — לטקסט הספר/המסמך בלבד. אסור להחיל על הממשק. */
  fontFamily: string;
  fontSize: number;
  lineHeight: number;
  commentatorsFontFamily: string;
  commentatorsFontSize: number;
  /** גופן הממשק — כפתורים, תפריטים, שדות. נשאר חד בגדלים קטנים.
   *  קיים מ-0.9.97; במארח ישן חסר — שמרו fallback ב-CSS. */
  uiFontFamily?: string;
  /** גופן הממשק של אוצריא עצמה, כערך `font-family` מוכן ל-CSS: גופן המערכת
   *  של הפלטפורמה (Segoe UI ב-Windows) ורשימת ה-fallback, למשל
   *  `'Segoe UI', 'SF Pro Text', …, system-ui, sans-serif`. להתאמה מלאה לכרום
   *  של אוצריא; `uiFontFamily` נשאר Rubik. קיים מ-0.9.99. */
  uiFont?: string;
}

/** רקעי המשטחים של אוצריא (`#rrggbb`), כפי שהמסכים המקוריים מציירים אותם.
 *  במצב כהה הם אינם תפקיד ColorScheme אחד, ולכן נשלחים במפורש. */
export interface ThemeSurfaces {
  /** רקע מסך העיון: ספר, PDF, חיפוש. */
  reader: string;
  /** רקע מסכי לוח: הגדרות, ספרייה, כלים. רקע טבעי לטאב תוסף. */
  panel: string;
  /** רקע כרטיס תוכן. */
  card: string;
  /** רקע הסרגל העליון (AppTopBar) — רקע פס הכותרת של התוסף. */
  topBar: string;
  /** הקו הדק בין אזורי החלון (`#rrggbb`). אוצריא מציירת אותו רק בערכת "לבן"
   *  בבהיר, שבה האזורים כמעט באותו לבן; גם הקו סביב פריט נבחר בה הוא באותו צבע.
   *  `null` בכל ערכה אחרת, שם כל אזור שומר על ההפרדה שלו בגוון. */
  regionBorder: string | null;
  /** אזהרה: אייקון, מסגרת וטקסט מודגש (כמו `MetaChip.warning` ו-`AppInfoBanner.warning`). */
  warning: string;
  /** טקסט ואייקון על `warning`. */
  onWarning: string;
  /** רקע של באנר, הודעה או תגית אזהרה. */
  warningContainer: string;
  /** טקסט ואייקון על `warningContainer`. */
  onWarningContainer: string;
}

/** סולם הריווח של אוצריא, בפיקסלים. */
export interface ThemeSpacing {
  '2xs': number;
  xs: number;
  sm: number;
  smd: number;
  md: number;
  lg: number;
  xl: number;
}

/** ההגדרה "צפיפות ממשק". */
export interface ThemeDensity {
  compact: boolean;
  /** גובה הסרגל העליון בפיקסלים: 56, או 44 בצפיפות קומפקטית. */
  topBarHeight: number;
  /** גובה שדה קלט בפיקסלים: 48, או 36 בצפיפות קומפקטית. */
  fieldHeight: number;
}

export interface ThemePayload {
  mode: 'light' | 'dark';
  colorScheme: ColorScheme;
  typography: Typography;
  // ── משטחים, צורה וריווח (נוספו ב-0.9.99) ─────────────────────────────
  // אופציונליים: מארח ישן לא שולח אותם — שמרו ערכי ברירת מחדל ב-CSS.
  surfaces?: ThemeSurfaces;
  /** רדיוס הפינות האחיד של אוצריא בפיקסלים (8). */
  radius?: number;
  spacing?: ThemeSpacing;
  density?: ThemeDensity;
}

/** Delivered via `plugin.boot` exactly once, before any user interaction. */
export interface BootPayload {
  plugin: { id: string; version: string };
  app: {
    /** Includes the hotfix as a 4th part: `'0.9.98.1'`, or `'0.9.98'` without one. */
    version: string;
    platform: 'windows' | 'linux' | 'macos' | 'android' | 'ios' | string;
    /** Full locale tag, e.g. `'he-IL'` or `'en'`. */
    locale: string;
    /** Language code only, e.g. `'he'` / `'en'` — mirrors `app.getLocale`. */
    language: string;
    textDirection: 'ltr' | 'rtl';
    /** `true` when the plugin was loaded as a development plugin
     *  (`sourceType=development`); always `false` for a packaged plugin. */
    devMode: boolean;
    /** `'background'` for a silent background engine (no plugin page),
     *  `'foreground'` for a visible tab. */
    runMode: 'background' | 'foreground';
  };
  theme: ThemePayload;
  /** Connectivity as known at boot, without ever blocking on the network.
   *  `hasNetwork`/`isOnline` are `null` when the check has not resolved yet
   *  (first plugin opened in this run) — call `app.getConnectivity()` to await
   *  the real answer. Start online UI hidden and reveal it on `isOnline === true`
   *  so it never flashes for users without a connection. */
  connectivity: ConnectivityStatus;
  /** Currently granted permissions at boot time.
   *  For a fresh runtime snapshot, call `app.getGrantedPermissions()` or
   *  listen to `plugin.permissions_changed`. */
  permissions: string[];
  /** Present whenever the page of an already open tab loads again (discard,
   *  crash, update) — then `state` may be `null`. For a tab restored from a
   *  previous session or a workspace, present only if a state was saved.
   *  Absent on a fresh open. `state` is the last value passed to
   *  `plugin.setRestoreState`. Since 0.9.98.1. */
  restore?: PluginRestorePayload;
}

/** The `restore` field of `plugin.boot`. Since 0.9.98.1. */
export interface PluginRestorePayload {
  reason: 'discarded' | 'crashed' | 'reloaded' | 'session';
  state: unknown | null;
}

/** Arguments of `plugin.setRestoreState`. `null` clears; at most 64KB as JSON. */
export interface PluginSetRestoreStateArgs {
  state: unknown | null;
}

/** Result of `app.getConnectivity`, and the `connectivity` field of `plugin.boot`. */
export interface ConnectivityStatus {
  /** The user turned on "no internet access" in Otzaria's settings.
   *  No network check runs at all in this mode. */
  isOfflineMode: boolean;
  /** A connection was found. `null` only in `plugin.boot`, meaning "not resolved yet". */
  hasNetwork: boolean | null;
  /** `!isOfflineMode && hasNetwork` — the only flag most plugins need.
   *  `null` only in `plugin.boot`, meaning "not resolved yet". */
  isOnline: boolean | null;
}

export interface PermissionSnapshot {
  permissions: string[];
}

/** זהות הפורמט של ספר. עבור ספר-מסמך זו הסיומת הקנונית עצמה, כך שפורמט
 *  חדש מקבל זהות יציבה; טקסט ו-Markdown נשארים `'text'`. */
export type BookType =
  | 'text'
  | 'pdf'
  | 'external'
  | 'epub'
  | 'docx'
  | 'docm'
  | 'dotx'
  | 'dotm'
  | 'doc'
  | 'dot'
  | 'wbk'
  | 'xml'
  | 'rtf'
  | 'odt'
  | 'html'
  | 'htm'
  | 'xhtml';

/** ערך `source` של זהות ספר. */
export type BookSource = 'library' | 'user' | 'attached' | 'external';

/**
 * Show an item only where it is useful. The host evaluates these filters by
 * itself, without waking the plugin, against the place where the item is
 * drawn: the book of that toolbar/pane, or the clicked book (in a commentary
 * this is the commentary book, not `mainBook`).
 *
 * Filters combine with AND; inside one list any value matches. Empty or
 * omitted = no restriction, so an update with `[]` clears one filter.
 * Top-level items only. Older hosts ignore them. Available from 0.9.99.
 * See "מסנני ספר" in API_REFERENCE.md.
 */
export interface BookFilters {
  /** Book identity `type`: `'text'`, `'pdf'`, `'external'`, or a document
   * extension such as `'docx'`. */
  bookTypes?: BookType[];
  /** Book identity `source`. */
  bookSources?: BookSource[];
  /** Specific books by their stable `bookUid`, up to 200. A personal book
   * (`uid:<n>`) is only valid on the machine it came from. */
  bookUids?: string[];
  /** Category paths in the form of `path` in `library.getTree`
   * (`'/הלכה/משנה תורה'`), up to 32. Each one includes its subcategories. */
  bookCategories?: string[];
}

export interface BookMeta {
  id?: number | null;
  bookId: string;
  /**
   * מזהה ספר יציב, חוצה-ספקים (`id:<n>` / `uid:<n>` / `ext:<...>`). יציב בין
   * עדכוני ספרייה והעברת ספרייה ושורד שינויי כותרת — עדיף על `bookId` (כותרת),
   * שאינו מובטח ייחודי או יציב. מומלץ לתוסף לאחסן אותו במקום כותרת, עם fallback
   * חינני לכותרת האחרונה שנראתה למקרה קצה של ייתום.
   */
  bookUid?: string;
  title: string;
  type?: BookType | null;
  source?: 'library' | 'user' | 'external' | 'attached' | null;
  topics?: string[];
  categoryPath?: string | null;
  external?: { provider: 'hebrewbooks' | 'otzar'; id: number | string };
}

/** מטא־נתונים שמורים בלבד; הקריאה אינה פותחת מסד או בודקת עדכונים. */
export interface AttachedDatabaseMetadata {
  /** המזהה השמור. ייחודי בין רשומות במצב ok. */
  slug: string;
  displayName: string;
  /** הגרסה שנקראה לאחרונה מהמסד, או null אם אינה ידועה. */
  dbVersion: string | null;
  status: 'ok' | 'unreachable' | 'invalid' | 'duplicateSlug';
  /**
   * true: קיימת הצעת עדכון שמורה; false: המסד נמצא מעודכן או שעדכון הותקן;
   * null: אין מצב שמור התואם למסד ולגרסה, הבדיקה פעילה או כשלה ללא הצעה.
   */
  updateAvailable: boolean | null;
}

/** ארגומנטים ל-`library.resolveRef`. */
export interface ResolveRefArgs {
  /**
   * ההפניה כפי שהמשתמש כתב אותה, כולל שם הספר — למשל `"פסחים לד"` או
   * `"שולחן ערוך אורח חיים תרנא"`. מחרוזת קצרה משני תווים מוחזרת ריקה.
   */
  ref: string;
  /** ברירת מחדל 20. */
  limit?: number;
}

/**
 * התאמה יחידה של `library.resolveRef` — מיקום שנפתר, לפני שנפתח.
 *
 * התוצאות מדורגות: הראשונה היא ההתאמה הטובה ביותר לפי אותו דירוג שמסך
 * "איתור מקורות" מציג.
 */
export interface ResolvedRefHit {
  /**
   * ה-id המספרי של הספר, לבניית קישור עומק `otzaria://open/book/<id>`.
   *
   * `null` כאשר אין id חד-משמעי — ספר אישי (`isUserBook`) או PDF ממערכת
   * הקבצים. במקרה כזה אפשר לנווט עם `reader.openBookAtRef`, אך אין לבנות
   * קישור עומק: `user_books.db` מקצה מזהים באותו טווח כמו ספריית הבסיס.
   */
  id?: number | null;
  /** כותרת הספר — הזהות המקובלת ב-SDK, כמו `BookMeta.bookId`. */
  bookId: string;
  /** מזהה יציב; ראה `BookMeta.bookUid`. חסר כשאין `id`. */
  bookUid?: string;
  type?: BookType | null;
  title: string;
  /** ההפניה שנפתרה, לתצוגה — למשל `"בראשית פרק א"`. */
  reference: string;
  /** מיקום היעד: אינדקס שורה בספר טקסט, מספר עמוד ב-PDF. */
  index: number;
  isPdf: boolean;
  /**
   * `true` = נפתר לשורת מקור מדויקת (פסוק/סעיף) דרך אינדקס ההפניות;
   * `false` = נפתר לכותרת בתוכן העניינים, כלומר לרמת פרק/דף בלבד.
   */
  isSourceLine: boolean;
  /** ספר אישי מ-`user_books.db`. ראה האזהרה על `id`. */
  isUserBook: boolean;
  /** נתיב הקטגוריה המלא, למשל `"תנ״ך, תורה"`. ריק אם אינו ידוע. */
  bookPath: string;
}

export interface SearchResult {
  /** `'text'` for a text book, `'pdf'` for a PDF book. */
  type: 'text' | 'pdf';
  book: string;
  /** Snippet; שם הוי"ה per the user's setting (from 0.9.98.1) — see `RawDivineNamesOption`. */
  text: string;
  /** ראה `SearchTextStatus`. */
  textStatus?: SearchTextStatus;
  /** הביטוי נמשך מסוף השורה `index` אל השורה הבאה; `text` מחבר את שתיהן ב-`<br>`. */
  continuesToNextLine?: boolean;
  index: number;
}

/**
 * האם `text` הוא השורה שבה נמצאה ההתאמה. `'stale'`: הספר השתנה מאז האינדקס,
 * ו-`text` הוא השורה הנוכחית בלי הדגשה (או ריק). `'unavailable'`: `text` ריק.
 * חסר בגרסאות קודמות — להתייחס כ-`'ok'`.
 */
export type SearchTextStatus = 'ok' | 'stale' | 'unavailable';

/**
 * זהות ספר קנונית. בקלט די באחד מ-`bookUid`/`id`/`bookId`.
 * `bookUid` (המזהה היציב) פותר את הספר ישירות וחד-משמעית ומתעלם משאר השדות;
 * בהיעדרו, שדות שנשלחים יחד (`id`+`bookId`+`type`) חייבים להתאים לאותו ספר.
 */
export interface BookIdentity {
  /** מזהה יציב מומלץ; ראה `BookMeta.bookUid`. פותר ישירות, מתעלם משאר השדות. */
  bookUid?: string;
  id?: number | null;
  bookId?: string;
  type?: BookType | null;
  source?: 'library' | 'user' | 'external' | 'attached' | null;
  external?: { provider: 'hebrewbooks' | 'otzar'; id: number | string };
}

/**
 * Opt-out of the user's divine-names display setting (from 0.9.98.1).
 *
 * By default every API that returns book text applies the setting chosen by
 * the user (שם הוי"ה as יקוק / ה' / יי / ידוד, and the other names where the
 * library marks them). Accepted by `library.getBookContent`,
 * `library.getBookToc`, `library.getBookAltToc`,
 * `library.listBookAltStructures`, `library.getLinks` (anchor labels),
 * `library.getLinkContent`, `library.getBookDetails` (descriptions),
 * `search.fullText`, `search.query`, `reader.getSelection`,
 * `reader.findTextOccurrences`, `reader.getSectionTextMap`,
 * `tools.dictionary` (meanings) and `tools.biographies` (summaries); and, as
 * a field of each `DatabaseQuerySpec`, by `database.query` on library-text
 * sources (`talmud_synopsis`). A non-boolean value is `error.invalid_params`.
 *
 * Text taken from the screen (commentary/PDF selections, reader selections
 * that cannot be anchored) can only come back as shown, possibly filtered.
 *
 * Plain text fields never contain the U+2060 word joiner of the substitute
 * forms; offset-bearing structures (rendered layer maps, `renderedRange`)
 * keep it, because their offsets count it.
 *
 * ⚠️ Raw text that reaches the user (shown, printed, saved or sent) bypasses
 * the user's choice — filter it yourself with `app.getDivineNamesDisplay`.
 * See API_REFERENCE.md § שמות הקודש בטקסט שמגיע לתוסף.
 */
export interface RawDivineNamesOption {
  /** `true`: divine names as stored. Default `false` (filtered). ⚠️ See the
   * warning on `RawDivineNamesOption`. */
  rawDivineNames?: boolean;
}

/** `holyName` of `app.getDivineNamesDisplay`: how שם הוי"ה is written. */
export type HolyNameDisplay =
  | 'asIs'
  | 'kufKuf'
  | 'hehApostrophe'
  | 'doubleYod'
  | 'daletDalet';

/** Arguments to `app.getDivineNamesDisplay` (from 0.9.98.1). */
export interface DivineNamesDisplayArgs extends BookIdentity {
  /** `'body'` (default): the book's text; `'commentary'`: commentaries and
   * link content. */
  target?: 'body' | 'commentary';
}

/**
 * How divine names reach the plugin in book text, resolved at the moment of
 * the call as the reader would show that book (from 0.9.98.1). Without a book:
 * the general setting only. The setting can change at any time.
 */
export interface DivineNamesDisplay {
  holyName: HolyNameDisplay;
  /** `'substitute'` applies only where the library marks the name; derived
   * text (search snippets, TOC headings) keeps the other names as written. */
  otherNames: 'asIs' | 'substitute';
  /** `true` when any name is replaced. */
  filtered: boolean;
  /** שם הוי"ה as the plugin receives it: `'יהוה'`, `'יקוק'`, `"ה'"`, `'יי'` or `'ידוד'`. */
  holyNameSample: string;
}

/** Arguments to `library.getBookContent`. */
export interface GetBookContentArgs extends BookIdentity, RawDivineNamesOption {
  /** UTF-16 offset in the returned (filtered, unless `rawDivineNames`) text. Default 0. */
  offset?: number;
  /** Default 1000, max 5000. */
  limit?: number;
  /** Jump to the first occurrence of this string; `offset` then counts from
   * it. A string as stored, or a `getBookToc` heading, is located in the
   * stored text and mapped to the same place in the returned text. */
  section?: string;
  /** Embedded text reader only: apply the bound tab's display profile. */
  textReaderDisplay?: boolean;
}

/** Arguments to `events.setOptions` (from 0.9.98.1). */
export interface EventOptionsArgs {
  /** An event topic subscribed with `events.subscribe:<topic>`. */
  topic: string;
  /** `true`: book text in this topic arrives with divine names as stored.
   * ⚠️ See the warning on `RawDivineNamesOption`. */
  rawDivineNames: boolean;
}

/** Initial print range; the user can change the range and commentators in the dialog. */
export interface ReaderPrintRangeArgs extends BookIdentity {
  startIndex: number;
  endIndex?: number;
  /** Omitted: active reader selection for this book, otherwise linked commentators. []: none. */
  commentators?: string[];
  /**
   * `"fixed"` (from 0.9.99): prints the fixed-page view already open in the
   * reading pane for this book, the pages holding the lines. Default `"text"`.
   */
  view?: 'text' | 'fixed';
}

/** One book in `library.setProviderBooks`. */
export interface ProviderBook {
  /** Positive integer, unique within the provider. */
  id: number;
  title: string;
  author?: string;
  /** `/`-separated, in the form `library.getTree` uses: `/שו"ת/אחרונים`. */
  categoryPath?: string;
  /**
   * Plain text shown in the book's "about" dialog and info tooltip. Up to
   * 2,000 characters per book and 5,000,000 across the provider's list; line
   * breaks are kept. Available from 0.9.99; older hosts ignore it.
   */
  description?: string;
}

/** Arguments to `library.setProviderBooks`: replaces the provider's whole list. */
export interface SetProviderBooksArgs {
  provider: string;
  /** Up to 50,000 books; `[]` removes them all. */
  books: ProviderBook[];
}

export type SearchMode = 'exact' | 'advanced' | 'fuzzy';
export type SearchOrder = 'relevance' | 'catalogue' | 'generation';
export type SearchProximityScope =
  | 'wordDistance'
  | 'sameParagraph'
  | 'sameSection';
export type SearchGrouping = 'none' | 'sameSection' | 'identicalText';
export type SearchWordMatchMode = 'all' | 'anyWord' | 'mostWords' | 'atLeast';

/** פרמטרי `search.query` — כל מה שמסך החיפוש של אוצריא שולח למנוע. */
export interface SearchQueryParams {
  query: string;
  /** `true` = `query` הוא רג'קס עטוף `/…/` (עד 300 תווים) במצב `exact`. ברירת המחדל היא סדר הספרייה וללא איחוד. פרמטרים שאינם נתמכים מחזירים `error.invalid_params`. */
  regex?: boolean;
  negativeQuery?: string;
  mode?: SearchMode;
  /** ברג'קס חוצה רווחים נתמך רק `catalogue`. */
  order?: SearchOrder;
  /** נחתך ל-500; יחד עם offset אסור לעבור את חלון 10,000 התוצאות. */
  limit?: number;
  /** יחד עם limit הממשי אסור לעבור את חלון 10,000 התוצאות. */
  offset?: number;
  /** במצב fuzzy הטווח הנתמך הוא 0–2. */
  distance?: number;
  proximityScope?: SearchProximityScope;
  /** ברג'קס נתמך רק `none`. */
  grouping?: SearchGrouping;
  wordMatchMode?: SearchWordMatchMode;
  /** חוקי רק ב-advanced יחד עם wordMatchMode: 'atLeast'. */
  wordMatchCount?: number;
  /** מגרסה 0.9.98.1. אותו מרווח כמו לפי הסדר, אבל המילים בכל סדר; נדחה ב-fuzzy,
   *  בטווח שאינו wordDistance, בהתאמה שאינה all ועם customSpacing. */
  anyOrder?: boolean;
  /** אפשרויות מילה שחלות על כל מילות השאילתה. */
  options?: Record<string, boolean>;
  /** אפשרויות פר-מילה במפתח `"{מילה}_{אינדקס}"`; גובר על `options`. */
  wordOptions?: Record<string, Record<string, boolean>>;
  alternativeWords?: Record<string, string[]>;
  customSpacing?: Record<string, string>;
  negativeDistance?: number;
  negativeProximityScope?: SearchProximityScope;
  negativeOptions?: Record<string, boolean>;
  negativeWordOptions?: Record<string, Record<string, boolean>>;
  negativeAlternativeWords?: Record<string, string[]>;
  negativeCustomSpacing?: Record<string, string>;
  categories?: string[];
  books?: BookIdentity[];
  authors?: string[];
  eras?: string[];
  baseBooksOnly?: boolean;
  facets?: string[];
  includeBookCounts?: boolean;
}

export interface SearchQueryHit extends BookIdentity {
  book: string;
  categoryPath?: string | null;
  /** Stored form; a lookup key, never filtered. */
  reference: string;
  /** Snippet; שם הוי"ה per the user's setting (from 0.9.98.1) — see `RawDivineNamesOption`. */
  text: string;
  /** ראה `SearchTextStatus`. */
  textStatus?: SearchTextStatus;
  /** הביטוי נמשך מסוף השורה `index` אל השורה הבאה; `text` מחבר את שתיהן ב-`<br>`. */
  continuesToNextLine?: boolean;
  index: number;
  mergedCount: number;
  merged?: Array<
    BookIdentity & {
      book: string;
      categoryPath?: string | null;
      reference: string;
      index: number;
    }
  >;
}

export interface SearchQueryChunk {
  /** מספר ה-chunk, החל מ-0. */
  sequence: number;
  results: SearchQueryHit[];
  /** הספירה, או null עד שהיא זמינה. ברג'קס חוצה רווחים הספירה עשויה להגיע אחרי התוצאות. */
  total: number | null;
  groupCount: number | null;
  /** `true` = שאילתה רחבה מדי; התוצאות והספירה חלקיות. */
  truncated: boolean;
  limit: number;
  offset: number;
  facets: string[];
  bookCounts?: Array<BookIdentity & { title: string; count: number }>;
}

export interface SearchOptionsCatalog {
  modes: SearchMode[];
  orders: SearchOrder[];
  proximityScopes: SearchProximityScope[];
  grouping: SearchGrouping[];
  wordMatchModes: SearchWordMatchMode[];
  wordOptions: { exact: string[]; advanced: string[]; vocalized: string[] };
  eras: string[];
  maxLimit: number;
  maxResultWindow: number;
  fuzzyMaxDistance: number;
  defaultLimit: number;
}

// ---------------------------------------------------------------------------
// semantic.* — the meaning-based search space (from 0.9.99)
// ---------------------------------------------------------------------------

/** What `semantic.getStatus` reports. Access to search data requires `phase: 'ready'`. */
export type SemanticPhase =
  | 'ready'
  | 'consentRequired'
  | 'needsDownload'
  | 'vectorsNotPublished'
  | 'downloading'
  | 'installing'
  | 'failed'
  | 'hidden';

export interface SemanticLimits {
  maxPoints: number;
  maxK: number;
  defaultK: number;
  maxCandidates: number;
  defaultMaxCandidates: number;
  /** All the lists of one `semantic.nearest` answer together. */
  maxHits: number;
  maxExcludeSpans: number;
  maxPointTextLength: number;
  maxEmbedTexts: number;
  /** Per text, measured in UTF-16 code units (`String.length`). */
  maxEmbedTextLength: number;
  maxTokenTexts: number;
  maxTokenTextsLength: number;
  maxScopeEntries: number;
}

export interface SemanticStatus {
  phase: SemanticPhase;
  /** With `hidden`: `unsupportedPlatform` | `engineNotInBuild`. */
  hiddenReason?: string;
  /** With `failed`: the kind of the last failure. */
  failure?: string;
  /** While downloading or installing; `fraction` is null when the size is unknown. */
  progress?: { item: 'model' | 'vectors' | 'install'; fraction: number | null };
  modelFamilyId: string | null;
  /** The width of the vectors. */
  dim: number | null;
  vectorsReleaseTag: string | null;
  vectorsLibraryVersion: number | null;
  /** Changes with every install and compaction of the vectors. Scores are
   *  comparable only within one `modelFamilyId` and one generation. */
  generation: number | null;
  limits: SemanticLimits;
}

/** A text, embedded as a query (default) or as a stored line is embedded; or a
 *  vector of the set's width, base64 of float32 little-endian, scaled to unit length. */
export type SemanticPoint =
  | { text: string; as?: 'query' | 'passage' }
  | { vector: string };

/** Lines `from` to `to` (inclusive) of one book, by line index. */
export type SemanticLineSpan = BookIdentity & { from: number; to: number };

export interface SemanticNearestParams {
  /** 1 to 64 points, searched in one pass over the vectors. */
  from: SemanticPoint[];
  /** Vectors each point's scan returns; default 50, at most 2000. A vector can
   *  stand for several lines (the same text in several books). */
  k?: number;
  /** `best` (default): one list, every line once at its best score over the points.
   *  `perPoint`: one list per point, in their order. */
  pool?: 'best' | 'perPoint';
  /** `best` only: the most vectors kept before they are resolved to lines;
   *  default 1000, at most 5000. */
  maxCandidates?: number;
  /** `best` only: score every line against every point, in `pointScores`. */
  rescore?: boolean;
  minScore?: number;
  /** Lines never returned, such as the passage the points were taken from. */
  exclude?: SemanticLineSpan[];
  // Scope, as in `search.query`; all official books by default.
  categories?: string[];
  books?: BookIdentity[];
  authors?: string[];
  eras?: string[];
  baseBooksOnly?: boolean;
  facets?: string[];
}

/** A line found. The text is not included: read it with `library.getBookContent`
 *  under `library.content.read`. */
export interface SemanticHit extends BookIdentity {
  book: string;
  categoryPath?: string | null;
  reference: string;
  index: number;
  /** Which window of a long line matched; 0 for the line's start. */
  window: number;
  /** Ranked as the search screen ranks, with its long-line penalties. */
  score: number;
  /** The point that found the line best, by its index in `from`. */
  point: number;
  /** With `rescore`: the score for each point; null where the line has no vector. */
  pointScores?: Array<number | null>;
}

export type SemanticNearestChunk =
  | { type: 'progress'; phase: 'searching' }
  /** `point` is set with `pool: 'perPoint'`; a list may come in several chunks. */
  | { type: 'hits'; point?: number; hits: SemanticHit[] }
  | {
      type: 'done';
      generation: number;
      vectorsLibraryVersion: number;
      /** More lines than `limits.maxHits`; the lists were cut. */
      clipped: boolean;
    };

export interface SemanticTokenCounts {
  /** Each text as the query sequence the model sees, role prefix and special tokens
   *  included: a text fits one window when its count is at most `queryMaxTokens`. */
  counts: number[];
  queryMaxTokens: number;
  /** What an empty query counts. */
  overheadTokens: number;
}

export interface SemanticEmbedParams {
  /** 1–64 non-blank texts, at most 20,000 UTF-16 code units each. The original
   *  strings reach the encoder's normal recipe unchanged. */
  texts: string[];
  /** Default `query`: query prefix/cache/cap. `passage`: the stored-passage
   *  recipe, requiring its model graph to be installed already. */
  as?: 'query' | 'passage';
}

/** One atomic batch, in input order, from one model and vector-set generation.
 *  These are newly encoded text vectors, not vectors read from library lines. */
export interface SemanticEmbeddingBatch {
  /** Each string decodes to exactly `dim * 4` bytes: finite, L2-normalized
   *  float32 values in little-endian order. */
  vectors: string[];
  as: 'query' | 'passage';
  modelFamilyId: string;
  dim: number;
  /** Role's sequence cap, including its prefix and special tokens. Longer
   *  sequences are truncated by the encoder, not split into windows. */
  maxTokens: number;
  generation: number;
  vectorsLibraryVersion: number;
}

export interface SemanticCoveredBooks {
  /** Official books in the current catalog with at least one covered line. */
  books: Array<BookIdentity & { title: string }>;
}

/**
 * ההרשאה נקבעת לפי ה-host שב-`url`: `localhost` / `::1` / `127.0.0.0`–`127.0.0.255`
 * דורשים `network.localhost`; כל יעד אחר (אינטרנט) דורש `network.access`.
 * מאוצריא 0.9.98.1 אחת אינה מחליפה את השנייה; פנייה לשני סוגי יעדים דורשת את שתיהן.
 * הכתובת חייבת להופיע גם ב-`network.allowlist` של המניפסט.
 */
export interface NetworkFetchParams {
  url: string;
  /** מומר לאותיות גדולות; אותיות בלבד. ברירת מחדל GET. */
  method?: string;
  headers?: Record<string, string>;
  /** מחרוזת בלבד; מחרוזת ריקה אינה נשלחת. */
  body?: string;
  /** ברירת מחדל 30,000; מקסימום 120,000 מילישניות. */
  timeoutMs?: number;
}

/** Same destination and resume rules as network.download; tracking is available from 0.9.99. */
export interface NetworkDownloadParams {
  url: string;
  filename?: string;
  /** A file in a folder granted by ui.pickFolder. Existing files are overwritten. */
  destPath?: string;
  resume?: boolean;
  /** Optional, unique among active downloads in this instance; 1-64 ASCII letters, digits, _ or -. */
  downloadId?: string;
}

export interface NetworkDownloadResult {
  path: string;
  filename: string;
}

/** Only the calling plugin instance receives these events (from 0.9.99). */
export interface NetworkDownloadProgress {
  downloadId: string;
  /** Includes a validated saved prefix when resuming; may reset if the server restarts. */
  receivedBytes: number;
  /** null when the server did not provide a size. */
  totalBytes: number | null;
  state: 'downloading' | 'completed';
}

/**
 * ההרשאה נקבעת לפי ה-host שב-`url`: `localhost` / `::1` / `127.0.0.0`–`127.0.0.255`
 * דורשים `network.localhost`; כל יעד אחר (אינטרנט) דורש `network.access`.
 * מאוצריא 0.9.98.1 אחת אינה מחליפה את השנייה; פנייה לשני סוגי יעדים דורשת את שתיהן.
 * הכתובת חייבת להופיע גם ב-`network.allowlist` של המניפסט.
 */
export interface NetworkFetchFileParams {
  url: string;
  /** ברירת מחדל 50MB; מקסימום 100MB. חריגה: `error.too_large`. */
  maxBytes?: number;
  /** ברירת מחדל 120,000; מקסימום 600,000 מילישניות. */
  timeoutMs?: number;
}

export type NetworkFetchStreamChunk =
  | {
      sequence: number;
      type: 'response';
      status: number;
      ok: boolean;
      /** שמות הכותרות מוחזרים באותיות קטנות. */
      headers: Record<string, string>;
    }
  | {
      sequence: number;
      type: 'data';
      /** מקטע UTF-8; גבול המקטע אינו בהכרח גבול שורה. */
      body: string;
    };

/** מ-0.9.99: חילוץ zstd בדסקטופ בלבד, תחת הרשאת fs.folder_access. */
export interface FsExtractZstdParams {
  srcPath: string;
  /** תיקיית האב קיימת והנתיב בתוך תיקייה מאושרת. */
  destPath: string;
  /** SHA-256 של הפלט הפרוס, 64 תווי hex. */
  expectedSha256?: string;
  /** מחיקת המקור רק אחרי פרסום מוצלח; ברירת מחדל false. */
  deleteSource?: boolean;
  /** אישור החלפת קובץ רגיל קיים; ברירת מחדל false. */
  overwrite?: boolean;
  /** מספר שלם חיובי; ברירת המחדל והתקרה הן 2 GiB. */
  maxOutputBytes?: number;
}

export interface FsExtractZstdResult {
  path: string;
  size: number;
  sha256: string;
  /** false גם כשמחיקת המקור נכשלה או שהוא השתנה; הפלט המוכן נשמר. */
  sourceDeleted: boolean;
}

/**
 * הגדרות פתיחת טאב חיפוש (`reader.openSearchTab` → `settings`).
 * תת-קבוצה של פרמטרי `search.query`; הערכים החוקיים מ-`search.getOptions`.
 */
export interface OpenSearchTabSettings {
  /** ברירת מחדל 'advanced'. */
  mode?: SearchMode;
  /** מרווח מילים בין מילות החיפוש; במצב 'fuzzy' הטווח 0–2. */
  distance?: number;
  proximityScope?: SearchProximityScope;
  wordMatchMode?: SearchWordMatchMode;
  /** חוקי רק עם mode: 'advanced' ו-wordMatchMode: 'atLeast'. */
  wordMatchCount?: number;
  /** מגרסה 0.9.98.1. אותו מרווח, אבל המילים בכל סדר; כללים כמו ב-search.query. */
  anyOrder?: boolean;
  /** אפשרויות מילה שחלות על כל מילות השאילתה (למשל 'קידומות דקדוקיות'). */
  options?: Record<string, boolean>;
  /** אפשרויות פר-מילה במפתח `"{מילה}_{אינדקס}"`; גובר על `options`. */
  wordOptions?: Record<string, Record<string, boolean>>;
  /** מגרסה 0.9.98.1. השלילה, המילים החלופיות והמרווחים — רק עם mode: 'advanced'. */
  negativeQuery?: string;
  negativeOptions?: Record<string, boolean>;
  negativeWordOptions?: Record<string, Record<string, boolean>>;
  alternativeWords?: Record<string, string[]>;
  negativeAlternativeWords?: Record<string, string[]>;
  customSpacing?: Record<string, string>;
  negativeCustomSpacing?: Record<string, string>;
  /** מגרסה 0.9.98.1. היקף החיפוש, כמו ב-`search.query`; ברירת מחדל כל הספרייה. */
  facets?: string[];
  categories?: string[];
  books?: BookIdentity[];
  authors?: string[];
  eras?: string[];
  baseBooksOnly?: boolean;
}

/** פרמטרי `reader.openSearchTab` — פתיחת כרטיסיית חיפוש מובנית. */
export interface OpenSearchTabArgs {
  query: string;
  /** ברירת מחדל true — הרצה אוטומטית; false פותח עם השאילתה בשדה בלי להריץ. */
  autoSearch?: boolean;
  /** שורות `searchDialogItems` של התוסף הקורא (עד 4 מזהים). */
  selectItems?: string[];
  /** הגדרות החיפוש איתן תיפתח הכרטיסייה. */
  settings?: OpenSearchTabSettings;
}

export interface TocEntry {
  /** Heading; שם הוי"ה per the user's setting (from 0.9.98.1). Navigate by
   * `index` — a filtered heading may not resolve as a ref. */
  text: string;
  index: number;
  level: number;
}

/**
 * מבנה תוכן-עניינים חלופי ("כותרות") של ספר, כפי שמוחזר מ-
 * `library.listBookAltStructures`. ה-`key` יציב בין גרסאות ספרייה ומשמש
 * כ-`structureKey` ב-`library.getBookAltToc`.
 */
export interface AltStructure {
  key: string;
  title: string | null;
  /** שם הוי"ה per the user's setting (from 0.9.98.1). */
  heTitle: string | null;
}

/**
 * מפרש של ספר כפי שמוחזר מ-`library.getCommentators`. `isRare` נכון רק
 * בקריאה ללא טווח שורות — הנדירות מוגדרת ביחס לספר כולו.
 */
export interface CommentatorInfo {
  title: string;
  author?: string;
  linkCount: number;
  isRare: boolean;
}

/** קבוצת מפרשים לפי דור, כפי שהממשק מציג אותה. */
export interface CommentatorGroup {
  title: string;
  commentators: string[];
}

export type GetCommentatorsResult =
  | { commentators: CommentatorInfo[] }
  | { groups: CommentatorGroup[] };

/**
 * עוגן-מילה של קישור בשורת המקור, באופסטים בתווים גלויים של הטקסט ש-`getBookContent`
 * מחזיר. גוף הערה שבטבלה נפרדת אינו בטקסט הזה: עוגן שכולו בגוף הערה אינו מוחזר,
 * וטווח שחוצה הערה מוחזר בלי החלק שבה. האופסטים נספרים בטקסט השמור
 * (`getBookContent` עם `rawDivineNames: true`), לא בטקסט המסונן.
 */
export interface LinkAnchor {
  start: number;
  end: number | null;
  /** שם הוי"ה per the user's setting (from 0.9.98.1). */
  label: string | null;
}

/** קישור יחיד כפי שמוחזר מ-`library.getLinks`. כל השורות 0-based. */
export interface BookLink {
  sourceLine: number;
  targetTitle: string;
  targetLine: number;
  /** סוף טווח בצד המקושר, או `null` לקישור לשורה בודדת. */
  targetLineEnd: number | null;
  targetHeRef: string;
  connectionType: string;
  /** `true` למפרש/תרגום/מדרש; `false` להפניה. */
  isCommentary: boolean;
  targetIsUserBook: boolean;
  /** מקור ספר היעד: `'o'` רשמי, `'u'` אישי, או `'d:<slug>'` למסד ספרים מצורף. */
  targetSource?: string;
  targetCategoryId: number | null;
  /** מוחזר רק כאשר `includeAnchors: true` ולקישור יש עוגן. */
  anchor?: LinkAnchor;
  /** רק עם `direction: 'both'` (מ-0.9.99). */
  direction?: 'outgoing';
}

/**
 * קישור נכנס מ-`library.getLinks` עם `direction: 'incoming'` או `'both'`
 * (מ-0.9.99): הקישור כפי שנשמר בספר האחר, בסוג החיבור המקורי. כל השורות 0-based.
 */
export interface IncomingBookLink {
  direction: 'incoming';
  /** הספר ששומר את הקישור. */
  sourceTitle: string;
  sourceLine: number;
  /** סוף טווח בצד הספר האחר, או `null`. */
  sourceLineEnd: number | null;
  sourceHeRef: string;
  /** מקור הספר האחר: `'o'` רשמי או `'d:<slug>'` למסד ספרים מצורף. */
  sourceSource: string;
  sourceCategoryId: number | null;
  /** השורה בחלון שהקישור מצביע אליה. */
  targetLine: number;
  connectionType: string;
  isCommentary: boolean;
}

/** הערת שוליים אחת, כפי שמוחזרת מ-`library.getLineNotes`. */
export interface LineNote {
  /** השורה, 0-based. */
  line: number;
  /** סדר ההערה בשורה. */
  noteIndex: number;
  /** סימן ההערה בשורה, או `null` להערה בלי סימן. */
  marker: string | null;
  /** האופסט הגלוי בשורה השמורה שבו עמד הגוף, או `-1` כשאינו ידוע. */
  charPos: number;
  /** ה-HTML של גוף ההערה; שם הוי"ה לפי בחירת המשתמש. */
  body: string;
}

export interface GetLineNotesResult {
  notes: LineNote[];
}

export interface GetLinksResult<Direction extends 'outgoing' | 'incoming' | 'both' = 'outgoing'> {
  links: (Direction extends 'outgoing' ? BookLink
    : Direction extends 'incoming' ? IncomingBookLink
    : BookLink | IncomingBookLink)[];
  /** `true` כשהתשובה נחתכה בתקרת 2,000 הרשומות. */
  truncated: boolean;
}

/**
 * קישור יחיד בחמשת המפתחות של פורמט `links.json`, כפי שמוחזר מ-
 * `library.getRawLinks`.
 *
 * ⚠️ בניגוד לשאר ה-SDK, `line_index_1`/`line_index_2` הם **1-based** — זו
 * מוסכמת הפורמט. גם שגיאת הכתיב ב-`Conection Type` היא חלק ממנו.
 *
 * `start`/`end` מופיעים רק בספרים שהקישורים שלהם נקראים מקובץ ולא מהמסד.
 */
export interface RawBookLink {
  heRef_2: string;
  line_index_1: number;
  path_2: string;
  line_index_2: number;
  'Conection Type': string;
  start?: number;
  end?: number;
}

export interface GetRawLinksResult {
  links: RawBookLink[];
  /** `true` כשהתשובה נחתכה בתקרת 10,000 הרשומות. */
  truncated: boolean;
  /**
   * הטווח שנסרק בפועל (0-based, כולל). `endLine` הוא נקודת המשך תקפה רק
   * כש-`truncated` הוא `false`.
   */
  startLine: number;
  endLine: number;
}

export interface LinkTargetSummary {
  targetTitle: string;
  connectionType: string;
  linkCount: number;
}

export interface GetLinkTargetsSummaryResult {
  targets: LinkTargetSummary[];
  /** השורה הגבוהה ביותר שיש עליה קישור (0-based), או -1 כשאין קישורים. */
  maxSourceLine: number;
}

/** `content`: divine names per the user's commentary setting (from 0.9.98.1). */
export type LinkContentItem =
  | { content: string }
  | { error: 'not_found' | 'forbidden' };

export interface GetLinkContentResult {
  /** באותו סדר של פריטי הקלט. */
  items: LinkContentItem[];
}

/** מצב המפרשים של טאב הקריאה (`reader.getActiveCommentators`). */
export interface ActiveCommentators {
  available: string[];
  active: string[];
  /** ריק בטאב PDF. */
  rare: string[];
  /** ריק בטאב PDF. */
  groups: CommentatorGroup[];
}

/** ארגומנטים ל-`reader.setActiveCommentators`. יש להעביר לפחות אחד. */
export interface SetActiveCommentatorsArgs {
  add?: string[];
  remove?: string[];
}

/** מפרש המשובץ בצורת הדף והנראות הזמנית שלו. */
export interface PageShapeCommentatorState {
  commentator: string;
  visible: boolean;
}

/** פריסת המפרשים של צורת הדף בטאב הקריאה הנוכחי. */
export interface PageShapeLayout {
  available: string[];
  left: PageShapeCommentatorState | null;
  right: PageShapeCommentatorState[];
  bottom: PageShapeCommentatorState | null;
  bottomRight: PageShapeCommentatorState | null;
}

/** ארגומנטים ל-`reader.setPageShapeCommentatorVisibility`. */
export interface SetPageShapeCommentatorVisibilityArgs {
  commentator: string;
  visible: boolean;
}

/** ארגומנטים ל-`reader.scrollToSection`. */
export interface ScrollToSectionArgs {
  /** בטקסט — אינדקס שורה (מבוסס-0); ב-PDF — מספר עמוד (מבוסס-1). */
  sectionIndex: number;
  /** ברירת מחדל false; false מנקה סימון קיים. */
  highlight?: boolean;
}

/** משטח הקריאה הנוכחי, כפי ש-`reader.getHighlightCapabilities` מדווח. */
export type ReaderSurface = 'combined' | 'pageShape' | 'fixedPage' | 'pdf';

/** מה נתמך בפועל בהקשר הקריאה הנוכחי. */
export interface HighlightCapabilities {
  /** null כשאין חלונית קריאה פתוחה. */
  surface: ReaderSurface | null;
  /** הדגשות של תוספים מצוירות בטור הטקסט הראשי בתצוגה רגילה או בתצוגת טורים. */
  highlights: boolean;
  /** יכולת הקריאה של בחירה בידי תוסף. ערך false ב-PDF ובצורת הדף. */
  selection: boolean;
  /** האזורים שבמשטח הנוכחי שבהם פריטי תפריט הקשר של תוספים מוצגים:
   * `mainText` ו-`commentary` בקורא הטקסט הרגיל ובתצוגת טורים, ו-`pdf` בספר PDF. */
  contextMenu: Array<'mainText' | 'commentary' | 'pdf'>;
}

/** עמוד בכרך הפתוח בצורת הדף (מ-0.9.99, הרשאה `reader.fixed_page`). */
export interface FixedPageEntry {
  /** מיקום העמוד בכרך, מ-0. */
  index: number;
  /** גזע העמוד במהדורה, למשל `ב-א`. */
  stem: string;
  /** הכותרת שהקורא מציג, למשל `דף ב.`. */
  label: string;
  /** null כשהגזע אינו דף ועמוד (למשל כרך של משנה תורה). */
  daf: number | null;
  amud: 'a' | 'b' | null;
}

export interface FixedPageEdition {
  /** מזהה המהדורה במסד; null במסד עמודים עצמאי. */
  id: string | null;
  /** שם המהדורה, או שם הקבוצה שהיא מוצגת בה; null במסד עמודים עצמאי. */
  name: string | null;
  volume: string;
  /** גרסת מנוע התצוגה של צורת הדף באוצריא. */
  rendererVersion: string;
  maxPageFormatVersion: number;
}

/** `reader.getFixedPageInfo`, וגם תוכן `reader.fixedPageChanged`. */
export interface FixedPageInfo {
  /** לספר בחלונית הקריאה יש צורת דף. */
  available: boolean;
  /** צורת הדף מוצגת עכשיו. */
  active: boolean;
  /** הכרך נפתח, ושאר המתודות זמינות. */
  ready: boolean;
  /** מזהה הלשונית, כמו `openTabs[].tabId` של `reader.getCurrentState`. */
  tabId: string | null;
  bookId: string | null;
  bookUid: string | null;
  id: number | null;
  type: string | null;
  source: string | null;
  edition: FixedPageEdition | null;
  pageCount: number;
  currentPage: FixedPageEntry | null;
  visiblePages: FixedPageEntry[];
}

export interface FixedPageChangedEvent extends FixedPageInfo {
  reason: 'edition' | 'pages' | 'closed';
}

/** ארגומנטים ל-`reader.goToFixedPage`: אחד מ-stem, index, daf (+amud), step. */
export interface GoToFixedPageArgs {
  stem?: string;
  index?: number;
  daf?: number;
  /** ברירת מחדל 'a'. מתקבלים גם 'א' ו-'ב'. */
  amud?: 'a' | 'b' | 'א' | 'ב';
  step?: 1 | -1;
}

/** מלבן בקואורדינטות העמוד: [x, y, width, height], ראשית בפינה השמאלית העליונה. */
export type FixedPageRect = [number, number, number, number];

/** עוגן ריצה בספר המקור, לפי חוזה ספירת המילים של DAF-FORMAT. */
export interface FixedPageRunSource {
  sourceIndex: number;
  ref: string;
  title: string | null;
  /** שורה בספר המקור, מבוססת-0. */
  lineIndex: number | null;
  /**
   * מילים [wordStart, wordEnd) בשורה השמורה; חסרים כשבעמוד יש ריצה מוגנת מאותו מקור.
   * כשהדפוס שונה מהמקור מספרן שונה ממספר המילים המודפסות, וטווח ריק הוא תוספת.
   */
  wordStart?: number;
  wordEnd?: number;
  /** הספר הרשמי שהמיפוי המאושר מצביע עליו. */
  bookId: number | null;
  bookTitle: string | null;
}

export type FixedPageWithheldReason = 'protected' | 'uncovered' | 'unsupported';

/** ריצה שהטקסט שלה נשמר: בלי טווח, גופן ותיבות, שמהם אפשר לשחזר אותו. */
export interface FixedPageWithheldRun {
  run: number;
  /** מלבן הריצה; ממנו אפשר להעריך את אורכה בקירוב. */
  rect: FixedPageRect | null;
  isMark: boolean;
  text: null;
  textWithheld: true;
  withheldReason: FixedPageWithheldReason;
  source: FixedPageRunSource | null;
}

export interface FixedPageTextRun {
  run: number;
  /** המלבן של הריצה בשורה. */
  rect: FixedPageRect | null;
  /** טווח UTF-16 [start, end) בטקסט של האלמנט; חסר כשיש באלמנט ריצה שנשמרה. */
  start?: number;
  end?: number;
  /** הטקסט לפי פרופיל התצוגה של הקורא. */
  text: string;
  textWithheld: false;
  withheldReason: null;
  font: { role: 'square' | 'rashi' | 'title'; family: string; size: number; bold: boolean };
  /** סימן הפניה מוגבה (`mk`). */
  isMark: boolean;
  baseline: number;
  /** הגבהה מעל קו הבסיס של השורה (חיובי למעלה). */
  rise: number;
  source: FixedPageRunSource | null;
  /** עם boxes: 'words' או 'clusters'. */
  words?: FixedPageRect[];
  /** עם boxes: 'clusters' בלבד. */
  clusters?: FixedPageRect[];
}

export type FixedPageRun = FixedPageTextRun | FixedPageWithheldRun;

export interface FixedPageElement {
  element: number;
  /** מספר השורה בכותרת שנשברת לכמה שורות (רשומה לכל שורה, אותו `element`); אחרת 0. */
  row: number;
  /** `g`, `r`, `t`, `mg` או null. */
  kind: string | null;
  /** הזרם הלוגי של הטקסט (למשל `g`, או `mg:<kind>`). */
  stream: string | null;
  streamOrder: number | null;
  commentaryKind: string | null;
  header: boolean;
  classes: string[];
  bounds: FixedPageRect;
  baseline: number;
  /** חסר כשיש באלמנט ריצה שנשמרה. */
  scaleX?: number;
  runs: FixedPageRun[];
}

/** `reader.getFixedPageLayout` — עמוד אחד בכל קריאה. */
export interface FixedPageLayout {
  page: FixedPageEntry;
  edition: FixedPageEdition | null;
  coordinateSystem: { units: 'px'; origin: 'top-left'; x: 'right'; y: 'down'; rect: string };
  size: { width: number; height: number };
  sources: Array<{ index: number; ref: string; title: string | null; lineIndex: number | null }>;
  elements: FixedPageElement[];
  frames: Array<{ element: number; rect: FixedPageRect }>;
  /** טקסט התרשים לפי פרופיל התצוגה של הקורא. */
  diagrams: Array<{ element: number; rect: FixedPageRect; altText: string | null; textWithheld: boolean }>;
  /** קווים מפרידים. */
  rules: Array<{ element: number; rect: FixedPageRect }>;
  text: { available: boolean; withheldReason: FixedPageWithheldReason | null; partial: boolean };
}

/**
 * שולחן עבודה — אוסף הכרטיסיות הפתוחות (`workspace.list`).
 */
export interface WorkspaceListEntry {
  id: string;
  name: string;
  isActive: boolean;
  /**
   * מספר הכרטיסיות בשולחן, כולל כלים ותוספים — כמו `ReaderState.openTabs`.
   * בשולחן הפעיל זו הספירה החיה.
   */
  tabCount: number;
}

/** השולחן הפעיל (`workspace.getActive`). `null` כשעדיין לא נטען שולחן. */
export interface ActiveWorkspace {
  id: string | null;
  name: string | null;
}

/** ארגומנטים ל-`workspace.create`. */
export interface WorkspaceCreateArgs {
  /** עד 100 תווים; שם ריק נדחה ב-`error.invalid_params`. */
  name: string;
  /** מעבר לשולחן מיד לאחר היצירה. ברירת מחדל `false`. */
  switchTo?: boolean;
  /** החזרת שולחן קיים באותו שם במקום יצירת כפילות. ברירת מחדל `false`. */
  reuseExisting?: boolean;
}

/** תוצאת `workspace.create`. `created: false` = הוחזר שולחן קיים. */
export interface WorkspaceCreateResult {
  id: string;
  created: boolean;
}

/** סימנייה (`bookmarks.list`). */
export interface BookmarkEntry extends BookIdentity {
  title: string;
  ref: string;
  /** בטקסט — אינדקס שורה; ב-PDF — מספר עמוד. */
  index: number;
  /** שולחן העבודה של הסימנייה; null = משותפת. חסר בגרסאות ישנות. */
  workspaceId?: string | null;
  label: string | null;
  targetKind: 'book' | 'commentators';
  /** ISO 8601; null בסימניות מגרסאות קודמות. */
  createdAt: string | null;
}

/**
 * ארגומנטים ל-`reader.closeTab` ול-`reader.activateTab`.
 *
 * ה-index הוא המקום ב-`ReaderState.openTabs`, כולל כרטיסיות כלים ותוספים.
 * אינדקס מחוץ לתחום מוחזר כ-`error.invalid_params`.
 */
export interface ReaderTabIndexArgs {
  index: number;
}

/**
 * ארגומנטים ל-`ui.setUnsavedChanges`.
 *
 * כל עוד `hasChanges` דלוק, סגירת כרטיסיית התוסף עוברת דרך דיאלוג אישור.
 * `message` (עד 200 תווים) מוצג בדיאלוג מתחת לשם הכרטיסיה.
 */
export interface UiSetUnsavedChangesArgs {
  hasChanges: boolean;
  message?: string;
}

/**
 * ארגומנטים ל-`ui.setTabInfo`. חובה לפחות אחד מהשדות.
 *
 * שדה חסר — ללא שינוי. `null`, מחרוזת ריקה או רווחים בלבד — חזרה לברירת
 * המחדל (שם התוסף; הטולטיפ הרגיל). `title` עד 80 תווים, שורה אחת; `tooltip`
 * עד 300 תווים, ושורות חדשות נשמרות. ארוך מזה נחתך.
 */
export interface UiSetTabInfoArgs {
  title?: string | null;
  tooltip?: string | null;
}

/**
 * ארגומנטים ל-`ui.setFullscreen` (מ-0.9.99).
 *
 * `true` נכנס למסך מלא של אוצריא — רק מפעולת משתמש, ורק במסך העיון. `false`
 * יוצא. Escape ו"חזור" יוצאים תמיד, בלי לשאול את התוסף.
 */
export interface UiSetFullscreenArgs {
  fullscreen: boolean;
}

/** תוצאת `ui.isSaferModeActive` (מ-0.9.99). */
export interface UiSaferModeStatusResult {
  /** `true` כשמצב סייפר פעיל ומוגדרת בו סיסמה. */
  active: boolean;
}

/**
 * ארגומנטים ל-`ui.verifySaferMode` (מ-0.9.99).
 *
 * `title` (עד 120 תווים, שורה אחת) ו-`hint` (עד 400 תווים) מחליפים את כותרת
 * הדיאלוג ואת הודעת ההסבר. שדה חסר או ריק משתמש בברירת המחדל של אוצריא.
 */
export interface UiVerifySaferModeArgs {
  title?: string | null;
  hint?: string | null;
}

/** תוצאת `ui.verifySaferMode` (מ-0.9.99). */
export interface UiVerifySaferModeResult {
  /** `true` אם מצב סייפר כבוי או שהסיסמה אומתה; `false` בביטול או כשאין חלון. */
  verified: boolean;
  /** `true` כשמצב סייפר פעיל ומוגדרת בו סיסמה. */
  active: boolean;
}

/** ארגומנטים ל-`bookmarks.add`. הספר מזוהה ב-`id` או ב-`bookId`. */
export interface BookmarkAddArgs extends BookIdentity {
  index?: number;
  /** כשאינו נמסר — מחושב מתוכן העניינים של הספר. */
  ref?: string;
  label?: string;
}

/** ארגומנטים ל-`bookmarks.remove`. */
export interface BookmarkRemoveArgs extends BookIdentity {
  /** ללא index — הסימנייה הראשונה של הספר. */
  index?: number;
}

/** ארגומנטים ל-`history.remove`. החיפושים משותפים לכל השולחנות. */
export interface HistoryRemoveArgs extends BookIdentity {
  index?: number;
  /** true מחפש התאמה בכל השולחנות. ברירת המחדל זהה לנראות של `history.list`. */
  allWorkspaces?: boolean;
}

export type GematriaMethod = 'regular' | 'small' | 'finalLetters';

/** ארגומנטים ל-`tools.gematria`. עד 2000 תווים. */
export interface GematriaArgs {
  text: string;
  /** ברירת מחדל 'regular'. */
  method?: GematriaMethod;
  /** "עם הכולל" — מוסיף את מספר המילים לערך. */
  withKolel?: boolean;
}

/** תוצאת `tools.gematria`. */
export interface GematriaResult {
  value: number;
  method: GematriaMethod;
  /** מספר המילים בקלט — הבסיס ל-withKolel. */
  words: number;
}

/** תוצאת `tools.dictionary`. */
export interface DictionaryLookupResult {
  term: string;
  acronyms: Array<{ acronym: string; meanings: string[] }>;
  /** `hebrew` הוא טקסט עם סימון מקורי; `dictionary` הוא שם המילון (מ-0.9.98.3). */
  aramaic: Array<{ aramaic: string; hebrew: string; dictionary: string }>;
}

export type JewishHolidayKind =
  | 'yomTov'
  | 'roshChodesh'
  | 'taanit'
  | 'special';

export interface JewishHoliday {
  text: string;
  kind: JewishHolidayKind;
}

export interface DafYomi {
  /** שם המסכת בעברית, למשל "ברכות" */
  masechet: string;
  /** מספר הדף במסכת */
  daf: number;
}

export interface JewishDate {
  year: number;
  month: number;
  day: number;
  /** ISO 8601 Gregorian equivalent */
  gregorian: string;
  monthName: string;
  isLeapYear: boolean;
  isShabbat: boolean;
  /** שם פרשת השבוע הקרובה מהתאריך הנתון (מושפע מ-inIsrael בפרשיות מחוברות) */
  parasha: string;
  /** דף היומי (בבלי); null עבור תאריכים שקדמו לתחילת המחזור הראשון (11.9.1923) */
  dafYomi: DafYomi | null;
  holidays: JewishHoliday[];
}

export interface CalendarEvent {
  id: string;
  title: string;
  /** ISO 8601 */
  date: string;
  description: string;
}

/** Arguments for `calendar.getDailyTimes` and `calendar.getHalachicTimes`. */
export interface CalendarTimesArgs {
  /** ISO 8601 date. Defaults to the calendar's selected date. */
  date?: string;
  /** A city returned by `calendar.getCities`. Mutually exclusive with coordinates. */
  city?: string;
  /** Latitude. Must be supplied together with `lng`. */
  lat?: number;
  /** Longitude. Must be supplied together with `lat`. */
  lng?: number;
  /** Elevation in metres. Defaults to 0. */
  elevation?: number;
  /** IANA time-zone identifier. */
  timezone?: string;
  /** Whether to use the Israel holiday calendar. */
  inIsrael?: boolean;
}

/** A city supported by the built-in calendar. */
export interface CityInfo {
  name: string;
  country: string;
  lat: number;
  lng: number;
  elevation: number;
  timezone: string;
  inIsrael: boolean;
}

/** Since 0.9.98.1. Raw HTML source is retained; editable text uses the host's stripHtml. */
export interface CorrectionChange {
  sectionIndex: number;
  originalSourceText: string;
  originalText: string;
  proposedText: string;
}
export interface CorrectionSessionSnapshot {
  sessionId: string;
  tabId: string;
  bookId: string;
  bookUid: string;
  libraryVersion: string;
  revision: number;
  changes: CorrectionChange[];
  capabilities: {
    plainTextOnly: true;
    htmlSource: true;
    paragraphBoundaries: false;
    offsetUnit: 'utf16';
    sourceSelection: false;
    sourceAnchorsOnCorrectedParagraphs: false;
    continuousReading: true;
    pageShape: false;
    splitView: true;
    maxChanges: 500;
    maxTextLength: 20000;
    maxChangesBytes: 1048576;
  };
  /** Durable recovery draft owned by Otzaria for this plugin + bookUid. */
  draft: CorrectionDraftState;
}
/** A recovered change that could not be re-verified against the current raw source. */
export interface CorrectionConflict extends CorrectionChange {
  /** `displaced`: unsaved edits of a session that lost ownership to another window. */
  reason: 'source_changed' | 'not_found' | 'invalid' | 'displaced';
}
export interface CorrectionDraftState {
  /** Stable for plugin + bookUid across sessions, tabs, windows and restarts. */
  draftId: string;
  /**
   * Durable version whose content is exactly this snapshot's `changes` and `conflicts`
   * (global monotonic, never reused). Null when there is nothing to acknowledge: before the
   * first commit, while `persisted` is false, and when `displaced` is true.
   */
  version: number | null;
  /** True only when the exact current `revision` is committed under `version`. */
  persisted: boolean;
  /** A write is scheduled or in flight. */
  pending: boolean;
  /** Ownership was lost; unsaved edits are rescued as `displaced` conflicts in the new owner's draft. */
  displaced: boolean;
  /** Last write error; retried automatically with backoff. */
  error: string | null;
  /** Kept until acknowledged; returned in every snapshot. */
  conflicts: CorrectionConflict[];
}
export interface CorrectionRecovery {
  draftId: string;
  /** Draft version that was recovered. */
  fromVersion: number;
  restoredSectionIndices: number[];
  conflicts: CorrectionConflict[];
}
export interface BeginCorrectionSessionResult extends CorrectionSessionSnapshot {
  /** Null when there was no unacknowledged draft, or the session already existed. */
  recovery: CorrectionRecovery | null;
}
export interface AcknowledgeCorrectionDraftArgs { draftId: string; version: number; }
export interface AcknowledgeCorrectionDraftResult {
  draftId: string;
  version: number;
  acknowledged: true;
  /** True when this exact version was already acknowledged. */
  duplicate: boolean;
}
export interface GetCorrectionDraftArgs { draftId: string; }
export interface CorrectionDraftMeta {
  draftId: string;
  bookId: string;
  bookUid: string;
  bookSource: 'library' | 'user' | 'external' | 'attached';
  libraryVersion: string;
  version: number;
  /** ISO-8601 UTC. */
  updatedAt: string;
  /** A live session (any tab or window) currently holds the draft. */
  active: boolean;
}
export interface CorrectionDraftSummary extends CorrectionDraftMeta {
  changeCount: number;
  conflictCount: number;
}
export interface CorrectionDraft extends CorrectionDraftMeta {
  changes: CorrectionChange[];
  conflicts: CorrectionConflict[];
}
export interface ListCorrectionDraftsResult { drafts: CorrectionDraftSummary[]; }
export interface BeginCorrectionSessionArgs { tabId: string; }
export interface GetCorrectionSessionArgs { sessionId: string; }
export interface RestoreCorrectionDraftArgs extends GetCorrectionSessionArgs {
  bookUid: string;
  libraryVersion: string;
  expectedRevision: number;
  changes: CorrectionChange[];
}
export interface ResetCorrectionArgs extends GetCorrectionSessionArgs {
  sectionIndex: number;
  expectedRevision: number;
}
export interface EndCorrectionSessionArgs extends GetCorrectionSessionArgs {
  expectedRevision: number;
}
/** Rate-limited (at most one per 300ms per session); flushed before getCorrectionSession returns. */
export interface CorrectionSessionChangedEvent {
  sessionId: string;
  revision: number;
  /** Sorted, deduplicated paragraphs changed since the previous event. */
  sectionIndices: number[];
}
/**
 * Sent once the final write settles (lease released first), or after 3s with
 * `snapshot.draft.persisted: false` while Otzaria keeps retrying and holds the lease.
 * Not sent when the user confirms uninstall or data reset (drafts are purged).
 */
export interface CorrectionSessionEndedEvent {
  sessionId: string;
  reason:
    | 'explicit'
    | 'user'
    | 'tab_closed'
    | 'plugin_unavailable'
    | 'window_closed'
    | 'app_exit'
    | 'ownership_lost';
  snapshot: CorrectionSessionSnapshot;
}

export interface ReaderState {
  /** Since 0.9.98.1: text-tab identity, stable until closure; never persisted. */
  currentTabId: string | null;
  /** Since 0.9.98.1: existing session owned by the caller; never creates a session. */
  currentCorrectionSessionId: string | null;
  currentBook: string | null;
  currentBookId: string | null;
  /** מזהה ספר יציב של הטאב הפעיל (`null` לטאב שאינו ספר / אין טאב). ראה `BookMeta.bookUid`. */
  bookUid: string | null;
  /** Canonical book id of the active tab (`null` for a non-book tab / no tab). */
  currentId: number | null;
  currentType: BookType | null;
  currentSource: 'library' | 'user' | 'external' | 'attached' | null;
  currentIndex: number;
  currentRef: string | null;
  openTabs: Array<{
    /** Since 0.9.98.1: text-tab identity; null for other tabs. */
    tabId: string | null;
    /** Existing correction session owned by the caller; null for other owners or tabs. */
    correctionSessionId: string | null;
    /** Canonical book id (`null` for a non-book tab such as search or a tool). */
    id: number | null;
    /** מזהה הכלי או התוסף (`builtin.*` / `pluginId`); `null` לכרטיסייה שאינה כלי. */
    toolId: string | null;
    /** `true` לכרטיסייה של התוסף הקורא עצמו. */
    isSelf: boolean;
    type: BookType | null;
    source: 'library' | 'user' | 'external' | 'attached' | null;
    bookId: string;
    /** מזהה ספר יציב (`null` לטאב שאינו ספר). ראה `BookMeta.bookUid`. */
    bookUid: string | null;
    book: string;
    index: number;
    currentRef: string | null;
  }>;
}

export interface ReaderRefState {
  currentBook: string | null;
  currentBookId: string | null;
  /** מזהה ספר יציב (`null` כשאין טאב ספר פעיל). ראה `BookMeta.bookUid`. */
  bookUid: string | null;
  /** Canonical book id of the active tab (`null` when no book tab is active). */
  currentId: number | null;
  currentType: BookType | null;
  currentSource: 'library' | 'user' | 'external' | 'attached' | null;
  currentIndex: number;
  currentRef: string | null;
}

/** Request-local native copy settings. Omitted fields inherit the user's copy profile. */
export interface ReaderCopySelectionOptions {
  profile?: {
    nikud?: 'show' | 'hide';
    teamim?: 'show' | 'hide' | 'followNikud';
    punctuation?: 'show' | 'hide';
    holyName?: 'asIs' | 'kufKuf' | 'hehApostrophe' | 'doubleYod' | 'daletDalet';
    anchorMarkers?: 'show' | 'hide';
    divineNames?: 'asIs' | 'substitute';
  };
  headers?: 'none' | 'book_name' | 'book_and_path';
  /** Write only text/plain; the default also writes the native formatted HTML. */
  plainTextOnly?: boolean;
}

/**
 * A reader selection. From 0.9.98.1 `text`, `renderedSelectedText` and
 * `normalizedSelectedText` follow the user's divine-names setting (see
 * `RawDivineNamesOption`); the `source*` fields stay as stored.
 */
export interface ReaderSelection {
  /** Legacy fields, retained for backward compatibility. Without
   * `sourceRange` (unanchored), `text` is as shown on screen. */
  text: string;
  /** Offsets in the on-screen text. */
  start: number | null;
  end: number | null;
  currentRef: string | null;
  currentBook: string;
  currentBookId: string;
  /** מזהה ספר יציב של הספר שממנו נבחר הטקסט. ראה `BookMeta.bookUid`. */
  bookUid?: string;
  currentIndex: number;
  /** Present when the Host can verify the selected range against the section. */
  schemaVersion?: 1;
  selectionId?: string;
  bookId?: string;
  bookTitle?: string;
  /** Since 0.9.98.1: exact tab identity in reader-book; absent in detached previews. */
  tabId?: string;
  sectionIndex?: number;
  sectionId?: string;
  /** Rendered layer, divine names per the request; without U+2060 joiners
   * (`renderedRange.exactText` keeps them). */
  renderedSelectedText?: string;
  /** Stored text — divine names never substituted. */
  sourceSelectedText?: string;
  normalizedSelectedText?: string;
  sourceRange?: TextRangeAnchor;
  renderedRange?: TextRangeAnchor;
  direction?: 'rtl' | 'ltr' | 'mixed';
  /** ISO 8601 */
  createdAt?: string;
  /** Multi-paragraph selection: one fully-anchored entry per section, in
   * reading order. The top-level fields then carry no sourceRange. From 0.9.97. */
  sections?: ReaderSelectionSection[];
  /** `reader-highlight` context only: the plugin highlights found under the
   * click position. Act only on your own ids. From 0.9.97. */
  clickedHighlights?: ClickedHighlightRef[];
  /** `reader-commentary*` contexts only: the book being read, while the
   * top-level fields describe the commentary. From 0.9.98.1. */
  mainBook?: CommentaryMainBook;
  /** `reader-pdf*` contexts only (a PDF page, not its commentary pane): the
   * 1-based page that was clicked, or where the selection starts; also given
   * as `sectionIndex`/`currentIndex`. From 0.9.98.1. */
  pageNumber?: number;
  /** Identity of the book the text belongs to (see `BookIdentity`). */
  id?: number | null;
  type?: BookType | null;
  source?: 'library' | 'user' | 'external' | 'attached' | null;
  external?: { provider: 'hebrewbooks' | 'otzar'; id: number | string };
}

/** The book a right-clicked commentary belongs to. From 0.9.98.1. */
export interface CommentaryMainBook extends BookIdentity {
  bookId: string;
  bookTitle: string;
  bookUid: string;
  /** The current position in the book being read. */
  currentRef: string | null;
  /** Text book: the 0-based line the commentary is linked to (commentary
   * list only; absent in a page-shape column). PDF: the 1-based current
   * page, also given as `pageNumber`. */
  sectionIndex?: number;
  /** PDF only: the 1-based current page. */
  pageNumber?: number;
}

/** One section of a multi-paragraph selection (same shape as a verified
 * single-section selection, scoped to that section). */
export interface ReaderSelectionSection {
  schemaVersion: 1;
  selectionId: string;
  bookId: string;
  bookTitle?: string;
  sectionIndex: number;
  /** Mirrors `sectionIndex` for legacy consumers. */
  currentIndex: number;
  currentRef: string | null;
  renderedSelectedText: string;
  sourceSelectedText: string;
  normalizedSelectedText: string;
  sourceRange: TextRangeAnchor;
  renderedRange: TextRangeAnchor;
  direction: 'rtl' | 'ltr' | 'mixed';
  /** ISO 8601 */
  createdAt: string;
}

export interface ClickedHighlightRef {
  highlightId: string;
  /** Owner plugin id — skip entries that are not yours. */
  pluginId: string;
}

export interface TextOffset {
  grapheme: number;
  codePoint?: number;
  utf16?: number;
}

export interface AnchorContext {
  raw: string;
  normalized?: string;
  maxGraphemes: number;
  actualGraphemes: number;
  truncatedAtBoundary: boolean;
}

export interface TextRangeAnchor {
  type: 'text-range-v1';
  schemaVersion: 1;
  layer: 'source' | 'rendered';
  sourceTextHash?: string;
  renderedTextHash?: string;
  start: TextOffset;
  end: TextOffset;
  exactText: string;
  beforeText: AnchorContext;
  afterText: AnchorContext;
  occurrenceIndexInSection: number;
  occurrenceCountInSection: number;
  startWordIndex?: number;
  endWordIndex?: number;
  normalizationProfile?: 'strict' | 'display' | 'search' | 'lenient';
}

export type NormalizationProfileName =
  | 'strict'
  | 'display'
  | 'search'
  | 'lenient';

export interface NormalizeOptions {
  profile: NormalizationProfileName;
  overrides?: {
    ignoreNikud?: boolean;
    ignoreTeamim?: boolean;
    ignorePunctuation?: boolean;
    normalizeWhitespace?: boolean;
    normalizeFinalLetters?: boolean;
  };
}

export interface FindTextOccurrencesArgs extends RawDivineNamesOption {
  bookId: string;
  sectionIndex: number;
  query: string;
  layer?: 'source' | 'rendered';
  normalize?: NormalizeOptions;
  /** 1-200; defaults to 50. */
  limit?: number;
  cursor?: string;
}

export interface TextOccurrence {
  occurrenceId: string;
  bookId: string;
  sectionIndex: number;
  currentRef: string | null;
  layer: 'source' | 'rendered';
  text: string;
  normalizedText: string;
  range: TextRangeAnchor;
}

export interface FindTextOccurrencesResult {
  schemaVersion: 1;
  results: TextOccurrence[];
  hasMore: boolean;
  nextCursor?: string;
  totalCount: number;
}

export interface TextSourceMapSegment {
  sourceStart: TextOffset;
  sourceEnd: TextOffset;
  renderedStart: TextOffset;
  renderedEnd: TextOffset;
  kind:
    | 'identity'
    | 'substitution'
    | 'hidden'
    | 'inserted';
  description?: string;
}

export interface TextSourceMap {
  schemaVersion: 1;
  bookId: string;
  sectionIndex: number;
  sourceTextHash: string;
  renderedTextHash: string;
  mappings: TextSourceMapSegment[];
}

export interface GetSectionTextMapArgs extends RawDivineNamesOption {
  bookId: string;
  /** Stable identity; takes precedence over the book title. */
  bookUid?: string;
  sectionIndex: number;
  layer?: 'source' | 'rendered' | 'both';
  includeWords?: boolean;
  includeChars?: boolean;
  includeSourceMap?: boolean;
  normalize?: NormalizeOptions;
  /** 1-2000; defaults to 500. */
  limit?: number;
  cursor?: string;
}

export interface WordToken {
  wordIndex: number;
  layer: 'source' | 'rendered';
  text: string;
  normalizedText: string;
  start: TextOffset;
  end: TextOffset;
  sourceRange?: TextRangeAnchor;
  renderedRange?: TextRangeAnchor;
}

export interface CharToken {
  /** Grapheme-cluster index, not a UTF-16 code-unit index. */
  charIndex: number;
  layer: 'source' | 'rendered';
  text: string;
  normalizedText: string;
  start: TextOffset;
  end: TextOffset;
}

export interface SectionTextMapResult {
  schemaVersion: 1;
  bookId: string;
  sectionIndex: number;
  currentRef: string | null;
  sourceText?: string;
  renderedText?: string;
  sourceTextHash?: string;
  renderedTextHash?: string;
  sourceMap?: TextSourceMap;
  words?: WordToken[];
  chars?: CharToken[];
  hasMore: boolean;
  nextCursor?: string;
}

export interface HighlightStyle {
  /** Safe CSS color: #RRGGBB or #RRGGBBAA. */
  backgroundColor: string;
  /**
   * Text colour over the highlight. When it is omitted and the highlight paints
   * a background (`markerMode: 'text-background'`, the default), the app picks
   * dark (`#1F1F1F`) or white from the luminance of `backgroundColor`, so the
   * text stays readable in every theme, dark included. A very transparent
   * background (low `opacity`) keeps the theme colour, because readability then
   * depends on the reading background. A value set here always wins.
   */
  foregroundColor?: string;
  opacity?: number;
  underline?: boolean;
  underlineColor?: string;
  borderRadius?: number;
  markerMode?: 'text-background' | 'line-marker' | 'box' | 'underline';
  priority?: number;
}

export interface HighlightMetadataInput {
  note?: string;
  tags?: string[];
  source?: 'manual' | 'ai' | 'import' | 'sync';
}

export interface SetHighlightArgs {
  highlightId?: string;
  bookId: string;
  /**
   * מזהה ספר יציב (ראה `BookMeta.bookUid`). מומלץ מאוד לשלוח אותו: הדגשה
   * שנשמרה עם `bookUid` שורדת שינוי כותרת ואינה מתנגשת עם ספר אחר בעל אותו
   * שם. הדגשה ישנה שנשמרה עם `bookId` (כותרת) בלבד ממשיכה להימצא כמקודם.
   */
  bookUid?: string;
  sectionIndex: number;
  range: TextRangeAnchor;
  style: HighlightStyle;
  metadata?: HighlightMetadataInput;
}

export interface UpdateHighlightArgs {
  highlightId: string;
  /** Reject the update with error.conflict if the current version differs. */
  expectedVersion?: number;
  expectedEtag?: string;
  style?: Partial<HighlightStyle>;
  metadata?: Partial<HighlightMetadataInput>;
}

export interface HighlightRecord {
  schemaVersion: 1;
  highlightId: string;
  ownerPluginId: string;
  bookId: string;
  /** מזהה ספר יציב, כשההדגשה נשמרה איתו. ראה `BookMeta.bookUid`. */
  bookUid?: string;
  sectionIndex: number;
  currentRef: string | null;
  range: TextRangeAnchor;
  style: HighlightStyle;
  metadata: HighlightMetadataInput;
  status: 'active' | 'stale' | 'failed_to_anchor';
  version: number;
  etag: string;
  createdAt: string;
  updatedAt: string;
}

export interface ClearHighlightArgs {
  highlightId: string;
  expectedVersion?: number;
  expectedEtag?: string;
}

export interface ReaderSectionContentChangedEvent {
  schemaVersion: 1;
  bookId: string;
  sectionIndex: number;
  oldSourceTextHash?: string;
  newSourceTextHash: string;
  oldRenderedTextHash?: string;
  newRenderedTextHash?: string;
  changeType: 'source-content' | 'rendering-only';
  reason?:
    | 'book-updated'
    | 'settings-changed'
    | 'nikud-toggle'
    | 'teamim-toggle'
    | 'font-render-change'
    | 'name-substitution'
    | 'layout-change';
}

export type ContextMenuContext =
  | 'reader-book'
  | 'reader-selection'
  | 'reader-page-shape-selection'
  /** Right-click on a plugin highlight, with or without an active selection.
   * The click payload carries `selection.clickedHighlights`. From 0.9.97. */
  | 'reader-highlight'
  /** Right-click on a commentary (commentary list, page-shape column or the
   * PDF commentary pane) without a selection. Opt-in: an item without
   * `contexts` does not appear. The commentary is the current book; see
   * `ReaderSelection.mainBook`. From 0.9.98.1. */
  | 'reader-commentary'
  /** Like `reader-commentary`, with selected text in the commentary.
   * From 0.9.98.1. */
  | 'reader-commentary-selection'
  /** Right-click on a PDF page without a selection. Opt-in; see
   * `ReaderSelection.pageNumber`. From 0.9.98.1. */
  | 'reader-pdf'
  /** Like `reader-pdf`, with selected text on the page. From 0.9.98.1. */
  | 'reader-pdf-selection'
  /** Right-click on a book in the library (tree row, grid card or search
   * result). Opt-in. The selection carries the book identity and
   * `categoryPath`, with no text or position. Not shown for external
   * provider books. From 0.9.99. */
  | 'library-book';

export interface ContextMenuColor {
  id: string;
  /** Safe CSS color: #RRGGBB or #RRGGBBAA. */
  color: string;
  label: string;
  /** Optional icon rendered instead of the color swatch. See the plugin icons section in README.md. */
  icon?: string;
  selected?: boolean;
}

/**
 * A top-level reader context-menu registration or a nested child item.
 * A plugin may register at most two top-level items; replacing the same `id`
 * does not consume another slot.
 */
export interface ContextMenuItem extends BookFilters {
  id: string;
  type?: 'item' | 'submenu' | 'color-row' | 'separator';
  /** `label` is accepted as a legacy alias. */
  title?: string;
  label?: string;
  /** Icon name (see the plugin icons section in README.md). */
  icon?: string;
  /** One or more reader contexts. Children inherit this when omitted; an
   * explicit child value must be a subset of its parent's contexts. */
  contexts?: ContextMenuContext[];
  /** Custom event dispatched only to the owning plugin. */
  onClickEvent?: string;
  /** Custom color event dispatched only to the owning plugin. */
  onColorClickEvent?: string;
  children?: ContextMenuItem[];
  colors?: ContextMenuColor[];
  /** When true, clicking opens the plugin page and the click event is
   * delivered to it after boot. Available from 0.9.96. */
  openPlugin?: boolean;
  /** With `openPlugin`: open another instance of the plugin in a new tab, next
   * to the current one, and deliver the click event to it only. Requires
   * `contributes.toolTab.allowMultipleInstances`. Available from 0.9.99. */
  newTab?: boolean;
  /** Free-form value echoed back as `param` in the click event payload. */
  param?: unknown;
  /** Show the item only when the selected text matches. Available from 0.9.97. */
  showWhen?: ContextMenuShowWhen;
  /** By default the host draws a divider between the items of different
   * plugins. Set `false` on a plugin's first top-level item to opt out.
   * Top-level items only. Available from 0.9.98.1. */
  separatorBefore?: boolean;
  /** Deliver the clicked selection (`selectedText`, `selection.text`,
   * `renderedSelectedText`, `normalizedSelectedText`, `sections`) with divine
   * names as stored, ignoring the user's display setting. Applies to every
   * click path of the item; inherited by children. Available from 0.9.98.
   * ⚠️ See the warning on `RawDivineNamesOption`. */
  rawDivineNames?: boolean;
}

/**
 * Content-dependent visibility for a context-menu item. Word list only —
 * regex is intentionally unsupported.
 */
export interface ContextMenuShowWhen {
  /** Show only when the selection contains at least one of these strings
   * (1-50 strings, each up to 100 characters). */
  selectionContainsAny: string[];
}

export interface UpdateContextMenuItemArgs {
  id: string;
  patch: Partial<Omit<ContextMenuItem, 'id'>>;
}

/** The book targeted by a `library-book` menu item. From 0.9.99. */
export interface LibraryBookSelection {
  id: number | null;
  bookId: string;
  bookUid: string;
  bookTitle: string;
  type: Exclude<BookType, 'external'>;
  source: 'library' | 'user' | 'attached';
  external?: BookMeta['external'];
  /** The category path as returned by `library.getTree`. */
  categoryPath: string | null;
  text: '';
}

interface ContextMenuItemClickedEventBase {
  itemId: string;
  currentBook: string;
  currentBookId: string;
  /** The `param` value passed to `reader.addContextMenuItem`, or null. */
  param: unknown;
}

export interface ReaderContextMenuItemClickedEvent extends ContextMenuItemClickedEventBase {
  selection: ReaderSelection;
  /** Follows the user's divine-names setting unless the item set `rawDivineNames`. */
  selectedText: string;
  currentRef: string | null;
  currentIndex: number;
}

export interface LibraryBookContextMenuItemClickedEvent extends ContextMenuItemClickedEventBase {
  selection: LibraryBookSelection;
  selectedText: '';
  currentRef: null;
  currentIndex: null;
}

export type ContextMenuItemClickedEvent =
  | ReaderContextMenuItemClickedEvent
  | LibraryBookContextMenuItemClickedEvent;

export interface ContextMenuColorClickedEvent {
  itemId: string;
  colorId: string;
  color: string;
  selection: ReaderSelection | LibraryBookSelection;
}

export type ToolbarContext = 'reader-text' | 'reader-pdf';

/**
 * A reader-toolbar registration: a single button, a dropdown menu whose
 * children are buttons, or a split button (a main action plus an arrow that
 * opens the children). A plugin may register at most two top-level items;
 * replacing the same `id` does not consume another slot. Available from 0.9.97.
 */
export interface ToolbarItem extends BookFilters {
  id: string;
  type?: 'button' | 'menu' | 'split';
  /** Tooltip on the visible button and label in the overflow menu. */
  title: string;
  /** Icon name (see the plugin icons section in README.md). Required on top-level items, optional on children. */
  icon?: string;
  /** One or more reader contexts. Children inherit this when omitted; an
   * explicit child value must be a subset of its parent's contexts. */
  contexts?: ToolbarContext[];
  /** Custom event dispatched only to the owning plugin. */
  onClickEvent?: string;
  /** Children (`type: 'menu'` or `'split'`, up to 20 buttons, no nesting). */
  children?: ToolbarItem[];
  /** When true, clicking opens the plugin page and the click event is
   * delivered to it after boot. */
  openPlugin?: boolean;
  /** With `openPlugin`: open another instance of the plugin in a new tab, next
   * to the current one, and deliver the click event to it only. Requires
   * `contributes.toolTab.allowMultipleInstances`. Available from 0.9.99. */
  newTab?: boolean;
  /** Free-form value echoed back as `param` in the click event payload. */
  param?: unknown;
}

export interface UpdateToolbarItemArgs {
  id: string;
  patch: Partial<Omit<ToolbarItem, 'id'>>;
}

export interface ToolbarItemClickedEvent {
  /** For a menu click this is the id of the selected child. */
  itemId: string;
  context: ToolbarContext;
  currentBook: string | null;
  currentBookId: string | null;
  currentId: number | null;
  currentType: string | null;
  currentSource: string | null;
  currentIndex: number;
  currentRef: string | null;
  /** The `param` value passed to `reader.addToolbarItem`, or null. */
  param: unknown;
}

export type ApiErrorCategory =
  | 'permission'
  | 'validation'
  | 'not_found'
  | 'conflict'
  | 'timeout'
  | 'too_large'
  | 'internal'
  | 'unsupported';

export interface ApiError {
  schemaVersion: 1;
  code: string;
  message: string;
  details?: unknown;
  retryable: boolean;
  category: ApiErrorCategory;
}

export type PublishedDataType =
  | 'calendar.event'
  | 'saved.query'
  | 'note.draft'
  | 'reference.link'
  | 'tool.badge';

export interface PublishedRecord<TPayload = unknown> {
  type: PublishedDataType;
  /** 'global' | 'workspace:<id>' | 'book:<bookUid>' (מזוהה גם 'book:<כותרת>' לתאימות) */
  scope: string;
  key: string;
  payload: TPayload;
}

/** Payload shape for a `calendar.event` published record */
export interface CalendarEventPayload {
  title: string;
  /** ISO 8601 */
  startsAt: string;
  /** ISO 8601 (optional) */
  endsAt?: string;
  source: string;
  importance?: 'high' | 'medium' | 'low';
  description?: string;
}

// ---------------------------------------------------------------------------
// Event map
// ---------------------------------------------------------------------------

export interface OtzariaEventMap {
  'network.downloadProgress': NetworkDownloadProgress;
  /** Fired once after the SDK is ready, carries full boot context. */
  'plugin.boot': BootPayload;
  /** Fired once after boot. Payload is null. */
  'plugin.ready': null;
  /** The plugin's foreground WebView is about to be paused (user navigated away). Payload is null. */
  'plugin.suspended': null;
  /** The plugin's foreground WebView was resumed (user navigated back). Payload is null. */
  'plugin.resumed': null;
  /** Theme / dark-mode changed. */
  'theme.changed': ThemePayload;
  /**
   * The app window entered or left fullscreen (from 0.9.99): the toolbar button,
   * F11, Escape, Back on Android, or an automatic exit when the user navigates
   * to another screen. Fired only to plugins shown in that window. A baseline
   * permission: no declaration needed. Older hosts never fire it.
   */
  'ui.fullscreenChanged': { fullscreen: boolean };
  /** Top-level screen navigation changed. */
  /**
   * שים לב: 'more' אינו משודר יותר — כלים ותוספים חיים ככרטיסיות בתוך
   * 'reading'. כדי לדעת אם התוסף מוצג כעת השתמש ב-plugin.suspended /
   * plugin.resumed. הערך נשמר בטיפוס לתאימות אחורה.
   */
  'navigation.changed': { screen: 'library' | 'reading' | 'more' | 'settings' };
  /** Active book in the reader changed. */
  'reader.current_book_changed': { book: string; index: number };
  /** Current reading location changed (page, chapter, section). */
  'reader.current_ref_changed': {
    currentBook: string | null;
    currentBookId: string | null;
    currentIndex: number;
    currentRef: string | null;
  };
  /** Selected calendar date changed. */
  'calendar.date_changed': { date: string };
  /** Selected calendar city changed. */
  'calendar.city_changed': { city: string };
  /** Active workspace changed. */
  'workspace.changed': { workspaceId: string };
  /** A whitelisted app setting changed. */
  'settings.changed': { key: string; newValue: unknown };
  /** Permissions snapshot changed (list of all currently granted permissions). */
  'plugin.permissions_changed': { permissions: string[] };
  /** User selected text in the reader. Requires permission: events.subscribe:reader.selection_changed.
   * `text` follows the user's divine-names setting; opt out per topic with
   * `Otzaria.on(topic, cb, { rawDivineNames: true })` (from 0.9.98.1). */
  'reader.selection_changed': {
    text: string;
    currentRef: string;
    currentBook: string;
    currentBookId: string;
    currentIndex: number;
  };
  /**
   * A keyboard shortcut bound to a free-form command was pressed in the reading
   * screen. Sent only to the registering plugin.
   */
  'app.command': PluginCommandPayload;
  /** User clicked a plugin-registered context menu item. Sent only to the registering plugin. */
  'reader.context_menu_item_clicked': ContextMenuItemClickedEvent;
  /**
   * The plugin page was opened via `plugin.openSelf`, or by another plugin via
   * `plugin.openOther` — in which case `openedBy` holds that plugin's id.
   * On a "+" click, newTabCreated is true when the host already opened
   * the tab directly. Do not open a second tab in response.
   */
  'plugin.page_opened': {
    param?: unknown;
    openedBy?: string;
    source?: 'newTabButton';
    newTabCreated?: boolean;
  };
  /**
   * A full-text search in an Otzaria search tab finished successfully (from
   * 0.9.99). Broadcast, read-only. Requires permission:
   * events.subscribe:search.completed; may also be listed in
   * `contributes.startup.activationEvents`.
   *
   * Fired once per search, after the final count is known. Not fired for an
   * empty query, no selected categories, a cancelled or superseded search, an
   * error, or "load more" results. Changing a setting that re-runs the search
   * (sort, result limit, distance) is a new search and fires again.
   */
  'search.completed': {
    /** Identifies the search tab; valid while the tab lives in this session. */
    tabId: string;
    /** Source window in this session, including delivery to the shared background. */
    windowId: string;
    /** Increases with every search in that tab; `tabId` + `requestId` is unique. */
    requestId: number;
    query: string;
    mode: SearchMode;
    /** The search as run, in the same shape as `search.requested` carries.
     * `facets` are the categories actually searched. */
    request: SearchQueryParams;
    /** The count shown above the results. */
    total: number;
    /** What `total` counts: `groups` when result grouping is on, else `matches`. */
    totalKind: 'matches' | 'groups';
    /** True when the engine stopped counting early: `total` is then a lower bound,
     * so `total < N` does not prove fewer than N results exist. */
    truncated: boolean;
    /** How many results were loaded into the list (at most the result limit). */
    returned: number;
  };
  /** A checked static search row routed submission to its owning plugin. */
  'search.requested': { itemId: string; request: SearchQueryParams };
  /** External-search page request sent only to the plugin owning `provider`. */
  'search.external.requested': {
    requestId: string;
    provider: string;
    query: string;
    mode: 'exact' | 'advanced' | 'fuzzy';
    /** Words allowed between query words (0 = adjacent). Binding only with
     *  `proximityScope: 'wordDistance'` and `wordMatchMode: 'all'`. */
    distance: number;
    /** Always `'wordDistance'` outside `mode: 'advanced'`. Older hosts omit it. */
    proximityScope?: SearchProximityScope;
    /** Always `'all'` outside `mode: 'advanced'`. Older hosts omit it. */
    wordMatchMode?: SearchWordMatchMode;
    wordMatchCount?: number;
    /** Since 0.9.98.1: same distance as ordered search, but the words may
     *  appear in any order. Sent only when true. */
    anyOrder?: boolean;
    offset: number;
    limit: number;
    ids?: number[];
    /** Global options applied to every query word ("options for all words"). */
    options?: Record<string, boolean>;
    /** Per-word options keyed `'<word>_<index>'`, same format as `search.requested`. */
    wordOptions?: Record<string, Record<string, boolean>>;
    /** The host consumes `[id, hits, categoryPath, title]` index entries. */
    indexTitles?: boolean;
  };
  /**
   * The user clicked this plugin's `searchFieldActions` button in a search
   * field, opening a session. Sent only to the owning plugin.
   */
  'search.fieldAction.invoked': {
    actionId: string;
    sessionId: string;
    field: SearchFieldId;
    /** Field text at the click; the selected range is what the plugin replaces. */
    text: string;
    selectionStart: number;
    selectionEnd: number;
    /**
     * Since 0.9.98.3, `fullText` only: the dialog's search state, in the
     * `search.requested` request shape.
     */
    request?: Record<string, unknown>;
    /**
     * Since 0.9.98.3, `fullText` only: this plugin's `searchDialogItems`
     * selections, `itemId` to on/off (including untouched rows).
     */
    pluginSelections?: Record<string, boolean>;
    /**
     * Since 0.9.98.3, `library` only: the open category as comma-separated
     * titles from the root (the `libraryBooks` `categoryPath` format); empty
     * at the library root.
     */
    categoryPath?: string;
  };
  /** The user clicked the button again while its session is open. */
  'search.fieldAction.stopRequested': { actionId: string; sessionId: string };
  /** The session ended; later calls with its `sessionId` fail with `error.not_found`. */
  'search.fieldAction.ended': {
    actionId: string;
    sessionId: string;
    reason: 'plugin' | 'closed' | 'edited' | 'replaced';
  };
  /** The user chose a book of a `libraryBooks` provider this plugin owns. */
  'library.providerBook.openRequested': {
    provider: string;
    id: number;
    title: string;
    author?: string;
  };
  'findRef.external.requested': {
    requestId: string;
    provider: string;
    query: string;
    limit: number;
  };
  'findRef.external.cancelled': { requestId: string };
  'findRef.external.openRequested': {
    provider: string;
    query: string;
    choiceIndex: number;
    expectedChoice: string;
  };
  /** In-book search request sent only to the plugin owning `provider`. */
  'reader.inBookSearch.requested': {
    requestId: string;
    provider: string;
    externalId: number | string;
    query: string;
  };
  /** Standard context-menu click event. Sent only to the owning plugin. */
  'contextMenu.itemClicked': ContextMenuItemClickedEvent;
  /** Standard color-row click event. Sent only to the owning plugin. */
  'contextMenu.colorClicked': ContextMenuColorClickedEvent;
  /** User clicked a plugin-registered toolbar item. Sent only to the registering plugin. */
  'reader.toolbar_item_clicked': ToolbarItemClickedEvent;
  'reader.sectionContentChanged': ReaderSectionContentChangedEvent;
  /** מעבר עמוד או מהדורה בצורת הדף. Requires events.subscribe:reader.fixedPageChanged (0.9.99). */
  'reader.fixedPageChanged': FixedPageChangedEvent;
  'reader.correctionSessionChanged': CorrectionSessionChangedEvent;
  'reader.correctionSessionEnded': CorrectionSessionEndedEvent;
  /**
   * The user tapped a clickable message shown via `ui.show*` /
   * `notifications.showInApp`. Sent only to the plugin that raised the message,
   * and only when it was raised with a `tapPayload` (and no explicit `tapEvent`
   * overriding the topic). `payload` echoes back that `tapPayload`.
   */
  'ui.messageClicked': { payload: unknown };
}

/** שדות החיפוש שבהם `searchFieldActions` יכול להציג כפתור. */
export type SearchFieldId = 'fullText' | 'library' | 'inBook' | 'findRef';

/** מראה כפתור `searchFieldActions` בזמן סשן. */
export type SearchFieldActionState = 'idle' | 'active' | 'busy';

/** 'more' נשמר לתאימות אחורה — פותח את פאנל הכלים. */
export type NavigationTarget = 'library' | 'reading' | 'more' | 'settings';

// ---------------------------------------------------------------------------
// All valid method strings
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// Database types
// ---------------------------------------------------------------------------

export interface DatabaseSourceSummary {
  id: string;
  label: string;
  available: boolean;
}

export interface DatabaseTableSchema {
  name: string;
  columns: string[];
}

export interface DatabaseSourceDescription {
  source: { id: string; label: string };
  schema: { tables: DatabaseTableSchema[] };
  limits: {
    maxLimit: number;
    maxBatchQueries: number;
    maxQueryDurationMs: number;
  };
}

export interface DatabaseSelectItem {
  expr: string;
  as?: string;
}

export interface DatabaseJoinCondition {
  left: string;
  op: '=';
  right: string;
}

export interface DatabaseJoin {
  type: 'inner' | 'left';
  table: string;
  alias?: string;
  on: DatabaseJoinCondition[];
}

export type DatabaseWhereOp =
  | '=' | '!=' | '>' | '>=' | '<' | '<='
  | 'in' | 'between' | 'like'
  | 'isNull' | 'isNotNull';

export interface DatabaseWhereLeaf {
  op: DatabaseWhereOp;
  left: string;
  value?: unknown;
}

export interface DatabaseWhereNode {
  op: 'and' | 'or';
  conditions: DatabaseWhereCondition[];
}

export type DatabaseWhereCondition = DatabaseWhereLeaf | DatabaseWhereNode;

export interface DatabaseOrderBy {
  expr: string;
  direction?: 'asc' | 'desc';
}

export interface DatabaseQuerySpec {
  sourceId: string;
  from: { table: string; alias?: string };
  select: DatabaseSelectItem[];
  joins?: DatabaseJoin[];
  where?: DatabaseWhereCondition;
  orderBy?: DatabaseOrderBy[];
  limit?: number;
  offset?: number;
  rowFormat?: 'array' | 'object';
  /** From 0.9.98.1, library-text sources (`talmud_synopsis`): `true` returns
   * string values as stored instead of שם הוי"ה per the user's setting.
   * ⚠️ See the warning on `RawDivineNamesOption`. */
  rawDivineNames?: boolean;
}

export interface DatabaseQueryMeta {
  sourceId: string;
  rowCount: number;
  limit: number;
  offset: number;
  hasMore: boolean;
  elapsedMs: number;
}

export interface DatabaseColumnMeta {
  name: string;
}

export interface DatabaseQueryResult {
  meta: DatabaseQueryMeta;
  columns: DatabaseColumnMeta[];
  /** array format: each row is an array of values in columns order */
  rows: unknown[][] | Record<string, unknown>[];
}

export interface DatabaseBatchQuerySpec {
  queries: DatabaseQuerySpec[];
}

export interface DatabaseBatchQueryResult {
  results: DatabaseQueryResult[];
}

/**
 * Where an installed plugin came from. `packaged` is an archive install (store
 * or file); the two dev kinds are loaded by a developer from a folder or a local
 * dev server, so their version does not come from the store and must never be
 * compared against it. Present from 0.9.98.
 */
export type PluginSourceType = 'packaged' | 'development' | 'localhost_dev';

export interface InstalledPlugin {
  pluginId: string;
  name: string;
  version: string;
  enabled: boolean;
  showInTools: boolean;
  /** Absent before 0.9.98. */
  sourceType?: PluginSourceType;
  toolTabIconName: string;
}

/**
 * Memory and CPU of one running plugin, from `plugin.getResourceUsage`.
 * The numbers are `null` when the plugin runs but no process was matched to it.
 */
export interface PluginResourceUsageEntry {
  pluginId: string;
  /** Measured page (renderer) processes. */
  processCount: number;
  /** Private commit, in bytes. */
  privateBytes: number | null;
  /** Working set, in bytes. Includes pages shared between processes. */
  workingSetBytes: number | null;
  /** CPU time since the processes started. Drops when one of them is replaced. */
  cpuTimeMs: number | null;
}

/** Result of `plugin.getResourceUsage`. */
export interface PluginResourceUsageResult {
  /** `false` outside Windows and on WebView2 runtimes without page information. */
  supported: boolean;
  /** When the sample was taken, in milliseconds since the epoch. */
  sampledAt: number;
  /** Logical processors, for a percentage of the whole machine. */
  processorCount: number;
  /** Running plugins only. */
  plugins: PluginResourceUsageEntry[];
}

/** Disk usage of one installed plugin, from `plugin.getStorageUsage`. */
export interface PluginStorageUsageEntry {
  pluginId: string;
  /** Extracted package files, in bytes. `null` for a development plugin. */
  packageBytes: number | null;
  /** The plugin's data folder (`fs.writeFile` and friends), in bytes. */
  dataBytes: number | null;
  /** Values saved with `storage.set`, in bytes. */
  storageBytes: number;
}

/** Where a `shortcut.create` deep-link shortcut is placed. `startMenu` is Windows-only. */
export type ShortcutLocation = 'desktop' | 'startMenu';

/**
 * Arguments for `shortcut.create`. The shortcut always opens the calling plugin
 * (`otzaria://open/plugin/<id>`); the host builds the deep-link itself, so the
 * plugin only supplies a display name and an optional location.
 */
export interface ShortcutCreateArgs {
  /** Display name and file name of the shortcut. */
  label: string;
  /** Target location. Defaults to `'desktop'`. */
  location?: ShortcutLocation;
}

/** Result of `shortcut.create`. */
export interface ShortcutCreateResult {
  /** `false` when the user declined the confirmation dialog. */
  created: boolean;
  /** Absolute path of the created shortcut file (present only when `created` is `true`). */
  path?: string;
}

/** קובץ אישי מאושר — התוצאה של `fs.resolveFileUrl`. */
export interface UserFileHandle {
  /** מזהה אטום ששורד טעינה מחדש. יש לשמור אותו, לא את ה-URL. */
  token: string;
  /** URL מ-loopback, תקף לריצה הנוכחית בלבד (הפורט מתחלף). */
  url: string;
  name: string;
  size: number;
}

/**
 * תוצאת `network.fetchFile` — קובץ במטמון זמני, token לקריאה בלבד. בניגוד ל-
 * `UserFileHandle`, הקובץ עלול להימחק (מכסה, יממה, הסרת התוסף), ולכן אין להניח
 * שה-token שורד: אחרי `error.not_found` מורידים שוב.
 * `fs.resolveFileUrl`, `fs.readTextFile` ו-`fs.revokeFile` על token כזה דורשים
 * גם את `fs.user_files.read`.
 */
export interface RemoteFileHandle {
  /** מזהה אטום לקובץ במטמון. */
  token: string;
  /** URL מ-loopback, תקף לריצה הנוכחית בלבד (הפורט מתחלף). */
  url: string;
  name: string;
  size: number;
  /** סוג התוכן ששרת הקבצים מגיש, לפי סיומת השם ולא לפי תוכן הקובץ. */
  mime: string;
}

/**
 * תוצאת `fs.pickUserFile`. בביטול חוזר `{ cancelled: true }` בלבד, ולכן זהו
 * union ולא אובייקט עם שדות אופציונליים.
 */
export type PickUserFileResult =
  | { cancelled: true }
  | ({
      cancelled: false;
      /** קיים מ-0.9.97. `readwrite` = ניתן לשמש כ-`targetToken` בכתיבה. */
      access?: 'read' | 'readwrite';
    } & UserFileHandle);

/** קריאה מדורגת של ספרי העץ, כולל ספרים אישיים (מ-0.9.99). */
export interface LibraryBooksPageArgs {
  /** כל המקורות כברירת מחדל. לספרים אישיים בלבד יש לבחור user. */
  source?: NonNullable<BookMeta['source']>;
  /** מספר שלם בין 1 ל-500. ברירת מחדל 200. */
  limit?: number;
  /** מהמנה הקודמת של אותו קטלוג ומקור. */
  cursor?: string | null;
}

export interface LibraryBooksPage {
  books: (Omit<BookMeta, 'topics'> & {
    bookUid: string;
    categoryPath: string;
    author?: string;
    topics?: string;
  })[];
  /** null מציין את סוף הרשימה גם אם המנה האחרונה מלאה. */
  nextCursor: string | null;
}

/** ארגומנטים ל-`library.getTree`. */
export interface LibraryTreeArgs {
  /** צמצום לתת-קטגוריה, למשל `'/תנך/ראשונים'`. ברירת מחדל: כל הספרייה. */
  path?: string;
  /** ברירת מחדל `true`. */
  includeBooks?: boolean;
  /**
   * מ-0.9.98: רק ספרים שה-`type` שלהם ברשימה; קטגוריות בלי אף ספר כזה תחתן
   * נגזמות. גרסה ישנה מתעלמת מהשדה — יש לגזום גם בצד התוסף.
   */
  types?: BookType[];
}

/** צומת בעץ של `library.getTree`. */
export interface LibraryTreeNode {
  title: string;
  path: string;
  categories: LibraryTreeNode[];
  /** קיים רק כש-`includeBooks` אינו `false`. */
  books?: (BookMeta & { author?: string; topics?: string })[];
}

/** ארגומנטים ל-`library.openBookFile` (מ-0.9.98). זהות כמו ב-`getBookMetadata`. */
export interface OpenBookFileArgs {
  bookUid?: string;
  id?: number;
  bookId?: string;
  type?: BookType;
  source?: BookMeta['source'];
  /** `'readwrite'` — ספר אישי בלבד, ודורש גם `fs.user_files.write`. */
  access?: 'read' | 'readwrite';
}

/** תוצאת `library.openBookFile`. ה-`token` הוא token רגיל של קובץ משתמש. */
export interface BookFileHandle extends UserFileHandle {
  /** מה שה-token מאפשר בפועל. */
  access: 'read' | 'readwrite';
  source: 'library' | 'user' | 'attached';
}

/**
 * תוצאת `fs.pickUserFolder` (מ-0.9.98). `cancelled: true` — המשתמש ביטל את
 * בחירת התיקייה או סירב בדיאלוג הגישה הקבועה של אוצריא.
 */
export type PickUserFolderResult =
  | { cancelled: true }
  | {
      cancelled: false;
      /** מזהה אטום וקבוע של ההרשאה. יש לשמור אותו. */
      folderToken: string;
      /** שם התיקייה. */
      name: string;
      /** נתיב מלא, לתצוגה בלבד. */
      path: string;
    };

/** ארגומנטים ל-`fs.listUserFolder`. */
export interface ListUserFolderArgs {
  folderToken: string;
  /** יחסי לשורש התיקייה, מופרד ב-`/`. `''` (ברירת מחדל) = השורש. */
  path?: string;
  /** מסנן קבצים בלבד; לא תלוי רישיות, עם נקודה או בלעדיה. */
  extensions?: string[];
}

/** רשומה ב-`fs.listUserFolder`. */
export interface UserFolderEntry {
  name: string;
  /** יחסי לשורש התיקייה, מופרד ב-`/` — הקלט של `openFolderFile`/`listUserFolder`. */
  path: string;
  type: 'file' | 'dir';
  /** `0` לתיקייה. */
  size: number;
  /** ISO-8601 ב-UTC. */
  modified: string | null;
}

/** תוצאת `fs.listUserFolder`. */
export interface UserFolderListing {
  folderToken: string;
  /** שם התיקייה המאושרת. */
  name: string;
  /** הנתיב היחסי שנמנה. */
  path: string;
  /** תיקיות ואחריהן קבצים, כל קבוצה לפי שם. */
  entries: UserFolderEntry[];
  /** `true` כשהיו יותר מ-2000 רשומות. */
  truncated: boolean;
}

/** ארגומנטים ל-`fs.openFolderFile`. */
export interface OpenFolderFileArgs {
  folderToken: string;
  /** יחסי לשורש התיקייה, מופרד ב-`/`. */
  path: string;
  /** `'readwrite'` דורש גם `fs.user_files.write`. */
  access?: 'read' | 'readwrite';
}

/** תוצאת `fs.beginBinaryWrite` — לאן לשלוח את הבייטים ועד מתי. */
export interface BinaryWriteTicket {
  /** חד-פעמי, פג תוך שתי דקות. */
  writeToken: string;
  /** יעד ל-PUT יחיד עם `Content-Length`. */
  uploadUrl: string;
  /** ISO-8601. */
  expiresAt: string;
  maxBytes: number;
  /** מסלול „שמור בשם”; חסר במארח ישן. document-copy אינו מחזיר token לכתיבה. */
  saveAsMode?: 'file' | 'document-copy';
}

/** תוצאת `fs.commitUserFileWrite`. */
export interface UserFileWriteResult {
  /** `true` כשהמשתמש ביטל את „שמור בשם”. אין שינוי בקובץ ובהרשאות. */
  cancelled: boolean;
  /** token לכתיבה במערכת הקבצים. אינו מוחזר משמירה כעותק דרך SAF ב־Android. */
  token?: string;
  name?: string;
  size?: number;
}

/**
 * The plugin's private file workspace (`fs.*`, since 0.9.97). No permission is
 * required: every path is relative to the plugin's own root and cannot leave it
 * (`..`, absolute paths, UNC and out-of-root symlinks are rejected with
 * `error.forbidden`). Quota: 100MB per plugin; 10MB per single read/write.
 */
export type WorkspaceEncoding = 'utf8' | 'base64';

export interface WorkspaceEntry {
  /** Path relative to the workspace root, '/'-separated. */
  path: string;
  name: string;
  type: 'file' | 'dir';
  /** Always 0 for directories. */
  size: number;
  /** ISO-8601 UTC, or null when unavailable. */
  modified: string | null;
}

export interface WorkspaceWriteArgs {
  path: string;
  content: string;
  /** Defaults to `'utf8'`. */
  encoding?: WorkspaceEncoding;
  /** Append to an existing file instead of replacing it. */
  append?: boolean;
}

export interface WorkspaceWriteResult {
  path: string;
  size: number;
  usedBytes: number;
  quotaBytes: number;
}

export interface WorkspaceReadResult {
  path: string;
  encoding: WorkspaceEncoding;
  size: number;
  content: string;
}

export interface WorkspaceListResult {
  path: string;
  entries: WorkspaceEntry[];
  usedBytes: number;
  quotaBytes: number;
}

/** Result of `fs.stat`: `WorkspaceEntry` fields are present only when it exists. */
export type WorkspaceStatResult =
  | ({ exists: true } & WorkspaceEntry)
  | { exists: false };

/**
 * A keyboard shortcut the plugin declares (manifest `contributes.startup.shortcuts`
 * or runtime `app.registerShortcut`). Pressing it in the reading screen either
 * sends an `app.command` event to the plugin (`command`) or triggers a
 * right-click menu action exactly like a right-click on it (`contextMenuItemId`).
 */
export interface PluginShortcutArgs {
  /** Unique id within the plugin. */
  id: string;
  /** Display label shown in the keyboard-shortcut settings screen. */
  label: string;
  /** Default key in canonical form (`ctrl+alt+x`); empty = user assigns one. */
  key?: string;
  /** Free-form command name, delivered to the plugin via the `app.command` event. */
  command?: string;
  /** Id of a context-menu item (`reader.addContextMenuItem`) this shortcut triggers. */
  contextMenuItemId?: string;
}

/** Arguments for `app.updateShortcut`. Only `key` is currently supported. */
export interface PluginShortcutUpdateArgs {
  id: string;
  patch: { key?: string };
}

/** Payload of the `app.command` event delivered when a command shortcut is pressed. */
export interface PluginCommandPayload {
  /** The `command` value passed to `app.registerShortcut` / manifest. */
  command: string;
  /** The shortcut id that triggered the command. */
  shortcutId: string;
}
/**
 * One entry of `fonts.resolveFamilies`: a family the document asks for, and the
 * fonts that may stand in for it, best first.
 */
export interface FontFamilyRequest {
  /** The family name as the document writes it. The returned face carries it. */
  name: string;
  /** Stand-ins to try in order; the first one the host can supply wins. */
  substitutes: string[];
}

/**
 * Result of `fonts.resolveFamilies`: ready-to-inject `@font-face` rules for
 * Otzaria's bundled or system fonts, each declared under the requested `name`.
 * Each `src` is a self-contained `data:` URL, suitable for storing or exporting.
 *
 * Needed because `src: local()` inside a plugin WebView resolves only fonts
 * installed on the machine — never the faces Otzaria injects itself. A plugin
 * that renders a document asking for a font nobody installed cannot reach the
 * bundled fonts without the bytes.
 */
export interface ResolveFontFamiliesResult {
  /** The `@font-face` rules, newline-separated. Empty when nothing matched. */
  css: string;
  /** The requested names that got a face. */
  resolved: string[];
}

/**
 * One installed font family, from `fonts.listInstalled`.
 */
export interface InstalledFontFamily {
  /**
   * Exactly what CSS `font-family` accepts — not a file name, not "David Bold".
   *
   * On Windows GDI truncates a family name at 31 characters, so
   * `Bahnschrift SemiBold SemiCondensed` arrives as
   * `Bahnschrift SemiBold SemiConden`.
   */
  name: string;
  /** Which writing systems the family covers. */
  scripts: Array<
    'latin' | 'hebrew' | 'arabic' | 'cyrillic' | 'greek' | 'cjk' | 'thai' | 'symbol'
  >;
  /** `true` for a fixed-pitch family such as Consolas. */
  monospace: boolean;
}

/**
 * Result of `fonts.listInstalled`: the font families present on this machine.
 *
 * Lets a plugin see what actually exists before it picks a substitute, instead
 * of guessing or probing `fonts.resolveFamilies` family by family. On Windows
 * the list comes from GDI; on macOS and Linux from the app's own font scanner
 * (`.ttf`/`.otf` files and `.ttc`/`.otc` collections in the font folders; each
 * face in a collection counts as a family of its own, and legacy `.dfont` files
 * are not scanned), where `scripts` is derived from the cmap coverage of that
 * face and `monospace` from the `post` table. Android returns an empty `families` — that is not an
 * error. On iOS the list holds only fonts the user imported as a file
 * (ttf/otf/ttc/otc in the app folder); the iOS system fonts are not listed and
 * cannot be given to plugins (there are no bytes).
 *
 * Legacy Windows raster fonts (`.fon`) are excluded: a WebView cannot render
 * them, so their names would not be usable in CSS.
 */
export interface ListInstalledFontsResult {
  /** The installed families, sorted by name, each name appearing once. */
  families: InstalledFontFamily[];
  /** The host platform, e.g. `'windows'`, `'macos'`, `'linux'`. */
  platform: string;
}

export interface SubmitBookCorrectionParams {
  reportId: string;
  bookId: string;
  bookUid?: string;
  sectionIndex: number;
  endSectionIndex?: number;
  snapshots: Array<{ index: number; text: string }>;
  original: string;
  proposed: string;
  sourceStart?: number;
  sourceEnd?: number;
  details?: string;
  allowQueue?: boolean;
  forceFreeText?: boolean;
  /**
   * Reject with `error.text_correction_unavailable` (nothing sent or queued)
   * instead of falling back to `free_text`. Cannot be combined with
   * `forceFreeText: true` (`error.invalid_params`).
   */
  requireTextCorrection?: boolean;
}

export interface GetBookCorrectionStatusParams {
  /** The `reportId` that was passed to `feedback.submitBookCorrection`. */
  reportId: string;
}

export interface GetBookCorrectionStatusResult {
  /**
   * `queued`: still in Otzaria's local queue. `sent`: recorded as sent. `rejected`:
   * permanently rejected by the server. `unknown`: not found (deleted, trimmed
   * from the sent history, restored from a backup, or caught between the queue
   * and the history). `unknown` is not final: keep the previous state.
   */
  status: 'queued' | 'sent' | 'rejected' | 'unknown';
  reportId: string;
  nativeReportId: string;
}

export interface SubmitBookCorrectionResult {
  /** `sent`: delivered now. `queued`: stored in Otzaria's local queue. */
  status: 'sent' | 'queued';
  reportId: string;
  nativeReportId: string;
  message: string;
  duplicate: boolean;
  /** Kind of report built and sent/queued; not proof of server acceptance. */
  reportKind: 'text_correction' | 'free_text';
  /** Server verdict for `sent` only; `null` while `queued`. */
  correctionSupported: boolean | null;
}

/** Delivery options of an event topic for this plugin instance, until the
 * page reloads (`events.setOptions`, from 0.9.98.1). */
export interface OtzariaEventOptions {
  /** Book text in the event arrives with divine names as stored.
   * ⚠️ See the warning on `RawDivineNamesOption`. */
  rawDivineNames?: boolean;
}

export type OtzariaMethod =
  | 'app.getInfo'
  | 'app.getTheme'
  | 'app.getLocale'
  | 'app.getUserEmail'
  | 'app.getGrantedPermissions'
  | 'app.getConnectivity'
  | 'app.getDivineNamesDisplay'
  | 'app.openUrl'
  | 'icons.resolve'
  | 'fonts.resolveFamilies'
  | 'fonts.listInstalled'
  | 'app.registerShortcut'
  | 'app.unregisterShortcut'
  | 'app.updateShortcut'
  | 'library.findBooks'
  | 'library.resolveRef'
  | 'library.getBookMetadata'
  | 'library.getBookDetails'
  | 'library.getBookProtections'
  | 'library.resolveBooks'
  | 'library.resolveCategoryPaths'
  | 'library.getBooksPage'
  | 'library.getTree'
  | 'library.listRecentBooks'
  | 'library.listAttachedDatabases'
  | 'library.getBookContent'
  | 'library.getBookToc'
  | 'library.listBookAltStructures'
  | 'library.getBookAltToc'
  | 'library.getCommentators'
  | 'library.getLinks'
  | 'library.getLineNotes'
  | 'library.getRawLinks'
  | 'library.getLinkTargetsSummary'
  | 'library.getLinkContent'
  | 'library.refreshUserBooks'
  | 'library.setProviderBooks'
  | 'library.openBookFile'
  | 'library.getTree'
  | 'library.resolveCategoryPaths'
  | 'search.fullText'
  | 'search.query'
  | 'search.getOptions'
  | 'search.setFieldText'
  | 'search.setFieldActionState'
  | 'search.endFieldSession'
  | 'semantic.getStatus'
  | 'semantic.countTokens'
  | 'semantic.embed'
  | 'semantic.nearest'
  | 'semantic.getCoveredBooks'
  | 'reader.openBook'
  | 'reader.openBookAtRef'
  | 'reader.printRange'
  | 'reader.registerInBookSearchProvider'
  | 'reader.respondInBookSearch'
  | 'reader.openSearchTab'
  | 'reader.registerExternalSearchProvider'
  | 'reader.respondExternalSearch'
  | 'reader.respondFindRef'
  | 'reader.getCurrentState'
  | 'reader.getCurrentRef'
  | 'reader.closeTab'
  | 'reader.activateTab'
  | 'reader.getSelection'
  | 'reader.copySelection'
  | 'reader.getActiveCommentators'
  | 'reader.setActiveCommentators'
  | 'reader.getPageShapeLayout'
  | 'reader.setPageShapeCommentatorVisibility'
  | 'reader.scrollToSection'
  | 'reader.getHighlightCapabilities'
  | 'reader.getFixedPageInfo'
  | 'reader.getFixedPagePages'
  | 'reader.goToFixedPage'
  | 'reader.setFixedPageView'
  | 'reader.getFixedPageLayout'
  | 'reader.findTextOccurrences'
  | 'reader.getSectionTextMap'
  | 'reader.beginCorrectionSession'
  | 'reader.getCorrectionSession'
  | 'reader.restoreCorrectionDraft'
  | 'reader.resetCorrection'
  | 'reader.endCorrectionSession'
  | 'reader.acknowledgeCorrectionDraft'
  | 'reader.listCorrectionDrafts'
  | 'reader.getCorrectionDraft'
  | 'workspace.list'
  | 'workspace.getActive'
  | 'workspace.create'
  | 'workspace.switch'
  | 'navigation.goTo'
  | 'notes.list'
  | 'notes.getBookNotesSummary'
  | 'notes.add'
  | 'notes.update'
  | 'notes.delete'
  | 'notes.setLocation'
  | 'ui.showMessage'
  | 'ui.showSuccess'
  | 'ui.showError'
  | 'ui.showConfirm'
  | 'ui.showWarning'
  | 'ui.pickFolder'
  | 'ui.print'
  | 'ui.printFile'
  | 'ui.exportPdf'
  | 'ui.setUnsavedChanges'
  | 'ui.setTabInfo'
  | 'ui.setFullscreen'
  | 'ui.isSaferModeActive'
  | 'ui.verifySaferMode'
  | 'fs.extractZip'
  | 'fs.extractZstd'
  | 'fs.deleteFile'
  | 'fs.pickUserFile'
  | 'fs.resolveFileUrl'
  | 'fs.readTextFile'
  | 'fs.revokeFile'
  | 'fs.writeFile'
  | 'fs.readFile'
  | 'fs.listDir'
  | 'fs.makeDir'
  | 'fs.deleteEntry'
  | 'fs.stat'
  | 'storage.get'
  | 'storage.set'
  | 'storage.remove'
  | 'storage.list'
  | 'settings.get'
  | 'settings.getMany'
  | 'calendar.getSelectedDate'
  | 'calendar.getDailyTimes'
  | 'calendar.getHalachicTimes'
  | 'calendar.getCities'
  | 'calendar.getJewishDate'
  | 'calendar.getEvents'
  | 'publishedData.upsert'
  | 'publishedData.remove'
  | 'publishedData.listOwn'
  | 'feedback.sendEmail'
  | 'feedback.submitBookCorrection'
  | 'feedback.getBookCorrectionStatus'
  // המשתמש יכול לצרף תמונות בדיאלוג האישור; אין פרמטר לכך ב-API.
  | 'feedback.report'
  | 'feedback.hasReporterEmail'
  | 'history.list'
  | 'history.listSearches'
  | 'history.clear'
  | 'history.remove'
  | 'bookmarks.list'
  | 'bookmarks.add'
  | 'bookmarks.remove'
  | 'tools.gematria'
  | 'tools.dictionary'
  | 'tools.biographies'
  | 'notifications.showInApp'
  | 'notifications.sendSystem'
  | 'notifications.scheduleSystem'
  | 'notifications.cancel'
  | 'notifications.cancelAll'
  | 'notifications.checkPermissions'
  | 'notifications.requestPermissions'
  | 'database.listSources'
  | 'database.describeSource'
  | 'database.query'
  | 'database.batchQuery'
  | 'network.fetchStream'
  | 'network.download'
  | 'network.cancelDownload'
  | 'network.fetchFile'
  | 'fs.pickUserFile'
  | 'fs.resolveFileUrl'
  | 'fs.readTextFile'
  | 'fs.revokeFile'
  | 'fs.beginBinaryWrite'
  | 'fs.commitUserFileWrite'
  | 'fs.abortBinaryWrite'
  | 'fs.pickUserFolder'
  | 'fs.listUserFolder'
  | 'fs.openFolderFile'
  | 'fs.revokeFolder'
  | 'fs.extractZip'
  | 'fs.deleteFile'
  | 'shortcut.create'
  | 'plugin.openSelf'
  | 'plugin.setNewTabPage'
  | 'plugin.openOther'
  /** @internal חנות התוספים בלבד — לא מתועד ב-API_REFERENCE ואינו חוזה יציב. */
  | 'plugin.requestInstall'
  | 'plugin.backgroundDone'
  | 'events.setOptions'
  | 'plugin.setRestoreState'
  | 'plugin.listInstalled'
  | 'plugin.getResourceUsage'
  | 'plugin.getStorageUsage'
  | 'reader.addContextMenuItem'
  | 'reader.removeContextMenuItem'
  | 'reader.updateContextMenuItem'
  | 'reader.addToolbarItem'
  | 'reader.removeToolbarItem'
  | 'reader.updateToolbarItem'
  | 'reader.setHighlight'
  | 'reader.updateHighlight'
  | 'reader.getHighlights'
  | 'reader.revealHighlight'
  | 'reader.clearHighlight'
  | 'reader.clearAllHighlights';

// ---------------------------------------------------------------------------
// The global Otzaria object
// ---------------------------------------------------------------------------

export interface OtzariaGlobal {
  /** Resolve up to 64 icon names to local PNG images (from 0.9.99). */
  call(
    method: 'icons.resolve',
    payload: { names: string | readonly string[] }
  ): Promise<OtzariaResponse<ResolveIconsResult>>;

  /** חיפוש מלא שמזרים chunks ככל שהם מתקבלים מהמנוע. */
  call(
    method: 'search.query',
    payload: SearchQueryParams & RawDivineNamesOption
  ): AsyncIterable<SearchQueryChunk>;

  /** How divine names reach the plugin in book text (from 0.9.98.1). */
  call(
    method: 'app.getDivineNamesDisplay',
    payload?: DivineNamesDisplayArgs
  ): Promise<OtzariaResponse<DivineNamesDisplay>>;

  /** Delivery options of an event topic for this instance (from 0.9.98.1). */
  call(
    method: 'events.setOptions',
    payload: EventOptionsArgs
  ): Promise<OtzariaResponse<{ topic: string; rawDivineNames: boolean }>>;

  /** Up to 5000 UTF-16 units of the book text, divine names filtered by default. */
  call(
    method: 'library.getBookContent',
    payload: GetBookContentArgs
  ): Promise<OtzariaResponse<string>>;

  call(
    method: 'library.getBookToc',
    payload: BookIdentity & RawDivineNamesOption
  ): Promise<OtzariaResponse<TocEntry[]>>;

  call(
    method: 'reader.getSelection',
    payload?: RawDivineNamesOption
  ): Promise<OtzariaResponse<ReaderSelection | null>>;

  /**
   * From 0.9.99. Requires reader.open and the host's user-activation check.
   * Copies the captured native main-text selection in the originating window,
   * subject to publisher limits. No text, range, path, or book ID is accepted.
   * False leaves the clipboard unchanged when there is no effective selection.
   */
  call(
    method: 'reader.copySelection',
    payload?: ReaderCopySelectionOptions
  ): Promise<OtzariaResponse<{ copied: boolean }>>;

  call(
    method: 'reader.findTextOccurrences',
    payload: FindTextOccurrencesArgs
  ): Promise<OtzariaResponse<FindTextOccurrencesResult>>;

  call(
    method: 'reader.getSectionTextMap',
    payload: GetSectionTextMapArgs
  ): Promise<OtzariaResponse<SectionTextMapResult>>;

  /** חילוץ מאומת ושמירה אטומית ב-Windows/macOS/Linux; מ-0.9.99. */
  call(
    method: 'fs.extractZstd',
    payload: FsExtractZstdParams
  ): Promise<OtzariaResponse<FsExtractZstdResult>>;

  /** בקשת HTTP שמזרימה כותרות ומקטעי גוף עם הגעתם. */
  call(
    method: 'network.fetchStream',
    payload: NetworkFetchParams
  ): AsyncIterable<NetworkFetchStreamChunk>;

  /** A tracked call keeps the same result as the original network.download API. */
  call(
    method: 'network.download',
    payload: NetworkDownloadParams
  ): Promise<OtzariaResponse<NetworkDownloadResult>>;

  /** Cancels only an active download in this instance; false after completion or if unknown. */
  call(
    method: 'network.cancelDownload',
    payload: { downloadId: string }
  ): Promise<OtzariaResponse<{ cancelled: boolean }>>;

  /** The state of the meaning-based search (from 0.9.99). Requires search.semantic.read. */
  call(method: 'semantic.getStatus'): Promise<OtzariaResponse<SemanticStatus>>;

  /** Token counts, to cut a long passage into windows that fit (from 0.9.99). */
  call(
    method: 'semantic.countTokens',
    payload: { texts: string[] }
  ): Promise<OtzariaResponse<SemanticTokenCounts>>;

  /** Encode texts under search.semantic.read, with a 120-second deadline (from 0.9.99).
   *  One active batch per page; conflicts are preempted, failures are atomic. */
  call(
    method: 'semantic.embed',
    payload: SemanticEmbedParams
  ): Promise<OtzariaResponse<SemanticEmbeddingBatch>>;

  /**
   * The lines nearest up to 64 points, in one pass (from 0.9.99). A new call from
   * the same plugin page ends the previous one (it finishes without a `done`
   * chunk); a search the user runs in Otzaria ends it with `error.preempted`;
   * `return()` on the iterator cancels it.
   */
  call(
    method: 'semantic.nearest',
    payload: SemanticNearestParams
  ): AsyncIterable<SemanticNearestChunk>;

  /** The books the installed vectors cover (from 0.9.99). */
  call(
    method: 'semantic.getCoveredBooks'
  ): Promise<OtzariaResponse<SemanticCoveredBooks>>;

  /** Waits for the print dialog to finish, without the generic 30-second RPC timeout. */
  call(
    method: 'reader.printRange',
    payload: ReaderPrintRangeArgs
  ): Promise<OtzariaResponse<{ printed: boolean }>>;

  /** פותח כרטיסיית חיפוש מובנית עם השאילתה וההגדרות. */
  call(
    method: 'reader.openSearchTab',
    payload: OpenSearchTabArgs
  ): Promise<OtzariaResponse<boolean>>;

  /** צילום מטא־נתונים של המסדים המצורפים, ללא סריקה או רשת (מ-0.9.99). */
  call(
    method: 'library.listAttachedDatabases'
  ): Promise<OtzariaResponse<AttachedDatabaseMetadata[]>>;

  /** מנה של רשומות ספרים עם נתיבי הקטגוריות שלהן. */
  call(
    method: 'library.getBooksPage',
    payload?: LibraryBooksPageArgs
  ): Promise<OtzariaResponse<LibraryBooksPage>>;

  /** עץ הספרייה; עם `types` — תת-עץ גזום. `null` כש-`path` לא נמצא. */
  call(
    method: 'library.getTree',
    payload?: LibraryTreeArgs
  ): Promise<OtzariaResponse<LibraryTreeNode | null>>;

  /** מחליף את כל ספרי הספק באיתור הספרים של הספרייה. */
  call(
    method: 'library.setProviderBooks',
    payload: SetProviderBooksArgs
  ): Promise<OtzariaResponse<{ count: number }>>;

  /** הקובץ שמאחורי ספר בספרייה, כ-token של קובץ משתמש. */
  call(
    method: 'library.openBookFile',
    payload: OpenBookFileArgs
  ): Promise<OtzariaResponse<BookFileHandle>>;

  /**
   * בחירת תיקייה עם גישה קבועה, אחרי דיאלוג הסכמה של אוצריא (תיקייה שכבר
   * אושרה חוזרת בלי הדיאלוג). כוללת גם את מה ש-`ui.pickFolder` מעניק.
   * המשתמש מבטל בהגדרות התוסף.
   */
  call(
    method: 'fs.pickUserFolder',
    payload?: { title?: string }
  ): Promise<OtzariaResponse<PickUserFolderResult>>;

  /** רמה אחת של תיקייה מאושרת. */
  call(
    method: 'fs.listUserFolder',
    payload: ListUserFolderArgs
  ): Promise<OtzariaResponse<UserFolderListing>>;

  /** פתיחת קובץ מתיקייה מאושרת — אותה צורה כמו `fs.pickUserFile`. */
  call(
    method: 'fs.openFolderFile',
    payload: OpenFolderFileArgs
  ): Promise<OtzariaResponse<PickUserFileResult>>;

  /** הסרת תיקייה מאושרת (גם הרשאת `ui.pickFolder` שלה בריצה הזו). idempotent. */
  call(
    method: 'fs.revokeFolder',
    payload: { folderToken: string }
  ): Promise<OtzariaResponse<boolean>>;

  /**
   * Registers this plugin page as the target of the reader "+" button.
   * Since 0.9.99, newTab saves whether "+" opens a new tab at the end
   * (requires allowMultipleInstances). Omitting newTab keeps the saved choice.
   * Only that tab receives page_opened
   * with source: 'newTabButton' and newTabCreated: true.
   * Pass { enabled: false } to remove this plugin registration.
   * Requires navigation.write.
   */
  call(
    method: 'plugin.setNewTabPage',
    payload?: { enabled?: boolean; newTab?: boolean }
  ): Promise<OtzariaResponse<boolean>>;

  /** שומר מצב שחזור ב-`plugin.boot.restore`; מצב שאינו null מאפשר פינוי אוטומטי של הכרטיסייה. */
  call(
    method: 'plugin.setRestoreState',
    payload: PluginSetRestoreStateArgs
  ): Promise<OtzariaResponse<boolean>>;

  /** מחזיר רשימה של כל התוספים המותקנים. */
  call(
    method: 'plugin.listInstalled',
    payload?: Record<string, unknown>
  ): Promise<OtzariaResponse<InstalledPlugin[]>>;

  /**
   * Memory and CPU of every running plugin. Windows only: check `supported`.
   * Since 0.9.99. Requires `plugin.usage.read`.
   */
  call(
    method: 'plugin.getResourceUsage',
    payload?: Record<string, unknown>
  ): Promise<OtzariaResponse<PluginResourceUsageResult>>;

  /**
   * Disk usage of every installed plugin, without browser storage.
   * Since 0.9.99. Requires `plugin.usage.read`.
   */
  call(
    method: 'plugin.getStorageUsage',
    payload?: Record<string, unknown>
  ): Promise<OtzariaResponse<{ plugins: PluginStorageUsageEntry[] }>>;

  /** Writes `before + text + after` into the field of an open session. */
  call(
    method: 'search.setFieldText',
    payload: { sessionId: string; text: string }
  ): Promise<OtzariaResponse<boolean>>;

  call(
    method: 'search.setFieldActionState',
    payload: { sessionId: string; state: SearchFieldActionState; tooltip?: string }
  ): Promise<OtzariaResponse<boolean>>;

  /** Ends the session; `submit: true` runs the search as if Enter was pressed. */
  call(
    method: 'search.endFieldSession',
    payload: { sessionId: string; submit?: boolean }
  ): Promise<OtzariaResponse<boolean>>;

  /** מוריד קובץ מ-URL מותר למטמון זמני פרטי, בלי לשמור בתיקיית המשתמש. */
  call(
    method: 'network.fetchFile',
    payload: NetworkFetchFileParams
  ): Promise<OtzariaResponse<RemoteFileHandle>>;

  /**
   * Opens Otzaria's print screen (page range, preview, layout, then the system
   * print dialog) on a PDF the plugin was granted (a file token). Needs a user
   * gesture; waits for the screen to close without the generic 30-second RPC
   * timeout. Personal files require fs.user_files.read; network.fetchFile tokens
   * do not. `printed` is true when the user printed or exported.
   */
  call(
    method: 'ui.printFile',
    payload: { token: string; jobName?: string }
  ): Promise<OtzariaResponse<{ printed: boolean }>>;

  /**
   * Sets the title and/or tooltip of this plugin instance's own tab. A missing
   * field is left as is; null or an empty string restores the default. Resolves
   * to false when the instance has no tab (e.g. a background instance).
   * Since 0.9.99.
   */
  call(
    method: 'ui.setTabInfo',
    payload: UiSetTabInfoArgs
  ): Promise<OtzariaResponse<boolean>>;

  /**
   * Returns whether Safer Mode is active with a password configured.
   * Since 0.9.99.
   */
  call(
    method: 'ui.isSaferModeActive'
  ): Promise<OtzariaResponse<UiSaferModeStatusResult>>;

  /**
   * Prompts for the Safer Mode password when Safer Mode is active, or resolves
   * immediately with `{ verified: true, active: false }` when inactive.
   * When active, call directly from a click handler in a visible plugin.
   * Since 0.9.99.
   */
  call(
    method: 'ui.verifySaferMode',
    payload?: UiVerifySaferModeArgs
  ): Promise<OtzariaResponse<UiVerifySaferModeResult>>;

  call(
    method: 'feedback.submitBookCorrection',
    payload: SubmitBookCorrectionParams
  ): Promise<OtzariaResponse<SubmitBookCorrectionResult>>;

  /** Requests incoming library links, or both directions (from 0.9.99). */
  call<Direction extends 'incoming' | 'both'>(
    method: 'library.getLinks',
    payload: Record<string, unknown> & { direction: Direction }
  ): Promise<OtzariaResponse<GetLinksResult<Direction>>>;

  /**
   * State of a correction report this plugin submitted (`queued` reports are
   * sent later by Otzaria's own queue). Read-only, own reports only.
   * Since 0.9.99.
   */
  call(
    method: 'feedback.getBookCorrectionStatus',
    payload: GetBookCorrectionStatusParams
  ): Promise<OtzariaResponse<GetBookCorrectionStatusResult>>;

  call(
    method: 'history.remove',
    payload: HistoryRemoveArgs
  ): Promise<OtzariaResponse<boolean>>;

  /** מנקה את היסטוריית הקריאה בכל השולחנות ואת היסטוריית החיפושים המשותפת. */
  call(method: 'history.clear'): Promise<OtzariaResponse<boolean>>;

  /**
   * Call a Host API method.
   *
   * @param method  Dot-separated, e.g. `'library.findBooks'`
   * @param payload Method arguments
   */
  call<T = unknown>(
    method: OtzariaMethod | string,
    payload?: Record<string, unknown>
  ): Promise<OtzariaResponse<T>>;

  /** Subscribe to a host-dispatched event. With `options`, also calls
   * `events.setOptions` for the topic and returns its response. */
  on<K extends keyof OtzariaEventMap>(
    event: K,
    callback: (detail: OtzariaEventMap[K]) => void,
    options?: OtzariaEventOptions
  ): void | Promise<OtzariaResponse<unknown>>;
  on(
    event: string,
    callback: (detail: unknown) => void,
    options?: OtzariaEventOptions
  ): void | Promise<OtzariaResponse<unknown>>;

  /** Unsubscribe. Must use the exact same function reference passed to `on()`. */
  off<K extends keyof OtzariaEventMap>(
    event: K,
    callback: (detail: OtzariaEventMap[K]) => void
  ): void;
  off(event: string, callback: (detail: unknown) => void): void;

  /**
   * Turns bare `otzaria://` URLs inside `root` (default: `document.body`) into
   * clickable anchors. Returns the number of text nodes replaced.
   *
   * Skips `<a>`, `<code>`, `<pre>`, `<textarea>`, `<input>`, `<script>`,
   * contenteditable subtrees and anything under `[data-otzaria-no-linkify]`.
   * Set `contributes.autoLinkify` in the manifest to run it automatically.
   */
  linkify(root?: Element | Document): number;
}

// ---------------------------------------------------------------------------
// Augment global Window
// ---------------------------------------------------------------------------

declare global {
  interface Window {
    /** Injected automatically into every plugin WebView. */
    Otzaria: OtzariaGlobal;
  }
  const Otzaria: OtzariaGlobal;
}

export {};
