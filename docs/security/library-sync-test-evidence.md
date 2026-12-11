# סנכרון הספרייה: מצבי מהדורה, שחזור ידני וראיות ניסוי

מסמך זה מתעד את `library-release-sync.yml` ואת הכלים שלו (`tool/release/library_release_recovery.py`, `refresh_release_metadata.py`, `prepare_assistant_refresh.sh`) אחרי התיקון של נתיב ההחלמה. Immutable releases נשאר כבוי ([`library-sync-immutable.md`](library-sync-immutable.md)).

## 1. שלושת המצבים

רענון מטא-דאטה מחליף שישה מסמכים במהדורה שפורסמה, אחד אחד, בסדר: `otzaria-release-manifest.json.asc`, `otzaria-release-manifest.json`, `otzaria-release-assets.json.asc`, `otzaria-release-assets.json`, `SHA256SUMS.asc`, `SHA256SUMS`. העלאה עם `--clobber` מוחקת את הנכס הישן לפני שהחדש עולה, ולכן קטיעה משאירה מסמך ישן, חדש, חסר או חצי-מועלה (`state` שונה מ-`uploaded`). משימת `reconcile` מסווגת את המהדורה לפני כל פעולה אחרת:

| מצב | תנאי | מה קורה |
|---|---|---|
| `healthy` | האימות הקפדני (`read_verified_manifest`: חתימות, `SHA256SUMS`, מזהה המאגר, התג והקומיט) עובר | ממשיכים כרגיל. `repair=false` |
| `recoverable` | האימות הקפדני נכשל, אבל המפתח המורשה (הנעוץ בריפו) מאמת כל מסמך שנחוץ: חתימה תקפה עליו, או דיגסט שלו ב-`SHA256SUMS` חתום תקין. בנוסף, כל קבצי ההפצה תואמים לדיגסטים החתומים, ומניפסט הנכסים החתום שייך לאותו ריפו, תג וקומיט | `repair=true`. `plan_refresh` ואז `refresh_assistant` רצים גם כשאין מניפסט חדש. התיקון בונה מחדש רק את מה שנגזר מהמצב המהימן (חתימות, שורות מניפסט הנכסים, `SHA256SUMS`) וחותם אותו. המניפסט שפורסם נשמר כמות שהוא |
| `untrusted` | כל דבר אחר | המשימה נכשלת עם `::error::` וההודעה `Manual action is required`. לא נחתם, לא הועלה ולא נשלח דבר |

חסר או חצי-מועלה נחשב "חסר". מצבים `untrusted` אופייניים:

- מניפסט או מניפסט נכסים שאין להם חתימה תקפה ושום `SHA256SUMS` חתום לא מפרט אותם.
- קובץ הפצה שהוחלף, או נכס מיותר שלא מופיע במניפסט החתום.
- מניפסט של מהדורה אחרת.
- נכס חצי-מועלה שאינו אחד מששת המסמכים.
- המניפסט `otzaria-release-manifest.json` או `otzaria-release-assets.json` נמחקו. אי אפשר לשחזר אותם מנתונים חתומים: תוכן המניפסט אינו נגזר מכלום, ומניפסט הנכסים מחזיק שדות מקור (`triggerCommit`, `workflowRunId`, `workflowRef`, `signingPolicy`) שאינם רשומים במקום אחר. חתימה על גרסה "משוחזרת" היא חתימה על מידע לא מאומת, ולכן אסורה.
- מהדורה בלי נכס המפתח הציבורי, או חתומה חלקית בלי שרד כזה.

אין מצב ביניים שמקבל מניפסט לא חתום. כשל אימות ארעי (למשל קובץ שהורד לא תואם לדיגסט של GitHub בגלל העלאה שמתבצעת באותו רגע) נספר גם הוא `untrusted` והריצה נכשלת. הריצה המתוזמנת הבאה מתחילה מחדש.

## 2. שחזור ידני: מניפסט מהימן שנמחק ולא ניתן לשחזור

מיועד לבעל הריפו. אין בו חתימה על שום דבר. החזרת קובץ לפי דיגסט חתום או חתימה קיימת בלבד.

