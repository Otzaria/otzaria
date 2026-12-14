"""Bounded global sequence allocation with immutable reservations and a fast-forward cursor."""
import json
import re

COUNTER_BRANCH = "library-metadata-sequence"
COUNTER_MARKER = "library-metadata-sequence-initialized-v1"
MESSAGE = "Otzaria library metadata sequence v1\n"
ATTEMPTS = 5


class CounterError(ValueError):
    pass


def _record(commit):
    if not isinstance(commit, dict) or not isinstance(commit.get("message"), str) or not commit["message"].startswith(MESSAGE):
        raise CounterError("invalid sequence counter commit")
    value = json.loads(commit["message"][len(MESSAGE):])
    if (set(value) != {"sequence"} or type(value["sequence"]) is not int
            or not 0 <= value["sequence"] <= 9007199254740991):
        raise CounterError("invalid sequence counter")
    parents = commit.get("parents")
    if not isinstance(parents, list) or len(parents) != 1:
        raise CounterError("invalid sequence counter ancestry")
    return value["sequence"], parents[0]["sha"], commit["tree"]["sha"]


def _ref(gh, repo, name):
    row = gh.get(f"repos/{repo}/git/ref/{name}")
    if row is None:
        return None
    obj = row.get("object", {})
    if obj.get("type") != "commit" or not re.fullmatch(r"[0-9a-f]{40}", obj.get("sha", "")):
        raise CounterError("counter refs must name exact commits")
    return obj["sha"]


def _commit(gh, repo, parent, tree, sequence, guard):
    guard()
    return gh.create_commit(repo, MESSAGE + json.dumps({"sequence": sequence}, separators=(",", ":")),
                            tree, parent)


def load(gh, repo, *, legacy_numbers, guard):
    cursor = _ref(gh, repo, "heads/" + COUNTER_BRANCH)
    marker = _ref(gh, repo, "tags/" + COUNTER_MARKER)
    if cursor is None and marker is not None:
        raise CounterError("sequence cursor was lost; restore it before publishing")
    if cursor is None:
        numbers = legacy_numbers()
        default = gh.get(f"repos/{repo}")["default_branch"]
        parent = _ref(gh, repo, "heads/" + default)
        original = gh.get(f"repos/{repo}/git/commits/{parent}")
        cursor = _commit(gh, repo, parent, original["tree"]["sha"], max(numbers, default=0), guard)
        guard()
        gh.create_counter(repo, COUNTER_BRANCH, cursor)
        guard()
        gh.create_tag(repo, COUNTER_MARKER, cursor)
        marker = cursor
    elif marker is None:
        raise CounterError("sequence initialization is incomplete; restore its marker")
    record = gh.get(f"repos/{repo}/git/commits/{cursor}")
    sequence, _, tree = _record(record)
    initial, _, _ = _record(gh.get(f"repos/{repo}/git/commits/{marker}"))
    if sequence < initial:
        raise CounterError("sequence cursor regressed below its initialized floor")
    return cursor, sequence, tree


def allocate(gh, repo, *, legacy_numbers, guard, tag_exists):
    for _ in range(ATTEMPTS):
        cursor, sequence, tree = load(gh, repo, legacy_numbers=legacy_numbers, guard=guard)
        if sequence >= 9007199254740991:
            raise CounterError("sequence range exhausted")
        number = sequence + 1
        commit = _commit(gh, repo, cursor, tree, number, guard)
        try:
            guard()
            gh.create_tag(repo, f"meta-{number}", commit)
        except tag_exists:
            reserved = _ref(gh, repo, f"tags/meta-{number}")
            existing, parent, _ = _record(gh.get(f"repos/{repo}/git/commits/{reserved}"))
            if existing != number or parent != cursor:
                raise CounterError("a reservation exposes a regressed or inconsistent cursor")
            guard()
            gh.advance_counter(repo, COUNTER_BRANCH, reserved)
            continue
        guard()
        if gh.advance_counter(repo, COUNTER_BRANCH, commit):
            return number, commit
    raise CounterError("sequence allocation raced or the cursor regressed; reconcile before retrying")
