# מדריך מעשי (Cookbook) — מתכוני קוד לתוספי אוצריא

מסמך זה מרכז נושאים שמפתחי תוספים נוטים לפספס, עם קטעי קוד מוכנים להעתקה.
הוא משלים את [DESIGN_GUIDE.md](DESIGN_GUIDE.md) (עקרונות עיצוב) ואת [API_REFERENCE.md](API_REFERENCE.md) (ה-API המלא).

תוכן:
1. [גופן מותאם אישית](#1-גופן-מותאם-אישית)
2. [אייקונים מאוצריא](#2-אייקונים-מאוצריא)
3. [חלונית הגדרות בסגנון אוצריא](#3-חלונית-הגדרות-בסגנון-אוצריא)
4. [סרגל כותרת התוסף (Top Bar)](#4-סרגל-כותרת-התוסף-top-bar)
5. [הצגת מפרשים לפסוק הנוכחי](#5-הצגת-מפרשים-לפסוק-הנוכחי)
6. [שמות הקודש בטקסט שהתוסף מציג](#6-שמות-הקודש-בטקסט-שהתוסף-מציג)
7. [רכיב שמוצג רק היכן שהוא שימושי](#7-רכיב-שמוצג-רק-היכן-שהוא-שימושי)

---

## 1. גופן מותאם אישית

### העיקרון: אוצריא מזריקה את הגופנים בשבילך

הגופנים העבריים המובנים של אוצריא רשומים אוטומטית כ-`@font-face` ב-WebView של התוסף **עוד לפני `plugin.boot`**.
אין צורך לארוז קבצי גופן (`.ttf`/`.woff2`) בתוסף — מספיק להפנות לשם הגופן ב-CSS.
לפני `plugin.boot` אוצריא ממתינה עד 1.5 שניות למשפחות שב-`theme.typography` (ב-macOS, ב-iOS ובמסלול החלופי — בלי המתנה); שאר המשפחות נטענות בשימוש הראשון. למדידה ודאית המתינו בעצמכם: `await document.fonts.load("16px 'Tinos'")`.

הגופנים הזמינים:

`FrankRuhlCLM` · `TaameyDavidCLM` · `Shofar` · `NotoRashiHebrew` · `KeterYG` · `NotoSerifHebrew` · `Tinos` · `Rubik` · `TaameyAshkenaz`

> גופן מערכת (לא מובנה) נרשם רק כשהמשתמש בחר בו בהגדרות. משפחה שלא הוזרקה נופלת ל-fallback של ה-CSS. לכן **תמיד** השאר `'David', serif` בסוף שרשרת ה-`font-family`.

### מתכון א' — להפנות לגופן מובנה בשם

```css
:root {
  --font-prayer: 'FrankRuhlCLM', 'David', serif;
}

.prayer {
  font-family: var(--font-prayer);
}
```

זה הכל. אם הגופן רשום ב-WebView הוא ייטען; אחרת ה-fallback תופס. את רשימת הגופנים מגדירים כ-custom property (`--font-*`), כי ולידציית העיצוב פוסלת `font-family` מקודד (ראו [DESIGN_GUIDE.md § מה הוולידטור אוכף](DESIGN_GUIDE.md#מה-הוולידטור-אוכף)).

### מתכון ב' (מומלץ) — לעקוב אחרי הגופן שהמשתמש בחר באוצריא

כך ברירת המחדל של התוסף "מתיישרת" עם שאר האפליקציה ומתעדכנת בזמן אמת. הגופן מגיע בתוך
`theme.typography.fontFamily` (ראה [DESIGN_GUIDE.md](DESIGN_GUIDE.md#מבנה-אובייקט-ה-theme)):

```javascript
// שרשרת fallback קבועה כדי שהטקסט תמיד ייראה טוב גם אם הגופן הנבחר לא מובנה
const FONT_FALLBACK = "'David', 'Noto Serif Hebrew', serif";

let themeFont = '';     // הגופן של אוצריא (מ-theme)
let userFont = '';      // בחירת המשתמש בתוסף (אם הוספת בורר — מתכון ג')

function applyFont() {
  const family = userFont || themeFont || 'FrankRuhlCLM';
  document.documentElement.style.setProperty(
    '--font-prayer', `'${family}', ${FONT_FALLBACK}`,
  );
}

function applyTheme(theme) {
  // ... שאר applyTheme (צבעים) ...
  if (theme && theme.typography && theme.typography.fontFamily) {
    themeFont = theme.typography.fontFamily;
    applyFont();
  }
}

Otzaria.on('plugin.boot', (p) => applyTheme(p.theme));
// events.subscribe:theme.changed היא הרשאת בסיס: אין להצהיר עליה
Otzaria.on('theme.changed', applyTheme);
```

וב-CSS משתמשים במשתנה:

```css
.prayer {
  font-family: var(--font-prayer);
}
```

### מתכון ג' — בורר גופן בתוך התוסף

מאפשר למשתמש לבחור מבין הגופנים המובנים. ערך ריק = "ברירת מחדל" שעוקבת אחרי אוצריא (מתכון ב'):

```javascript
const FONTS = [
  ['', 'ברירת מחדל'],
  ['FrankRuhlCLM', 'פרנק רוהל'],
  ['TaameyDavidCLM', 'דוד'],
  ['Shofar', 'שופר'],
];

function buildFontPicker(container) {
  container.innerHTML = FONTS.map(([id, label]) =>
    `<button class="pill${userFont === id ? ' active' : ''}" data-font="${id}">${label}</button>`,
  ).join('');
  container.querySelectorAll('[data-font]').forEach((btn) => {
    btn.onclick = () => {
      userFont = btn.getAttribute('data-font');
      Otzaria.call('storage.set', { key: 'fontFamily', value: userFont }); // שמירה
      applyFont();
      buildFontPicker(container);   // רענון מצב ה-active
    };
  });
}
```

### מתכון ד' (מתקדם) — לארוז גופן משלך

רק אם אתה צריך גופן ש**אינו** ברשימה המובנית. הנח את הקובץ בתוך התוסף וטען אותו עם `FontFace` מ-JS:

```
my-plugin/
├── index.html
├── css/style.css
└── fonts/
    └── MyFont.woff2
```

```javascript
// הנתיב יחסי לדף (index.html), לא לקובץ ה-CSS
const face = new FontFace('MyFont', "url('fonts/MyFont.woff2') format('woff2')");
document.fonts.add(await face.load());
```

```css
:root {
  --font-special: 'MyFont', 'David', serif;
}

.special {
  font-family: var(--font-special);
}
```

> **למה לא `@font-face` ב-CSS?** הבודק שבאפליקציה (`otzaria pack-plugin` ומצב פיתוח) מדלג על `font-family` שבתוך `@font-face`, אבל הבודק של החנות ושל ה-Action עדיין פוסל אותו, כי שם `font-family` מקודד נבדק גם בכלל הזה. עד שהוא יתעדכן, `FontFace` מ-JS עובר את שני הבודקים. (`FontFace` מ-JS לא נבדק בתוך WebView חי של אוצריא.) השתמש ב-`woff2` (קל משמעותית מ-`ttf`) כדי לא לנפח את גודל התוסף, ואסור להפנות לקבצים מחוץ לתיקיית התוסף.

---

## 2. אייקונים מאוצריא

**חשוב להבין:** אין API שמחזיר לתוסף קובץ SVG של אייקון. אוצריא מציירת **בצד שלה** אייקונים משתי ספריות — [אוצריא](https://github.com/Otzaria/otzaria_icons) ו-[FluentUI System Icons](https://github.com/microsoft/fluentui-system-icons) — בכל מקום שהתוסף מצהיר עליו. בתוך ה-WebView עצמו — האייקונים הם שלך (SVG inline).

### מקום 1 — אייקון הטאב והקובייה בחלונית "הרחבות"

מוצהר ב-`manifest.json`. שם מכל אחת משתי הספריות, בגודל 24, המסתיים ב-`_24_regular` או `_24_filled`:

```json
"contributes": {
  "toolTab": {
    "title": "סידורון",
    "order": 300,
    "defaultPinned": true,
    "iconName": "book_24_regular"
  }
}
```

### מקום 2 — אייקון בתפריט לחצן-ימין (מסכי טקסט)

בעת רישום פריט לתפריט ההקשר, ניתן לציין `icon` (שם אייקון 24, אופציונלי):

```javascript
await Otzaria.call('reader.addContextMenuItem', {
  id: 'my-bookmark-item',
  label: 'הוסף לסימניות שלי',
  icon: 'bookmark_24_regular',
});
```

> **איך מוצאים שם אייקון?** ראו [אייקונים לתוספים](README.md#אייקונים-לתוספים) — קישורים לקטלוגי המקור וכלל ההכרעה בין שתי הספריות. שם שאינו קיים באף אחת מהן יוצג כפאזל ברירת מחדל (בטאב) או ללא אייקון (בתפריט) — לא תיזרק שגיאה.
>
> **שם שקיים בשתי הספריות** (למשל `book_24_regular`) נפתר לגרסת אוצריא. כדי לקבל דווקא את הצורה של פלואנט, כתוב `fluent:book_24_regular`.

### בתוך ה-WebView — SVG inline שעוקב אחרי ה-theme

לאייקונים בתוך התוסף עצמו (כפתורים, כותרות) השתמש ב-SVG ישירות, וצבע אותו עם `currentColor`
כדי שיירש את צבע הטקסט/ה-theme במקום צבע קשיח:

```html
<button class="tool-btn" aria-label="חיפוש" title="חיפוש">
  <svg viewBox="0 0 24 24" fill="none" stroke="currentColor"
       stroke-width="2" stroke-linecap="round" aria-hidden="true">
    <circle cx="11" cy="11" r="7"/>
    <path d="m20 20-4-4"/>
  </svg>
</button>
```

```css
.tool-btn {
  color: var(--color-on-surface-variant); /* צבע האייקון = currentColor */
}

.tool-btn:hover {
  color: var(--color-on-surface);
}

.tool-btn svg {
  width: 20px;
  height: 20px;
}
```

> **אל תקבע צבע קשיח** ב-`fill`/`stroke`. השתמש ב-`currentColor` ושלוט בצבע דרך `color` עם משתני ה-theme — כך האייקון מתאים אוטומטית למצב כהה/בהיר. גדלים, מצבים והרישיון של ספריית האייקונים: [DESIGN_GUIDE.md § אייקונים בתוך הדף](DESIGN_GUIDE.md#אייקונים-בתוך-הדף).

---

## 3. חלונית הגדרות בסגנון אוצריא

חלונית ההגדרות צריכה להתנהג כמו זו של **לוח השנה** באוצריא: פאנל צף שנכנס בהחלקה
מצד אחד, מעל שכבת רקע כהה (scrim), ובתוכו **כרטיסים בעלי כותרת** עם **בקרת סגמנטים** (segmented)
לבחירה יחידה ו**מתגי switch** ל-on/off. כל הצבעים מ-theme, השמירה מיידית.

הערכים כאן תואמים את הרכיבים האמיתיים: `ContextOverlayPanel`, `SettingsCard`,
`SegmentedSettingsTile` ו-`SwitchSettingsTile`, חוץ מהרוחב: 340, כמו חלונית צד בכל מסמכי העיצוב
(`LayoutConstraints.sidePaneWidth`, DD-28), ולא 400 שהוא ברירת המחדל הנוכחית בקוד של `ContextOverlayPanel`.

### א. משתני ה-theme הנדרשים

הפאנל משתמש במשטח `surface-top-bar` ובתפקידי הצבע `secondary-container`, `outline-variant` ו-`scrim`. `applyTheme` ב-[DESIGN_GUIDE.md](DESIGN_GUIDE.md#פונקציית-applytheme) מציב את כל תפקידי הצבע, ולכן אין צורך להרחיב אותו. הצל והכיסוי הם `--shadow-floating` ו-`--scrim` מ-`:root` (מוגדרים בדוגמה שם, ובקובץ `css/tokens.css` של הגלריה). את הצורה של המתג מגדירים כ-custom property, כדי שלא יהיה `border-radius` קשיח:

```css
:root {
  --switch-radius: 13px; /* חצי מגובה המתג */
}
```

### ב. ה-HTML — scrim + פאנל + כרטיסים

```html
<!-- שכבת רקע כהה: לחיצה עליה סוגרת -->
<div class="overlay-scrim" id="settings-scrim"></div>

<aside class="overlay-panel" id="settings-panel" aria-label="הגדרות">
  <div class="panel-head">הגדרות</div>
  <div class="panel-body">

    <!-- כרטיס בעל כותרת -->
    <section class="settings-card">
      <h3 class="settings-card-title">תצוגה</h3>
      <div class="settings-card-body">

        <!-- שורת בחירה יחידה (segmented) -->
        <div class="settings-row">
          <div class="settings-row-text">
            <div class="settings-row-title">נוסח התפילה</div>
            <div class="settings-row-subtitle">הנוסח שיוצג בכל התפילות</div>
          </div>
          <div class="segmented" id="seg-nusach"></div>
        </div>

        <!-- שורת מתג on/off -->
        <div class="settings-row toggle-row">
          <div class="settings-row-text">
            <div class="settings-row-title">אני בארץ ישראל</div>
          </div>
          <button class="switch" id="set-israel" role="switch" aria-label="ארץ ישראל"></button>
        </div>

      </div>
    </section>

  </div>
</aside>
```

### ג. ה-CSS

```css
/* ── Scrim ─────────────────────────────────────── */
.overlay-scrim {
  position: fixed; inset: 0;
  background: var(--color-scrim);
  opacity: 0; pointer-events: none;
  transition: opacity 0.2s;
  z-index: 100;
}
.overlay-scrim.open { opacity: 0.30; pointer-events: auto; }

/* ── Panel (נכנס מהצד, כמו לוח השנה) ───────────── */
.overlay-panel {
  position: fixed;
  top: 10px; bottom: 12px;
  inset-inline-end: 10px;     /* ב-RTL end הוא הקצה השמאלי הפיזי — כמו ContextOverlayPanel */
  width: min(340px, 92vw);
  background: var(--surface-top-bar, var(--color-surface-container-high)); /* מארח לפני 0.9.99: בלי surfaces */
  color: var(--color-on-surface);
  border-radius: var(--radius);   /* AppTokens.radius */
  box-shadow: var(--shadow-floating);
  display: flex; flex-direction: column; overflow: hidden;
  z-index: 101;
  opacity: 0; transform: translateX(-30px); pointer-events: none;
  transition: opacity 0.2s, transform 0.3s cubic-bezier(0.4, 0, 0.2, 1);
}
.overlay-panel.open { opacity: 1; transform: none; pointer-events: auto; }

.panel-head {
  padding: 18px 20px 12px;
  font-size: 1.2rem; font-weight: 700; text-align: center;
  flex: 0 0 auto;
}
.panel-body { overflow-y: auto; padding: 4px 16px 20px; }

/* ── Card (כמו SettingsCard) ───────────────────── */
.settings-card {
  background: var(--color-surface);
  border-radius: var(--radius);   /* AppTokens.radius */
  overflow: hidden;
  margin-top: 16px;
}
.settings-card-title {
  font-size: 1rem; font-weight: 700;
  color: var(--color-primary);          /* כותרת בצבע primary */
  padding: 20px 16px 10px;
  margin: 0;
}
/* מפריד דק בין שורות (כמו ה-divider של SettingsCard) */
.settings-card-body > .settings-row + .settings-row {
  border-top: 1.5px solid var(--color-surface-container-highest);
}

.settings-row {
  display: flex; align-items: center; justify-content: space-between;
  gap: 12px; padding: 12px 16px;
}
.settings-row-title    { font-size: 1rem; }
.settings-row-subtitle { font-size: 0.8rem; color: var(--color-on-surface-variant); margin-top: 2px; }

/* ── Segmented (כמו SegmentedSettingsTile) ─────── */
.segmented {
  display: inline-flex;
  border: 1px solid var(--color-outline);
  border-radius: var(--radius);   /* AppTokens.radius */
  overflow: hidden;
  flex: 0 0 auto;
}
.segmented button {
  border: none; background: var(--color-surface);
  color: var(--color-on-surface-variant);
  height: 40px; padding: 0 14px;
  font-family: var(--font-ui); font-size: 0.95rem; cursor: pointer;
  transition: background 0.15s;
}
.segmented button + button { border-inline-start: 1px solid var(--color-outline); }
.segmented button.active {
  background: var(--color-secondary-container);   /* אטום — לא שקיפות */
  color: var(--color-on-secondary-container);
}

/* ── Switch (M3, כמו SwitchSettingsTile) ───────── */
.switch {
  width: 46px; height: 26px; border-radius: var(--switch-radius);
  border: 2px solid var(--color-outline);
  background: var(--color-surface-container-highest);
  position: relative; cursor: pointer; transition: 0.2s; flex: 0 0 auto;
}
.switch::after {
  content: ''; position: absolute; top: 3px; inset-inline-end: 3px;
  width: 16px; height: 16px; border-radius: 50%;
  background: var(--color-outline); transition: 0.2s;
}
.switch.on { background: var(--color-primary); border-color: var(--color-primary); }
.switch.on::after { inset-inline-end: 23px; background: var(--color-on-primary); }
```

### ד. ה-JS — פתיחה/סגירה, מילוי ושמירה

```javascript
const panel = document.getElementById('settings-panel');
const scrim = document.getElementById('settings-scrim');

function openSettings()  { panel.classList.add('open');  scrim.classList.add('open'); }
function closeSettings() { panel.classList.remove('open'); scrim.classList.remove('open'); }
scrim.addEventListener('click', closeSettings);

// בקרת סגמנטים (בחירה יחידה)
const NUSACHIM = [{ id: 'edot', label: 'עדות המזרח' }, { id: 'sfard', label: 'ספרד' }, { id: 'ashkenaz', label: 'אשכנז' }];
let nusach = 'edot';

function buildSegmented() {
  const el = document.getElementById('seg-nusach');
  el.innerHTML = NUSACHIM.map((n) =>
    `<button class="${nusach === n.id ? 'active' : ''}" data-id="${n.id}">${n.label}</button>`,
  ).join('');
  el.querySelectorAll('[data-id]').forEach((b) => {
    b.onclick = () => {
      nusach = b.getAttribute('data-id');
      Otzaria.call('storage.set', { key: 'nusach', value: nusach }); // שמירה מיידית
      buildSegmented();
      rerender();   // החלת השינוי על התצוגה
    };
  });
}

// מתג on/off
function setToggle(id, on, onChange) {
  const el = document.getElementById(id);
  el.classList.toggle('on', !!on);
  el.onclick = () => {
    const v = !el.classList.contains('on');
    el.classList.toggle('on', v);
    onChange(v);
  };
}

let isInIsrael = true;
setToggle('set-israel', isInIsrael, (v) => {
  isInIsrael = v;
  Otzaria.call('storage.set', { key: 'isInIsrael', value: v });
  rerender();
});
```

> **שמירה מיידית, ללא כפתור "שמור".** כל שינוי נכתב מיד ל-`storage.set` ומוחל על התצוגה — בדיוק כמו הגדרות לוח השנה.

### למה אלה הערכים?

| פריט | ערך | מקור באוצריא |
|------|-----|--------------|
| צד פתיחת הפאנל | קצה שמאל פיזי (ב-RTL), `inset-inline-end: 10px` | `ContextOverlayPanel` (`centerEnd`) |
| scrim | `colorScheme.scrim` ב-30% | `cs.scrim.withValues(alpha: 0.30)` |
| רדיוס פאנל | 8px | `AppTokens.radius` |
| רוחב פאנל | 340 | `LayoutConstraints.sidePaneWidth` (DD-28) |
| רקע פאנל | `surfaces.topBar` (`--surface-top-bar`), כמו הסרגל העליון | חלונית צד: DESIGN_SYSTEM 3.6; ב-`ContextOverlayPanel` זהו `navPanelBackground`, שווה לצבע הסרגל |
| אנימציה | slide 300ms + fade 200ms | `animPanelSlide` / `animPanelOpacity` |
| רדיוס כרטיס | 8px | `AppTokens.radius` (`SettingsCard`) |
| כותרת כרטיס | בצבע `primary`, מודגשת | `SettingsCard.titleStyleOf` |
| מפריד בין שורות | 1.5px | `AppCard.sectionSpacing` |
| רדיוס סגמנט | 8px | `AppTokens.radius` |
| סגמנט נבחר | רקע `secondaryContainer`, טקסט `onSecondaryContainer` | `AppSegmentedControl` |
| מתג דלוק | track `primary`, thumb `onPrimary` | `Switch` (`switchTheme`) |
| מתג כבוי | track `surfaceContainerHighest`, thumb `outline` | `Switch` (`switchTheme`) |

---

## 4. סרגל כותרת התוסף (Top Bar)

התוסף נפתח כטאב קריאה, ליד טאבים של ספרים, ואוצריא **אינה** מציירת כותרת מעל ה-WebView.
לכן **שם התוסף חייב להופיע בפס עליון קבוע ברקע `surfaces.topBar` מה-API** (`surfaceContainerHigh`) — אותו צבע ואותו גובה
כמו הסרגל העליון של מסכי הספרים. כותרת ענקית בגוף התוכן, שגוללת עם התוכן ונחתכת בחלון צר, שוברת את האחידות.

העקרונות והערכים המדויקים ב-[DESIGN_GUIDE.md § סרגל כותרת התוסף](DESIGN_GUIDE.md#סרגל-כותרת-התוסף-top-bar).
כאן המתכון המלא: פס בשלוש קבוצות — שם התוסף ובורר בקצה ההתחלה, ניווט פנימי במרכז, פעולות בקצה הסיום.

### א. משתני ה-theme הנדרשים

הפס משתמש ב-`--surface-top-bar` (רקע הפס) וב-`--color-on-surface-variant` (כותרת משנה). שניהם מוצבים על ידי `applyTheme` ב-[DESIGN_GUIDE.md](DESIGN_GUIDE.md#פונקציית-applytheme); אין צורך להרחיב אותו.

### ב. ה-HTML

```html
<div class="app-shell">
  <header class="topbar">
    <!-- קבוצת התחלה: שם התוסף + בורר הקשר -->
    <div class="topbar-side">
      <h1>עיון ההלכה</h1>
      <button class="topbar-chip">גליון 241 · תמוז</button>
    </div>

    <!-- מרכז: ניווט פנימי -->
    <nav class="topbar-nav">
      <button class="nav-btn active">הספקים</button>
      <button class="nav-btn">שאלות</button>
    </nav>

    <!-- קבוצת סיום: פעולות -->
    <div class="topbar-side topbar-end">
      <button class="topbar-btn" title="הגדרות" aria-label="הגדרות">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true">
          <circle cx="12" cy="12" r="3"/>
        </svg>
      </button>
    </div>
  </header>

  <main class="app-content">
    <!-- כל התוכן — הוא שגולל, לא העמוד -->
  </main>
</div>
```

### ג. ה-CSS

```css
html, body, #root { height: 100%; margin: 0; }
body { overflow: hidden; }          /* הגלילה בתוכן, לא בעמוד */

.app-shell { display: flex; flex-direction: column; height: 100%; }

/* ── הפס ─────────────────────────────────────────── */
.topbar {
  display: flex; align-items: center; gap: var(--space-smd);
  height: var(--top-bar-height);    /* מ-density: 56, או 44 בצפיפות מצומצמת */
  padding: 0 var(--space-md);
  background: var(--surface-top-bar);
  flex-shrink: 0;                   /* לא נדחס כשהתוכן גדל */
}
.topbar h1 {
  margin: 0;
  font-size: 18px;                  /* px קשיח — ראה המלכוד למטה */
  font-weight: 600;
  color: var(--color-on-surface);
  white-space: nowrap;
}

/* שלוש קבוצות בשורה אחת; min-width:0 מאפשר לטקסט להתקצר במקום לדחוף */
.topbar-side { display: flex; align-items: center; gap: var(--space-smd); flex: 1; min-width: 0; }
.topbar-end  { justify-content: flex-end; }

/* ── בורר הקשר (chip) ────────────────────────────── */
.topbar-chip {
  display: inline-flex; align-items: center; gap: 6px;
  font-family: var(--font-ui); font-size: var(--text-meta); font-weight: 600;
  background: var(--color-secondary-container);
  color: var(--color-on-secondary-container);
  border: none; border-radius: var(--radius);
  padding: var(--space-xs) var(--space-smd); cursor: pointer; white-space: nowrap;
  overflow: hidden; text-overflow: ellipsis;
}

/* ── ניווט פנימי (pills) ─────────────────────────── */
.topbar-nav { display: flex; gap: 4px; flex: 0 0 auto; }
.nav-btn {
  font-family: var(--font-ui); font-size: var(--text-body-sm); font-weight: 600;
  background: transparent; color: var(--color-on-surface-variant);
  border: none; border-radius: var(--radius);
  padding: var(--space-sm) var(--space-md); cursor: pointer; white-space: nowrap;
  transition: background 0.15s, color 0.15s;
}
.nav-btn.active {
  background: var(--color-secondary-container);
  color: var(--color-on-secondary-container);
}

/* ── כפתור פעולה ─────────────────────────────────── */
.topbar-btn {
  display: inline-flex; align-items: center; gap: 6px;
  font-family: var(--font-ui); font-size: var(--text-body-sm);
  background: transparent; border: none; border-radius: var(--radius);
  color: var(--color-on-surface-variant);
  min-height: var(--tap-target); padding: 0 var(--space-smd); cursor: pointer;
}
.topbar-btn:hover { color: var(--color-on-surface); }
.topbar-btn svg { width: 20px; height: 20px; }

/* ── התוכן — הוא שגולל ───────────────────────────── */
.app-content {
  flex: 1; min-width: 0; overflow-y: auto; padding: var(--space-md);
  container-type: inline-size;
}

/* ── מקום צר: בלי הניווט המרכזי. הגובה לא משתנה כאן: הוא מ-density ── */
@container (max-width: 600px) {
  .topbar-nav { display: none; }   /* העבר את הניווט לתפריט/תחתית */
}
```

### ד. המלכודים

| מלכוד | מה קורה | הפתרון |
|-------|---------|--------|
| `body { min-height: 100vh }` | העמוד כולו גולל, הכותרת נעלמת בגלילה ונחתכת בחלון נמוך | `height: 100%` + `overflow: hidden`, והגלילה ב-`.app-content` |
| כותרת הפס ב-`em` | `typography.fontSize` הוא גודל גופן **הספר** (עד 36px) — הפס מתפוצץ ולא מתיישר עם הסרגל של אוצריא לידו | `font-size: 18px` — px קשיח **בפס בלבד**; תוכן התוסף נשאר ביחידות יחסיות או ב-`--text-*` |
| `@media (max-width: 600px) { .topbar { height: 44px } }` | בחלון צר במחשב (420-600) אוצריא נשארת בצפיפות רגילה, והפס שלכם נמוך משלה | `height: var(--top-bar-height)`; ב-`@container` משנים רק פריסה |
| בלי `flex-shrink: 0` על הפס | תוכן גבוה דוחס את הפס והכותרת נחתכת | `flex-shrink: 0` |
| בלי `min-width: 0` על הקבוצות | טקסט ארוך דוחף את הפעולות מחוץ לחלון | `min-width: 0` + `text-overflow: ellipsis` |
| רקע קשיח לפס (`#f5f0e8`) | הפס לא מתחלף במצב כהה או בהחלפת ערכת צבעים | `var(--surface-top-bar)` + `theme.changed` |

### למה אלה הערכים?

| פריט | ערך | מקור באוצריא |
|------|-----|--------------|
| רקע הפס | `surfaces.topBar` (`surfaceContainerHigh`) | `AppSurfaces.topBarBackground` |
| גובה הפס | `density.topBarHeight`: 56, או 44 בצפיפות מצומצמת | `AppTopBar.barHeight` (`AppDensity.topBarHeight`) |
| כותרת | 18px, `w600`, `onSurface` | `AppTopBar.titleStyle` (`titleLarge`) |
| כותרת משנה / מחבר | 12px, `w400`, `onSurfaceVariant` | `AppTopBar.subtitleStyle` |
| pill ניווט פעיל | `secondaryContainer` / `onSecondaryContainer` | סרגל הניווט הצדי |

---

## 5. הצגת מפרשים לפסוק הנוכחי

שלוש קריאות: איפה המשתמש עומד → אילו קישורים יוצאים משם → מה כתוב בצד השני.

**הרשאות:** `reader.open`, `library.links.read`, `library.content.read`.

```javascript
async function commentariesForCurrentLine() {
  // 1. המיקום הנוכחי בקורא. currentIndex הוא מספר שורה 0-based.
  const { data: loc } = await Otzaria.call('reader.getCurrentRef');
  if (!loc || loc.currentBookId == null) return [];

  // 2. הקישורים על השורה הזו. החלון מוגבל ל-200 שורות; כאן די בשורה אחת.
  const { data: links } = await Otzaria.call('library.getLinks', {
    bookId: loc.currentBookId,
    startLine: loc.currentIndex,
    endLine: loc.currentIndex,
  });

  const commentaries = links.links.filter((l) => l.isCommentary);
  if (commentaries.length === 0) return [];

  // 3. התוכן — עד 25 פריטים בקריאה. מעבירים את שדות היעד כמות שהם.
  const batch = commentaries.slice(0, 25);
  const { data: contents } = await Otzaria.call('library.getLinkContent', {
    links: batch.map((l) => ({
      targetTitle: l.targetTitle,
      targetLine: l.targetLine,
      targetLineEnd: l.targetLineEnd,
      targetCategoryId: l.targetCategoryId,
      targetIsUserBook: l.targetIsUserBook,
    })),
  });

  // items חוזר באותו סדר של הקלט.
  return batch.map((link, i) => ({
    title: link.targetTitle,
    ref: link.targetHeRef,
    html: contents.items[i].content ?? null,
  }));
}
```

### המלכודים

| מלכוד | מה קורה | הפתרון |
|-------|---------|--------|
| השוואת שם ספר מול ליטרל `'רש"י על בראשית'` | שמות הספרים במסד בגרשיים עבריים (`״` U+05F4) — ההשוואה נכשלת בשקט | להשתמש במחרוזת שהתקבלה מה-API, לא בליטרל שהוקלד |
| בקשת חלון גדול "ליתר ביטחון" | מעל 200 שורות ב-`getLinks` מוחזר `error.invalid_params` (ב-`getRawLinks` — מעל 1000) | לבקש בדיוק את השורות שמוצגות |
| קריאת `getLinks` לכל הספר כדי לדעת מי המפרשים | תשובה כבדה שנחתכת ב-2,000 רשומות | `library.getLinkTargetsSummary` — כל ספרי היעד בקריאה אחת |
| ייצוא בכמויות דרך `getLinks` בחלונות של 200 שורות | עשרות קריאות RPC, והמרה חוזרת לפורמט הקובץ | `library.getRawLinks` — חלון של 1000 שורות, ישירות במפתחות של `links.json` |
| שמירת פלט `getRawLinks` כגיבוי | הפלט כולל קישורים הפוכים (`SOURCE`) שאוצריא מייצרת; ייבוא חוזר משכפל את הספרייה בהיפוך | הפלט מיועד לקריאה בלבד, לא לייבוא חזרה |
| שליחת יותר מ-25 פריטים ל-`getLinkContent` | `error.invalid_params` | לחלק לאצוות של 25 |
| `targetCategoryId` שנשמט | ספר אישי ששמו זהה לרשמי עלול להחזיר את התוכן של הספר האחר | להעביר את כל שדות היעד מ-`getLinks` כמות שהם |
| הצגת `targetHeRef` כפי שהוא | `ref` הוא מפתח ונשאר כפי שנשמר — גם אם יש בו שם קודש | לסנן לפני הצגה, ראו [6. שמות הקודש](#6-שמות-הקודש-בטקסט-שהתוסף-מציג) |

---

## 6. שמות הקודש בטקסט שהתוסף מציג

**מגרסה:** 0.9.98. ההסבר המלא: [שמות הקודש בטקסט שמגיע לתוסף](API_REFERENCE.md#שמות-הקודש-בטקסט-שמגיע-לתוסף).

המשתמש בוחר איך ייכתבו שמות הקודש (למשל `יקוק` או `ה'`), ואוצריא מחילה את
הבחירה על כל טקסט מספר שהיא מוסרת לתוסף. **ברוב התוספים אין מה לעשות:** מציגים
את מה שהתקבל, והבחירה של המשתמש נשמרת.

```javascript
// הנפוץ: הטקסט כבר מסונן לפי בחירת המשתמש לספר הזה.
const { data: text } = await Otzaria.call('library.getBookContent', {
  bookUid, limit: 2000
});
render(text);
```

טקסט גולמי מבקשים רק כשבאמת צריך את הנוסח השמור — למשל השוואה למקור, שאינה
מוצגת כמו שהיא:

```javascript
const { data: source } = await Otzaria.call('library.getBookContent', {
  bookUid, limit: 2000, rawDivineNames: true   // ⚠️ לא להצגה
});
const changed = source !== myStoredSource;      // עיבוד פנימי בלבד
```

ואם טקסט גולמי (או `ref`, שנשאר תמיד כפי שנשמר) בכל זאת מגיע לעיני המשתמש —
מסננים אותו בעצמכם לפי ההגדרה:

```javascript
// י, ה, ו, ה — עם ניקוד וטעמים ביניהן (אותיות שימוש לפניהן נשמרות).
// קירוב פשוט: מחליף את השם בלי הניקוד שלו.
const HOLY_NAME = /י[֑-ׇ]*ה[֑-ׇ]*ו[֑-ׇ]*ה[֑-ׇ]*(?![א-ת])/g;

async function forDisplay(rawText, bookUid) {
  // עם הספר: גם הגדרות הספר ושכבת התנ"ך. בלי ספר — ההגדרה הכללית בלבד.
  const { data: names } = await Otzaria.call('app.getDivineNamesDisplay', { bookUid });
  if (names.holyName === 'asIs') return rawText;
  return rawText.replace(HOLY_NAME, names.holyNameSample);
}
```

### המלכודים

| מלכוד | מה קורה | הפתרון |
|-------|---------|--------|
| `rawDivineNames: true` "כדי לקבל את הטקסט האמיתי" ואז הצגתו | המשתמש רואה את השם באופן שביקש להימנע ממנו | לבקש גולמי רק לעיבוד פנימי; להציג את הטקסט המסונן |
| סינון עצמי של שאר השמות (אלהים, שדי…) | אי אפשר לזהות אותם נאמנה בלי הסימון שבמסד — `אל` שבתוך מילה אינו שם | לבקש את הטקסט המסונן מה-API |
| שמירת ההגדרה או הטקסט המסונן במטמון | המשתמש משנה את ההגדרה, והתוסף ממשיך להציג את הישן | לקרוא שוב לפני שימוש; שינוי בהגדרה הכללית מגיע ב-`settings.changed` עם `key-text-display-policy` |
| חיפוש מחרוזת שהמשתמש הקליד (`אלהים`) בטקסט מסונן (`אלקים`) | אין התאמה | לחפש בטקסט הגולמי או בשכבת `source`, ולהציג מהטקסט המסונן |
| ניווט לפי טקסט כותרת מתוכן העניינים | כותרת מסוננת עשויה שלא להתאים ל-`ref` | לנווט לפי `index` |
| `app.getDivineNamesDisplay` בלי ספר לספר תנ"ך | מוחזרת ההגדרה הכללית, בלי שכבת התנ"ך | להעביר את זהות הספר |
| הצגת טקסט שחולץ מקובץ של `library.openBookFile` (PDF, DOCX, EPUB) | הקובץ נמסר כפי שהוא, בלי הגדרת השמות | לסנן לפני הצגה, כמו `forDisplay` למעלה |

---

## 7. רכיב שמוצג רק היכן שהוא שימושי

השיקולים היכן להציג רכיב נמצאים ב־[README § היקף התצוגה של רכיבים](README.md#היקף-התצוגה-של-רכיבים).
כאן קטעים מוכנים לשימוש במסננים מגרסה `0.9.99`.

### א. להעתיק נתיבי קטגוריות ומזהי ספרים מהספרייה

כתיב שגוי מסתיר את הרכיב בלי הודעה, ולכן עדיף להעתיק את הערכים. בקונסולת מצב
הפיתוח, עם ההרשאה `library.books.read`:

```javascript
const { data } = await Otzaria.call('library.getTree', { path: '/הלכה' });
console.table(data.categories.map(({ title, path }) => ({ title, path })));
console.table(data.books.map(({ title, bookUid }) => ({ title, bookUid })));
```

`path` מתאים ל־`bookCategories` כמו שהוא, ו־`bookUid` מתאים ל־`bookUids`.

### ב. כפתור בספרים מסוימים בלבד

```json
{
  "id": "daf-summary",
  "title": "סיכום הדף",
  "icon": "document_24_regular",
  "bookUids": ["id:183", "id:184"],
  "openPlugin": true
}
```

### ג. חיפוש בתוך ספר, רק בספרי שו"ת

```json
{
  "id": "expand-abbreviations",
  "title": "פתח ראשי תיבות",
  "icon": "text_expand_24_regular",
  "fields": ["inBook"],
  "visibleWhen": "nonEmptyText",
  "bookCategories": ["/שו\"ת"]
}
```

### ד. המשתמש בוחר באילו ספרים

כשהתוסף מאפשר לבחור ספרים, גם אישיים, רושמים את הפקד בזמן ריצה ומעדכנים רק את
המסנן. רשימה ריקה פירושה "בכל ספר", ולכן כשלא נבחר דבר מסירים את הפקד:

```javascript
async function applyChosenBooks(bookUids) {
  if (bookUids.length === 0) {
    await Otzaria.call('reader.removeToolbarItem', { id: 'my-notes' });
    return;
  }
  await Otzaria.call('reader.addToolbarItem', {
    id: 'my-notes',
    title: 'הסיכומים שלי',
    icon: 'notebook_24_regular',
    bookUids,            // עד 200, גם 'uid:…' של ספרים אישיים
    openPlugin: true
  });
}
```

### המלכודים

| הטעות | מה קורה |
|---|---|
| `fields` חסר ב־`searchFieldActions` | הכפתור מופיע בכל ארבעת שדות החיפוש |
| `bookCategories` יחד עם `fields: ["findRef"]` | נדחה: לשדה איתור מקור אין ספר או קטגוריה |
| שם תיקייה בלי הנתיב המלא (`"/שולחן ערוך"` במקום `"/הלכה/שולחן ערוך"`) | הרכיב לא יוצג |
| `uid:…` במניפסט | המזהה שייך לספר אישי במחשב אחד; האריזה מזהירה |
| שורה ב־`searchDialogItems` עם `bookCategories` | אינה מוצגת כשמחפשים בכל הספרייה |

---

## תיקונים מקומיים: שמירה, אישור והתאוששות

**מגרסה:** `0.9.98.1`. **הרשאות:** `reader.open`, `reader.local_edit`,
`plugin.storage.read`, `plugin.storage.write`.

`beginCorrectionSession` מפעילה עורך מובנה בפסקאות פשוטות בקורא הרשמי.
אוצריא שומרת כל שינוי בטיוטה עמידה (`draft`) עד שהתוסף מאשר את הגרסה שקיבל
ב־`acknowledgeCorrectionDraft`. סיום סשן, סגירת לשונית או קריסה אינם מוחקים אותה,
ו־`beginCorrectionSession` הבא על אותו ספר משחזר אותה ומחזיר `recovery`.
התוסף שומר אצלו את ה־snapshot, ורק אחרי שהשמירה הצליחה מאשר את `draft.version`.
יש לסדר את כל הפעולות (כולל פתיחה, סיום ו־`recoverOrphans`) בתור יחיד בתוסף.

**אחריות התוסף אחרי `acknowledge`.** האישור מוחק את העותק של אוצריא: מרגע זה
האחסון של התוסף הוא העותק **היחיד** של השינויים וההתנגשויות שאושרו. snapshot מאוחר
יותר אינו הוראת מחיקה — למשל `conflicts: []` מיד אחרי האישור, או סשן חדש וריק
(`recovery: null`, `changes: []`) על אותו ספר. לכן אין להחליף רשומה שמורה ב־snapshot
חדש; ממזגים לתוכה, ומוחקים נתון רק כשנשלח, כשהמשתמש פתר את ההתנגשות או כשביקש
במפורש למחוק.

במתכון כל ספר הוא רשומה אחת, `{ bookUid, bookId, nextSeq, sessions, conflicts }`:

- `sessions[sessionId]` — `{ seq, changes, covered }` של סשן אחד. `changes` מוחלפת רק
  ב־snapshot של **אותו** סשן, ו־`covered` צוברת כל פסקה שהופיעה בו (כולל תיקונים
  ששוחזרו). טיוטה יתומה נשמרת במפתח `draft:<draftId>:<version>`.
- `conflicts[key]` — התנגשויות מצטברות לפי המפתח המובנה
  `JSON.stringify([sectionIndex, originalSourceText, proposedText])`, ונמחקות רק
  בפעולה מפורשת (`dismissConflict`). שרשור עם מפריד אינו חד־משמעי: `"a|b"`+`"c"`
  ו־`"a"`+`"b|c"` היו מקבלים אותו מפתח.
- התיקונים הממתינים: לכל `sectionIndex` קובע הסשן המאוחר ביותר (`seq`) שה־`covered`
  שלו כולל אותה. אם הפסקה חסרה ב־`changes` שלו, היא בוטלה (reset). סשן חדש שלא
  הכיר את הפסקה אינו משפיע עליה.

```javascript
async function rpc(method, payload) {
  const response = await Otzaria.call(method, payload);
  if (!response.success) {
    const error = new Error(response.error?.message ?? method);
    error.code = response.error?.code;
    throw error;
  }
  return response.data;
}

const recordKey = (bookUid) => `correction.${bookUid}`;
const conflictKey = (c) =>
  JSON.stringify([c.sectionIndex, c.originalSourceText, c.proposedText]);

async function loadRecord(bookUid, bookId) {
  return (await rpc('storage.get', { key: recordKey(bookUid) })) ??
    { bookUid, bookId, nextSeq: 0, sessions: {}, conflicts: {} };
}

// ממזג ואינו מחליף: רק הרשימה של entryKey מתעדכנת, והתנגשויות רק מתווספות.
async function store(source, entryKey, changes, conflicts) {
  const record = await loadRecord(source.bookUid, source.bookId);
  const previous = record.sessions[entryKey];
  const seq = previous?.seq ?? record.nextSeq++;
  const covered = new Set(previous?.covered ?? []);
  for (const change of changes) covered.add(change.sectionIndex);
  record.sessions[entryKey] = { seq, changes, covered: [...covered] };
  for (const conflict of conflicts) {
    record.conflicts[conflictKey(conflict)] = conflict;
  }
  await rpc('storage.set', { key: recordKey(source.bookUid), value: record });
  return record;
}

async function acknowledge(draftId, version) {
  try {
    await rpc('reader.acknowledgeCorrectionDraft', { draftId, version });
  } catch (error) {
    // revision_conflict: יש גרסה חדשה יותר, היא תאושר בסבב הבא.
    // not_found: הטיוטה התרוקנה ונמחקה, אין מה לאשר.
    if (error.code !== 'error.revision_conflict' &&
        error.code !== 'error.not_found') throw error;
  }
}

// שומר אצל התוסף ורק אז מאשר; אישור פירושו "שמרתי", לא "נשלח לאתר".
async function keep(snapshot) {
  const { draftId, version, persisted, conflicts } = snapshot.draft;
  await store(snapshot, snapshot.sessionId, snapshot.changes, conflicts);
  if (persisted && version != null) await acknowledge(draftId, version);
  return snapshot;
}

// בכל פסקה קובע הסשן המאוחר שהכיר אותה; היעדרה אצלו הוא ביטול, לא "אין מידע".
function pendingCorrections(record) {
  const bySection = new Map();
  const entries = Object.values(record.sessions).sort((a, b) => a.seq - b.seq);
  for (const { changes, covered } of entries) {
    const byIndex = new Map(changes.map((c) => [c.sectionIndex, c]));
    for (const index of covered) bySection.set(index, byIndex.get(index) ?? null);
  }
  return [...bySection.values()]
    .filter(Boolean)
    .sort((a, b) => a.sectionIndex - b.sectionIndex);
}

// החלטת משתמש מפורשת (או אחרי restoreCorrectionDraft מוצלח) — הדרך היחידה למחוק.
async function dismissConflict(bookUid, key) {
  const record = await loadRecord(bookUid);
  delete record.conflicts[key];
  await rpc('storage.set', { key: recordKey(bookUid), value: record });
}

async function beginCorrections() {
  const state = await rpc('reader.getCurrentState');
  const session = await rpc('reader.beginCorrectionSession', {
    tabId: state.currentTabId,
  });
  if (session.recovery) {
    // restoredSectionIndices כבר מוצגים בספר; conflicts דורשים החלטת משתמש.
    showRecovered(session.recovery);
  }
  return keep(session);
}

async function finishCorrections(session) {
  const latest = await rpc('reader.getCorrectionSession', {
    sessionId: session.sessionId,
  });
  return keep(await rpc('reader.endCorrectionSession', {
    sessionId: latest.sessionId,
    expectedRevision: latest.revision,
  }));
}

let queue = Promise.resolve();
function enqueue(task) {
  queue = queue.then(task).catch((error) => {
    if (error.code !== 'error.not_found') console.error(error);
  });
}

Otzaria.on('reader.correctionSessionChanged', ({ sessionId, sectionIndices }) => {
  // אירוע אחד לכל 300ms לכל היותר; sectionIndices מאחד את כל הפסקאות שהשתנו.
  enqueue(async () => keep(await rpc('reader.getCorrectionSession', { sessionId })));
});
Otzaria.on('reader.correctionSessionEnded', ({ snapshot }) => {
  enqueue(() => keep(snapshot));
});

// באתחול: טיוטות שאירוע הסיום שלהן לא הגיע (תוסף סגור, קריסה).
async function recoverOrphans() {
  const { drafts } = await rpc('reader.listCorrectionDrafts', {});
  for (const meta of drafts) {
    if (meta.active) continue; // סשן חי מטפל בה בעצמו
    const draft = await rpc('reader.getCorrectionDraft', { draftId: meta.draftId });
    await store(draft, `draft:${draft.draftId}:${draft.version}`,
      draft.changes, draft.conflicts);
    await acknowledge(draft.draftId, draft.version);
  }
}
```

אין לאשר גרסה לפני שהשמירה אצל התוסף הצליחה: אחרי האישור התוכן נמחק מצד אוצריא.
`draft.version` מופיע רק כשה־snapshot הוא בדיוק התוכן העמיד של הגרסה; אחרת הוא
`null` ואין מה לאשר: כש־`persisted` false (מחכים לאירוע הבא או ל־`getCorrectionSession`
נוסף), וכש־`displaced` true — הסשן איבד את הבעלות, והעריכות שלו נשמרו בטיוטה המשותפת
של הבעלים החדש, שה־snapshot שלו כולל אותן ומאשר אותן. אישור חוזר מחזיר `duplicate: true`.
אישור בזמן סשן פעיל אינו עוצר את העריכה; עריכה נוספת יוצרת גרסה חדשה לאישור.
`correctionSessionEnded` עם `persisted` false פירושו שהשמירה לא הסתיימה בתוך 3 שניות;
אוצריא ממשיכה לנסות, והטיוטה תימצא ב־`recoverOrphans` בהפעלה הבאה.
טיוטה יתומה אינה נושאת `sessionId`, ולכן היא נשמרת כרשומת סשן נוספת: פסקה שאופסה
אחרי הסנכרון האחרון של התוסף עלולה לחזור כתיקון ממתין, אבל שום תיקון אינו אובד.
אחרי שליחה מוצלחת מסירים את הפסקאות שנשלחו מכל `sessions` (או את הרשומה כולה
ב־`storage.remove`).

התנגשויות (`draft.conflicts`) הן תיקונים ששוחזרו אך אינם מוצגים בספר, לפי `reason`:

- `source_changed` — המקור השתנה.
- `not_found` — הפסקה אינה קיימת.
- `invalid` — הנתונים אינם תקינים או שההצעה אינה נתמכת.
- `displaced` — עריכות שלא נשמרו בסשן שאיבד את הבעלות לחלון אחר, ונשמרו כהתנגשות
  בטיוטה של הבעלים החדש.

אוצריא שומרת אותן רק עד האישור; אחריו הן קיימות רק ב־`record.conflicts`. אפשר להציג
אותן למשתמש, להחזיר תיקון רצוי בעזרת `restoreCorrectionDraft` מול המקור העדכני,
ואז לקרוא ל־`dismissConflict`.
`beginCorrectionSession` שנכשל בשחזור ב־`error.storage_failed` (קריאת מקור נכשלה זמנית)
או ב־`error.revision_conflict` (הטיוטה אושרה בזמן השחזור) אינו משנה את הטיוטה, ואפשר
לנסות לפתוח שוב.

לאחר `error.revision_conflict` מ־`restoreCorrectionDraft` יש לקרוא את הסשן מחדש,
להשוות ולהציג התנגשות למשתמש; אין לנסות שוב עם revision חדש באופן עיוור.
`error.source_changed` מחייב קריאת מקור מחדש. `error.correction_busy` פירושו שהספר
כבר בעריכה של התוסף בלשונית או בחלון אחר (או שתהליך שקרס עדיין מחזיק בו, עד כ־20
שניות; יציאה רגילה משחררת אותו מיד). במהלך כל הסשן `getSelection` אינה זמינה. rendered/both, מפות מקור וחיפוש
rendered אינם זמינים לספר עם סשן פעיל. `getSectionTextMap` עם `layer: 'source'`
וללא מפת מקור נשארת קריאת מקור רשמי.

### שליחת התיקון כ־`text_correction` בלבד

`feedback.submitBookCorrection` בונה `text_correction` רק כששינוי בפסקה אחת ממופה
במדויק למקור; אחרת הוא נשלח כ־`free_text`. לפי סקירת המתחזק של צד השרת (לא
מאומת באוצריא), `free_text` מגיע לדוא"ל בלבד ולא לתור התיקונים של האתר. כדי לדחות
את הנפילה הזו מעבירים `requireTextCorrection: true`:

```javascript
try {
  // כאן reportKind תמיד 'text_correction'; status מבחין בין sent ל־queued.
  return await rpc('feedback.submitBookCorrection', {
    ...correction,
    requireTextCorrection: true,
  });
} catch (error) {
  if (error.code === 'error.text_correction_unavailable') {
    // לא נשלח ולא נשמר בתור: להציע לצמצם את הטווח או לשלוח כדיווח חופשי.
  }
  throw error;
}
```

`status` מתאר את המשלוח (`sent` עכשיו או `queued` לשליחה מאוחרת), `reportKind`
את סוג הדיווח שנבנה, ו־`correctionSupported` את תשובת השרת — רק עבור `sent`; ב־`queued`
הוא null. אין לשלב `requireTextCorrection` עם `forceFreeText: true`.

> זקוקים ל-API נוסף או לדפוס עיצוב נוסף? כתבו לנו ב-[GitHub Issues](https://github.com/Otzaria/otzaria/issues) עם התג `plugin-sdk`.