הנחות: `gh` מחובר עם הרשאת כתיבה, `gpg` מותקן. `$tag` הוא תג המהדורה. נתיב העבודה הוא תיקייה חדשה ריקה מחוץ לריפו.

1. **מנעו ריצות נוספות בזמן העבודה:**
   ```powershell
   gh workflow disable library-release-sync.yml -R Otzaria/otzaria
   ```
2. **הורידו את מה שנשאר ממצב החתום** (הפקודה מדלגת על קבצים שאינם קיימים):
   ```powershell
   $tag = '0.9.99.0+1'   # התג של המהדורה
   $work = Join-Path $env:TEMP 'library-sync-recovery'; New-Item -ItemType Directory $work | Out-Null
   gh release download $tag -R Otzaria/otzaria --dir $work --pattern 'SHA256SUMS*' --pattern 'otzaria-release-*'
   ```
3. **ודאו ש-`SHA256SUMS` חתום על ידי המפתח המורשה** (המפתח הציבורי הנעוץ הוא `tool/signing/keys/otzaria-release-signing-key.asc` בענף `dev`, לא הנכס שבמהדורה). הטביעה המורשית רשומה ב-`tool/signing/keys/keyring.json` תחת `release-manifest` בסביבת production:
   ```powershell
   $gnupg = Join-Path $work 'gnupg'; New-Item -ItemType Directory $gnupg | Out-Null
   gpg --homedir $gnupg --import tool/signing/keys/otzaria-release-signing-key.asc
   gpg --homedir $gnupg --status-fd 1 --verify "$work\SHA256SUMS.asc" "$work\SHA256SUMS"
   ```
   נדרש `[GNUPG:] VALIDSIG` שהטביעה הראשית בו זהה לרשומה ב-`keyring.json`. אם `SHA256SUMS` או `SHA256SUMS.asc` חסרים או לא תקפים, אל תמשיכו: אין עוגן אמון (ראו סעיף 4).
4. **קבעו מה חסר ומה הדיגסט החתום שלו:**
   ```powershell
   Select-String -Path "$work\SHA256SUMS" -Pattern 'otzaria-release-(manifest|assets)\.json( |$)'
   ```
   הדיגסט שב-`SHA256SUMS` הוא של הגרסה שהייתה פורסמה לפני הקטיעה. אם הקטיעה קרתה אחרי העלאת הקובץ החדש וחתימתו, הגרסה החדשה מאומתת בחתימה שלה (`.asc`) במקום בדיגסט.
5. **אתרו עותק מועמד** של הקובץ החסר מתוצרי ריצת הפרסום של המהדורה (ב-`otzaria-release-assets.json`, אם נשאר, השדה `workflowRunId` מצביע על הריצה; אחרת חפשו בריצות של `build-and-announce.yml` לאותו תג):
   ```powershell
   gh run list -R Otzaria/otzaria -w build-and-announce.yml --limit 50
   gh run download <RUN_ID> -R Otzaria/otzaria --dir "$work\candidate"
   ```
6. **קבלו מועמד רק אם הוא מאומת בדרך אחת לפחות. אחרת דחו אותו:**
   ```powershell
   $c = "$work\candidate\otzaria-release-manifest.json"   # או otzaria-release-assets.json
   (Get-FileHash -Algorithm SHA256 $c).Hash.ToLower()      # שווה לדיגסט מצעד 4
   # או, כשיש חתימה תקפה לגרסה החדשה:
   gpg --homedir $gnupg --status-fd 1 --verify "$work\otzaria-release-manifest.json.asc" $c
   ```
7. **העלו את הקובץ שאומת, בלי `--clobber` ובלי לחתום:**
   ```powershell
   gh release upload $tag $c -R Otzaria/otzaria
   ```
8. **הפעילו מחדש והריצו את הסנכרון:**
   ```powershell
   gh workflow enable library-release-sync.yml -R Otzaria/otzaria
   gh workflow run library-release-sync.yml -R Otzaria/otzaria
   ```
   התוצאה הצפויה: `state` הוא `healthy` או `recoverable`. במצב `recoverable` המשימה `refresh_assistant` מחדשת את החתימות וה-checksums (בסביבת `production-signing` ובאישור הסוקרים), ואחריה `healthy`. אם עדיין `untrusted`, קראו את ההודעה ואל תעקפו אותה.

