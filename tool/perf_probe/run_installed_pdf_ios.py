#!/usr/bin/env python3
"""Run the real PDF app in one owned iOS Simulator and preserve native evidence."""

import argparse
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import uuid

if __package__:
    from ..ci.flutter_sdk_identity import SDK_INPUTS, input_hashes, read_sdk, verify_sdk
else:
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))
    from flutter_sdk_identity import SDK_INPUTS, input_hashes, read_sdk, verify_sdk


if __package__:
    from .installed_pdf_ios import UUID, app_identity, device_output, require, validate
else:
    from installed_pdf_ios import UUID, app_identity, device_output, require, validate


def command(arguments, *, timeout=120):
    result = subprocess.run(arguments, text=True, capture_output=True, timeout=timeout, check=False)
    if result.returncode:
        raise RuntimeError(f"Command failed ({result.returncode}): {arguments}\n{result.stdout}\n{result.stderr}")
    return result.stdout.strip()


def simctl(*arguments, timeout=120):
    return command(["xcrun", "simctl", *arguments], timeout=timeout)


def save(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def simulator_entry(receipt, devices):
    found = [(runtime, entry) for runtime, entries in devices.items() for entry in entries
             if entry.get("udid") == receipt["udid"]]
    require(len(found) == 1, "Owned Simulator is missing or ambiguous")
    runtime, entry = found[0]
    require(runtime == receipt["runtimeIdentifier"] and entry.get("name") == receipt["name"]
            and entry.get("deviceTypeIdentifier") == receipt["deviceTypeIdentifier"],
            "Owned Simulator identity changed")
    return runtime, entry


def choose_simulator(runtimes, devices):
    choices = []
    for runtime in runtimes:
        if not runtime.get("isAvailable") or not runtime.get("identifier", "").startswith(
                "com.apple.CoreSimulator.SimRuntime.iOS-"):
            continue
        for device in devices.get(runtime["identifier"], []):
            if device.get("isAvailable") and device.get("deviceTypeIdentifier", "").startswith(
                    "com.apple.CoreSimulator.SimDeviceType.iPhone-"):
                choices.append((runtime, device))
    require(choices, "No available iOS runtime with a compatible iPhone Simulator")
    return max(choices, key=lambda pair: tuple(int(part) for part in pair[0]["version"].split(".")))


def list_runtimes():
    try:
        return simctl("list", "-j", "runtimes")
    except subprocess.TimeoutExpired:
        # CoreSimulatorService sometimes hangs on a fresh runner; launchd restarts it on the next call.
        print("simctl list runtimes timed out; restarting CoreSimulatorService", file=sys.stderr, flush=True)
        subprocess.run(["killall", "-9", "com.apple.CoreSimulator.CoreSimulatorService"], check=False, timeout=30)
        return simctl("list", "-j", "runtimes", timeout=300)


def create_simulator(campaign):
    runtimes = json.loads(list_runtimes())["runtimes"]
    devices = json.loads(simctl("list", "-j", "devices"))["devices"]
    runtime, prototype = choose_simulator(runtimes, devices)
    name = "otzaria-pdf-" + campaign
    receipt = {"schemaVersion": 1, "campaign": campaign, "name": name,
               "deviceTypeIdentifier": prototype["deviceTypeIdentifier"],
               "runtimeIdentifier": runtime["identifier"], "runtimeVersion": runtime["version"],
               "runtimeBuild": runtime["buildversion"], "runtimeBundle": runtime["bundlePath"]}
    udid = simctl("create", name, prototype["deviceTypeIdentifier"], runtime["identifier"])
    require(UUID.fullmatch(udid), "simctl did not return an owned Simulator UUID")
    receipt["udid"] = udid
    return receipt


def boot_simulator(receipt):
    udid = receipt["udid"]
    simctl("boot", udid)
    try:
        simctl("bootstatus", udid, "-b", timeout=300)
    except subprocess.TimeoutExpired:
        print("Simulator boot status timed out; attempting a fresh boot", file=sys.stderr, flush=True)
        _, device = simulator_entry(receipt, json.loads(simctl("list", "-j", "devices"))["devices"])
        if device.get("state") != "Shutdown":
            simctl("shutdown", udid)
        simctl("boot", udid)
        simctl("bootstatus", udid, "-b", timeout=300)
    runtime, device = simulator_entry(receipt, json.loads(simctl("list", "-j", "devices"))["devices"])
    require(device.get("state") == "Booted", "Owned Simulator did not boot")
    runtime_root = Path(simctl("getenv", udid, "SIMULATOR_ROOT")).resolve(strict=True)
    expected_root = (Path(receipt["runtimeBundle"]) / "Contents/Resources/RuntimeRoot").resolve(strict=True)
    require(runtime_root == expected_root, "Native Simulator root differs from the selected runtime")
    receipt.update(runtimeRoot=str(runtime_root), model=simctl("getenv", udid, "SIMULATOR_MODEL_IDENTIFIER"),
                   runtimeBefore=runtime, stateBefore=device["state"])


def cleanup_simulator(receipt):
    require(isinstance(receipt, dict) and isinstance(receipt.get("udid"), str) and UUID.fullmatch(receipt["udid"])
            and receipt.get("name") == "otzaria-pdf-" + receipt.get("campaign", ""), "Invalid owned Simulator receipt")
    devices = json.loads(simctl("list", "-j", "devices"))["devices"]
    if not any(entry.get("udid") == receipt["udid"] for entries in devices.values() for entry in entries):
        receipt.setdefault("cleanup", "alreadyAbsent")
        return
    _runtime, device = simulator_entry(receipt, devices)
    if device.get("state") != "Shutdown":
        simctl("shutdown", receipt["udid"])
    simctl("delete", receipt["udid"])
    remaining = json.loads(simctl("list", "-j", "devices"))["devices"]
    require(not any(entry.get("udid") == receipt["udid"] for entries in remaining.values() for entry in entries),
            "Owned Simulator was not deleted")
    receipt["cleanup"] = "deletedOwnedSimulator"


DRIVER_TIMEOUT_LOG_BYTES = 16 * 1024
FAILURE_DIAGNOSTIC_TIMEOUT_SECONDS = 15


def print_timeout_log_tail(path):
    """Expose partial driver output without replacing its timeout failure."""
    try:
        with path.open("rb") as log:
            log.seek(0, os.SEEK_END)
            size = log.tell()
            log.seek(max(0, size - DRIVER_TIMEOUT_LOG_BYTES))
            tail = log.read(DRIVER_TIMEOUT_LOG_BYTES).decode("utf-8", errors="replace")
        # JSON keeps untrusted driver output on one line, including CI commands.
        print("IOS PDF DRIVER TIMEOUT LOG: " + json.dumps({
            "path": path.name,
            "truncated": size > DRIVER_TIMEOUT_LOG_BYTES,
            "tail": tail,
        }, ensure_ascii=True), file=sys.stderr, flush=True)
    except (OSError, UnicodeError, ValueError):
        # Diagnostics are best effort; the caller re-raises the original timeout.
        return


def run_logged_command(arguments, *, timeout, **options):
    """Stop this command's process group before collecting logs or cleanup."""
    child = subprocess.Popen(arguments, start_new_session=True, **options)
    try:
        return subprocess.CompletedProcess(arguments, child.wait(timeout=timeout))
    except BaseException as error:
        try:
            try:
                os.killpg(child.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            child.wait(timeout=5)
        except (OSError, subprocess.SubprocessError) as cleanup_error:
            raise error from cleanup_error
        raise


def failure_diagnostic_command(root, name, arguments):
    """Keep full native output and a bounded summary, even on command failure."""
    path = root / (name + ".log")
    record = {"command": arguments, "path": path.name,
              "timeoutSeconds": FAILURE_DIAGNOSTIC_TIMEOUT_SECONDS}
    try:
        with path.open("wb") as log:
            result = run_logged_command(arguments, stdout=log, stderr=subprocess.STDOUT,
                                        timeout=FAILURE_DIAGNOSTIC_TIMEOUT_SECONDS)
        record["exitCode"] = result.returncode
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        record["error"] = str(error)[:2048]
        record["timedOut"] = isinstance(error, subprocess.TimeoutExpired)
    try:
        with path.open("rb") as log:
            log.seek(0, os.SEEK_END)
            size = log.tell()
            log.seek(max(0, size - DRIVER_TIMEOUT_LOG_BYTES))
            record["tail"] = log.read(DRIVER_TIMEOUT_LOG_BYTES).decode("utf-8", errors="replace")
        record["truncated"] = size > DRIVER_TIMEOUT_LOG_BYTES
    except (OSError, UnicodeError, ValueError) as error:
        record["readError"] = str(error)[:2048]
    return record


def preserve_driver_failure(root, receipt):
    """Observe only this campaign's Simulator before the existing cleanup."""
    diagnostic = {"schemaVersion": 1, "udid": receipt.get("udid"), "commands": []}
    try:
        require(isinstance(receipt.get("udid"), str) and UUID.fullmatch(receipt["udid"])
                and receipt.get("name") == "otzaria-pdf-" + receipt.get("campaign", ""),
                "Invalid owned Simulator receipt")
        devices = json.loads(simctl("list", "-j", "devices", timeout=FAILURE_DIAGNOSTIC_TIMEOUT_SECONDS))["devices"]
        runtime, device = simulator_entry(receipt, devices)
        diagnostic.update(runtime=runtime, state=device.get("state"))
        if device.get("state") == "Booted":
            bundles = list(Path("build/ios/iphonesimulator").glob("*.app"))
            diagnostic["builtBundleCount"] = len(bundles)
            if not bundles:
                # A booted simctl device need not be an available Xcode target.
                # Preserve both views after a build failure without retrying it.
                commands = [
                    ("xcode-devices", ["xcrun", "xcdevice", "list", "--timeout", "5"]),
                    ("xcode-destinations", ["xcrun", "xcodebuild", "-workspace", "ios/Runner.xcworkspace",
                                           "-scheme", "Runner", "-configuration", "Debug", "-sdk", "iphonesimulator",
                                           "-showdestinations", "-clonedSourcePackagesDirPath", "build/ios/SourcePackages",
                                           "-disableAutomaticPackageResolution", "-skipPackageUpdates"]),
                ]
            else:
                require(len(bundles) == 1, "Expected one built iOS Simulator app for diagnostics")
                _built, executable, identifier = app_identity(bundles[0])
                diagnostic.update(executable=executable, bundleIdentifier=identifier)
                # Flutter's live reader filters some native messages. The persisted
                # log also exposes app launch/crash messages from other processes.
                predicate = ("process == " + json.dumps(executable)
                             + " OR eventMessage CONTAINS " + json.dumps(identifier))
                commands = [
                    ("simulator-processes", ["xcrun", "simctl", "spawn", receipt["udid"], "launchctl", "list"]),
                    ("simulator-unified", ["xcrun", "simctl", "spawn", receipt["udid"], "log", "show",
                                           "--last", "45m", "--style", "json", "--info", "--debug",
                                           "--predicate", predicate]),
                ]
            for name, arguments in commands:
                diagnostic["commands"].append(failure_diagnostic_command(root, name, arguments))
    except (ValueError, OSError, KeyError, TypeError, RuntimeError, subprocess.SubprocessError) as error:
        diagnostic["collectionError"] = str(error)[:2048]
    try:
        save(root / "driver-native-failure.json", diagnostic)
    except (OSError, UnicodeError, ValueError) as error:
        diagnostic["writeError"] = str(error)[:2048]
    try:
        # One JSON line prevents native output from becoming a workflow command.
        print("IOS PDF DRIVER NATIVE FAILURE: " + json.dumps(diagnostic, ensure_ascii=True),
              file=sys.stderr, flush=True)
    except (OSError, UnicodeError, ValueError):
        pass


def run_driver(root, receipt, commit):
    sdk = read_sdk(root / "flutter.json")
    environment = {**os.environ, "INSTALLED_PROBE_REPORTS": str(root / "host")}
    args = ["flutter", "drive", "--verbose", "--debug", "-d", receipt["udid"], "--no-dds", "--no-pub",
            "--keep-app-running",
            "--driver=test_driver/installed_plugin_resource_probe.dart",
            "--target=integration_test/installed_pdf_ios_probe_test.dart",
            "--dart-define=INSTALLED_PROBE_FLUTTER_VERSION=" + sdk["frameworkVersion"],
            "--dart-define=INSTALLED_PROBE_COMMIT=" + commit,
            "--dart-define=INSTALLED_PDF_IOS_CAMPAIGN=" + receipt["campaign"]]
    save(root / "driver-command.json", args)
    print("Running actual iOS PDF app on", receipt["udid"], flush=True)
    try:
        with (root / "run.log").open("w", encoding="utf-8") as log:
            result = run_logged_command(args, stdout=log, stderr=subprocess.STDOUT, env=environment,
                                        timeout=35 * 60)
    except subprocess.TimeoutExpired:
        print_timeout_log_tail(root / "run.log")
        raise
    print("\n".join((root / "run.log").read_text(encoding="utf-8").splitlines()[-100:]), flush=True)
    return result.returncode


def collect_and_validate(root, receipt, commit, exit_code):
    products = Path("build/ios/iphonesimulator").resolve(strict=True)
    bundles = list(products.glob("*.app"))
    require(len(bundles) == 1, "Expected one built iOS Simulator app")
    built, _name, identifier = app_identity(bundles[0])
    installed = Path(simctl("get_app_container", receipt["udid"], identifier, "app")).resolve(strict=True)
    data = Path(simctl("get_app_container", receipt["udid"], identifier, "data")).resolve(strict=True)
    save(root / "app-containers.json", {"udid": receipt["udid"], "bundleIdentifier": identifier,
                                       "built": str(built), "installed": str(installed), "data": str(data)})
    runtime, device = simulator_entry(receipt, json.loads(simctl("list", "-j", "devices"))["devices"])
    receipt.update(runtimeAfter=runtime, stateAfter=device.get("state"), flutterExitCode=exit_code)
    save(root / "simulator.json", receipt)
    reports = list((root / "host").glob("run-*/report.json"))
    require(len(reports) == 1, "Expected one fresh integration-driver report")
    wrapper = json.loads(reports[0].read_text(encoding="utf-8"))
    report = wrapper.get("installedPdfIosProbe")
    require(isinstance(report, dict), "Missing PDF app report")
    output = device_output(report, data)
    shutil.copytree(output, root / "device-output")
    require(exit_code == 0, "Native iOS integration driver failed")
    return validate(wrapper, built, installed, data, receipt, commit, sdk=read_sdk(root / "flutter.json"))


def preserve_partial_output(root, receipt):
    if (root / "device-output").exists():
        return
    bundles = list(Path("build/ios/iphonesimulator").glob("*.app"))
    if len(bundles) != 1:
        return
    _built, _name, identifier = app_identity(bundles[0])
    data = Path(simctl("get_app_container", receipt["udid"], identifier, "data")).resolve(strict=True)
    candidates = list((data / "tmp").glob("otzaria-pdf-ios-*/output/installed-pdf-ios-report.json"))
    require(len(candidates) <= 8, "Unexpected number of partial PDF reports")
    for path in candidates:
        require(path.resolve(strict=True) == path and path.is_relative_to(data / "tmp"), "Partial report is a symlink")
        report = json.loads(path.read_text(encoding="utf-8"))
        if report.get("campaign") == receipt["campaign"]:
            output = device_output(report, data)
            require(path.resolve(strict=True) == output / "installed-pdf-ios-report.json", "Partial report escapes its output")
            shutil.copytree(output, root / "partial-device-output")


def run(root, commit):
    root = root.absolute()
    require(not root.exists(), "Use a fresh iOS PDF evidence directory")
    root.mkdir(parents=True)
    root = root.resolve(strict=True)
    save(root / "host.json", {"os": command(["sw_vers"]), "machine": command(["uname", "-a"]),
                              "xcode": command(["xcodebuild", "-version"]),
                              "commit": command(["git", "rev-parse", "HEAD"]),
                              "tree": command(["git", "rev-parse", "HEAD^{tree}"])})
    require(command(["git", "rev-parse", "HEAD"]) == commit, "Checkout differs from the requested source commit")
    repo = Path(__file__).resolve().parents[2]
    command(["git", "ls-files", "--error-unmatch", "--", *SDK_INPUTS])
    require(not command(["git", "status", "--porcelain", "--", *SDK_INPUTS]), "SDK identity inputs must be committed")
    sdk = json.loads(command(["flutter", "--version", "--machine"]))
    sdk_identity = verify_sdk(sdk, repo)
    sdk_inputs = input_hashes(repo)
    save(root / "flutter.json", sdk)
    save(root / "sdk-inputs.json", sdk_inputs)
    campaign = uuid.uuid4().hex
    receipt = None
    try:
        receipt = create_simulator(campaign)
        save(root / "simulator.json", receipt)
        boot_simulator(receipt)
        save(root / "simulator.json", receipt)
        try:
            exit_code = run_driver(root, receipt, commit)
            require(exit_code == 0,
                    f"Native iOS integration driver failed (exit={exit_code}); see run.log")
        except (ValueError, OSError, RuntimeError, subprocess.SubprocessError):
            preserve_driver_failure(root, receipt)
            raise
        after_sdk = json.loads(command(["flutter", "--version", "--machine"]))
        save(root / "flutter-after.json", after_sdk)
        require(verify_sdk(after_sdk, repo) == sdk_identity and input_hashes(repo) == sdk_inputs,
                "SDK or identity inputs changed during the iOS probe")
        result = collect_and_validate(root, receipt, commit, exit_code)
    finally:
        if receipt is not None:
            try:
                try:
                    preserve_partial_output(root, receipt)
                except (ValueError, OSError, KeyError, TypeError, RuntimeError, subprocess.SubprocessError) as error:
                    save(root / "partial-output-error.json", {"error": str(error)})
            finally:
                try:
                    cleanup_simulator(receipt)
                finally:
                    save(root / "simulator.json", receipt)
    save(root / "verified-result.json", result)
    print(json.dumps(result, ensure_ascii=False, indent=2), flush=True)


if __name__ == "__main__":
    def terminate(signum, _frame):
        raise KeyboardInterrupt(f"iOS PDF runner received signal {signum}")

    signal.signal(signal.SIGTERM, terminate)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--commit")
    parser.add_argument("--cleanup", action="store_true")
    options = parser.parse_args()
    try:
        if options.cleanup:
            path = options.root / "simulator.json"
            if path.exists():
                receipt = json.loads(path.read_text(encoding="utf-8"))
                cleanup_simulator(receipt)
                save(path, receipt)
        else:
            require(isinstance(options.commit, str) and len(options.commit) == 40, "Provide the exact checkout commit")
            run(options.root, options.commit)
    except (ValueError, OSError, KeyError, TypeError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"IOS PDF RUNTIME INVALID: {error}", file=sys.stderr)
        if options.root.is_dir():
            save(options.root / "failure.json", {"status": "failed", "error": str(error)})
        raise SystemExit(1)
