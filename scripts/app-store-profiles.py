#!/usr/bin/env python3
"""App Store provisioning profiles for every bundle in an iPhone archive,
made with an App Store Connect API key and the Apple Distribution certificate
in this Mac's keychain.

    app-store-profiles.py <archive> <team id> <ExportOptions.plist>

Xcode's automatic signing asks Apple's cloud certificate to sign, which only
an Admin key may use. An App Manager key can do what is done here instead:
find the keychain's certificate in the account, reuse the active profile that
has it, or create one. The profiles are installed for Xcode, and the export
options are rewritten to sign by hand with them. Nothing in the account is
changed or deleted, only new profiles are added.

Reads ASC_KEY_PATH, ASC_KEY_ID and ASC_ISSUER_ID, and PROFILE_LABEL: what
the names of the profiles begin with ("Aegis App Store").
"""
import base64
import datetime
import hashlib
import json
import os
import pathlib
import plistlib
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com"
OPENSSL = os.environ.get("OPENSSL", "/usr/bin/openssl")
INSTALL = pathlib.Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles"


def fail(message):
    sys.exit("error: " + message)


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=")


def raw_signature(der):
    """An ECDSA P-256 signature as JWT wants it: r and s, 32 bytes each."""
    # SEQUENCE, length, then two INTEGERs (all lengths are under 128).
    if len(der) < 8 or der[0] != 0x30:
        fail("the API key did not make an ECDSA signature")
    at, out = 2, b""
    for _ in range(2):
        length = der[at + 1]
        number = der[at + 2:at + 2 + length].lstrip(b"\0")
        out += number.rjust(32, b"\0")
        at += 2 + length
    return out


def token(key_path, key_id, issuer):
    now = int(time.time())
    header = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    claims = {"iss": issuer, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}
    signed = b".".join(b64url(json.dumps(part).encode()) for part in (header, claims))
    done = subprocess.run([OPENSSL, "dgst", "-sha256", "-sign", key_path], input=signed, capture_output=True)
    if done.returncode != 0:
        fail("the API key could not sign: " + done.stderr.decode(errors="replace").strip())
    return (signed + b"." + b64url(raw_signature(done.stdout))).decode()


class Connect:
    def __init__(self, bearer):
        self.bearer = bearer

    def call(self, path, query=None, body=None):
        url = API + path + ("?" + urllib.parse.urlencode(query) if query else "")
        request = urllib.request.Request(url, data=json.dumps(body).encode() if body else None)
        request.add_header("Authorization", "Bearer " + self.bearer)
        request.add_header("Content-Type", "application/json")
        try:
            with urllib.request.urlopen(request, timeout=60) as answer:
                return json.load(answer)
        except urllib.error.HTTPError as error:
            text = error.read().decode(errors="replace")
            try:
                text = "; ".join(e.get("detail") or e.get("title", "") for e in json.loads(text)["errors"])
            except (ValueError, KeyError):
                pass
            fail("App Store Connect answered %d to %s: %s" % (error.code, path, text))
        except urllib.error.URLError as error:
            fail("App Store Connect could not be reached: %s" % error.reason)


def keychain_hashes(team):
    """SHA-1 of each Apple Distribution identity (certificate and key) here."""
    listed = subprocess.run(["security", "find-identity", "-v", "-p", "codesigning"], capture_output=True, text=True)
    return re.findall(r'([0-9A-F]{40}) "Apple Distribution: [^"]*\(%s\)"' % re.escape(team), listed.stdout)


def bundle_ids(archive):
    apps = list((archive / "Products/Applications").glob("*.app"))
    if len(apps) != 1:
        fail("expected one app in %s" % archive)
    bundles = apps + [p for p in apps[0].rglob("*") if p.suffix in (".app", ".appex") and p.is_dir()]
    found = []
    for bundle in bundles:
        with open(bundle / "Info.plist", "rb") as info:
            found.append(plistlib.load(info)["CFBundleIdentifier"])
    return found


def certificate(connect, hashes):
    for row in connect.call("/v1/certificates", {"limit": 200})["data"]:
        content = row["attributes"].get("certificateContent")
        if content:
            sha1 = hashlib.sha1(base64.b64decode(content)).hexdigest().upper()
            if sha1 in hashes:
                return row["id"], sha1
    fail("the Apple Distribution certificate in the keychain is not in this Apple account")


def profile(connect, identifier, certificate_id, sha1):
    label = os.environ.get("PROFILE_LABEL") or "Aegis App Store"
    prefix = "%s %s %s" % (label, identifier, sha1[:8])
    rows = connect.call("/v1/profiles", {
        "filter[profileType]": "IOS_APP_STORE", "filter[profileState]": "ACTIVE", "limit": 200})["data"]
    for row in rows:
        # The name ends in the time it was made, so a longer identifier
        # cannot match a shorter one's prefix.
        if row["attributes"]["name"].startswith(prefix + " "):
            return row["attributes"], False
    ids = connect.call("/v1/bundleIds", {"filter[identifier]": identifier, "limit": 200})["data"]
    match = [row["id"] for row in ids if row["attributes"]["identifier"] == identifier]
    if not match:
        fail("%s is not registered in this Apple account (make ios-build registers it)" % identifier)
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%d%H%M%S")
    made = connect.call("/v1/profiles", body={"data": {
        "type": "profiles",
        "attributes": {"name": "%s %s" % (prefix, stamp), "profileType": "IOS_APP_STORE"},
        "relationships": {
            "bundleId": {"data": {"type": "bundleIds", "id": match[0]}},
            "certificates": {"data": [{"type": "certificates", "id": certificate_id}]},
        },
    }})
    return made["data"]["attributes"], True


def main():
    if len(sys.argv) != 4:
        sys.exit("usage: app-store-profiles.py <archive> <team id> <ExportOptions.plist>")
    archive, team, options_path = pathlib.Path(sys.argv[1]), sys.argv[2], pathlib.Path(sys.argv[3])
    hashes = keychain_hashes(team)
    if not hashes:
        fail("no Apple Distribution certificate for team %s in the keychain.\n"
             "       Add one in Xcode > Settings > Accounts > Manage Certificates > +." % team)
    connect = Connect(token(os.environ["ASC_KEY_PATH"], os.environ["ASC_KEY_ID"], os.environ["ASC_ISSUER_ID"]))
    certificate_id, sha1 = certificate(connect, hashes)
    chosen = {}
    INSTALL.mkdir(parents=True, exist_ok=True)
    for identifier in bundle_ids(archive):
        attributes, new = profile(connect, identifier, certificate_id, sha1)
        (INSTALL / (attributes["uuid"] + ".mobileprovision")).write_bytes(base64.b64decode(attributes["profileContent"]))
        chosen[identifier] = attributes["uuid"]
        print("%s profile: %s" % ("Created" if new else "Using", attributes["name"]))
    with open(options_path, "rb") as file:
        options = plistlib.load(file)
    options.update(signingStyle="manual", signingCertificate=sha1, provisioningProfiles=chosen)
    with open(options_path, "wb") as file:
        plistlib.dump(options, file)


if __name__ == "__main__":
    main()
