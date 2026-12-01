"""Validate observations emitted by installed Linux plugin documents, not boot flags."""

import re

OWNER = "org.otzaria.installed-resource-probe"
STAGES = {"firstOpen": OWNER, "secondOwner": OWNER + ".service",
          "restored": OWNER, "background": OWNER + ".background"}
BINARY = [103, 108, 84, 70, 2, 0, 0, 0, 24, 0, 0, 0,
          4, 0, 0, 0, 74, 83, 79, 78, 123, 125, 32, 32]
FILES = {"document": ("index.html", "text/html"),
         "payload": ("assets/payload.json", "application/json"),
         "module": ("assets/probe.mjs", "text/javascript"),
         "binary": ("assets/sample.glb", "application/octet-stream"),
         "empty": ("assets/empty.bin", "application/octet-stream")}


def _map(value):
    return value if isinstance(value, dict) else {}


def _text(value):
    return isinstance(value, str) and bool(value)


def asset_origin_errors(value):
    report = _map(value)
    observations = report.get("observations")
    if report.get("schemaVersion") != 1 or not isinstance(observations, list):
        return ["Missing actual-app plugin asset observations"]
    errors, by_stage = [], {}
    for raw in observations:
        observation = _map(raw)
        stage = observation.get("stage")
        if not isinstance(stage, str) or stage not in STAGES or stage in by_stage:
            errors.append(f"Invalid or duplicate asset observation: {stage}")
            continue
        by_stage[stage] = observation
        owner = STAGES[stage]
        root = f"otzaria-plugin://{owner}"
        assets = _map(observation.get("assets"))
        settings = _map(observation.get("settings"))
        if (observation.get("pluginId") != owner or observation.get("networkEnabled") is not False
                or any(not _text(observation.get(key)) for key in
                       ("instanceId", "documentToken", "nativeViewId"))
                or any(settings.get(key) is not False for key in
                       ("allowFileAccessFromFileURLs", "allowUniversalAccessFromFileURLs"))):
            errors.append(f"Missing owner or restricted settings: {stage}")
        if (assets.get("status") != "complete" or assets.get("error") is not None
                or assets.get("documentUrl") != root + "/index.html"
                or assets.get("moduleUrl") != root + "/assets/probe.mjs"
                or assets.get("importedModuleUrl") != root + "/assets/helper.mjs"
                or assets.get("importedMarker") != "relative-module-v1"
                or assets.get("payload") != {"owner": owner, "value": "owned-resource-v1"}
                or type(assets.get("emptyLength")) is not int or assets["emptyLength"] != 0):
            errors.append(f"Module, relative fetch or owner payload mismatch: {stage}")
        if assets.get("binaryBytes") != BINARY:
            errors.append(f"Binary response bytes changed: {stage}")
        foreign_owner = OWNER + ".service" if owner == OWNER else OWNER
        foreign_url = f"otzaria-plugin://{foreign_owner}"
        foreign = _map(assets.get("foreign"))
        if (assets.get("foreignUrl") != foreign_url + "/assets/payload.json"
                or foreign.get("rejected") is not True or not _text(foreign.get("error"))):
            errors.append(f"Foreign plugin resource was not rejected: {stage}")
        violation = _map(assets.get("cspViolation"))
        if (violation.get("directive") != "base-uri" or violation.get("disposition") != "enforce"
                or violation.get("documentUri") != root + "/index.html"
                or violation.get("blockedUri") not in
                (foreign_url, foreign_url + "/", foreign_url + "/assets/payload.json")
                or assets.get("baseUriAfterAttempt") != root + "/index.html"):
            errors.append(f"Document CSP did not reject the foreign base URL: {stage}")
        responses = _map(assets.get("responses"))
        for name, (path, expected_mime) in FILES.items():
            response = _map(responses.get(name))
            mime, csp = response.get("mime"), response.get("csp")
            sources = re.split(r"[;\s]+", csp) if isinstance(csp, str) else []
            if (response.get("url") != f"{root}/{path}" or response.get("status") != 200
                    or not isinstance(mime, str) or mime.split(";")[0].strip() != expected_mime
                    or root not in sources or any(source.startswith("file:") for source in sources)
                    or foreign_url in sources):
                errors.append(f"Missing restricted CSP/MIME response: {stage}/{name}")
    if len(by_stage) != len(STAGES):
        errors.append("All four app asset boundaries must be observed")
    first, second, restored = (by_stage.get(name) for name in ("firstOpen", "secondOwner", "restored"))
    if first is not None and second is not None and (
            first.get("nativeViewId") == second.get("nativeViewId")
            or first.get("documentToken") == second.get("documentToken")
            or second.get("firstOwnerStillLive") is not True):
        errors.append("Two owners must have distinct simultaneously live WebViews")
    if first is not None and restored is not None and (
            first.get("instanceId") != restored.get("instanceId")
            or first.get("documentToken") == restored.get("documentToken")):
        errors.append("Restored assets require the same instance and a new document")
    return errors
