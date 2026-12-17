# mirror_api_history

תיקיית מראה לדוגמה בפורמט שמשגר העדכונים (Otzaria_Offline_update, ענף
`feat/mirror-release-history`) כותב: `otzaria-mirror-api.json`, `releases.json`
לכל ריפו עם היסטוריה, ו-`companions.json`.

קובצי התוכן (`seforim.db.zst`, `lexical.db`, `biographies-app.json.gz`, הווקטורים)
הם placeholder של כמה בייטים בלבד, כדי לבדוק גרסאות וסדר ולא תוכן. ה-sha256 וה-size
באינדקס תואמים אותם. `author_biographies.json` הוא קובץ קישורי מחברים תקין
(`{"version":1,"authors":{...}}`) והוא היחיד שמכיל תוכן אמיתי.
