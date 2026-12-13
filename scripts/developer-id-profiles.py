#!/usr/bin/env python3
# Makes sure the app and the driver each have a Developer ID provisioning profile for the
# Developer ID Application certificate in the keychain, and installs them for Xcode. Prints,
# as JSON, the certificate's SHA-1 and each bundle ID's profile UUID, for the export options.
#
# Why: exporting with automatic signing and an App Store Connect API key, Xcode doesn't find a
# Developer ID certificate made outside it (it reports "portal has no cert") and tries to make a
# cloud-managed one, which an API key may not do ("Cloud signing permission error"). So the
# release is exported with manual signing, using these profiles.
#
# A profile is reused while it includes the keychain's certificate; after the certificate is
# renewed, a new one is made in its place. Needs the API key with the Admin role.
#
#   developer-id-profiles.py KEY.p8 KEY_ID ISSUER_ID TEAM_ID BUNDLE_ID...
#
# SPDX-License-Identifier: GPL-3.0-or-later

import base64
import hashlib
import json
import os
import plistlib
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com"
CERT_TYPES = ("DEVELOPER_ID_APPLICATION_G2", "DEVELOPER_ID_APPLICATION")
INSTALL_DIRS = [
    os.path.expanduser("~/Library/Developer/Xcode/UserData/Provisioning Profiles"),
    os.path.expanduser("~/Library/MobileDevice/Provisioning Profiles"),
]


def fail(message):
    sys.exit(f"developer-id-profiles: {message}")


def token(key_path, key_id, issuer):
    def b64(b):
        return base64.urlsafe_b64encode(b).rstrip(b"=")

    now = int(time.time())
    header = b64(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}).encode())
    claims = b64(json.dumps({"iss": issuer, "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"}).encode())
    signing_input = header + b"." + claims
    der = subprocess.run(
        ["openssl", "dgst", "-sha256", "-sign", key_path], input=signing_input, capture_output=True, check=True
    ).stdout
    # ES256 wants r and s, 32 bytes each; openssl gives them DER-encoded.
    i = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    parts = []
    for _ in range(2):
        n = der[i + 1]
        parts.append(int.from_bytes(der[i + 2 : i + 2 + n], "big").to_bytes(32, "big"))
        i += 2 + n
    return (signing_input + b"." + b64(b"".join(parts))).decode()


class Api:
    def __init__(self, bearer):
        self.bearer = bearer

    def __call__(self, method, path, body=None):
        request = urllib.request.Request(
            API + path,
            method=method,
            data=json.dumps(body).encode() if body is not None else None,
            headers={"Authorization": "Bearer " + self.bearer, "Content-Type": "application/json"},
        )
        try:
            with urllib.request.urlopen(request) as response:
                text = response.read()
                return json.loads(text) if text else {}
        except urllib.error.HTTPError as e:
            fail(f"{method} {path.split('?')[0]}: HTTP {e.code}: {e.read().decode()[:500]}")


def keychain_identities():
    """SHA-1s of the valid Developer ID Application signing identities in the keychains."""
    out = subprocess.run(
        ["security", "find-identity", "-v", "-p", "codesigning"], capture_output=True, text=True, check=True
    ).stdout
    return {m.group(1) for m in re.finditer(r'\b([0-9A-F]{40}) "Developer ID Application: ', out)}


def sha1(der):
    return hashlib.sha1(der).hexdigest().upper()


def main():
    if len(sys.argv) < 6:
        fail("usage: developer-id-profiles.py KEY.p8 KEY_ID ISSUER_ID TEAM_ID BUNDLE_ID...")
    key_path, key_id, issuer, team, *bundles = sys.argv[1:]
    api = Api(token(key_path, key_id, issuer))

    local = keychain_identities()
    if not local:
        fail("no Developer ID Application certificate with its private key is in the keychain")

    # The account's Developer ID certificates that are in the keychain, newest first.
    certs = []
    for kind in CERT_TYPES:
        data = api("GET", f"/v1/certificates?filter%5BcertificateType%5D={kind}&limit=200")["data"]
        for c in data:
            digest = sha1(base64.b64decode(c["attributes"]["certificateContent"]))
            if digest in local:
                certs.append((c["attributes"]["expirationDate"], c["id"], digest))
    if not certs:
        fail("the Developer ID certificate in the keychain isn't one of this account's (or was revoked)")
    certs.sort(reverse=True)
    _, cert_id, cert_sha1 = certs[0]

    result = {"certificate": cert_sha1, "profiles": {}}
    for identifier in bundles:
        query = urllib.parse.quote(identifier)
        found = api("GET", f"/v1/bundleIds?filter%5Bidentifier%5D={query}&limit=50")["data"]
        bundle = next((b for b in found if b["attributes"]["identifier"] == identifier), None)
        if bundle is None:
            fail(f"there's no App ID {identifier} in the account")
        name = f"{identifier} Developer ID"
        existing = api(
            "GET",
            f"/v1/profiles?filter%5Bname%5D={urllib.parse.quote(name)}&filter%5BprofileType%5D=MAC_APP_DIRECT&limit=50",
        )["data"]
        profile = None
        for p in existing:
            content = base64.b64decode(p["attributes"]["profileContent"])
            info = plistlib.loads(subprocess.run(
                ["security", "cms", "-D"], input=content, capture_output=True, check=True
            ).stdout)
            digests = {sha1(d) for d in info.get("DeveloperCertificates", [])}
            if p["attributes"]["profileState"] == "ACTIVE" and cert_sha1 in digests and profile is None:
                profile = (p["attributes"]["uuid"], content)
            else:
                # For an older certificate, or invalid: replaced by the new one below.
                api("DELETE", f"/v1/profiles/{p['id']}")
        if profile is None:
            made = api("POST", "/v1/profiles", {"data": {
                "type": "profiles",
                "attributes": {"name": name, "profileType": "MAC_APP_DIRECT"},
                "relationships": {
                    "bundleId": {"data": {"type": "bundleIds", "id": bundle["id"]}},
                    "certificates": {"data": [{"type": "certificates", "id": cert_id}]},
                },
            }})["data"]["attributes"]
            profile = (made["uuid"], base64.b64decode(made["profileContent"]))
            print(f"Made the profile \"{name}\"", file=sys.stderr)
        uuid, content = profile
        for d in INSTALL_DIRS:
            os.makedirs(d, exist_ok=True)
            with open(os.path.join(d, f"{uuid}.provisionprofile"), "wb") as f:
                f.write(content)
        result["profiles"][identifier] = uuid
    print(json.dumps(result))


if __name__ == "__main__":
    main()
