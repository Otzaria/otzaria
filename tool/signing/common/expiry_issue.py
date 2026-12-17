"""Maintain the signing owners' single renewal issue from public production key metadata."""
from __future__ import annotations

import json
import os
import subprocess
from datetime import date

from .key_expiry import DEFAULT_KEYRING
from .keyring import load_keyring
from .policy import load_policy

OWNERS = ["palmoni5", "Y-PLONI"]
TITLE = "חידוש מפתחות החתימה של אוצריא"
MARKER = "<!-- otzaria-production-signing-renewal -->"


def renewal_body(keys, today, horizon):
    due = sorted(
        (key["notAfter"], key["purpose"], key["id"])
        for key in keys
        if key["status"] == "active" and key["environment"] == "production" and key.get("notAfter")
        and (date.fromisoformat(key["notAfter"]) - today).days <= horizon
    )
    if not due:
        return ""
    rows = [f"| {expires} | `{purpose}` | `{name}` |" for expires, purpose, name in due]
    return "\n".join([
        MARKER, "", "@palmoni5 @Y-PLONI", "",
        "יש לחדש את המפתחות הבאים כדי שחתימת ההפצות תמשיך לפעול. הטבלה כוללת גם מפתחות שכבר פג תוקפם.",
        "", "| תוקף עד (UTC) | שימוש | מזהה |", "| --- | --- | --- |", *rows, "",
        "ראו את ההוראות השמורות בהיסטוריית המאגר: [ניהול מפתחות](https://github.com/Otzaria/otzaria/blob/aa2dcb38d1970f237697fbb46bd62a515d526022/docs/security/key-management.md) ו[חידוש והחלפה](https://github.com/Otzaria/otzaria/blob/aa2dcb38d1970f237697fbb46bd62a515d526022/docs/security/incident-response.md). "
        "אחרי עדכון המפתחות הפעילים בסביבה ובמאגר, הריצו את בדיקת החתימה. "
        "המעקב ייסגר כשהבדיקה התקופתית הבאה תמצא שכל התאריכים מחוץ לטווח ההתראה.",
    ])


def maintain(issues, body, save):
    target = next((item for item in issues if (item.get("body") or "").startswith(MARKER)), None)
    if not body:
        if target and target["state"] == "open":
            save(target["number"], {"state": "closed", "state_reason": "completed"})
        return
    if target is None:
        save(None, {"title": TITLE, "body": body, "assignees": OWNERS})
        return
    updates = {}
    if target["state"] == "closed":
        updates["state"] = "open"
    if target["body"] != body:
        updates["body"] = body
    if updates:
        save(target["number"], updates)


def main():
    repo = os.environ["GITHUB_REPOSITORY"]
    if repo.lower() != "otzaria/otzaria":
        raise ValueError("The renewal tracker belongs to the official repository")
    endpoint = f"repos/{repo}/issues"
    # listForRepo also returns pull requests. Filter each page before retaining results.
    select = ('.[] | select(has("pull_request") | not) | select(.user.login == "github-actions[bot]")'
              f' | select((.body // "") | startswith({json.dumps(MARKER)})) | {{number, state, body}}')
    matches = subprocess.check_output([
        "gh", "api", "--paginate", endpoint + "?state=all&creator=github-actions%5Bbot%5D&per_page=100",
        "--jq", select,
    ], text=True)
    issues = (json.loads(line) for line in matches.splitlines())

    def save(number, fields):
        path = endpoint if number is None else f"{endpoint}/{number}"
        subprocess.run(["gh", "api", "--method", "POST" if number is None else "PATCH",
                        path, "--input", "-", "--silent"], input=json.dumps(fields), text=True, check=True)

    keys = load_keyring(DEFAULT_KEYRING)["keys"]
    horizon = max(load_policy(require_implemented=False)["expiryWarningDays"])
    maintain(issues, renewal_body(keys, date.today(), horizon), save)


if __name__ == "__main__":
    main()
