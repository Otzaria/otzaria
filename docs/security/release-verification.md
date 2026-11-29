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

## אימות קריפטוגרפי של Attestations

שער האימות **אינו** מפענח את ה-payload וקורא JSON (זה לא מוכיח מי כתב אותו). כל Sigstore bundle עובר את
`tool/signing/release/attestation.py`, שמשתמש בספרייה המתוחזקת `sigstore` (נעוצה בגרסה ובגיבובים:
`tool/signing/requirements-attest.txt`) ובודק:

1. **חתימת ה-DSSE** בתעודת Fulcio הקצרת-חיים שבתוך ה-bundle;
2. **שרשרת התעודות** לשורש האמון של Sigstore (`TUF`, מופע ה-public-good ש-GitHub משתמש בו למאגרים ציבוריים) ותוקפה בזמן החתימה;
3. **הוכחת השקיפות** (רשומה ב-Rekor, חתימה על הזמן);
4. **זהות ה-OIDC** מתוך הרחבות התעודה: issuer, מאגר המקור (כתובת **ומזהה מספרי**), ה-workflow שחתם (`build-and-announce.yml` בענף המורשה),
   ה-ref, ה-commit (`GITHUB_SHA`), הריצה (כל ניסיון של אותה ריצה), ושהרצה על runner מתארח של GitHub;
5. רק אחרי כל אלה — ה-statement שבפנים: שם ו-sha256 של הקובץ, סוג predicate (SLSA provenance), ושוב מאגר/workflow/ref/commit/ריצה מתוך המטען החתום.

כל קובץ בטיוטה מכוסה — **כולל `SHA256SUMS` וחתימתו** (נמצא בריצה האמיתית הראשונה שהם לא נכללו ברשימת הנושאים, ותוקן עם בדיקת רגרסיה).
האופטימיזציה נשמרת: האימות עובד מ-sha256 שדיווח job הבנייה ושנבדק מול ה-`digest` ש-GitHub חישב; הנכסים (עשרות GB) לא יורדים שוב.
החיפוש ב-API קורא את כל העמודים, ותקציב ההמתנה לאינדקס Attestation משותף לכל הנכסים (נכס חסר לא עולה דקות לכל קובץ).

**הוכחה:** `test_attestation_crypto.py` מאמת **Attestation אמיתי** של GitHub (מריצת `signing_e2e_validation.yml`, מצורף כ-fixture בצירוף שורש האמון)
במצב אופליין, ומוכיח דחייה של: payload ששונה, חתימה פגומה, תעודה פגומה, הוכחת שקיפות חסרה או משובשת, ושל Attestation **תקין** שבא ממאגר, מזהה מאגר,
workflow, ref, commit או ריצה אחרים (מזהה/נבחר אחרת מזה שחתם בפועל).

## מקור הבנייה המדויק (`bump_version`)

כשמזינים `new_version`, `bump_version` דוחף commit של העלאת גרסה לפני הבנייה, ולכן `GITHUB_SHA` (שעליו חתומים ה-Attestations) שונה ממה שנבנה.
השער לא מסתפק ב"רק קובצי גרסה השתנו" (שם קובץ לא אומר מה שונה בתוכו: `lib/main.dart` ו-`pubspec.yaml` נגועים בכל העלאת גרסה).
במקום זה הוא **משחזר את ההעלאה**: commit הבנייה חייב להיות ילד ישיר של `GITHUB_SHA`; הסקריפט `tool/version/update_version.sh` של אותו commit רץ על העץ שלו עם
`version.json` שה-commit נושא, ו**עץ ה-git המתקבל חייב להיות זהה** לעץ של commit הבנייה. כל שינוי אחר, בכל קובץ — שינוי קוד, תלות ב-`pubspec.yaml`,
סקריפט התקנה, או הסקריפט עצמו — משנה את העץ והשחרור נחסם. `test_source_commit.py` מריץ את הסקריפט האמיתי ומוכיח כל אחד מהמקרים.

ריצת `signing_validation` אינה דוחפת commit כלל (`new_version` חייב להיות ריק), והבנייה היא בדיוק מה-commit שהופעל.

## מצב בדיקת חתימה: `signing_validation`

הרצה ידנית של `build-and-announce.yml` עם `signing_validation=true` (ו-`create_release` ו-`announce_release` כבויים) מריצה את **כל** הצינור — בנייה, חתימה, אריזה,
פיצול, העלאה לטיוטה, Attestations אמיתיים, שער האימות — ב**מפתחות test שנוצרים בתוך הריצה** ומתים איתה, ולא מפרסמת דבר:

* הטיוטה נוצרת עם תג ייחודי `signing-validation-<ריצה>-<ניסיון>` (טיוטה אינה יוצרת תג, ולכן אי אפשר שתתנגש בגרסה אמיתית), `prerelease`, ונמחקת בסוף;
* שלב הפרסום, שלושת ה-deploy לחנויות, ההכרזה בפורום ושליחת הבקשה ל-SeforimLibrary **אינם רצים** (תנאים מפורשים + `latest_release_policy.py` מסרב לפרסם גם אם נקרא);
* אין דחיפת commit (`new_version` חייב להיות ריק; כשל מוקדם), אין תג, אין שינוי של Latest;
* אין Environment ולכן אין גישה לסודות production; כל מפתח נלקח מ-`VALIDATION_*` (פעולת `.github/actions/validation-test-keys`);
* מצב החתימה (`SIGNING_ENVIRONMENT=test`) נגזר מהקלט בלבד; מפתח test נדחה ב-`production`, והמדיניות (`policy-check`, חסימת `hard`) אוסרת מפתח test בריפו הרשמי מחוץ לריצת בדיקה.