מה אסור: `gpg --sign` או כל חתימה ידנית על מניפסט שלא עבר צעד 6; העלאה עם `--clobber` של קובץ שלא אומת; הסרת בדיקות מה-workflow כדי "לעבור".

## 3. ראיות ניסוי

כל הניסויים רצו ב-`mmichaelush/otzaria-library-sync-test` (ריפו פרטי, מפתחות בדיקה בלבד, Immutable כבוי). ה-workflow האמיתי רץ מעותק מותאם (שמות ריפו וענף, בלי `schedule`, כלי ה-Dart הוחלפו בדמיים, בלי שלב `actions/attest`, והריפו משמש גם כאפליקציה וגם כספרייה), עם `gh` ו-GPG אמיתיים והמפתח הנעוץ כמפתח ה-production של אותו ריפו. הטריגר בכל הריצות: `workflow_dispatch`. הריצות, המהדורות, ה-secrets והלוגים נמחקו אחרי הניסוי; הרשימה כאן היא הראיה.

| ריצה | מצב שנוצר | תוצאה |
|---|---|---|
| 48012666451 | מהדורה תקינה | כשל ב-`reconcile`: `TypeError: unsupported operand type(s) for /: 'str' and 'str'`. הריצה האמיתית הראשונה חשפה באג (נתיב כמחרוזת) שתוקן |
| 48012828101 | מהדורה תקינה אחרי התיקון | `state: healthy`, `refresh: true`, `refresh needed: true`. כל ששת המסמכים הוחלפו לפי הסדר, ואימות קפדני מקומי עבר |
| 48013482779 | `SHA256SUMS` נמחק (החלפה קטועה) | `state: recoverable`, `repair: true`, `refresh needed: true`, `refresh_assistant` הצליח. הוחלפו רק `SHA256SUMS` וחתימתו, ואז `healthy` |
| 48013776114 | `otzaria-release-assets.json` נמחק | `untrusted`, `plan_refresh` ו-`refresh_assistant` דולגו. ההודעה: `release 9.9.9+1 is untrusted: strict verification failed (missing from the release: otzaria-release-assets.json) ... Manual action is required` |
| 48013879136 | מניפסט הנכסים הוחזר ידנית מגיבוי, חתימת המניפסט הוחלפה בישנה | `recoverable`, תוקן, `healthy` |
| 48014223289, 48014820824 | תקלות בסביבת הניסוי, לא בקוד | חסרה הרשאת `actions: read` בריפו הניסוי; ו-`SEFORIM_LIBRARY_DISPATCH_TOKEN is required` כשהפרובננס לא היה עדכני ואין עבודה פעילה |
| 48014349790 | `refresh=false` (עבודת ספרייה פעילה), `otzaria-release-assets.json.asc` נמחק | `state: recoverable`, `repair: true`, `Repair only: the assistant manifest keeps its published content` בשני ה-jobs, דיגסט המניפסט לא השתנה, ואז `healthy` |
| 48014942312 | `SHA256SUMS` נמחק, פרובננס תקין | `recoverable`, תוקן |
| 48015141660 | `app.zip` הוחלף בתוכן אחר | `untrusted`: `strict verification failed (published release assets differ from signed checksums) ... (signed checksum app.zip differs from GitHub)`, plan/refresh דולגו |

לא הוכח בניסוי:

- נכס שנשאר באמת במצב שאינו `uploaded`. העלאה קטועה (נותקה באמצע) לא הותירה נכס כזה ב-GitHub. המצב נבדק רק בבדיקות המדומות (`tool/release/test_library_release_recovery.py`, קריסה לפני כל אחד מ-18 מיקרו-שלבי ההעלאה).
- `actions/attest`: אינו זמין למאגר פרטי של משתמש. ניסוי במאגר ציבורי של בדיקה לא בוצע (ראו הערת ה-PR).
- הטריגרים `schedule` ו-`release`, ואישורי סוקרי `production-signing`.

בדיקות אוטומטיות שמכסות את אותם מצבים: `py -3 -m unittest release.test_library_release_sync release.test_library_release_recovery` מתוך `tool/`.
