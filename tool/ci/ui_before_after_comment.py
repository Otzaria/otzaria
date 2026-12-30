"""Builds the PR comment of the UI before/after workflow from its manifest.

  python tool/ci/ui_before_after_comment.py --archive FILE --attempt N \
      --run-url URL --out FILE

The manifest comes from a run of pull request code, so it is untrusted data:
only names matching NAME_PATTERN, known statuses and numbers are used.
Prints `notable=true|false` (false: nothing to report, so no new comment).
The comment is written to --out.
"""
import argparse
import json
import re
from pathlib import Path
from zipfile import BadZipFile, ZipFile

MARKER = "<!-- ui-before-after -->"
NAME_PATTERN = re.compile(r"[A-Za-z0-9_.\-/]{1,120}")
STATUSES = {"changed": "השתנה", "added": "נוסף", "removed": "הוסר"}
MAX_ROWS = 60
MAX_ARCHIVE_BYTES = 65536


def clean_changes(manifest):
    rows = []
    changes = manifest.get("changes")
    for change in changes if isinstance(changes, list) else []:
        if not isinstance(change, dict):
            continue
        name, status, percent = change.get("name"), change.get("status"), change.get("diff_percent")
        if not isinstance(name, str) or not NAME_PATTERN.fullmatch(name):
            continue
        if not isinstance(status, str) or status not in STATUSES:
            continue
        if isinstance(percent, bool) or not isinstance(percent, (int, float)) or not 0 <= percent <= 100:
            percent = None
        rows.append((name, status, percent))
    return rows


def build_comment(manifest, render_ok, run_url, attempt):
    lines = [MARKER, "### 🖼️ שינויי ממשק: לפני / אחרי", ""]
    if not render_ok:
        lines += ["רינדור ה-goldens נכשל, ולכן אין השוואה. פרטים בריצה: " + run_url]
        return "\n".join(lines) + "\n", True
    rows = clean_changes(manifest)
    unchanged = manifest.get("unchanged")
    if type(unchanged) is not int or not 0 <= unchanged <= MAX_ARCHIVE_BYTES:
        unchanged = 0
    if not rows:
        lines += [f"לא זוהה שינוי חזותי ב-{unchanged} תמונות הייחוס של רכיבי הממשק (Windows)."]
        return "\n".join(lines) + "\n", False
    lines += [f"זוהו {len(rows)} שינויים בתמונות הייחוס של רכיבי הממשק (Windows); {unchanged} תמונות לא השתנו.", "",
              "| תמונה | סטטוס | פיקסלים שונים |", "| --- | --- | --- |"]
    for name, status, percent in rows[:MAX_ROWS]:
        shown = "—" if percent is None else f"{percent:g}%"
        lines.append(f"| `{name}` | {STATUSES[status]} | {shown} |")
    if len(rows) > MAX_ROWS:
        lines += ["", f"מוצגים {MAX_ROWS} מתוך {len(rows)} שינויים."]
    if manifest.get("truncated") is True:
        lines += ["", "חלק מהשינויים נכללים ברשימה בלי תמונה, בגלל מגבלת הכמות."]
    lines += ["", f"📎 [הצילומים כ-artifact]({run_url}#artifacts): `ui-before-after-images-{attempt}` (קובץ tar, כל תמונה מציגה "
              "לפני | אחרי | הפרש).",
              "", "<sub>ההשוואה מכסה רק רכיבים שיש להם golden ב-`test/goldens/`. שינוי במסך שאין לו golden לא יופיע כאן.</sub>"]
    return "\n".join(lines) + "\n", True


def read_report(path):
    if path.stat().st_size > MAX_ARCHIVE_BYTES:
        raise ValueError("Report archive is too large")
    with ZipFile(path) as archive:
        # Read only the expected members, without extracting anything to disk.
        members = archive.namelist()
        if sorted(members) not in (["render-outcome.txt"], ["manifest.json", "render-outcome.txt"]):
            raise ValueError("Unexpected report archive members")
        if archive.getinfo("render-outcome.txt").file_size > 16:
            raise ValueError("Render outcome is too large")
        outcome = archive.read("render-outcome.txt").decode("utf-8").strip()
        if outcome == "failure":
            return {}, False
        if outcome != "success" or "manifest.json" not in members:
            raise ValueError("Missing report")
        if archive.getinfo("manifest.json").file_size > MAX_ARCHIVE_BYTES:
            raise ValueError("Report manifest is too large")
        manifest = json.loads(archive.read("manifest.json"))
        if not isinstance(manifest, dict) or not isinstance(manifest.get("changes"), list):
            raise ValueError("Invalid report manifest")
        return manifest, True


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--archive", required=True, type=Path)
    parser.add_argument("--attempt", required=True, type=int)
    parser.add_argument("--run-url", required=True)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()
    try:
        manifest, render_ok = read_report(args.archive)
    except (BadZipFile, OSError, RuntimeError, ValueError):
        parser.exit(1, "Invalid UI before/after report archive.\n")
    body, notable = build_comment(manifest, render_ok, args.run_url, args.attempt)
    args.out.write_text(body, encoding="utf-8")
    print(f"notable={str(notable).lower()}")


if __name__ == "__main__":
    main()
