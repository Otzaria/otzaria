"""משגר את build-library-index.yml שב-SeforimLibrary לגרסה שפורסמה כ-Latest.

האינדקס והווקטורים שמתפרסמים למשתמשים נבנים תמיד לגרסה האחרונה שפורסמה
(GET /releases/latest). שני מצבים:

  --otzaria-sha <sha> [--run-id <id>]
      ריצת שחרור שזה עתה פרסמה Latest: משגר לקומיט הבנייה ולריצה הזו.
  --published-tag <tag>
      אירוע release: published (פרסום ידני): משגר רק אם התג הוא Latest עכשיו,
      לקומיט שלו — target_commitish כשהוא SHA מלא, ואחרת הקומיט שהתג מצביע עליו.

release_tag נשאר ריק: SeforimLibrary בונה ל-DB release האחרון, ובעצמו מחליט אם
הקומיט הוא "released" (השמות הקבועים) או "candidate" (-s<schema>). שיגור כפול
אינו מזיק — הבנייה שם מדלגת כשהאינדקס כבר קיים לאותו קומיט ולאותו DB.
"""

import argparse
import json
import os
import re
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.parse import quote
from urllib.request import Request, urlopen


TARGET_REPOSITORY = "Otzaria/SeforimLibrary"
TARGET_WORKFLOW = "build-library-index.yml"
TARGET_REF = "otzaria"
WORKFLOW_URL = f"https://github.com/{TARGET_REPOSITORY}/actions/workflows/{TARGET_WORKFLOW}"
_SHA = re.compile(r"[0-9a-f]{40}")
RETRY_DELAYS = (10, 30, 60)


class DispatchError(Exception):
    pass


def api(path, *, token, method="GET", data=None, sleep=time.sleep, opener=urlopen):
    """בקשה ל-API של GitHub: ניסיון חוזר על 5xx ועל תקלת רשת, כשל מיידי על 4xx."""
    headers = {
        "Accept": "application/vnd.github+json",
        "User-Agent": "Otzaria-release",
        "X-GitHub-Api-Version": "2022-11-28",
    }
    if token:
        headers["Authorization"] = f"Bearer {token}"
    body = None
    if data is not None:
        headers["Content-Type"] = "application/json"
        body = json.dumps(data).encode()
    url = f"https://api.github.com/{path}"
    for attempt in range(len(RETRY_DELAYS) + 1):
        try:
            with opener(Request(url, data=body, headers=headers, method=method), timeout=30) as response:
                payload = response.read()
                return json.loads(payload) if payload else None
        except HTTPError as error:
            detail = error.read().decode("utf-8", "replace").strip()
            error.close()
            if error.code < 500:
                raise DispatchError(f"{method} {url} failed with HTTP {error.code}: {detail}") from None
            problem = f"HTTP {error.code}: {detail}"
        except (URLError, TimeoutError, ConnectionError) as error:
            problem = str(getattr(error, "reason", error))
        if attempt == len(RETRY_DELAYS):
            raise DispatchError(f"{method} {url} failed after {attempt + 1} attempts: {problem}")
        delay = RETRY_DELAYS[attempt]
        print(f"::warning::{method} {url}: {problem} — retrying in {delay}s", flush=True)
        sleep(delay)


def released_commit(release, *, token, repository, **request):
    """הקומיט של release: target_commitish כשהוא SHA מלא, אחרת הקומיט של התג."""
    target = release.get("target_commitish") or ""
    if _SHA.fullmatch(target):
        return target
    commit = api(f"repos/{repository}/commits/{quote(release['tag_name'], safe='')}", token=token, **request)
    sha = (commit or {}).get("sha", "")
    if not _SHA.fullmatch(sha):
        raise DispatchError(f"cannot resolve the commit of tag {release['tag_name']}")
    return sha


def dispatch(sha, run_id, *, token, **request):
    inputs = {"otzaria_ref": sha}
    if run_id:
        inputs["otzaria_run_id"] = str(run_id)
    api(
        f"repos/{TARGET_REPOSITORY}/actions/workflows/{TARGET_WORKFLOW}/dispatches",
        token=token, method="POST", data={"ref": TARGET_REF, "inputs": inputs}, **request,
    )
    return inputs


def summary(lines):
    path = os.getenv("GITHUB_STEP_SUMMARY")
    if path:
        with open(path, "a", encoding="utf-8") as handle:
            handle.write("\n".join(["### Library index for the published release", "", *lines, ""]))


def run(args, env, **request):
    dispatch_token = env.get("SEFORIM_LIBRARY_DISPATCH_TOKEN", "")
    read_token = env.get("GH_TOKEN") or env.get("GITHUB_TOKEN") or ""
    repository = env.get("GITHUB_REPOSITORY", "Otzaria/otzaria")
    lines = []
    if args.published_tag:
        latest = api(f"repos/{repository}/releases/latest", token=read_token, **request)
        latest_tag = (latest or {}).get("tag_name")
        if latest_tag != args.published_tag:
            message = f"Release {args.published_tag} is not Latest (Latest is {latest_tag}); no index build is needed."
            print(message)
            summary([f"- {message}"])
            return None
        sha = released_commit(latest, token=read_token, repository=repository, **request)
        lines.append(f"- Release `{args.published_tag}` is Latest; commit `{sha}`")
    else:
        sha = args.otzaria_sha
        if not _SHA.fullmatch(sha or ""):
            raise DispatchError(f"--otzaria-sha must be a full commit SHA, got {sha!r}")
        lines.append(f"- Build commit `{sha}`" + (f", run {args.run_id}" if args.run_id else ""))
    if not dispatch_token:
        raise DispatchError(
            f"SEFORIM_LIBRARY_DISPATCH_TOKEN is not set — dispatch {TARGET_WORKFLOW} in {TARGET_REPOSITORY} "
            f"manually with otzaria_ref={sha}"
        )
    # ריצת אירוע release אינה בונה דבר, ולכן אין לה ארטיפקטים לתת לבנייה שם.
    run_id = None if args.published_tag else args.run_id
    inputs = dispatch(sha, run_id, token=dispatch_token, **request)
    shown = ", ".join(f"{key}={value}" for key, value in inputs.items())
    print(f"::notice::Dispatched {TARGET_WORKFLOW} in {TARGET_REPOSITORY} ({shown}): {WORKFLOW_URL}")
    lines += [
        f"- Dispatched [`{TARGET_WORKFLOW}`]({WORKFLOW_URL}) on `{TARGET_REF}` with {shown}",
        "- `release_tag` is empty: the latest SeforimLibrary DB release.",
    ]
    summary(lines)
    return inputs


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--otzaria-sha")
    mode.add_argument("--published-tag")
    parser.add_argument("--run-id", default="")
    args = parser.parse_args(argv)
    try:
        run(args, os.environ)
    except DispatchError as error:
        print(f"::error::{error}", file=sys.stderr)
        summary([f"- **Failed:** {error}"])
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
