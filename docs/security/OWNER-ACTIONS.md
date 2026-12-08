# פעולות שנותרו לבעל הארגון (OWNER-ACTIONS)

מסמך זה כולל **רק** מה שעדיין פתוח. הפקודות הן PowerShell, בסדר הביצוע, מוכנות להעתקה, ומורצות מתיקיית השורש של ריפו `Otzaria/otzaria` על `dev` העדכני.
פקודות `gh api` על הגדרות הארגון דורשות הרשאת admin: הן מיועדות לבעלים. אף פקודה כאן אינה מדפיסה ערכי סודות.

> מפתחות production נוצרים ונשמרים על מחשב אמין, על ידי הבעלים בלבד: לא בתוך CI ולא בסשן של כלי AI.

## מצב נוכחי (נכון ל-7.12.2026)

* תשתית החתימה מוזגה ל-`dev` (`#6247`, `#6248`, `#6253`, `#6255`, `#6256`). המשך התיקונים והשער המדויק: PR `#6841` (ענף `fix/signing-7-followup`).
* `tool/signing/keys/keyring.json` (`keyringVersion` 5) כולל מפתחות production: Android (הקיים, ללא שינוי), הפצה OpenPGP, RPM, macOS, Windows.
* `tool/signing/policy.json`: `enforcement.mode` הוא `enforce`, בלי חזרה אוטומטית לספק חלש יותר.
* **לא פורסם עדיין שחרור חתום.** הגרסה האחרונה (`0.9.98.3+809`) היסטורית, בלי `SHA256SUMS` חתום ובלי Attestations.
* חוזה התוצרים, ארכיבי הפיצול, מדיניות ARM64 והשער: [`release-verification.md`](release-verification.md).

היסטוריה (לא דורשת פעולה): ממצאי הביקורת והתיקונים בכל סבבי העבודה נמצאים ב-[`fix-round-report.md`](fix-round-report.md), [`security-report.md`](security-report.md) ו-[`signing-test-report.md`](signing-test-report.md).

## א. בדיקה לקריאה בלבד של הגדרות GitHub (admin)

הסביבה `production-signing` קיימת (אומת). מה שנותר הוא לוודא את תוכנה, בלי להדפיס ערכים.

```powershell
$repo = 'Otzaria/otzaria'

# הסביבה קיימת ומוגבלת לענף dev בלבד (מצופה: dev)
gh api "repos/$repo/environments/production-signing" --jq '.name'
gh api "repos/$repo/environments/production-signing/deployment-branch-policies" --jq '.branch_policies[].name'

# שמות הסודות בסביבה, בלי ערכים. מצופים בדיוק שמונת השמות:
# LINUX_RPM_SIGNING_KEY, LINUX_RPM_SIGNING_PASSPHRASE, MACOS_SIGNING_P12_BASE64, MACOS_SIGNING_P12_PASSWORD,
# RELEASE_GPG_PASSPHRASE, RELEASE_GPG_PRIVATE_SUBKEY, WINDOWS_SIGNING_PFX_BASE64, WINDOWS_SIGNING_PFX_PASSWORD
gh api "repos/$repo/environments/production-signing/secrets" --jq '.secrets[].name' | Sort-Object

# מתג ההפעלה (מצופה: true). בלעדיו ה-workflow אינו נכנס לסביבה ואינו חותם
gh api "repos/$repo/actions/variables/SIGNING_USE_PRODUCTION_ENVIRONMENT" --jq '.value'

# משתני בדיקה ישנים שאסור שיישארו בריפו הרשמי (מצופה: אין פלט)
gh api "repos/$repo/actions/variables" --jq '.variables[].name' |
    Select-String -Pattern '^(SIGNING_ENVIRONMENT|SIGNING_TEST_FINGERPRINTS_.*|ATTESTATIONS)$'

# הבדיקה המסכמת של הכלי (חייבת להסתיים ב-VERIFIED)
python tool/signing/scripts/configure_repository.py verify --no-reviewers
```

