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

## אימות Attestations

האימות הקריפטוגרפי נעשה ב-**GitHub CLI בלבד** (`gh attestation verify`), בלי מאמת שני: חתימת ה-DSSE בתעודת Fulcio, שרשרת התעודות לשורש האמון של Sigstore,
הוכחת השקיפות, ומדיניות הזהות שהשער מעביר ל-`gh` (`--repo`, `--signer-workflow`, `--source-digest`, `--source-ref`, `--predicate-type`).
`gh` מחזיר רק Attestations שעברו; הנכסים (עשרות GB) לא יורדים שוב: האימות עובד על קובץ הרשומה הקטן שה-job העלה.

**מה השער מוסיף על פלט `gh`** (`gate.attestation_identity_problem`, בדיקת זהות הריצה ולא אימות קריפטוגרפי שני): issuer, כתובת **ומזהה מספרי** של המאגר, ה-workflow (`build-and-announce.yml`)
בענף המורשה, ה-ref, ה-commit (`GITHUB_SHA`), הריצה (כל ניסיון 1..N של אותה ריצה), runner מתארח של GitHub, ואז שוב מאגר/workflow/ref/commit/ריצה מתוך ה-statement החתום.

**כיסוי:** כל רשומה של כל job (יחד עם הרשומה עצמה וקובץ ראיות החתימה שלה) חייבת להופיע ב-Attestation **אחד** של אותה ריצה; ואז כל קובץ בטיוטה כפי ש-GitHub חישב את גיבובו
(כולל `SHA256SUMS`, החתימה שלו והמניפסטים) חייב להיות נושא של Attestation מאומת. קובץ שהוחלף אחרי ההעלאה, קובץ שאין לו רשומה, שני נכסים עם אותו sha256 ושמות שונים,
ורשומות שונות עם אותו שם קובץ — כולם נבדקים לפי הזוג (שם, sha256).

**ללא אינטרנט / ביקורת עצמאית:** `cli.py export-attestations` שומר את ה-bundles (`gh attestation download`); `cli.py gate --bundle-dir DIR --trusted-root ROOT.jsonl` מאמת אותם שוב מקבצים מקומיים בלבד (`gh --bundle --custom-trusted-root`).

**הוכחה:** `test_attestation_gh.py` מאמת **Attestation אמיתי** של GitHub (מריצת `signing_e2e_validation.yml`, מצורף כ-fixture בצירוף שורש האמון) ב-`gh` אמיתי, במצב אופליין,
ומוכיח דחייה של: payload ששונה, חתימה פגומה, תעודה פגומה, הוכחת שקיפות חסרה או משובשת, ושל Attestation **תקין** שבא ממאגר, workflow, ref, commit, predicate או קובץ אחרים.
`test_release_gate.py` מוכיח את כללי כיסוי הנכסים והזהות על פלט `gh` במבנה האמיתי (`fixtures/attestation/gh-verify-output.json`).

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
| שחרור רשמי: הרצה ידנית מהריפו הרשמי, מ-`dev`, עם `create_release` וכל ארבע הפלטפורמות, בלי `signing_validation`, **ואחרי** שהבעלים הדליק את `SIGNING_USE_PRODUCTION_ENVIRONMENT` | `production-signing` | סודות production |
| `signing_validation` | אין | מפתחות test שנוצרו בריצה |
| כל ריצה אחרת (בנייה לבדיקה, הרצה ידנית רגילה, פורק, PR) | אין | אין חתימה ב-production: הרצה ידנית רגילה אינה מספיקה |

סביבת `production-signing` משמשת את בדיקת ההרשאה המקדימה ואת עבודות החתימה. בהרצת ייצור נבדקים המאגר,
ענף `dev`, ומזהי החשבון שהפעיל את ההרצה או ביקש לחזור עליה. `bump_version` משתמש בסביבה נפרדת
למפתח דחיפת קומיט הגרסה. `prepare_release` מקבל את החלטת החתימה כפלט של `signing_preflight`.
המדיניות בייצור היא `enforce`. אימות שנכשל משאיר את השחרור בטיוטה.

