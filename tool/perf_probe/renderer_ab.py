"""Prepare and verify the #5565 renderer pair, or capture its on-device log."""

import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import subprocess
import xml.etree.ElementTree as ET
import zipfile


ANDROID = "{http://schemas.android.com/apk/res/android}"
IMPELLER = "io.flutter.embedding.android.EnableImpeller"
PACKAGE = "org.otzaria.otzaria"


def set_renderer(path, enabled):
    text = path.read_text(encoding="utf-8")
    root = ET.fromstring(text)
    app = root.find("application")
    if app is None or text.count("</application>") != 1 or any(e.get(ANDROID + "name") == IMPELLER for e in app):
        raise ValueError("Expected an application without an Impeller override")
    value = "true" if enabled else "false"
    text = text.replace(
        "</application>",
        f'<meta-data android:name="{IMPELLER}" android:value="{value}" />\n    </application>',
    )
    path.write_text(text, encoding="utf-8")


def normalized_manifest(text, expected):
    root = ET.fromstring(text)
    if root.get("package") != PACKAGE:
        raise ValueError("Unexpected APK application ID")
    app = root.find("application")
    overrides = [e for e in app if e.get(ANDROID + "name") == IMPELLER]
    if len(overrides) != 1 or overrides[0].get(ANDROID + "value") != expected:
        raise ValueError("APK does not contain the expected renderer override")
    app.remove(overrides[0])
    return ET.canonicalize(ET.tostring(root, encoding="unicode"), strip_text=True)


def compare_payloads(first, second):
    def payload(path):
        with zipfile.ZipFile(path) as apk:
            return {
                name: hashlib.sha256(apk.read(name)).hexdigest()
                for name in apk.namelist()
                if name != "AndroidManifest.xml" and not (
                    name.startswith("META-INF/")
                    and (name.endswith((".RSA", ".DSA", ".EC", ".SF"))
                         or name == "META-INF/MANIFEST.MF")
                )
            }
    a, b = payload(first), payload(second)
    different = sorted(name for name in a.keys() | b.keys() if a.get(name) != b.get(name))
    if different:
        raise ValueError(f"APK payload differs beyond the renderer: {different}")
    if "lib/arm64-v8a/libapp.so" not in a:
        raise ValueError("ARM64 release Dart library is missing")
    return len(a)


def adb(serial, *args):
    return subprocess.check_output(
        ["adb", "-s", serial, *args], text=True, encoding="utf-8", timeout=30,
    ).strip()


def capture(args):
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    print("פתחו את אוצריא והשאירו אותה בחזית לפני תחילת האיסוף.")
    input("לחצו Enter כשהאפליקציה פתוחה: ")
    pid = adb(args.serial, "shell", "pidof", "-s", PACKAGE)
    if not pid.isdigit():
        raise ValueError("לא נמצא תהליך אוצריא יחיד")
    metadata = {
        "label": args.label, "startedAt": datetime.now(timezone.utc).isoformat(),
        "pid": pid,
        "device": {p: adb(args.serial, "shell", "getprop", p) for p in (
            "ro.product.model", "ro.build.version.release", "ro.vendor.build.version.sdk",
            "ro.vendor.mediatek.platform", "ro.hardware.egl",
        )},
        "package": adb(args.serial, "shell", "dumpsys", "package", PACKAGE),
    }
    (output / "device.json").write_text(json.dumps(metadata, ensure_ascii=False, indent=2), encoding="utf-8")
    with (output / "logcat.txt").open("wb") as log, (output / "events.txt").open("w", encoding="utf-8") as events:
        process = subprocess.Popen([
            "adb", "-s", args.serial, "logcat", "--pid", pid, "-v", "threadtime",
        ], stdout=log, stderr=subprocess.STDOUT)
        try:
            print("לפני נעילה כתבו lock; אחרי פתיחה unlock; בהשחרה black; לסיום stop.")
            while True:
                event = input("> ").strip()
                events.write(f"{datetime.now(timezone.utc).isoformat()} {event}\n")
                events.flush()
                if event == "stop":
                    break
                if process.poll() is not None or adb(args.serial, "shell", "pidof", "-s", PACKAGE) != pid:
                    raise RuntimeError("תהליך האפליקציה או איסוף היומן הסתיים; התחילו איסוף חדש")
        finally:
            process.terminate()
            process.wait(timeout=10)
    print(f"האיסוף נשמר ב־{output}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    manifest = commands.add_parser("manifest")
    manifest.add_argument("path", type=Path)
    manifest.add_argument("renderer", choices=("impeller", "skia"))
    verify = commands.add_parser("verify")
    verify.add_argument("directory", type=Path)
    verify.add_argument("--commit", required=True)
    collect = commands.add_parser("capture")
    collect.add_argument("--serial", required=True)
    collect.add_argument("--label", required=True, choices=("A-impeller", "B-skia"))
    collect.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    if args.command == "manifest":
        set_renderer(args.path, args.renderer == "impeller")
    elif args.command == "capture":
        capture(args)
    else:
        folder = args.directory
        a, b = [folder / f"otzaria-5565-{label}.apk" for label in ("A-impeller", "B-skia")]
        if normalized_manifest((folder / "A-manifest.xml").read_text(), "true") != normalized_manifest((folder / "B-manifest.xml").read_text(), "false"):
            raise ValueError("APK manifests differ beyond the renderer")
        entries = compare_payloads(a, b)
        record = {"commit": args.commit, "identicalPayloadEntries": entries, "apks": {
            apk.name: {"bytes": apk.stat().st_size, "sha256": hashlib.sha256(apk.read_bytes()).hexdigest()}
            for apk in (a, b)
        }}
        (folder / "pair.json").write_text(json.dumps(record, indent=2) + "\n")
        print(json.dumps(record, indent=2))


if __name__ == "__main__":
    main()
