# התאמה: שער השחרור, ה-workflow והצד הפייתוני (אזור gate)

בסיס: `upstream/dev` (המקור הרשמי, כולל הקשחות ypl: `27e4d19b6`, `95f9cf86e`, `87c718821`, `b8bb45870`, `239596444`, `b7bc9af14`) +
סבב התיקונים שלי (`fix/round-snapshot`). כלל ההכרעה: הפתרון המקצועי, הפשוט והבטוח יותר; בלי "קח את שלי" ובלי "קח את שלו".
עמודות: **המקור שלי** | **מה ypl תיקן** | **מה היה בסבב** | **נדרש עוד?** | **מה נבחר ולמה** | **בדיקה**.

## 1. אימות Attestations (החלטה 1)

| נושא | המקור שלי | ypl | הסבב | נדרש עוד | נבחר | בדיקה |
|---|---|---|---|---|---|---|
| מי מאמת קריפטוגרפית | פענוח JSON של ה-payload | `gh attestation verify` על הרשומה (`github_api.verify_attestations`) + בדיקת subjects | מאמת פייתוני נפרד (`attestation.py`, `sigstore`) | אי אפשר שני מאמתי production | **gh בלבד.** `attestation.py` ו-`requirements-attest.txt` הוסרו | `test_attestation_gh.py` (19, `gh` אמיתי אופליין על Attestation אמיתי) |
| זהות הריצה (מאגר, מזהה מאגר, workflow, ref, commit, ריצה, ניסיון, runner, issuer) | חלקי | `--repo`, `--signer-workflow`, `--source-digest`, `--source-ref` + `runInvocationURI` | כל השדות על ה-bundle | gh לא בודק מזהה מאגר/ניסיון/runner/statement | `gate.attestation_identity_problem`: בדיקה חוזרת **של פלט gh** (לא אימות שני) | `test_release_gate.PureChecksTest.test_a_valid_attestation_of_the_wrong_origin_is_refused` (15 מקרים), `RecordedOutputTest` על פלט אמיתי שנשמר |
| כיסוי כל נכס (כולל `SHA256SUMS`, חתימתו, המניפסטים) | לא | רשומות כולל רשומות החתימה (`87c718821`) | כל קובץ לפי digest | נכס שאין לו רשומה / הוחלף אחרי ההעלאה | `draft_assets`: כל קובץ בטיוטה לפי (שם, sha256 של GitHub) חייב להיות נושא של Attestation מאומת של אותה ריצה | `test_a_draft_file_that_no_verified_attestation_covers_is_found`, `test_two_different_assets_with_one_sha256...`, הסצנות ב-`GateScenarioTest` |
| רשומה עם הרבה נכסים; כמה רשומות באותו שם; שני נכסים עם אותו sha | לא | חלקי | חלקי | כן | נבדק לפי זוגות (שם, sha256); 1500 נכסים ברשומה אחת | `test_a_record_with_many_assets_and_records_with_one_file_name` |
| Attestation חלקי / כמה Attestations / rerun | – | "attestation אחד חייב לכסות את כל הנושאים" | ניסיונות 1..N | כן | נשמר כלל ypl (לא איחוד חלקי); ניסיונות 1..N של אותה ריצה | `test_attestation_checks_the_certificate_run_and_all_subjects_in_one_result`, `test_one_good_attestation_among_bad_ones...` |
| Pagination / רשת | – | `gh` עם תקציב retry משותף | `--paginate` ב-API | `--limit` של gh הוא 30 | `--limit 100`; retry רק לכשל רשת/"לא נמצא עדיין", **לא** לכשל אימות | `AttestationVerificationTest` (ypl + `test_a_network_failure_is_retried_but_a_failed_verification_is_not`) |
| אימות לא מקוון | – | – | bundle + trusted root ב-`sigstore` | `gh --bundle --custom-trusted-root` | `GitHub(bundle_dir, trusted_root)`, `cli.py export-attestations`, `gate --bundle-dir --trusted-root`; bundle חסר או ריק נדחה בהודעה ברורה לפני שמריצים את gh | `test_offline_verification_passes_...`, `test_attestations_can_be_exported...`, e2e (`signing_e2e_validation.yml`: "Offline audit") |
| fixture אמיתי | נפגם בקידוד (`—` הפך לג'יבריש), `gh` דחה אותו | – | – | כן | נוצר מחדש מ-`gh attestation download` (נקי), שורש אמון ב-JSONL, פלט gh שנשמר | `test_attestation_gh.py` |

## 2. הוכחת commit הבנייה (החלטה 2)

| | ypl | הסבב | נבחר |
|---|---|---|---|
| `check_source_commit` | רשימת שמות קבצים (`VERSION_BUMP_FILES`) | `reproduce_version_bump`: שחזור `update_version.sh` ב-worktree זמני, השוואת עצים, ילד ישיר | **התוכן.** שם קובץ אינו מוכיח מה שונה בו. לא מריץ קוד לא מהימן (הסקריפט הוא של ה-commit המאומת עצמו), לא דוחף; עובד ל-rerun ול-hotfix. ה-checkout של `create_release` הוא `fetch-depth: 2` (ypl) כדי שההורה יהיה זמין |
| בדיקה | `test_source_commit_only_version_files_may_differ` (נשאר כרעיון: ללא שינוי באחד הקבצים → ללא התקדמות) | `test_source_commit.py` (13, git אמיתי) | `test_source_commit.py` + `test_source_commit_that_is_not_the_reproduced_version_bump_blocks` בשער |

## 3. מצב `signing_validation` והפרדת test מ-production (החלטות 3, 4)

| נושא | ypl | הסבב | נבחר ולמה |
|---|---|---|---|
| `draft_only` | קלט שמשאיר טיוטה | – | נשמר; `Publish` ו-`Verify the published release` מדולגים ב-`draft_only` |
| ריצת בדיקה שאינה מפרסמת | – | `signing_validation`: טיוטה זמנית, תג ייחודי, מפתחות test בריצה, בלי commit/תג/חנויות/פורום/SeforimLibrary | נשמר. **שכבה כפולה:** תנאי ה-workflow **וגם** `latest_release_policy.py` (סירוב לפרסם בריצת בדיקה, לתג `signing-validation-*`, ולטיוטה שסומנה prerelease — נוסף עכשיו) |
| Environment | `vars.SIGNING_USE_PRODUCTION_ENVIRONMENT` + ריפו רשמי + ref מורשה + `create_release` + כל הבניות, על 8 jobs | בלי המשתנה; על jobs החתימה; `signing_preflight` | **ביטוי אחד זהה בכל ה-jobs** (של ypl + `signing_validation != true`), רק על ה-jobs שמחזיקים סודות (preflight, build_windows/arm64/installer, build_macos, **RPM בלבד** ב-linux, create_release). `bump_version` ו-`prepare_release` אינם צריכים סודות: ההחלטה "האם נחתם" מגיעה כפלט של preflight. פחות אישורים ידניים ופחות חשיפת סודות |
| מצב החתימה | `vars.SIGNING_ENVIRONMENT`, `vars.SIGNING_TEST_FINGERPRINTS_*` נקראו במפתח production | נגזר מהקלט בלבד | **מהקלט בלבד**: משתני מאגר אינם משנים מי מורשה לחתום ב-production. `configure_repository.py` מסמן משתנים ישנים שנשארו |
| `ATTESTATIONS=off` | `vars.ATTESTATIONS != 'off'` | מתעלם בריפו הרשמי | מתעלם בריפו הרשמי **וגם** בריצת בדיקה |
| `report` ו"מי ומאיפה" | `report` לא חוסם דבר | חומרה `hard` | `hard` נשמר: ref לא מורשה, מפתח test בריפו הרשמי, ריצת בדיקה שמבקשת לפרסם, החלפת נכס אחרי אימות — חוסמים גם ב-`report` |
| `policy-check` | רץ רק בשחרור רשמי (`if: OFFICIAL_RELEASE`) | רץ גם בבדיקה | הבדיקה רצה בשחרור רשמי **וגם** ב-`signing_validation` (המיזוג השאיר אותה מדולגת בבדיקה: תוקן) |
| בדיקות | `test_workflow_wiring` | `test_validation_mode` (מעריך את התנאים האמיתיים בכל צירוף) | `test_validation_mode.py` (23) + חיווט (22): Environment לפי ref/ריפו/מתג/קלטים, כל צירופי הקלטים, `ATTESTATIONS` בארבעה מצבים |

## 4. מניפסט חובה, ראיות חתימה טבעית, בדיקה חוזרת (החלטה 5)

| נושא | ypl | הסבב | נבחר ושיפור |
|---|---|---|---|
| `otzaria-release-manifest.json` + חתימה | אופציונלי | חובה בשחרור חתום (`SIGNATURE_FILES`, בלי `continue-on-error`) | חובה (הסבב) |
| ראיית חתימה טבעית לכל נכס | – | `cli.py evidence` + `check_native_signatures` (sha256 של הקובץ הסופי, חותם מורשה) | נשמר, **ומוקשח:** (א) קובץ הראיות נכנס ל-Attestation יחד עם הרשומה, וראיות מרשומה שלא אומתה אינן נחשבות; (ב) רשימת חותמים מורשים **ריקה נכשלת** (לא עוברת); (ג) ראיות סותרות לאותו קובץ נכשלות; (ד) חלקי FULL מפוצלים נקשרים למניפסט הפיצול (חלק שאינו ברשימה / sha של המקור שונה נכשלים) |
| `recheck` לפני/אחרי פרסום | – | נכס שהוחלף/נוסף/הוסר חוסם (`hard`) | נשמר + רשימה ריקה של נכסים מאומתים היא כשל; Immutable releases: אזהרה כשהמאגר לא מגדיר (מכוון: `configure_repository.py` אינו מפעיל אותו כברירת מחדל, ראו `library-sync-immutable.md`) |
| Records חובה לפי מטריצת הבנייה | – | `assets.required_records` | נשמר |
| `signing_enabled` / חתימה כבויה | `--signing-enabled` מדווח `attestation-missing` | – | נשמר; הראיות לא מהימנות כשאין Attestation, ולכן ב-`enforce` נכשל |
| בדיקות | – | – | `test_release_gate.py` (49), `test_release_signing.py` |

## 5. הקשחות ypl שנשמרו כלשונן

`decide()` בורח `%`,`\r`,`\n` בהערות (test: `test_decide_escapes_annotation_injection`) | `allowed_refs_for` עם `re.fullmatch` (`test_refs_must_match_exactly`) |
הגבלת הזמן של קריאות `gh` (30 ש') ותקציב retry משותף | `read_record` כבסיס לכיסוי subjects | `pin_release_key.py` (מפתח אמון אחרון) | `check_signature_files` |
`require_implemented`: **שוחזר ואוחד**: במקום רשימה סטטית (`KNOWN_PROVIDERS`) שצריך לזכור לעדכן, `validate_policy` מקבלת רק ספק שרשום בפועל לפלטפורמה
(`providers/`), ושם שמתוכנן בלבד (`trusted_cloud`, `trusted_local`) נדחה עם "planned but not implemented" וללא נסיגה. המבחן של ypl
(`test_commercial_providers_require_a_workflow_implementation`) נשאר; `apple_developer_id` ו-`ad_hoc` הוסרו ממנו כי מומשו **וחוברו** ל-job של macOS (הוא בוחר לפי ה-policy).

## 6. נושאים נוספים באזור

| נושא | החלטה |
|---|---|
| דינמיקת ספקים (החלטה 12) | `common/provider.py` (registry לפי פלטפורמה), `sign.py` (בחירה לפי policy, `cleanup` תמיד, בלי נסיגה), `providers/{self_signed,ad_hoc,apple_developer_id,remote}.py`; `test_provider_swap.py`. ללא אינטגרציות מסחריות |
| שרשרת אספקה (החלטה 13 / ממצא 17) | `permissions: contents: read` ברירת מחדל והרשאות לכל job, SHA מקובע לכל action ב-workflows קריטיים, `persist-credentials: false` (חוץ מ-checkout שדוחף את העלאת הגרסה), lint `pin`, `audit_workflows.py` |
| `signing_guard.yml` | נתיבי הזיהוי מאוחדים (הסבב + `lib/update/signature` של ypl). הבדיקות של ubuntu **אינן תלויות בתווית `run-ci`** (חדש); Windows/macOS נשארו מאחורי השער. `cryptography` נקבע בגרסה (תלות בדיקה בלבד); `OTZARIA_REQUIRE_GH=1` הופך דילוג על בדיקות `gh` לכשל |
| `configure_repository.py` | אידמפוטנטי, `plan` לא כותב, ריצה חוזרת משלימה כשל חלקי, בדיקות לפני ואחרי; **נוסף:** המתג `SIGNING_USE_PRODUCTION_ENVIRONMENT` נדלק רק אחרי שהסודות קיימים בסביבה; משתנים ישנים מסומנים (לא נמחקים) |
| `setup_fork_test_secrets.sh` | הפך למשפט הפניה (יציאה 2): הוא הגדיר `SIGNING_ENVIRONMENT`/`SIGNING_TEST_FINGERPRINTS_*` ב-fork, ומשתנים אלה כבר אינם נקראים (הזהות המורשית אינה נקבעת ממשתני מאגר). החלופה: `signing_validation` (מפתחות test שנוצרים בריצה, בלי סודות ובלי משתנים) |
| OWNER-ACTIONS | נכתב מחדש בקצרה: חמשת ה-PRs כבר מוזגו; אין עריכת YAML; אין עצירה ידנית של ריצה |
| מחזור חיי מפתחות (החלטה 10, צד השער) | `keyringVersion` במניפסט החתום ובשער, `revokedSubkeys`, `keyring_progress.py` ב-CI, `pin_release_key.py` של ypl (בלי הסרת מפתח האמון האחרון): `test_keyring_lifecycle.py`, `test_owner_scripts.py`. מודל האמון לביטול (אישור מדיניות ביטול על ידי המפתח הראשי הלא-מקוון) ושאלת "מה מובטח אופליין": בצד ה-Dart ובמסמך `update-verification.md` (לא באזור הזה) |

## 7. תיקונים שנמצאו במיזוג עצמו (לא היו בשום צד)

1. הקובץ `attestation-api-response.json` שבסבב נפגם בקידוד (נקודה-מקף `—` בחתימת ה-checkpoint של Rekor הפכה לג'יבריש): `gh` דחה אותו. הוחלף ב-bundle נקי.
2. המיזוג השאיר **שתי** הצהרות `environment:` בכל job (ביטויים שונים): YAML לא תקף. אוחד לביטוי אחד.
3. המיזוג השאיר שני `if:` בשלבי הפרסום, ו-`policy-check` שדולג בריצת בדיקה.
4. `_gpg_path` לא עבד עם ה-gpg של Git for Windows (נתיב `C:/...` נקרא כיחסי): כל בדיקות ה-gpg נכשלו בסביבה המקומית; תוקן בלי לשנות התנהגות בלינוקס/macOS.
5. `check_manifest` דרש `workflowRef` של workflow השחרור גם ב-`signing_e2e_validation.yml`: נוסף פרמטר `workflow_path`.
6. כשהמתג `SIGNING_USE_PRODUCTION_ENVIRONMENT` נוסף ל-`configure_repository.py`, `apply` היה נעצר באמצע (הסודות נראים רק אחרי שהסביבה קיימת): נוספו סבבים.