הגבלת סביבת החתימה לענף `dev`, הגדרת המתג והגנת התגים מתבצעות באמצעות `python tool/signing/scripts/configure_repository.py plan|apply|verify` (אידמפוטנטי; `plan` אינו משנה דבר; המתג נדלק רק אחרי שהסודות בסביבה).

תהליך רענון הספרייה קורא את הרשומה של השחרור האחרון ומאמת את שלושת מסמכי המטא־דאטה
מול טביעת הייצור, תג השחרור, קומיט הבנייה וגיבובי הנכסים. הרענון חותם מחדש מ־`dev`.
אירוע פרסום שמקורו בתג יכול לזהות צורך ברענון. ההרצה המתוזמנת הבאה מ־`dev` משלימה אותו.
התמיכה במהדורות היסטוריות ללא חתימה מוגבלת לפרסומים הקיימים עד `0.9.98.3+809`, לפי מזהה ותאריך פרסום.

## שער האימות לפני פרסום (Release Gate)

`tool/signing/release/cli.py gate` רץ ב-`create_release` ממש לפני `Publish the release`. במצב `enforce` כל שורה
בטבלה חוסמת פרסום; ב-`report` מודפסת כאזהרה (חוץ מהכללים `hard`).

| בדיקה | במקרה כשל |
|---|---|
| קובץ נדרש חסר (`SHA256SUMS`, `.asc`, מפתח, מניפסט נכסים וחתימתו, **`otzaria-release-manifest.json` וחתימתו**, `VERIFY.md`); job בנייה שלא דיווח (הרשימה הרשמית ב-`assets.required_records`) | חסימה |
| חתימה חסרה / פגומה / במפתח שאינו מורשה (טביעה מ-`keyring.json`), או בתת-מפתח שה-keyring ביטל | חסימה |
| SHA-256 לא תואם (רשומה / `SHA256SUMS` / `digest` של GitHub); נכס בטיוטה שאינו בשום רשומה | חסימה |
| מניפסט נכסים: תג / commit / ריצה / workflowRef / `keyringVersion` שגויים; `SHA256SUMS` ומניפסט לא תואמים | חסימה |
| commit הבנייה אינו `GITHUB_SHA` + העלאת הגרסה בלבד (שחזור העלאה והשוואת עצים) | חסימה |
| Attestation חסר, שאינו עובר `gh attestation verify`, או ממאגר, מזהה מאגר, workflow, ענף, commit או ריצה אחרים — **לכל קובץ בטיוטה** | חסימה |
| נכס שדורש חתימה טבעית (`.exe`, `.rpm`, `.apk`, `.dmg`) בלי ראיה מה-job שבנה אותו (או שהראיה לא נחתמה ב-Attestation), או שהקובץ שאומת אינו הקובץ שהועלה, או שהחותם אינו מורשה / רשימת החותמים המורשים ריקה / שתי ראיות סותרות | חסימה |
| APK חתום במפתח שאינו המורשה (נבדק בבנייה על הקובץ שהועלה; שער השחרור דורש את הראיה שלו) | חסימה |
| מפתח production שפג תוקפו | חסימה |
| מפתח שעומד לפוג (90/60/30/7 ימים) | אזהרה |
| שחרור רשמי מענף שאינו dev; מפתח test בריפו הרשמי; ריצת בדיקה שמבקשת לפרסם | **חסימה בכל מצב** |
| נכס שהוחלף/נוסף/הוסר בין האימות לפרסום, או אחריו (`recheck`) | **חסימה בכל מצב** |
| המאגר אינו מגדיר Immutable releases | אזהרה בלבד, ובכוונה: ההפעלה חסומה עד הפרדת המטא-דאטה ([`library-sync-immutable.md`](library-sync-immutable.md)) |
| תוצר אופציונלי שלא נבנה / שנבנה וחתימתו נכשלה | לא מפורסם; לא חוסם את השחרור (מדיניות קיימת) |

בנוסף, `otzaria-release-manifest.json` (שמסייע ההורדה קורא) הוא **תוצר חובה** בשחרור חתום: אין `continue-on-error` על יצירתו, והשער דורש אותו ואת חתימתו.

