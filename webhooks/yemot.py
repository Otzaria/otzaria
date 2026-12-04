"""העלאת הודעת גרסה לשלוחת עדכוני התוכנה בקו אוצריא (ימות המשיח).

השלוחה משמיעה מהקובץ הגבוה למספר הנמוך, ולכן החלק הראשון של ההודעה מקבל
את המספר הגבוה ביותר, ועליו נתלית הכותרת (``NNN-Title.tts``).
"""

import re

BASE_URL = "https://www.call2all.co.il/ym/api/"
CHUNK_SIZE = 2000
TIMEOUT = 60
# 001.tts, וגם 001-Title.tts אם הוא הקובץ האחרון בתיקייה.
NUMBERED_FILE_RE = re.compile(r"^([0-9]+)(?:-Title)?\.[A-Za-z0-9]+$")


class YemotError(RuntimeError):
    pass


def _session(session):
    if session is not None:
        return session
    import requests
    return requests.Session()


def _checked(response, action):
    # כל קריאה לימות עונה JSON עם responseStatus; כל מה שאינו OK הוא כשל.
    if response.status_code != 200:
        raise YemotError(f"{action}: HTTP {response.status_code}: {response.text[:200]!r}")
    try:
        body = response.json()
    except ValueError:
        raise YemotError(f"{action}: not JSON: {response.text[:200]!r}") from None
    if not isinstance(body, dict) or body.get("responseStatus") != "OK":
        raise YemotError(f"{action}: {body!r}"[:500])
    return body


def to_speech(markdown: str) -> str:
    """Markdown של יומן השינויים → טקסט להקראה (בלי סימני עיצוב וכתובות)."""
    text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", markdown)
    text = re.sub(r"https?://\S+", "", text)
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
    response = _session(session).get(
        f"{BASE_URL}GetIVR2DirStats", params={"token": token, "path": path}, timeout=TIMEOUT
    )
    body = _checked(response, "GetIVR2DirStats")
    # ניחוש של מספר ההתחלה היה דורס את ההודעות שכבר בשלוחה.
    max_file = body.get("maxFile")
    name = max_file.get("name") if isinstance(max_file, dict) else None
    match = NUMBERED_FILE_RE.fullmatch(name) if isinstance(name, str) else None
    if not match:
        raise YemotError(
            f"GetIVR2DirStats: no numbered file in {path} (maxFile={max_file!r}); refusing to "
            "guess where numbering continues — an empty folder must be seeded by hand"
        )
    return int(match.group(1))


def get_text(token: str, what: str, session=None) -> str | None:
    """תוכן קובץ טקסט בשלוחה, או None אם אינו קיים."""
    response = _session(session).get(
        f"{BASE_URL}GetTextFile", params={"token": token, "what": what}, timeout=TIMEOUT
    )
    try:
        body = _checked(response, f"GetTextFile {what}")
    except YemotError:
        return None
    contents = body.get("contents")
    return contents if isinstance(contents, str) else None


def send_to_yemot(content: str, token: str, path: str, file_name: str, session=None):
    data = {"token": token, "what": f"{path}/{file_name}.tts", "contents": content}
    response = _session(session).post(f"{BASE_URL}UploadTextFile", data=data, timeout=TIMEOUT)
    _checked(response, f"UploadTextFile {file_name}")


def upload_announcement(content: str, title: str, key: str, token: str, path: str,
                        session=None) -> bool:
    """מעלה את ההודעה לשלוחה. מחזיר False אם כותרת ההודעה האחרונה כבר מסתיימת ב-
    `key` (הרצה חוזרת של אותה גרסה), כדי שלא תעלה הודעה כפולה ולא יישלח צינתוק שני."""
    session = _session(session)
    base = get_file_num(token, path, session)
    last_title = get_text(token, f"{path}/{str(base).zfill(3)}-Title.tts", session)
    # הכותרת מסתיימת בגרסה, כך ש-0.9.9 אינו נחשב כפילות של 0.9.98.
    if last_title is not None and last_title.strip().endswith(key):
        return False
    for file_name, text in upload_plan(content, title, base):
        send_to_yemot(text, token, path, file_name, session)
    return True
