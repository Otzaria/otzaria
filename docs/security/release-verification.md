# אימות תוצרי הפצה

> **סטטוס:** `SHA256SUMS`, חתימותיהם, המניפסט החתום, `VERIFY.md` ו-Attestations נוצרים בשחרור רשמי
> **כשסודות החתימה מוגדרים**; עד טקס המפתחות (`OWNER-ACTIONS.md`) אין ב-Release חתימות של אוצריא.
> אין לטעון שהחתימה העצמאית מוכרת ל-Microsoft או ל-Apple.

## מה מאומת ובאיזה כלי

| שכבה | פקודה | מוכיח |
|---|---|---|
| OpenPGP | `gpg --verify SHA256SUMS.asc SHA256SUMS` | שהרשימה פורסמה על ידי בעל מפתח ההפצה |
| גיבוב | `sha256sum -c SHA256SUMS --ignore-missing` (Windows: `Get-FileHash`) | שהקובץ זהה לרשימה |
| Windows | `Get-AuthenticodeSignature .\otzaria.exe \| Format-List` | חתימה + טביעת אצבע צפויה |
| Linux RPM | `rpmkeys --checksig --verbose pkg.rpm` | חתימת החבילה |
| macOS | `codesign --verify --deep --strict --verbose=2 Otzaria.app` | שלמות ה-bundle |
| Android | `apksigner verify --print-certs otzaria-android.apk` | חותם: להשוות ל-SHA-256 הידוע |
| GitHub | `gh attestation verify FILE --repo Otzaria/otzaria` | מקור הבנייה |

חשוב: SHA-256 רגיל מוכיח התאמה לרשימה; רק רשימה **חתומה** מוכיחה מי פרסם אותה.
בדיקת Android חייבת להשוות לטביעה המורשית, לא להסתפק ב"חתום במפתח כלשהו".

## אימות ללא אינטרנט

מפתח ההפצה הציבורי (`otzaria-release-signing-key.asc`) מצורף לכל Release; עם `SHA256SUMS(.asc)` ו-`tool/signing/release/cli.py verify`
הבדיקה מלאה **בלי רשת**. את טביעת האצבע של המפתח יש להצליב מול כמה מקורות (האתר `otzaria.org/security`, ריפו GitHub, ההודעות ב-Release).
Attestations: בזמן שיש רשת מורידים `gh attestation download FILE --repo Otzaria/otzaria` ואז מאמתים אופליין עם `--bundle`.
(חבילת `otzaria-attestations.zip` מקובצת לא נוצרת: כל ה-bundles נשלפים לפי דרישה מ-GitHub.)

## שער האימות לפני פרסום (Release Gate)

`tool/signing/release/cli.py gate` רץ ב-`create_release` ממש לפני `Publish the release`. במצב `enforce` כל שורה
בטבלה חוסמת פרסום; ב-`report` מודפסת כאזהרה.

| בדיקה | במקרה כשל |
|---|---|
| קובץ נדרש חסר (`SHA256SUMS`, `.asc`, מפתח, מניפסט נכסים, `VERIFY.md`); job בנייה שלא דיווח | חסימה |
| חתימה חסרה / פגומה / במפתח שאינו מורשה (טביעה מ-`keyring.json`) | חסימה |
| SHA-256 לא תואם (רשומה / `SHA256SUMS` / `digest` של GitHub); נכס בטיוטה שאינו בשום רשומה | חסימה |
| מניפסט נכסים: תג / commit / ריצה שגויים; `SHA256SUMS` ומניפסט לא תואמים | חסימה |
| `sourceCommit` שונה מ-`triggerCommit` ביותר מקובצי הגרסה | חסימה |
| Attestation חסר, לא תקין קריפטוגרפית, בלי נכס ברשומה או ממאגר, workflow, ענף, commit או ריצה אחרים | חסימה |
| APK חתום במפתח שאינו המורשה (נבדק בבנייה, וגיבובו מוצלב מול הטיוטה בשער) | חסימה |
| מפתח production שהגיע לתאריך התפוגה | חסימה |
| מפתח שעומד לפוג (90/60/30/7 ימים) | אזהרה |
| תוצר אופציונלי שלא נוצר | עשוי להישמט; כשל בחתימה או ב-Attestation של תוצר שהועלה חוסם שחרור חתום |

בתחילת הריצה `policy-check` ב-`bump_version` בודק שהשחרור הרשמי יצא מ-`dev`/`main`/תג ושקבוצות סודות החתימה מוגדרות.

כל Attestation כולל את רשומת `uploaded-assets.json` ואת נכסיה. השער מאמת את הרשומה עם GitHub CLI,
מצליב את הריצה שבתעודה המאומתת ומשווה שם וגיבוב של כל נכס מול הנושאים באותה הוכחה. הנכסים הגדולים
נבדקים מול גיבוב הטיוטה ש-GitHub מחשב.

לא משתמשים ב-`continue-on-error` על חתימה או אימות שחיוניים לפרסום (נאכף בבדיקות; תוצר אופציונלי עם `id:` שתוצאתו
מגדירה אם יועלה — מוחרג).

## אכיפה בצד האפליקציה

ראו [`update-verification.md`](update-verification.md).
