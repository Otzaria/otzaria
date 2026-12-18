"""Builds the PR comment of the UI before/after workflow from its manifest.

  python tool/ci/ui_before_after_comment.py --manifest FILE --outcome FILE \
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

MARKER = "<!-- ui-before-after -->"
NAME_PATTERN = re.compile(r"[A-Za-z0-9_.\-/]{1,120}")
STATUSES = {"changed": "השתנה", "added": "נוסף", "removed": "הוסר"}
MAX_ROWS = 60


def clean_changes(manifest):
    rows = []
    for change in manifest.get("changes", [])[:MAX_ROWS]:
        if not isinstance(change, dict):
            continue
        name, status, percent = change.get("name"), change.get("status"), change.get("diff_percent")
        if not isinstance(name, str) or not NAME_PATTERN.fullmatch(name) or status not in STATUSES:
            continue
        if isinstance(percent, bool) or not isinstance(percent, (int, float)) or not 0 <= percent <= 100:
            percent = None
        rows.append((name, status, percent))
    return rows


def build_comment(manifest, render_ok, run_url):
    lines = [MARKER, "### 🖼️ שינויי ממשק: לפני / אחרי", ""]
    if not render_ok:
        lines += ["רינדור ה-goldens נכשל, ולכן אין השוואה. פרטים בריצה: " + run_url]
        return "\n".join(lines) + "\n", True
    rows = clean_changes(manifest)
    unchanged = manifest.get("unchanged") if isinstance(manifest.get("unchanged"), int) else 0
    if not rows:
        lines += [f"לא זוהה שינוי חזותי ב-{unchanged} תמונות הייחוס של רכיבי הממשק (Windows)."]
        return "\n".join(lines) + "\n", False
    lines += [f"זוהו {len(rows)} שינויים בתמונות הייחוס של רכיבי הממשק (Windows); {unchanged} תמונות לא השתנו.", "",
              "| תמונה | סטטוס | פיקסלים שונים |", "| --- | --- | --- |"]
    for name, status, percent in rows:
        shown = "—" if percent is None else f"{percent:g}%"
        lines.append(f"| `{name}` | {STATUSES[status]} | {shown} |")
    if manifest.get("truncated") is True:
        lines += ["", "חלק מהשינויים נכללים ברשימה בלי תמונה, בגלל מגבלת הכמות."]
    lines += ["", f"📎 [הצילומים כ-artifact]({run_url}#artifacts): `ui-before-after-images` (קובץ tar, כל תמונה מציגה "
              "לפני | אחרי | הפרש).",
              "", "<sub>ההשוואה מכסה רק רכיבים שיש להם golden ב-`test/goldens/`. שינוי במסך שאין לו golden לא יופיע כאן.</sub>"]
    return "\n".join(lines) + "\n", True


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--manifest", required=True)
    parser.add_argument("--outcome", required=True)
    parser.add_argument("--run-url", required=True)
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    outcome = Path(args.outcome).read_text(encoding="utf-8").strip()
    manifest = {}
    if Path(args.manifest).is_file():
        try:
            loaded = json.loads(Path(args.manifest).read_text(encoding="utf-8"))
            manifest = loaded if isinstance(loaded, dict) else {}
        except ValueError:
            manifest = {}
    body, notable = build_comment(manifest, outcome == "success", args.run_url)
    Path(args.out).write_text(body, encoding="utf-8")
    print(f"notable={str(notable).lower()}")


if __name__ == "__main__":
    main()
