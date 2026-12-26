#!/usr/bin/env python3
"""Compare held-isolate admission; this is not a SQLite or UI benchmark."""

import argparse
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess

try:
    from .checkout_flutter_sdk import select_version
    from .flutter_sdk_identity import verify_sdk
except ImportError:
    from checkout_flutter_sdk import select_version
    from flutter_sdk_identity import verify_sdk


FIXTURE = Path("test/data_providers/db_read_admission_benchmark_test.dart")
SDK_WORKFLOW = ".github/workflows/db_read_admission.yml"


def command(args, cwd, log, env=None):
    print(f"[{cwd.name}] {' '.join(args)}", flush=True)
    try:
        result = subprocess.run(
            args, cwd=cwd, text=True, stdout=subprocess.PIPE,
            # the first command that runs the build hooks may compile the engine
            stderr=subprocess.STDOUT, timeout=1200, check=False, env=env,
        )
    except subprocess.TimeoutExpired as error:
        output = error.stdout or b""
        log.write_text(output.decode(errors="replace") if isinstance(output, bytes) else output)
        raise
    log.write_text(result.stdout)
    if result.returncode:
        print(result.stdout[-12000:], flush=True)
        raise RuntimeError(f"Command failed ({result.returncode}); see {log}")
    return result.stdout


def revision(checkout):
    return subprocess.check_output(
        ["git", "rev-parse", "HEAD"], cwd=checkout, text=True,
    ).strip()


