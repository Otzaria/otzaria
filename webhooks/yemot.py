"""העלאת הודעת גרסה לשלוחת עדכוני התוכנה בקו אוצריא (ימות המשיח).

השלוחה משמיעה מהקובץ הגבוה למספר הנמוך, ולכן החלק הראשון של ההודעה מקבל
את המספר הגבוה ביותר, ועליו נתלית הכותרת (``NNN-Title.tts``).
"""

import hashlib
import json
import re

BASE_URL = "https://www.call2all.co.il/ym/api/"
CHUNK_SIZE = 2000
TIMEOUT = 60
# 001.tts, וגם 001-Title.tts אם הוא הקובץ האחרון בתיקייה.
NUMBERED_FILE_RE = re.compile(r"^([0-9]+)(?:-Title)?\.[A-Za-z0-9]+$")
INLINE_LINK_RE = re.compile(r"(!?)\[([^\]\n]*)\]\((?:[^()\n]|\([^()\n]*\))*\)")


class YemotError(RuntimeError):
    pass


class TzintukRejected(YemotError):
    pass


def _session(session):
    if session is not None:
        return session
    import requests
    return requests.Session()


def _checked(response, action, rejected=None):
    if rejected and response.status_code in (401, 403):
        raise rejected(f"{action}: HTTP {response.status_code}")
    if response.status_code != 200:
        raise YemotError(f"{action}: HTTP {response.status_code}")
    try:
        body = response.json()
    except ValueError:
        raise YemotError(f"{action}: not JSON") from None
    status = body.get("responseStatus") if isinstance(body, dict) else None
    if rejected and status in ("ERROR", "FORBIDDEN"):
        raise rejected(f"{action}: request rejected")
    if status != "OK":
        raise YemotError(f"{action}: unsuccessful API response")
    return body


def to_speech(markdown: str) -> str:
    """Markdown של יומן השינויים → טקסט להקראה (בלי סימני עיצוב וכתובות)."""
    text = INLINE_LINK_RE.sub(lambda link: "" if link[1] else link[2], markdown)
    text = re.sub(r"<?https?://[^\s<>]+>?", "", text)
    text = re.sub(r"[*`_#]+", "", text)
    lines = []
    for line in text.splitlines():
        line = re.sub(r"^\s*[-•]\s*", "", line).strip()
        if line:
            lines.append(line)
    return "\n".join(lines)


def split_content(content: str, chunk_size: int = CHUNK_SIZE) -> list[str]:
    """חותך בירידת השורה האחרונה שנכנסת; שורה ארוכה מחלק נחתכת באמצע."""
    parts = []
    start = 0
    while len(content) - start > chunk_size:
        end = content.rfind("\n", start + 1, start + chunk_size + 1)
        if end == -1:
            parts.append(content[start:start + chunk_size])
            start += chunk_size
        else:
            parts.append(content[start:end])
            start = end + 1
    parts.append(content[start:])
    return [part for part in (p.strip() for p in parts) if part]


def upload_plan(content: str, title: str, base: int) -> list[tuple[str, str]]:
    """מספור הקבצים להשמעה יורדת: החלק הראשון במספר הגבוה, והכותרת עליו."""
    parts = split_content(content)
    if not parts:
        raise YemotError("the announcement has no content")
    plan, num = [], base
    for chunk in reversed(parts):
        num += 1
        plan.append((str(num).zfill(3), chunk))
    plan.append((f"{str(num).zfill(3)}-Title", title))
    return plan


def get_file_num(token: str, path: str, session=None) -> int:
    session = _session(session)
    response = session.get(
        f"{BASE_URL}GetIVR2DirStats", params={"path": path},
        headers={"authorization": token}, timeout=TIMEOUT,
    )
    body = _checked(response, "GetIVR2DirStats")
    # ניחוש של מספר ההתחלה היה דורס את ההודעות שכבר בשלוחה.
    max_file = body.get("maxFile")
    if body.get("type") != "playfile":
        raise YemotError(f"{path} is not configured for file playback")
    name = max_file.get("name") if isinstance(max_file, dict) and max_file.get("exists") is True else None
    match = NUMBERED_FILE_RE.fullmatch(name) if isinstance(name, str) else None
    if not match:
        raise YemotError(
            f"GetIVR2DirStats: no numbered file in {path}; verify the folder before retrying"
        )
    return int(match.group(1))


