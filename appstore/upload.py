#!/usr/bin/env python3
"""Puts the App Store product page (text in appstore/text, pictures in
appstore/final) on the version being prepared in App Store Connect.

    appstore/upload.py [--apply]

Without --apply it only says what it would do. It never submits anything for
review. Text, URLs and categories are set only where they differ. A screenshot
set that already holds pictures is left alone unless it holds exactly these
files by checksum; --replace swaps its pictures for these.

Reads ASC_KEY_PATH, ASC_KEY_ID and ASC_ISSUER_ID, like
scripts/app-store-profiles.py, whose signing it uses.
"""
import hashlib, importlib.util, json, os, pathlib, sys, time, urllib.error, urllib.request

HERE = pathlib.Path(__file__).resolve().parent
APP, LOCALE = "6852205948", "en-US"
SITE = "https://code.jefflaplante.com/aegis/"
SETS = {"iphone": "APP_IPHONE_67", "ipad": "APP_IPAD_PRO_3GEN_129", "watch": "APP_WATCH_ULTRA"}
EDITABLE = {"PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY"}
apply, replace = "--apply" in sys.argv, "--replace" in sys.argv

spec = importlib.util.spec_from_file_location("profiles", HERE.parent / "scripts/app-store-profiles.py")
profiles = importlib.util.module_from_spec(spec)
spec.loader.exec_module(profiles)


def call(method, path, body=None):
    bearer = profiles.token(os.environ["ASC_KEY_PATH"], os.environ["ASC_KEY_ID"], os.environ["ASC_ISSUER_ID"])
    request = urllib.request.Request(
        profiles.API + path, method=method, data=json.dumps({"data": body}).encode() if body else None,
        headers={"Authorization": "Bearer " + bearer, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=60) as answer:
            raw = answer.read()
            return json.loads(raw) if raw else None
    except urllib.error.HTTPError as error:
        sys.exit("error: %s %s: %d %s" % (method, path, error.code, error.read().decode(errors="replace")))


def text(name):
    return (HERE / "text" / (name + ".txt")).read_text().strip()


def patch(kind, item, wanted):
    changed = {k: v for k, v in wanted.items() if (item["attributes"].get(k) or "") != v}
    print("%s: %s" % (kind, ", ".join(changed) or "nothing to change"))
    if changed and apply:
        call("PATCH", "/v1/%s/%s" % (kind, item["id"]), {"type": kind, "id": item["id"], "attributes": changed})


def only(items, what):
    if len(items) != 1:
        sys.exit("error: expected one %s, found %d" % (what, len(items)))
    return items[0]


versions = call("GET", "/v1/apps/%s/appStoreVersions?filter[platform]=IOS&limit=20" % APP)["data"]
version = only([v for v in versions if v["attributes"]["appStoreState"] in EDITABLE], "editable version")
print("version", version["attributes"]["versionString"], version["attributes"]["appStoreState"])
local = only([l for l in call("GET", "/v1/appStoreVersions/%s/appStoreVersionLocalizations" % version["id"])["data"]
              if l["attributes"]["locale"] == LOCALE], "version text in " + LOCALE)
patch("appStoreVersionLocalizations", local, {
    "description": text("description"), "keywords": text("keywords"), "promotionalText": text("promotional"),
    "supportUrl": os.environ.get("SUPPORT_URL", SITE), "marketingUrl": SITE})

info = only([i for i in call("GET", "/v1/apps/%s/appInfos" % APP)["data"]
             if i["attributes"].get("appStoreState", i["attributes"].get("state")) in EDITABLE], "editable app info")
words = only([l for l in call("GET", "/v1/appInfos/%s/appInfoLocalizations" % info["id"])["data"]
              if l["attributes"]["locale"] == LOCALE], "app info in " + LOCALE)
patch("appInfoLocalizations", words, {"subtitle": text("subtitle"), "privacyPolicyUrl": SITE + "privacy.html"})
print("categories: HEALTH_AND_FITNESS, PRODUCTIVITY")
if apply:
    call("PATCH", "/v1/appInfos/" + info["id"], {"type": "appInfos", "id": info["id"], "relationships": {
        "primaryCategory": {"data": {"type": "appCategories", "id": "HEALTH_AND_FITNESS"}},
        "secondaryCategory": {"data": {"type": "appCategories", "id": "PRODUCTIVITY"}}}})

sets = {s["attributes"]["screenshotDisplayType"]: s for s in
        call("GET", "/v1/appStoreVersionLocalizations/%s/appScreenshotSets?limit=50" % local["id"])["data"]}
for device, kind in SETS.items():
    files = sorted((HERE / "final" / device).glob("*.png"))
    if not files:
        continue
    if len(files) > 10:
        sys.exit("error: more than 10 pictures for " + device)
    sums = [hashlib.md5(f.read_bytes()).hexdigest() for f in files]
    held = sets.get(kind)
    there = call("GET", "/v1/appScreenshotSets/%s/appScreenshots?limit=50" % held["id"])["data"] if held else []
    if there and [s["attributes"].get("sourceFileChecksum") for s in there] == sums:
        print(device, "already there")
        continue
    if there and not replace:
        print(device, "has %d other pictures; left alone (--replace swaps them)" % len(there))
        continue
    print(device, kind, "removing %d, sending" % len(there), ", ".join(f.name for f in files))
    if not apply:
        continue
    for shot in there:
        call("DELETE", "/v1/appScreenshots/" + shot["id"])
    if not held:
        held = call("POST", "/v1/appScreenshotSets", {
            "type": "appScreenshotSets", "attributes": {"screenshotDisplayType": kind},
            "relationships": {"appStoreVersionLocalization": {
                "data": {"type": "appStoreVersionLocalizations", "id": local["id"]}}}})["data"]
    order = []
    for file, checksum in zip(files, sums):
        data = file.read_bytes()
        shot = call("POST", "/v1/appScreenshots", {
            "type": "appScreenshots", "attributes": {"fileName": file.name, "fileSize": len(data)},
            "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": held["id"]}}}})["data"]
        for part in shot["attributes"]["uploadOperations"]:
            request = urllib.request.Request(
                part["url"], method=part["method"], data=data[part["offset"]:part["offset"] + part["length"]],
                headers={h["name"]: h["value"] for h in part["requestHeaders"]})
            urllib.request.urlopen(request, timeout=120).close()
        call("PATCH", "/v1/appScreenshots/" + shot["id"], {
            "type": "appScreenshots", "id": shot["id"],
            "attributes": {"uploaded": True, "sourceFileChecksum": checksum}})
        for _ in range(60):
            state = call("GET", "/v1/appScreenshots/" + shot["id"])["data"]["attributes"]["assetDeliveryState"]
            if state["state"] in ("COMPLETE", "FAILED"):
                break
            time.sleep(3)
        print(" ", file.name, state["state"], state.get("errors") or "")
        if state["state"] != "COMPLETE":
            sys.exit("error: Apple did not accept " + file.name)
        order.append({"type": "appScreenshots", "id": shot["id"]})
    call("PATCH", "/v1/appScreenshotSets/%s/relationships/appScreenshots" % held["id"], order)
print("done" if apply else "dry run: nothing was sent")