אם חסר סוד, או שהמתג אינו `true`: להריץ `apply` (אידמפוטנטי), ואז `verify` שוב. הסודות עצמם מועלים מקבצים בלבד, בלי הדפסה:

```powershell
python tool/signing/scripts/configure_repository.py plan  --no-reviewers
bash tool/signing/scripts/set_signing_secrets.sh --windows <dir> --macos <dir> --rpm <dir> --release <dir> --dry-run
```

(`WINDOWS_PASSWORD_FILE`, `MACOS_PASSWORD_FILE`, `RPM_PASSPHRASE_FILE`, `RELEASE_PASSPHRASE_FILE` הם משתני סביבה שמצביעים לקובצי הסיסמה; הסרת `--dry-run` מעלה בפועל; אחר כך `apply` ו-`verify`.)
אחרי שהסודות בסביבה: למחוק את עותקי ה-repository-level שלהם (סודות Android הקיימים אינם משתנים).

## ב. הצלבת המפתחות הציבוריים מול ה-keyring

הטביעות ב-`keyring.json` חייבות להיות זהות לקובצי המפתחות שבריפו (ולסודות שבסביבה נוצרו מאותו טקס). קריאה בלבד:

```powershell
$keys = 'tool\signing\keys'
$keyring = Get-Content "$keys\keyring.json" -Raw | ConvertFrom-Json

# OpenPGP: הראשי ותת-מפתח החתימה (הפצה ו-RPM)
foreach ($f in 'otzaria-release-signing-key.asc', 'otzaria-linux-rpm-signing-key.asc') {
    "== $f"
    gpg --show-keys --with-colons "$keys\$f" | Select-String '^(pub|sub|fpr):'
}
# השוו ל-fingerprint ול-signingSubkeyFingerprint של release-manifest-2026-production ו-linux-rpm-2026-production
$keyring.keys | Where-Object purpose -in 'release-manifest', 'linux-rpm' |
    Select-Object purpose, fingerprint, signingSubkeyFingerprint, notAfter

# תעודות: SHA-256 (מול fingerprint) ו-SHA-1 (מול sha1Thumbprint). Windows ו-Android בפורמט DER, macOS בפורמט PEM
openssl x509 -inform der -in "$keys\otzaria-windows-signing.cer" -noout -fingerprint -sha256 -sha1 -enddate
openssl x509 -inform der -in "$keys\otzaria-android-release.cer" -noout -fingerprint -sha256 -enddate
openssl x509 -in "$keys\otzaria-macos-signing.crt.pem" -noout -fingerprint -sha256 -sha1 -enddate
$keyring.keys | Where-Object purpose -in 'windows', 'macos', 'android' |
    Select-Object purpose, fingerprint, sha1Thumbprint, notAfter
```

ההשוואה: ל-`openssl` יש נקודותיים בין הבתים (`AA:BB:...`) ול-`keyring.json` אין; ההשוואה היא ללא נקודותיים ובלי הבדל אותיות.
מפתח Android חייב להיות `3F8F3260622BCC744645700AD9A0E802BD0AB222E865D51310B82347D23774F3` (אם שונה: לעצור, נקראה תעודה אחרת).
המפתח המקובע באפליקציה (`pin_release_key.py`) חייב להיות טביעת ההפצה ממה ש-`keyring.json` מציג.

## ג. Immutable Releases נשאר כבוי

רענון מטא-דאטה של הספרייה מחליף נכסים אחרי הפרסום, ולכן Immutable releases חוסם אותו. ההפעלה נדחית עד סיום הפרדת המטא-דאטה ([`library-sync-immutable.md`](library-sync-immutable.md)).
**לא להפעיל, ולא להריץ `configure_repository.py` עם `--enable-immutable-releases`.** לוודא שהוא כבוי (מצופה: `false`, או 404 כשלא הוגדר):

```powershell
gh api "repos/Otzaria/otzaria/immutable-releases" --jq '.enabled'
```