def get_text(token, what, session):
    response = session.get(
        f"{BASE_URL}GetTextFile", params={"what": what},
        headers={"authorization": token}, timeout=TIMEOUT,
    )
    action = f"GetTextFile {what.rsplit('/', 1)[-1]}"
    body = _checked(response, action)
    contents = body.get("contents")
    if not isinstance(contents, str):
        raise YemotError(f"{action}: missing contents")
    return contents


def check_playback_order(token, path, session):
    contents = get_text(token, f"{path}/ext.ini", session)
    order = re.findall(r"^\s*start\s*=([^\r\n]*)", contents, re.MULTILINE)
    if any(value.strip() != "max" for value in order):
        raise YemotError(f"{path} is not configured for descending playback")


def send_to_yemot(content: str, token: str, path: str, file_name: str, session=None):
    data = {"token": token, "what": f"{path}/{file_name}.tts", "contents": content}
    response = _session(session).post(f"{BASE_URL}UploadTextFile", data=data, timeout=TIMEOUT)
    _checked(response, f"UploadTextFile {file_name}")


def upload_announcement(content, title, token, path, progress, save, session=None):
    """ממשיך תוכנית העלאה שנשמרה בניסיון הקודם של אותה ריצה."""
    session = _session(session)
    highest = get_file_num(token, path, session)
    check_playback_order(token, path, session)
    if "base" not in progress:
        progress.update(base=highest, uploaded=0, title=False)
    base = progress["base"]
    plan = upload_plan(content, title, base)
    uploaded = progress["uploaded"]
    if type(uploaded) is not int or not 0 <= uploaded < len(plan):
        raise YemotError("invalid upload progress")
    if progress["title"] and uploaded != len(plan) - 1:
        raise YemotError("saved title is missing completed audio")
    digest = hashlib.sha256(json.dumps(plan).encode()).hexdigest()
    if progress.get("plan", digest) != digest:
        raise YemotError("saved upload plan differs from this announcement")
    # גם אם תשובת ההעלאה אבדה, רק הקובץ הבא עשוי להופיע מעבר למונה השמור.
    if not base + uploaded <= highest <= base + min(uploaded + 1, len(plan) - 1):
        raise YemotError("line contents changed; check the numbered files before retrying")
    if highest > base + uploaded:
        name, text = plan[uploaded]
        if get_text(token, f"{path}/{name}.tts", session) != text:
            raise YemotError(f"new file {name}.tts does not match the saved plan")
        uploaded += 1
        progress["uploaded"] = uploaded
    progress["plan"] = digest
    save()
    title_name, title_text = plan[-1]
    if progress["title"]:
        if get_text(token, f"{path}/{title_name}.tts", session) != title_text:
            raise YemotError("line title no longer matches the saved announcement")
        return
    for file_name, text in plan[uploaded:-1]:
        send_to_yemot(text, token, path, file_name, session)
        progress["uploaded"] += 1
        save()
    send_to_yemot(title_text, token, path, title_name, session)
    progress["title"] = True
    save()


def send_tzintuk(token, list_name, caller_id, session=None):
    response = _session(session).post(
        f"{BASE_URL}RunTzintuk", timeout=TIMEOUT,
        json={"token": token, "phones": "tzl:", "tzintukLists": [list_name],
              "callerId": caller_id, "TzintukTimeOut": 16},
    )
    result = _checked(response, "RunTzintuk", rejected=TzintukRejected)
    count = result.get("callsCount")
    if type(count) is int and count == 0:
        raise TzintukRejected("RunTzintuk: no calls were placed")
    if type(count) is not int or count < 0 or result.get("errors") not in ({}, []):
        raise YemotError("RunTzintuk: partial or unconfirmed result")
