# בקשות לשינוי ב-workflow (מסוכן ה-Dart לסוכן ה-gate)

הקבצים `build-and-announce.yml` ו-`signing_guard.yml` בבעלות סוכן ה-gate. להלן מה ששינויי אזור ה-Dart דורשים מהם. ה-workflows החדשים של אזור
זה (`signing_openpgp.yml`, `signing_dart_tests.yml`, `signing_assistant_*.yml`, `signing_update_e2e.yml`, `signing_verifier_build.yml`) כבר קיימים ובבעלותי.

## 1. אימות במסייע: אסור שכשל בקביעת הטביעות יתנוון למסייע בלי אימות (חובה לפני הפעלת האכיפה)

במסייע ל-Windows (`build-and-announce.yml`, צעד `Pinned release-signing fingerprints (Download Assistant)`, `id: assistant_pins`) מופיע
`continue-on-error: true`. אם הצעד נכשל (למשל שגיאת קריאה של `tool/verify/pinned_fingerprints.sh`), `steps.assistant_pins.outputs.pins` ריק, והצעד
הבא בונה מסייע **בלי אימות חתימות** גם כשהאפליקציה כבר אוכפת. זו נסיגה שקטה למצב חלש, בניגוד לכלל "בלי `continue-on-error` בצעדי אימות".

הבקשה המדויקת:

```yaml
      - name: Pinned release-signing fingerprints (Download Assistant)
        id: assistant_pins
        timeout-minutes: 2          # בלי continue-on-error
        shell: bash
        run: echo "pins=$(bash tool/verify/pinned_fingerprints.sh)" >> "$GITHUB_OUTPUT"
```

ו-`Build Download Assistant` (שנשאר `continue-on-error: true` כי הוא כלי עזר שאינו רכיב של הגרסה) יידלג כש-`steps.assistant_pins.outcome == 'failure'`
(`if: steps.assistant_pins.outcome == 'success'`). כך כשל בקביעת הטביעות עוצר את המסייע, ואינו מייצר מסייע חלש. אותו דבר ל-Linux ול-macOS
(צעדי `pinned_fingerprints.sh` ובניית `otzaria_verify`).

## 2. `otzaria-app-files-*.json` חובה ב-Windows

`_signedAppFileHashes` (עדכון ZIP נייד ב-Windows ו-Linux) דורש את `otzaria-app-files-windows-<arch>.json` החתום כשהאימות מופעל, ובלעדיו העדכון נכשל.
ב-workflow הוא מצורף כאופציונלי (`[ "$APP_FILE_MANIFEST" != success ] || optional+=(...)`). בשחרור חתום הוא צריך להיות ברשימת הנכסים
החובה של Windows x64 ו-ARM64 (ואם מייצרים אותו ל-Linux/macOS: גם שם), והשער צריך לכשול כשהוא חסר.

## 3. סדר הבנייה של `otzaria_verify.exe`

`dart compile exe` רץ לפני בניית ה-ISCC ובתוך אותו job; אין צורך בשינוי, אבל הוא חייב לרוץ לפני צעד המסייע (כך כיום). אם סוכן ה-Windows משנה את סדר הצעדים,
יש לשמר: טביעות, בניית מאמת, ISCC.

## 4. `signing_guard.yml`

אין שינוי נדרש מאזור זה. `signing_dart_tests.yml` רץ בנפרד מתווית `run-ci` (כפי שהוחלט) ואינו תלוי ב-`signing_guard.yml`. אם ה-gate רוצה לחבר אותו
כבדיקה נדרשת ב-branch protection: השם הוא `Signing Dart Tests / update verification tests (<os>)`.
