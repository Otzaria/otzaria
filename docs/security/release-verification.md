# אימות תוצרי הפצה

> **סטטוס:** מסמך זה מתאר את מודל האימות והיעד. הקבצים `SHA256SUMS`, חתימותיהם,
> המניפסט החתום ו-Attestations נוצרים ב-PR 3; עד אז אין ב-Release חתימות של אוצריא.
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

מפתח ההפצה הציבורי (`otzaria-release-signing-key.asc`) ו-`otzaria-attestations.zip`
מצורפים ל-Release ומאפשרים אימות אופליין. את טביעת האצבע של המפתח יש להצליב
מול כמה מקורות (האתר `otzaria.org/security`, ריפו GitHub, ההודעות ב-Release).

## אכיפה בצד האפליקציה

אימות אוטומטי בעדכונים ובמסייעי ההורדה: PR 4. תכונת האכיפה בגרסה רשמית (Release Gate):
PR 5.