השער מדווח על כך כאזהרה בלבד (`immutable-release`), בכוונה.

## ד. שחרור Production רשמי כטיוטה (draft) בלבד

מטרה: להוכיח את הצינור המלא עם מפתחות ה-production הקיימים, בלי לפרסם. הטיוטה עוברת את אותו שער כמו פרסום.
הריצה חייבת להתחיל מהמאגר הרשמי, מהענף `dev`, ידנית, על ידי `palmoni5` או `Y-PLONI` (זהות החשבון מאומתת לפי מזהה קבוע, גם בהרצה חוזרת).

**קלטים (שמות מדויקים מ-`.github/workflows/build-and-announce.yml`):**

| קלט | ערך | למה |
|---|---|---|
| `build_windows`, `build_linux`, `build_android`, `build_macos` | `true` | שחרור רשמי דורש את ארבע הפלטפורמות |
| `build_windows_arm64` | `true` | בהפצה מלאה ARM64 חובה; כבוי או דולג נכשל מוקדם |
| `create_release` | `true` | יוצר את הטיוטה |
| `draft_only` | `true` | שלב הפרסום אינו רץ |
| `signing_validation` | `false` | חתימה במפתחות production, לא במפתחות test |
| `announce_release` | `false` | בלי פורום וימות המשיח |
| `new_version` | ריק (לא להזין) | הזנה דוחפת commit ופותחת PR זמני ל-`dev`; לא רלוונטי לטיוטת אימות |
| `hotfix` | ברירת מחדל (`0`) | מתעלמים ממנו כש-`new_version` ריק |
| `library_tag` | ריק | מותר רק ב-`signing_validation` |

**שם ותג:** אין קלט לשם או לתג. הם נגזרים: התג הוא `<version>[.<hotfix>]+<run_number>` לפי `tool/version/version.json` (ו-`pubspec.yaml`) ומספר הריצה, והשם הוא `Otzaria <tag>` (`tool/version/release_tag.sh`).
עם הקבצים הנוכחיים (`0.9.98`, hotfix `3`) התג יהיה `0.9.98.3+<מספר הריצה>`. מספר ריצה גדל תמיד, ולכן התג חדש ואינו מתנגש עם `0.9.98.3+809` או עם שחרור מפורסם אחר. טיוטה אינה יוצרת תג git.
אם בכל זאת קיים שחרור **מפורסם** באותו תג, ה-workflow נכשל ("already published") לפני כל פעולה. טיוטה ישנה באותו תג נמחקת ונוצרת מחדש.

```powershell
# 1. לוודא שהענף והמדיניות נכונים
git fetch origin dev
(Get-Content tool\signing\policy.json -Raw | ConvertFrom-Json).enforcement.mode     # חייב להיות: enforce

# 2. הרצה (התנאי: מחוברים ל-gh כאחד משני בעלי החתימה)
gh workflow run build-and-announce.yml -R Otzaria/otzaria --ref dev `
    -f build_windows=true -f build_windows_arm64=true -f build_linux=true -f build_android=true -f build_macos=true `
    -f create_release=true -f draft_only=true -f signing_validation=false -f announce_release=false

# 3. מזהה הריצה
Start-Sleep -Seconds 10
$runId = gh run list -R Otzaria/otzaria --workflow build-and-announce.yml --branch dev --limit 1 --json databaseId --jq '.[0].databaseId'
gh run watch $runId -R Otzaria/otzaria --exit-status

# 4. התג והטיוטה שנוצרו (draft חייב להיות true). gh release view/download לפי תג אינם מוצאים טיוטה, ולכן לפי ה-API
gh api "repos/Otzaria/otzaria/releases?per_page=5" --jq '.[] | {id, tag_name, name, draft, prerelease}'
```

**אימות הטיוטה (חובה, לפני כל החלטה):**