def sdk_tools(root, checkout, out, label):
    root = Path(root)
    if not root.is_absolute() or not root.is_dir():
        raise ValueError(f"{label} needs an absolute existing Flutter SDK root")
    root = root.resolve()
    suffix = ".bat" if os.name == "nt" else ""
    flutter, dart = (root / "bin" / (name + suffix) for name in ("flutter", "dart"))
    if not flutter.is_file() or not dart.is_file():
        raise ValueError(f"{label} SDK does not contain Flutter and Dart launchers")
    env = {**os.environ, "FLUTTER_ROOT": str(root),
           "PATH": os.pathsep.join((str(root / "bin"), str(root / "bin/cache/dart-sdk/bin"),
                                    os.environ.get("PATH", "")))}
    text = command([str(flutter), "--version", "--machine"], checkout, out / f"{label}-sdk.log", env)
    start = text.find("{")
    if start < 0:
        raise ValueError(f"{label} Flutter did not report machine-readable SDK identity")
    metadata = json.loads(text[start:])
    selection = select_version(checkout, SDK_WORKFLOW)
    if selection["source"] == "manifest":
        verify_sdk(metadata, checkout)
    elif (metadata.get("frameworkVersion") != selection["version"]
          or any(not re.fullmatch(r"[0-9a-f]{40}", metadata.get(key, ""))
                 for key in ("frameworkRevision", "engineRevision"))
          or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", metadata.get("dartSdkVersion", ""))):
        raise ValueError(f"{label} SDK differs from its checkout's exact legacy Flutter pin")
    if Path(metadata.get("flutterRoot", "")).resolve() != root:
        raise ValueError(f"{label} Flutter reported a different SDK root")
    dart_version = command([str(dart), "--version"], checkout, out / f"{label}-dart.log", env)
    if not re.search(rf"Dart SDK version: {re.escape(metadata['dartSdkVersion'])}(?=\s|$)", dart_version):
        raise ValueError(f"{label} Dart launcher differs from the measured Flutter SDK")
    identity = {key: metadata[key] for key in (
        "frameworkVersion", "frameworkRevision", "engineRevision", "dartSdkVersion"
    )}
    env.update(OTZARIA_FLUTTER_VERSION=identity["frameworkVersion"],
               OTZARIA_FLUTTER_REVISION=identity["frameworkRevision"],
               OTZARIA_FLUTTER_ENGINE_REVISION=identity["engineRevision"])
    return {"flutter": str(flutter), "dart": str(dart), "environment": env,
            "identity": {**identity, "root": str(root), "selection": selection}}


@contextmanager
def preserve_lockfiles(checkouts, out, environment):
    def hashes():
        result = {}
        for label, checkout in checkouts.items():
            path = checkout / "pubspec.lock"
            if not path.is_file() or path.is_symlink():
                raise ValueError(f"{label} needs a regular tracked pubspec.lock")
            result[label] = hashlib.sha256(path.read_bytes()).hexdigest()
        return result

    before = hashes()
    environment["lockfileSha256Before"] = before
    (out / "environment.json").write_text(json.dumps(environment, indent=2) + "\n")
    try:
        yield
    finally:
        after = hashes()
        environment["lockfileSha256After"] = after
        environment["lockfilesUnchanged"] = before == after
        (out / "environment.json").write_text(json.dumps(environment, indent=2) + "\n")
        if before != after:
            raise RuntimeError("The comparison modified a checkout's locked dependencies")


def measurement(events, scenario="held_fallback_admission"):
    found = []
    for line in events.read_text().splitlines():
        event = json.loads(line)
        if event.get("type") != "print":
            continue
        for message in event.get("message", "").splitlines():
            try:
                value = json.loads(message)
            except json.JSONDecodeError:
                continue
            if isinstance(value, dict) and value.get("scenario") == scenario:
                found.append(value)
    if len(found) != 1:
        raise RuntimeError(f"Expected one {scenario} measurement in {events}")
    return found[0]


def run_comparison(base, head, out, environment, sdks):
    # Exactly the same fixture runs against each complete source checkout.
    shutil.copyfile(head / FIXTURE, base / FIXTURE)
    for label, checkout in (("baseline", base), ("revised", head)):
        tools = sdks[label]
        command([tools["flutter"], "pub", "get", "--enforce-lockfile"], checkout,
                out / f"{label}-pub.log", tools["environment"])
        for generator in ("generate_search_index", "generate_settings_l10n"):
            command([tools["dart"], "run", f"tool/{generator}.dart"], checkout,
                    out / f"{label}-{generator}.log", tools["environment"])

    results = []
    # Alternate order to expose first-run effects; counts are the safety metric.
    for label, run in (("baseline", 1), ("revised", 1), ("revised", 2), ("baseline", 2)):
        checkout = base if label == "baseline" else head
        events = out / f"{label}-{run}.events.json"
        command([
            sdks[label]["flutter"], "test", "--no-pub", "-j", "1", "--reporter", "expanded",
            "--file-reporter", f"json:{events}",
            "--dart-define=RUN_DB_READ_ADMISSION_BENCHMARK=true",
            f"--dart-define=DB_READ_BENCHMARK_LABEL={label}", str(FIXTURE),
        ], checkout, out / f"{label}-{run}.log", sdks[label]["environment"])
        value = measurement(events)
        if value.get("measurement") != "isolate_handshake":
            raise RuntimeError("Probe did not measure real-isolate handshakes")
        value.update(run=run, revision=environment[label])
        results.append(value)
        # Keep completed measurements if a later run or setup fails.
        (out / "samples.json").write_text(json.dumps(results, indent=2) + "\n")
        print(json.dumps(value), flush=True)

    # Baseline has no descriptor counter. Record the revised snapshot without
    # inventing a baseline estimate or presenting descriptor bytes as RSS.
    descriptor_events = out / "revised-descriptors.events.json"
    command([
        sdks["revised"]["flutter"], "test", "--no-pub", "-j", "1", "--reporter", "expanded",
        "--file-reporter", f"json:{descriptor_events}",
        "--dart-define=RUN_DB_READ_ADMISSION_BENCHMARK=true",
        "--plain-name", "queue bytes reject a large backlog before the count limit",
        "test/data_providers/db_read_admission_test.dart",
    ], head, out / "revised-descriptors.log", sdks["revised"]["environment"])
    descriptor = measurement(descriptor_events, "db_read_queue_descriptor_snapshot")
    (out / "queue-descriptors.json").write_text(
        json.dumps({"baseline": None, "revised": descriptor}, indent=2) + "\n"
    )

    lines = [
        "## Held-isolate admission comparison", "",
        "Real Dart isolates wait on a release port. No SQLite/FFI IO or UI frames are measured.",
        "Queue counts include startup before a ready handshake. RSS/HWM includes test-process startup and native libraries.", "",
        environment["comparisonScope"], "",
        "| Checkout | Flutter | Dart | Framework revision |",
        "| --- | --- | --- | --- |",
        *[f"| {role} | {sdk['identity']['frameworkVersion']} | {sdk['identity']['dartSdkVersion']} | "
          f"`{sdk['identity']['frameworkRevision']}` |" for role, sdk in sdks.items()], "",
        "| Revision | Run | Max live while held | Peak pending futures | Rejected | Recovered |",
        "| --- | ---: | ---: | ---: | ---: | --- |",
    ]
    for value in results:
        queued = max(sample["queuedFutures"] for sample in value["samples"])
        live_held = max(sample["live"] for sample in value["samples"])
        lines.append(
            f"| {value['label']} `{value['revision'][:12]}` | {value['run']} | "
            f"{live_held} | {queued} | {value['rejected']} | {value['recovered']} |"
        )
    lines.extend([
        "", "### Revised descriptor admission snapshot", "",
        f"{descriptor['queuedReads']} queued read(s), {descriptor['estimatedQueuedBytes']} "
        f"estimated descriptor bytes of a {descriptor['limitBytes']}-byte test budget; "
        f"{descriptor['activeFallbackReads']} active fallback reads.",
        "The baseline has no descriptor counter (null). This snapshot is not result-buffer or process memory.",
    ])
    summary = "\n".join(lines) + "\n"
    (out / "summary.md").write_text(summary)
    if summary_path := os.environ.get("GITHUB_STEP_SUMMARY"):
        with Path(summary_path).open("a") as stream:
            stream.write(summary)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", required=True, type=Path)
    parser.add_argument("--head", required=True, type=Path)
    parser.add_argument("--base-flutter-root", required=True, type=Path)
    parser.add_argument("--head-flutter-root", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()
    base, head, out = args.base.resolve(), args.head.resolve(), args.out.resolve()
    if base == head:
        parser.error("Baseline and revised checkouts must be separate")
    out.mkdir(parents=True, exist_ok=True)
    environment = {
        "baseline": revision(base), "revised": revision(head),
        "platform": platform.platform(), "logical_cpus": os.cpu_count(),
        "measurement": "Held Dart isolates; no SQLite/FFI IO or UI frames",
        "rss_limit": "Test-process RSS/HWM includes startup/native libraries; not application memory",
        "queue_limit": "Pending futures include isolate startup before handshake",
    }
    meminfo = Path("/proc/meminfo")
    if meminfo.exists():
        environment["meminfo"] = meminfo.read_text()
    with preserve_lockfiles({"baseline": base, "revised": head}, out, environment):
        sdks = {}
        for label, checkout, root in (("baseline", base, args.base_flutter_root),
                                      ("revised", head, args.head_flutter_root)):
            sdks[label] = sdk_tools(root, checkout, out, label)
        environment["sdks"] = {label: tools["identity"] for label, tools in sdks.items()}
        fields = ("frameworkRevision", "engineRevision", "dartSdkVersion")
        environment["sdksDiffer"] = any(sdks["baseline"]["identity"][key] != sdks["revised"]["identity"][key]
                                        for key in fields)
        environment["comparisonScope"] = (
            "The SDKs differ: these are complete source and SDK configurations. "
            "Changes cannot be attributed solely to DB application code."
            if environment["sdksDiffer"] else
            "Both checkouts use the same measured Flutter, engine and Dart revisions."
        )
        (out / "environment.json").write_text(json.dumps(environment, indent=2) + "\n")
        run_comparison(base, head, out, environment, sdks)


if __name__ == "__main__":
    main()
