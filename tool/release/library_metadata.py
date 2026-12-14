#!/usr/bin/env python3
"""Signed library metadata document (`otzaria-library-metadata.json` + detached OpenPGP signature).

Replaces re-signing the permanent release manifest: what changes after a build (the library release
tag and the semantic components) lives in one small document that is issued by a dedicated ledger
repository, one immutable release per issuance.

    library_metadata.py content --manifest otzaria-release-manifest.json     # -> {libraryReleaseTag, components}
    library_metadata.py plan    --latest latest.json --content content.json  # issue or not, and why
    library_metadata.py build   --app-dir DIR --app-tag TAG --sequence N --content content.json --out FILE
    library_metadata.py sign    FILE                                         # env: RELEASE_GPG_PRIVATE_SUBKEY
    library_metadata.py verify  --document FILE --key-file KEY --sums SHA256SUMS --sums-key-file KEY \\
                                --manifest otzaria-release-manifest.json --app-tag TAG [--state FILE] [--offline]

The trust roots are the existing ones (the keyring's `release-manifest` key, `revokedSubkeys`): there is
no new anchor and no new role. The same rules are implemented in lib/update/signature/library_metadata.dart
and both are tested against the same fixtures (test/update/signature/fixtures/library_metadata).
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import sys
import tempfile
import threading
from contextlib import contextmanager
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from signing.common.provider import SigningError, normalize_fingerprint
from signing.providers.openpgp import OpenPgpProvider
from signing.release import assets as A
from signing.release import sums as S

SCHEMA_VERSION = 1
PROJECT = "Otzaria"
REPOSITORY = "Otzaria/otzaria"
METADATA_NAME = "otzaria-library-metadata.json"
MAX_DOCUMENT_BYTES = 1024 * 1024
MAX_COMPONENTS = 10000
MAX_SEQUENCE = 2**53 - 1
DEFAULT_LIFETIME = timedelta(days=14)
MAX_LIFETIME = timedelta(days=30)
FUTURE_SKEW = timedelta(hours=24)
RENEW_WITHIN = timedelta(days=5)
SEMANTIC_TYPES = frozenset({"semantic-model", "semantic-vectors"})

FIELDS = frozenset({
    "schemaVersion", "project", "repository", "appReleaseTag", "appSha256sumsDigest", "permanentManifestDigest",
    "sequence", "issuedAt", "notAfter", "contentDigest", "libraryReleaseTag", "components"})
TAG = re.compile(r"[A-Za-z0-9._+-]{1,128}")
ISSUANCE_TAG = re.compile(r"meta-([0-9a-f]{64})-([0-9a-f]{64})-([1-9][0-9]{0,15})")
SHA256 = re.compile(r"[0-9a-f]{64}")
TIMESTAMP = re.compile(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z")


class Rejected(Exception):
    """The document must not be used and the stored state must not change. `code` is stable and shared with Dart."""

    def __init__(self, code: str, detail: str = ""):
        super().__init__(f"{code}: {detail}" if detail else code)
        self.code, self.detail = code, detail


# --- canonical JSON ---------------------------------------------------------------------------

_SHORT = {"\b": "\\b", "\f": "\\f", "\n": "\\n", "\r": "\\r", "\t": "\\t", '"': '\\"', "\\": "\\\\"}


def _string(value: str) -> str:
    out = ['"']
    for char in value:
        if char in _SHORT:
            out.append(_SHORT[char])
        elif ord(char) < 0x20:
            out.append("\\u%04x" % ord(char))
        else:
            out.append(char)
    out.append('"')
    return "".join(out)


def _canonical(value) -> str:
    if value is None:
        return "null"
    if value is True:
        return "true"
    if value is False:
        return "false"
    if isinstance(value, int):
        return str(value)
    if isinstance(value, float):
        raise ValueError("floating point numbers are not allowed in the canonical form")
    if isinstance(value, str):
        return _string(value)
    if isinstance(value, (list, tuple)):
        return "[" + ",".join(_canonical(v) for v in value) + "]"
    if isinstance(value, dict):
        if not all(isinstance(k, str) for k in value):
            raise ValueError("object keys must be strings")
        return "{" + ",".join(_string(k) + ":" + _canonical(value[k]) for k in sorted(value)) + "}"
    raise ValueError(f"cannot encode {type(value).__name__}")


def canonical(value) -> bytes:
    """Sorted keys (by code point), UTF-8, no whitespace, integers only."""
    return _canonical(value).encode("utf-8")


def content_digest(library_release_tag: str, components: list) -> str:
    return hashlib.sha256(canonical({"libraryReleaseTag": library_release_tag, "components": components})).hexdigest()


def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _scope_tag(tag: str) -> str:
    if not isinstance(tag, str) or TAG.fullmatch(tag) is None:
        raise ValueError("a metadata scope needs an exact application and library release tag")
    return tag


def app_scope_prefix(app_tag: str) -> str:
    return f"meta-{sha256_hex(_scope_tag(app_tag).encode('utf-8'))}-"


def scope_prefix(app_tag: str, library_tag: str) -> str:
    return app_scope_prefix(app_tag) + sha256_hex(_scope_tag(library_tag).encode('utf-8')) + "-"


def issuance_tag(app_tag: str, library_tag: str, sequence: int) -> str:
    if type(sequence) is not int or not 1 <= sequence <= MAX_SEQUENCE:
        raise ValueError("sequence must be a positive safe integer")
    return scope_prefix(app_tag, library_tag) + str(sequence)


def parse_issuance_tag(tag: str):
    match = ISSUANCE_TAG.fullmatch(tag) if isinstance(tag, str) else None
    if match is None or int(match[3]) > MAX_SEQUENCE:
        return None
    return match[1], match[2], int(match[3])


def scope_key(app_tag: str, library_tag: str) -> str:
    return _scope_tag(app_tag) + "/" + _scope_tag(library_tag)


def state_for_scope(states: dict, app_tag: str, library_tag: str) -> dict | None:
    records = [states["releases"].get(key) for key in (app_tag, scope_key(app_tag, library_tag))]
    records = [record for record in records if record is not None]
    if not records:
        return None
    latest = max(records, key=lambda record: record["sequence"])
    if any(record["sequence"] == latest["sequence"] and any(
               record[key] != latest[key] for key in ("documentDigest", "contentDigest", "notAfter"))
           for record in records):
        raise Rejected("equivocation", "the scoped and migration state disagree at the same sequence")
    return dict(latest, highWaterIssuedAt=max(record["highWaterIssuedAt"] for record in records))


def _time(value: datetime) -> str:
    return value.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _parse_time(value: str) -> datetime:
    return datetime.strptime(value, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)


# --- document -----------------------------------------------------------------------------------

def build_document(*, app_tag: str, sums: bytes, manifest: bytes, sequence: int, issued_at: datetime,
                   library_release_tag: str, components: list, lifetime: timedelta = DEFAULT_LIFETIME) -> bytes:
    if not timedelta(0) < lifetime <= MAX_LIFETIME:
        raise ValueError("the lifetime must be positive and at most 30 days")
    document = {
        "schemaVersion": SCHEMA_VERSION, "project": PROJECT, "repository": REPOSITORY, "appReleaseTag": app_tag,
        "appSha256sumsDigest": sha256_hex(sums), "permanentManifestDigest": sha256_hex(manifest),
        "sequence": sequence, "issuedAt": _time(issued_at), "notAfter": _time(issued_at + lifetime),
        "contentDigest": content_digest(library_release_tag, components),
        "libraryReleaseTag": library_release_tag, "components": components}
    data = canonical(document)
    parse_document(data)
    return data


def _no_duplicates(pairs):
    keys = [k for k, _ in pairs]
    if len(set(keys)) != len(keys):
        raise Rejected("malformed", "duplicate object key")
    return dict(pairs)


def _refuse_float(text):
    raise Rejected("malformed", "floating point number")


def parse_document(data: bytes) -> dict:
    if len(data) > MAX_DOCUMENT_BYTES:
        raise Rejected("malformed", "the document is too large")
    try:
        document = json.loads(data.decode("utf-8"), object_pairs_hook=_no_duplicates,
                              parse_float=_refuse_float, parse_constant=_refuse_float)
    except (UnicodeDecodeError, ValueError) as error:
        if isinstance(error, Rejected):
            raise
        raise Rejected("malformed", f"unreadable document: {error}")
    if not isinstance(document, dict) or set(document) != FIELDS:
        raise Rejected("malformed", "unexpected set of fields")

    def check(name, ok):
        if not ok(document[name]):
            raise Rejected("malformed", f"invalid {name}")

    def integer(v):
        return type(v) is int
    check("schemaVersion", lambda v: integer(v) and v == SCHEMA_VERSION)
    for name in ("project", "repository"):
        check(name, lambda v: isinstance(v, str))
    for name in ("appReleaseTag", "libraryReleaseTag"):
        check(name, lambda v: isinstance(v, str) and TAG.fullmatch(v) is not None)
    for name in ("appSha256sumsDigest", "permanentManifestDigest", "contentDigest"):
        check(name, lambda v: isinstance(v, str) and SHA256.fullmatch(v) is not None)
    check("sequence", lambda v: integer(v) and 1 <= v <= MAX_SEQUENCE)
    for name in ("issuedAt", "notAfter"):
        check(name, lambda v: isinstance(v, str) and TIMESTAMP.fullmatch(v) is not None)
    check("components", lambda v: isinstance(v, list) and len(v) <= MAX_COMPONENTS and all(isinstance(c, dict) for c in v))
    try:
        _parse_time(document["issuedAt"]), _parse_time(document["notAfter"])
        if canonical(document) != data:
            raise Rejected("malformed", "the document is not in canonical form")
    except ValueError as error:
        raise Rejected("malformed", str(error))
    return document


# --- ordering, clock and expiry rules (3.4) -----------------------------------------------------

@dataclass(frozen=True)
class Verdict:
    """result: accepted | ignored. `state` is the new client state for the release, or None for "unchanged on disk"."""
    result: str
    kind: str | None = None          # first | unchanged | renewal | update
    code: str | None = None          # ignored: expired
    freshness: str | None = None     # fresh | unverified-offline | stale-offline
    allow_automatic_update: bool = False
    warning: str | None = None
    state: dict | None = None

    def as_json(self) -> dict:
        return {"result": self.result, "kind": self.kind, "code": self.code, "freshness": self.freshness,
                "allowAutomaticUpdate": self.allow_automatic_update, "warning": self.warning, "state": self.state}


STALE_WARNING = "the library metadata has expired and may not be current; the offline copy is shown, nothing is refreshed"


def evaluate(document: dict, document_digest: str, state: dict | None, *, now: datetime, offline: bool = False,
             minimum_sequence: int = 0) -> Verdict:
    """The rules for an authenticated, bound document. Raises Rejected; never mutates `state`."""
    issued, not_after = _parse_time(document["issuedAt"]), _parse_time(document["notAfter"])
    if not timedelta(0) < not_after - issued <= MAX_LIFETIME:
        raise Rejected("lifetime", "notAfter - issuedAt must be positive and at most 30 days")
    high_water = _parse_time(state["highWaterIssuedAt"]) if state else None
    effective_now = max(now, high_water) if high_water else now
    if issued > effective_now + FUTURE_SKEW:
        raise Rejected("future-issued-at", "issuedAt is more than 24 hours ahead")
    sequence = document["sequence"]
    if sequence < minimum_sequence:
        raise Rejected("below-floor", f"sequence {sequence} is below the built-in minimum {minimum_sequence}")
    kind = "first"
    if state is not None:
        if sequence < state["sequence"]:
            raise Rejected("rollback", f"sequence {sequence} is lower than the accepted {state['sequence']}")
        if sequence == state["sequence"]:
            if document_digest != state["documentDigest"]:
                raise Rejected("equivocation", f"two different documents carry sequence {sequence}")
            kind = "unchanged"
        else:
            kind = "renewal" if document["contentDigest"] == state["contentDigest"] else "update"
    expired = effective_now > not_after
    if expired and not offline:
        return Verdict("ignored", code="expired")
    new_state = state if kind == "unchanged" else {
        "sequence": sequence, "documentDigest": document_digest, "contentDigest": document["contentDigest"],
        "notAfter": document["notAfter"],
        "highWaterIssuedAt": _time(max(issued, high_water) if high_water else issued)}
    if offline:
        return Verdict("accepted", kind=kind, freshness="stale-offline" if expired else "unverified-offline",
                       warning=STALE_WARNING if expired else None, state=new_state)
    return Verdict("accepted", kind=kind, freshness="fresh", allow_automatic_update=True, state=new_state)


# --- signature chain (3.5) ---------------------------------------------------------------------

def _verify_signature(path: Path, key_file: Path, pinned, revoked) -> None:
    provider = OpenPgpProvider({"authorizedFingerprints": [normalize_fingerprint(f) for f in pinned],
                                "publicKeyFile": str(key_file), "revokedSubkeys": sorted(revoked)})
    try:
        provider.verify(path)
    except SigningError as error:
        raise Rejected("bad-signature", str(error))
    finally:
        provider.cleanup()


def check_binding(document: dict, *, app_tag: str, library_tag: str, sums: bytes, manifest: bytes) -> None:
    if (document["project"], document["repository"], document["appReleaseTag"]) != (PROJECT, REPOSITORY, app_tag):
        raise Rejected("wrong-app-release", "the document belongs to another project, repository or release")
    if document["libraryReleaseTag"] != _scope_tag(library_tag):
        raise Rejected("wrong-library-release", "the document belongs to another installed library release")
    if document["appSha256sumsDigest"] != sha256_hex(sums):
        raise Rejected("wrong-sums", "the document is bound to other SHA256SUMS")
    try:
        listed = S.parse_sums(sums.decode("utf-8")).get(A.LEGACY_MANIFEST)
    except (UnicodeDecodeError, SigningError) as error:
        raise Rejected("wrong-sums", str(error))
    actual = sha256_hex(manifest)
    if document["permanentManifestDigest"] != actual or listed != actual:
        raise Rejected("wrong-manifest", "the permanent manifest is not the bound, signed one")
    if document["contentDigest"] != content_digest(document["libraryReleaseTag"], document["components"]):
        raise Rejected("content-digest", "contentDigest does not match the content")


def verify_files(*, document: Path, key_file: Path, sums: Path, sums_key_file: Path, manifest: Path, app_tag: str, library_tag: str,
                 pinned, state: dict | None = None, now: datetime | None = None, offline: bool = False,
                 minimum_sequence: int = 0, revoked_subkeys=()) -> Verdict:
    """`<document>.asc` and `<sums>.asc` must sit next to the files. Works from private copies."""
    now = now or datetime.now(timezone.utc)
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        copies = {}
        for label, source in (("document", document), ("sums", sums), ("manifest", manifest)):
            copies[label] = work / label
            try:
                shutil.copyfile(source, copies[label])
            except OSError as error:
                raise Rejected("malformed", f"cannot read {label}: {error}")
            if label != "manifest":
                try:
                    shutil.copyfile(str(source) + ".asc", str(copies[label]) + ".asc")
                except OSError:
                    raise Rejected("bad-signature", f"{source.name}.asc is missing")
        keys = {}
        for label, source in (("key", key_file), ("sums-key", sums_key_file)):
            keys[label] = work / label
            try:
                shutil.copyfile(source, keys[label])
            except OSError as error:
                raise Rejected("bad-signature", f"cannot read the public key: {error}")
        _verify_signature(copies["sums"], keys["sums-key"], pinned, revoked_subkeys)
        _verify_signature(copies["document"], keys["key"], pinned, revoked_subkeys)
        data = copies["document"].read_bytes()
        parsed = parse_document(data)
        check_binding(parsed, app_tag=app_tag, library_tag=library_tag,
                      sums=copies["sums"].read_bytes(), manifest=copies["manifest"].read_bytes())
        return evaluate(parsed, sha256_hex(data), state, now=now, offline=offline, minimum_sequence=minimum_sequence)


# --- issuing ----------------------------------------------------------------------------------

def _signing_subkey_expiry(provider: OpenPgpProvider):
    listing = provider._run(["--list-keys", "--with-colons"]).stdout.decode()
    expiry, take = None, False
    for line in listing.splitlines():
        fields = line.split(":")
        if fields[0] == "sub":
            take = "s" in fields[11]
            expires = fields[6]
        elif fields[0] == "fpr" and take and fields[9].upper() == provider._signing_subkey:
            return int(expires) if expires else None
    return expiry


def sign_document(path: Path, provider: OpenPgpProvider, *, not_after: datetime) -> None:
    """Signs with the release subkey after checking that the subkey outlives the document."""
    provider.validate_configuration()
    provider.initialize()
    expires = _signing_subkey_expiry(provider)
    if expires is not None and datetime.fromtimestamp(expires, timezone.utc) < not_after:
        raise ValueError(f"the signing subkey expires before the document's notAfter ({_time(not_after)})")
    provider.sign(path)


@dataclass(frozen=True)
class Plan:
    issue: bool
    sequence: int | None
    reason: str


def plan_issue(latest: dict | None, desired_content_digest: str, now: datetime, *, ledger_is_empty: bool = False) -> Plan:
    """Decides without any key whether a new issuance is needed. `latest` must be the VERIFIED latest document."""
    if latest is None:
        if not ledger_is_empty:
            raise ValueError("the latest ledger release is not verified: refusing to guess the next sequence")
        return Plan(True, 1, "first")
    next_value = latest["sequence"] + 1
    if latest["contentDigest"] != desired_content_digest:
        return Plan(True, next_value, "content")
    if _parse_time(latest["notAfter"]) - now < RENEW_WITHIN:
        return Plan(True, next_value, "renewal")
    return Plan(False, None, "current")


def next_sequence(latest_sequence: int | None, existing_tag_numbers) -> int:
    """Tag creation allocates the sequence; a tag whose release never appeared is a harmless gap."""
    return max([latest_sequence or 0, *existing_tag_numbers]) + 1


# --- client state file ------------------------------------------------------------------------

def load_state(path: Path | None) -> dict:
    if path is None:
        return {"schemaVersion": 1, "releases": {}}
    _reject_state_link(path)
    try:
        state = json.loads(Path(path).read_text(encoding="utf-8"))
    except (FileNotFoundError, json.JSONDecodeError):
        return {"schemaVersion": 1, "releases": {}}
    if not isinstance(state, dict) or state.get("schemaVersion") != 1 or not isinstance(state.get("releases"), dict):
        return {"schemaVersion": 1, "releases": {}}
    return state


_state_mutexes: dict[str, threading.RLock] = {}


def _reject_state_link(path: Path) -> None:
    if Path(path).is_symlink():
        raise ValueError(f"library metadata state must not be a symbolic link: {path}")


def _replace_state(path: Path, state: dict) -> None:
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", newline="\n", dir=path.parent,
                                         prefix=path.name + ".", suffix=".tmp", delete=False) as output:
            temporary = Path(output.name)
            output.write(json.dumps(state, sort_keys=True, indent=1) + "\n")
            output.flush()
            os.fsync(output.fileno())
        _reject_state_link(path)
        os.replace(temporary, path)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)


@contextmanager
def state_transaction(path: Path | None):
    if path is None:
        yield load_state(None)
        return
    path = Path(path)
    path = path.parent.resolve() / path.name
    _reject_state_link(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    mutex = _state_mutexes.setdefault(str(path), threading.RLock())
    with mutex, path.with_name(path.name + ".lock").open("a+b") as lock:
        # Match Dart's one-byte record lock; flock does not coordinate with lockf.
        if os.name == "nt":
            import msvcrt
            lock.seek(0)
            msvcrt.locking(lock.fileno(), msvcrt.LK_LOCK, 1)
        else:
            import fcntl
            fcntl.lockf(lock, fcntl.LOCK_EX, 1, 0, os.SEEK_SET)
        try:
            state = load_state(path)
            before = json.dumps(state, sort_keys=True)
            yield state
            if json.dumps(state, sort_keys=True) != before:
                _replace_state(path, state)
        finally:
            if os.name == "nt":
                lock.seek(0)
                msvcrt.locking(lock.fileno(), msvcrt.LK_UNLCK, 1)


def save_state(path: Path, state: dict) -> None:
    with state_transaction(path) as current:
        for app_tag, incoming in state["releases"].items():
            stored = current["releases"].get(app_tag)
            if stored is not None:
                if incoming["sequence"] < stored["sequence"]:
                    raise Rejected("rollback", "refusing to lower the stored sequence")
                if incoming["sequence"] == stored["sequence"] and any(
                    incoming[key] != stored[key] for key in ("documentDigest", "contentDigest", "notAfter")
                ):
                    raise Rejected("equivocation", "refusing a different document at the stored sequence")
                incoming = dict(incoming, highWaterIssuedAt=max(incoming["highWaterIssuedAt"], stored["highWaterIssuedAt"]))
            current["releases"][app_tag] = incoming


# --- command line -----------------------------------------------------------------------------

def _now(value: str | None) -> datetime:
    return _parse_time(value) if value else datetime.now(timezone.utc)


def _pinned(args) -> tuple[list[str], set[str]]:
    from signing.common.keyring import load_keyring, revoked_subkeys
    from signing.cli import authorized
    pinned = list(args.fingerprint) or sorted(authorized("release-manifest"))
    return pinned, revoked_subkeys(load_keyring(), "release-manifest")


def cmd_content(args) -> int:
    manifest = json.loads(Path(args.manifest).read_text(encoding="utf-8"))
    tag = manifest.get("libraryReleaseTag")
    if not isinstance(tag, str):
        print("::error::the manifest has no libraryReleaseTag", file=sys.stderr)
        return 1
    components = [c for c in manifest.get("components", []) if c.get("type") in SEMANTIC_TYPES]
    sys.stdout.write(canonical({"libraryReleaseTag": tag, "components": components}).decode() + "\n")
    return 0


def cmd_plan(args) -> int:
    latest = json.loads(Path(args.latest).read_text(encoding="utf-8")) if args.latest else None
    content = json.loads(Path(args.content).read_text(encoding="utf-8"))
    desired = content_digest(content["libraryReleaseTag"], content["components"])
    plan = plan_issue(latest, desired, _now(args.now), ledger_is_empty=args.empty)
    print(json.dumps({"issue": plan.issue, "sequence": plan.sequence, "reason": plan.reason}))
    return 0


def cmd_build(args) -> int:
    app_dir = Path(args.app_dir)
    content = json.loads(Path(args.content).read_text(encoding="utf-8"))
    data = build_document(app_tag=args.app_tag, sums=(app_dir / A.SUMS_NAME).read_bytes(),
                          manifest=(app_dir / A.LEGACY_MANIFEST).read_bytes(), sequence=args.sequence,
                          issued_at=_now(args.issued_at), library_release_tag=content["libraryReleaseTag"],
                          components=content["components"], lifetime=timedelta(days=args.lifetime_days))
    Path(args.out).write_bytes(data)
    print(f"wrote {args.out} (sequence {args.sequence})")
    return 0


def cmd_sign(args) -> int:
    from signing.common.keyring import load_keyring, revoked_subkeys
    from signing.cli import authorized
    key = os.environ.get("RELEASE_GPG_PRIVATE_SUBKEY", "")
    if not key.strip():
        print("::error::RELEASE_GPG_PRIVATE_SUBKEY is not set", file=sys.stderr)
        return 1
    path = Path(args.file)
    document = parse_document(path.read_bytes())
    provider = OpenPgpProvider({"authorizedFingerprints": sorted(authorized("release-manifest")),
                                "revokedSubkeys": sorted(revoked_subkeys(load_keyring(), "release-manifest")),
                                "secretKey": key, "passphrase": os.environ.get("RELEASE_GPG_PASSPHRASE", "")})
    try:
        sign_document(path, provider, not_after=_parse_time(document["notAfter"]))
        print(f"signed {path.name} -> {path.name}.asc")
    finally:
        provider.cleanup()
    return 0


def cmd_verify(args) -> int:
    state_file = Path(args.state) if args.state else None
    from release.set_library_metadata_floor import read_source
    if args.minimum_sequence < 0 or args.minimum_sequence > MAX_SEQUENCE:
        raise ValueError("minimum sequence must be a non-negative safe integer")
    minimum_sequence = max(args.minimum_sequence, read_source())
    try:
        pinned, revoked = _pinned(args)
        with state_transaction(state_file) as states:
            verdict = verify_files(
                document=Path(args.document), key_file=Path(args.key_file), sums=Path(args.sums),
                sums_key_file=Path(args.sums_key_file), manifest=Path(args.manifest), app_tag=args.app_tag,
                library_tag=args.library_tag, pinned=pinned,
                state=state_for_scope(states, args.app_tag, args.library_tag), now=_now(args.now), offline=args.offline,
                minimum_sequence=minimum_sequence, revoked_subkeys=revoked)
            if verdict.result == "accepted" and verdict.state is not None:
                states["releases"][scope_key(args.app_tag, args.library_tag)] = verdict.state
    except Rejected as error:
        print(json.dumps({"result": "rejected", "code": error.code, "detail": error.detail}))
        return 1
    result = verdict.as_json()
    if state_file is None or minimum_sequence == 0:
        result["allowAutomaticUpdate"] = False
    print(json.dumps(result))
    return 0 if verdict.result == "accepted" else 3


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("content")
    p.add_argument("--manifest", required=True)
    p.set_defaults(run=cmd_content)
    p = sub.add_parser("plan")
    p.add_argument("--latest")
    p.add_argument("--content", required=True)
    p.add_argument("--empty", action="store_true", help="the ledger has no release yet")
    p.add_argument("--now")
    p.set_defaults(run=cmd_plan)
    p = sub.add_parser("build")
    p.add_argument("--app-dir", required=True)
    p.add_argument("--app-tag", required=True)
    p.add_argument("--sequence", type=int, required=True)
    p.add_argument("--content", required=True)
    p.add_argument("--out", required=True)
    p.add_argument("--issued-at")
    p.add_argument("--lifetime-days", type=int, default=14)
    p.set_defaults(run=cmd_build)
    p = sub.add_parser("sign")
    p.add_argument("file")
    p.set_defaults(run=cmd_sign)
    p = sub.add_parser("verify")
    for name in ("document", "key-file", "sums", "sums-key-file", "manifest", "app-tag", "library-tag"):
        p.add_argument("--" + name, required=True)
    p.add_argument("--fingerprint", action="append", default=[])
    p.add_argument("--state", help="persistent client state shared by callers; required for automatic use")
    p.add_argument("--now")
    p.add_argument("--offline", action="store_true")
    p.add_argument("--minimum-sequence", type=int, default=0, help="may raise the checked-in floor, never lower it")
    p.set_defaults(run=cmd_verify)
    args = parser.parse_args(argv)
    try:
        return args.run(args)
    except (Rejected, ValueError, OSError) as error:
        print(f"::error::{error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