```powershell
$tag = '<tag_name מהפקודה האחרונה, למשל 0.9.98.3+NNNN>'
$releaseId = gh api "repos/Otzaria/otzaria/releases?per_page=20" --jq ".[] | select(.tag_name == `"$tag`") | .id"
$dir = Join-Path $env:TEMP 'otzaria-draft-check'; New-Item -ItemType Directory -Force $dir | Out-Null

# א. הטיוטה נשארה טיוטה, ולשער יש תוצאה
gh api "repos/Otzaria/otzaria/releases/$releaseId" --jq '{draft, tag_name, target_commitish}'
gh run view $runId -R Otzaria/otzaria --log | Select-String 'coverage: provenance verified|signing-disabled|windows-arm64|missing-artifact|split-archive'

# ב. הקבצים החתומים (כלי הריפו מורידים נכס בודד מהטיוטה לפי שם)
foreach ($n in 'SHA256SUMS', 'SHA256SUMS.asc', 'otzaria-release-assets.json', 'otzaria-release-assets.json.asc',
               'otzaria-release-manifest.json', 'otzaria-release-manifest.json.asc', 'VERIFY.md') {
    python tool/signing/release/cli.py fetch-asset --repository Otzaria/otzaria --release-id $releaseId --name $n --out (Join-Path $dir $n)
}

# ג. החתימה נעשתה במפתח שבריפו (לא במפתח שהגיע עם ההורדה): ייבוא מפתח הריפו לשרשרת זמנית
$gnupg = Join-Path $dir 'gnupg'; New-Item -ItemType Directory -Force $gnupg | Out-Null
gpg --homedir $gnupg --import tool\signing\keys\otzaria-release-signing-key.asc
gpg --homedir $gnupg --status-fd 1 --verify "$dir\SHA256SUMS.asc" "$dir\SHA256SUMS" | Select-String 'VALIDSIG|GOODSIG|BADSIG'
# ב-VALIDSIG: השדה הראשון הוא תת-מפתח החתימה F0A72246DB3BB6AB52C0D79EE73AA44FC840EA32, והאחרון הוא הראשי
# 9C7D57DB621206A60481CEEEF94CEF2388BF47A1. אותה בדיקה גם ל-otzaria-release-assets.json.asc ול-otzaria-release-manifest.json.asc

# ד. גיבובים של הקבצים שהורדו (נכסים גדולים נבדקים ע"י השער מול הגיבוב ש-GitHub מחשב)
Get-Content "$dir\SHA256SUMS" | ForEach-Object {
    $hash, $name = $_ -split '\s+\*?', 2
    $file = Join-Path $dir $name
    if (Test-Path $file) { "{0}  {1}" -f ((Get-FileHash $file -Algorithm SHA256).Hash.ToLower() -eq $hash ? 'OK  ' : 'FAIL'), $name }
}

# ה. כלי האימות של הריפו (ללא רשת, מול הטביעה המקובעת ב-keyring)
python tool/signing/release/cli.py verify --dir $dir