בתחילת הריצה `policy-check` ב-`signing_preflight` בודק שהשחרור הרשמי יצא מ-`dev` ושקבוצות סודות החתימה מוגדרות.

כל Attestation כולל את רשומת `uploaded-assets.json`, את נכסיה ואת קובץ ראיות החתימה של ה-job. השער מאמת כל רשומה עם GitHub CLI,
מצליב את הריצה שבתעודה המאומתת ומשווה שם וגיבוב של כל נכס מול הנושאים באותה הוכחה. הנכסים הגדולים נבדקים מול גיבוב הטיוטה ש-GitHub מחשב.

**מצב מעבר: provenance בלי חתימה עצמאית.** Attestations (מקור הבנייה) ו"חתימת ההפצה" (חתימות טבעיות, מניפסטים חתומים ב-OpenPGP) הן שתי שכבות נפרדות,
והשער מדווח על כל אחת בנפרד. בשורת הסיכום: `coverage: provenance verified for N of M assets; release signing active | NOT active (transition: provenance only)`.

* Attestation לכל נכס נוצר ומאומת בכל שחרור רשמי, בכל ריצת `signing_validation`, ובפורק שלא כיבה אותו, גם כשאין מפתחות production
  (`sign_release=false`). המשתנה `vars.ATTESTATIONS=off` מתעלמים ממנו ב-`Otzaria/otzaria` ובריצת בדיקה.
* כשהחתימה אינה פעילה השער מוסיף ממצא `signing-disabled` (חוסם ב-`enforce`, אזהרה ב-`report`). Attestation אינו מחליף חתימת Authenticode או OpenPGP,
  ולכן הוא לעולם לא מנקה את הממצא הזה.
* הממצא `attestation-missing` נשמר רק עבור הפעלה שבה ה-provenance כובה במפורש (`--provenance false`), וגם הוא נפרד מהחתימה.
* רק הקבצים שקיימים אך ורק בשחרור חתום (מניפסטים חתומים, `VERIFY.md`) מקבלים Attestation בתנאי `SIGN_RELEASE`.

**נכס שלא הוחלף אחרי האימות:** מיד לפני `Publish the release` רץ `recheck` מול `verified-assets.json` שהשער כתב (שם → digest של GitHub); אחרי הפרסום הוא רץ שוב
על ההפצה עצמה. אם Immutable releases מופעל במאגר (`configure_repository.py apply --enable-immutable-releases`) לא ניתן לשנות נכס או תג אחרי הפרסום, וסנכרון הספרייה נעצר ([`library-sync-immutable.md`](library-sync-immutable.md)).
`verified-assets.json` מקבע גם את `id`, `tag_name` ו-`target_commitish` של ה-Release; שינוי באחד מהם (גם כשהנכסים זהים) חוסם בכל מצב (`release-identity`, חמור).

**רשומות הבנייה:** רשומה נדרשת שחסרה (`missing-record`), ריקה (`empty-record`) או חסרת התוצר של הפלטפורמה שלה (`missing-artifact`; הקבוצות ב-`assets.required_artifacts`) חוסמת
ב-`enforce`. **Windows ARM64** אינו ניתן לוויתור בגלל כשל: רק תוצאת `skipped` (הבנייה לא התבקשה) פוטרת ממנו; `failure` או `cancelled` חוסמים בכל מצב ובכל מסלול (`windows-arm64`, חמור).
**ריצת `signing_validation`** מריצה תמיד את השער ואת בדיקת המדיניות ב-`enforce`, גם כש-`policy.json` במצב `report`, ובודקת את זהות החותם של Windows ושל APK מול טביעות המפתחות החד-פעמיים של כל Job (macOS ו-RPM: אין להם עדיין פלט טביעה, ולכן זהותם אינה נבדקת בריצת ניסוי).

לא משתמשים ב-`continue-on-error` על חתימה או אימות שחיוניים לפרסום (נאכף בבדיקות; תוצר אופציונלי עם `id:` שתוצאתו
מגדירה אם יועלה — מוחרג).

## אכיפה בצד האפליקציה

ראו [`update-verification.md`](update-verification.md).