**ההוכחה היא התנהגותית:** `test_validation_mode.py` מעריך את התנאים האמיתיים של ה-workflow בכל צירוף של הקלטים ומוכיח שאף job של פרסום/חנות/הכרזה אינו מופעל
בריצת בדיקה, ושה-`environment` של production מחובר רק לשחרור רשמי (ויש בדיקת מוטציה שמראה שהבדיקה נכשלת כשמסירים את ההגנה). בנוסף, `signing_e2e_validation.yml`
מריץ את אותה שרשרת על GitHub אמיתי בטיוטה זמנית (דורש רק `workflow_dispatch`, בלי סודות) ומוכיח שנכס שהוחלף אחרי ה-Attestation, workflow אחר ו-commit אחר נחסמים,
ושבסוף הטיוטה עדיין טיוטה וללא תג.

## Environments וסודות

| ריצה | Environment | סודות |
|---|---|---|
| שחרור רשמי (`create_release`, כל ארבע הפלטפורמות, לא `signing_validation`) | `production-signing` | סודות production (רק מ-`dev`/`main`/תג, לפי מדיניות ה-Environment) |
| `signing_validation` | אין | מפתחות test שנוצרו בריצה |
| כל ריצה אחרת (בנייה לבדיקה, PR) | אין | אין חתימה |

`signing_preflight` רץ **לפני** `bump_version` (שדוחף commit), בודק את מדיניות הריצה ואת קיום הסודות (ב-Environment, כך שהסודות ב-Environment נראים לו), וכשל בו עוצר הכול.
כללי "מי ומאיפה" (`hard`) נאכפים **גם ב-`report`**: ב-`report` רק בדיקות השלמות (סודות חסרים, Attestation חסר...) מופחתות לאזהרה.
ה-job של הבנייה מקבל סוד רק בשלב שחותם (`env` של שלב, לא של job), והמפתחות נמחקים בסוף גם בכישלון.
התקנת ה-Environment, כללי הענפים, חוק התגים ו-Immutable releases: `python tool/signing/scripts/configure_repository.py plan|apply|verify` (אידמפוטנטי, עם `plan` שאינו משנה דבר ו-`verify`).

## שער האימות לפני פרסום (Release Gate)

`tool/signing/release/cli.py gate` רץ ב-`create_release` ממש לפני `Publish the release`. במצב `enforce` כל שורה
בטבלה חוסמת פרסום; ב-`report` מודפסת כאזהרה (חוץ מהכללים `hard`).

| בדיקה | במקרה כשל |
|---|---|
| קובץ נדרש חסר (`SHA256SUMS`, `.asc`, מפתח, מניפסט נכסים וחתימתו, **`otzaria-release-manifest.json` וחתימתו**, `VERIFY.md`); job בנייה שלא דיווח (הרשימה הרשמית ב-`assets.required_records`) | חסימה |
| חתימה חסרה / פגומה / במפתח שאינו מורשה (טביעה מ-`keyring.json`), או בתת-מפתח שה-keyring ביטל | חסימה |
| SHA-256 לא תואם (רשומה / `SHA256SUMS` / `digest` של GitHub); נכס בטיוטה שאינו בשום רשומה | חסימה |
<<<<<<< upstream/dev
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
=======
| מניפסט נכסים: תג / commit / ריצה / `keyringVersion` שגויים; `SHA256SUMS` ומניפסט לא תואמים | חסימה |
| commit הבנייה אינו `GITHUB_SHA` + העלאת הגרסה בלבד (שחזור העלאה והשוואת עצים) | חסימה |
| Attestation חסר / לא עובר אימות קריפטוגרפי / ממאגר, workflow, ענף, commit או ריצה אחרים — **לכל קובץ בטיוטה** | חסימה |
| נכס שדורש חתימה טבעית (`.exe`, `.rpm`, `.apk`, `.dmg`) בלי ראיה מה-job שבנה אותו, או שהקובץ שאומת אינו הקובץ שהועלה, או שהחותם אינו מורשה | חסימה |
| APK חתום במפתח שאינו המורשה (נבדק על הקובץ כפי שבטיוטה) | חסימה |
| מפתח production שפג תוקפו | חסימה |
| מפתח שעומד לפוג (90/60/30/7 ימים) | אזהרה |
| שחרור רשמי מענף שאינו dev/main/תג; מפתח test בריפו הרשמי; ריצת בדיקה שמבקשת לפרסם | **חסימה בכל מצב** |
| נכס שהוחלף/נוסף/הוסר בין האימות לפרסום, או אחריו (`recheck`) | **חסימה בכל מצב** |
| המאגר אינו מגדיר Immutable releases | אזהרה (פעולת בעל הארגון) |
| תוצר אופציונלי שלא נבנה / שנבנה וחתימתו נכשלה | לא מפורסם; לא חוסם את השחרור (מדיניות קיימת) |

בנוסף, `otzaria-release-manifest.json` (שמסייע ההורדה קורא) הוא **תוצר חובה** בשחרור חתום: אין `continue-on-error` על יצירתו, והשער דורש אותו ואת חתימתו.

**נכס שלא הוחלף אחרי האימות:** מיד לפני `Publish the release` רץ `recheck` מול `verified-assets.json` שהשער כתב (שם → digest של GitHub); אחרי הפרסום הוא רץ שוב
על ההפצה עצמה. אם ל-Immutable releases מופעל במאגר (`configure_repository.py apply`) לא ניתן לשנות נכס או תג אחרי הפרסום.
>>>>>>> f259ec1fc

לא משתמשים ב-`continue-on-error` על חתימה או אימות שחיוניים לפרסום (נאכף בבדיקות; תוצר אופציונלי עם `id:` שתוצאתו
מגדירה אם יועלה — מוחרג).

## אכיפה בצד האפליקציה

ראו [`update-verification.md`](update-verification.md).