# ו. מקור הבנייה, על קובץ אחד לפחות מכל פלטפורמה
gh attestation verify "$dir\SHA256SUMS" --repo Otzaria/otzaria
```

חתימות טבעיות, לפי טביעות ה-keyring:

* Windows: `(Get-AuthenticodeSignature .\otzaria-<גרסה>-windows.exe).SignerCertificate.Thumbprint` חייב להיות `AE92B73EF4344EE440E257712B7EA6CB129DFC6B`.
* Android: `apksigner verify --print-certs otzaria-android.apk` חייב להציג SHA-256 `3F8F3260…74F3`.
* macOS (במחשב Mac): `codesign -dv --verbose=4 Otzaria.app` והשוואת SHA-1 ל-`956E81AE0964D0D4F090424728CFF689849FCD51`.
* RPM: `rpmkeys --checksig --verbose pkg.rpm` אחרי ייבוא מפתח ה-RPM מהריפו.

**כללי עצירה:** כל כשל בשער, חתימה שאינה תואמת טביעה ציבורית, או ראיה חסרה = לא ממשיכים; להשאיר את הטיוטה ולדווח.
**לעולם לא לפרסם טיוטה (`Publish release` או `gh release edit --draft=false`) בלי אישור מפורש.** לפרסום רשמי נפרד: הרצה חדשה בלי `draft_only` ובלי `signing_validation`, באישור הבעלים. אחרי הבדיקה אפשר למחוק את הטיוטה: `gh release delete $tag -R Otzaria/otzaria --yes`.

תוצאות ריצות האימות (למילוי ידני):

| מזהה ריצה | commit | תוצאה |
|---|---|---|
| | | |
| | | |

## ה. מצב האכיפה

המדיניות היא `enforce` (`tool/signing/policy.json`), וזה המצב היחיד שמאפשר פרסום: `latest_release_policy.py --publish` נכשל לפני כל שינוי כשהמדיניות אחרת, ואין משתנה שעוקף. אין מצב `report` בייצור.
לא משנים דבר: רק מוודאים לפני כל הרצה את הפקודה הראשונה בסעיף ד. שינוי בקובץ המדיניות הוא PR באישור CODEOWNERS (`palmoni5`, `Y-PLONI`).

## ו. עמוד האבטחה באתר: `Otzaria/Otzaria_Website#353`

העמוד `/security` נכתב עם הצהרה שנכון ל-7.12.2026 **לא פורסמה עדיין גרסה חתומה**. למזג **רק אחרי** שהשחרור החתום הראשון פורסם ואומת (הסעיף הקודם, ואישורך לפרסום):

```powershell
gh pr checkout 353 -R Otzaria/Otzaria_Website
# ב-src/app/security/page.jsx: למחוק את משפט "עדיין לא פורסמה גרסה חתומה", לעדכן את תג הגרסה החתומה הראשונה ואת הטביעות מול keyring.json
npx vitest run src/app/security
gh pr merge 353 -R Otzaria/Otzaria_Website --squash
```

## ז. משימות נוספות שרק הבעלים יכול לבצע

* **Android, Play Console:** להעתיק את SHA-256 של "App signing key certificate" ושל "Upload key certificate". אם שונה מ-`3F8F3260…74F3`, להוסיף ל-`keyring.json` רשומה עם `artifacts: ["play-app-signing"]` (הקיימת אינה משתנה). בדיקת עדכון עם מפתח הייצור (התקנת ה-APK הרשמי הקודם ועליו החדש, בלי מחיקת נתונים) טרם בוצעה: בדיקה עם מפתח test אינה הוכחה לכך.
* **ביקורת חיצונית של `lib/update/signature/openpgp.dart`** לפני הפעלת האכיפה בצד האפליקציה ([`openpgp-audit.md`](openpgp-audit.md)).
* **macOS:** בלי Apple Developer ID המסלול הוא `self_signed`; Gatekeeper חוסם כמו ad-hoc ([`code-signing.md`](code-signing.md)).
* **ספרייה:** `build_library_assets` דורש אינדקס חיפוש מוכן ב-`Otzaria/SeforimLibrary`. אם חסר לגרסה האחרונה, ריצה רשמית נכשלת עד שמריצים שם `build-library-index.yml` עם `release_tag` ו-`otzaria_ref` שבהודעת השגיאה.

## רשימת בדיקה

- [ ] א. `configure_repository.py verify` מסתיים ב-VERIFIED; שמונת הסודות והמתג `true`
- [ ] ב. טביעות הקבצים הציבוריים זהות ל-`keyring.json`
- [ ] ג. Immutable releases כבוי
- [ ] ד. ריצת Production כטיוטה עברה; החתימות תואמות לטביעות; הטבלה מולאה
- [ ] ה. `policy.json` נשאר `enforce`
- [ ] ו. `Otzaria_Website#353` מוזג אחרי הפרסום החתום הראשון
- [ ] ז. Play Console, ביקורת `openpgp.dart`
