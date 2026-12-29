#!/usr/bin/env python3
"""Send an uploaded Huske for iPhone build to App Review.

    ios/scripts/submit-app-store.py --version 0.20.0 --build 20270105.930

Runs in the ``submit`` job of ``.github/workflows/ios-app-store.yml`` after the
upload. It does what used to be done by hand in App Store Connect:

1. waits for Apple to finish processing the build;
2. releases an approved version still waiting for the developer, and takes an
   older submission back out of review, so the new one can exist;
3. creates (or reuses) the version, set to release itself once approved;
4. writes the listing text from ``ios/AppStore/listing.md``, attaches the
   build and submits.

Screenshots and the creative asset carry over from the previous version; new
art is still uploaded by hand. Rerunning is safe: a version that is already in
review with this build, or already out, is left alone.

Needs ``pyjwt[crypto]`` and the App Store Connect API key in ``APPLE_API_KEY_ID``,
``APPLE_API_ISSUER_ID`` and ``APPLE_API_KEY_P8`` (base64 of the .p8) or
``ASC_KEY_PATH``. ``--dry-run`` only reads and says what it would do.
"""

from __future__ import annotations

import argparse
import base64
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any, NoReturn

API = "https://api.appstoreconnect.apple.com"
APP_ID = "6838172707"
LOCALE = "en-US"
LISTING = Path(__file__).resolve().parents[1] / "AppStore" / "listing.md"

#: Approved or out: nothing left to submit.
DONE_STATES = {
    "READY_FOR_SALE",
    "PENDING_APPLE_RELEASE",
    "PROCESSING_FOR_APP_STORE",
    "REPLACED_WITH_NEW_VERSION",
    "REMOVED_FROM_SALE",
}
IN_REVIEW_STATES = {"WAITING_FOR_REVIEW", "IN_REVIEW"}
EDITABLE_STATES = {
    "PREPARE_FOR_SUBMISSION",
    "DEVELOPER_REJECTED",
    "REJECTED",
    "METADATA_REJECTED",
    "INVALID_BINARY",
}


def die(message: str) -> NoReturn:
    print(f"error: {message}", file=sys.stderr)
    sys.exit(1)


# ---------------------------------------------------------------------------
# Listing text
# ---------------------------------------------------------------------------


def listing_section(text: str, heading: str) -> str | None:
    """Body of the ``## <heading> ...`` section of listing.md, or None."""
    match = re.search(rf"^## {re.escape(heading)}[^\n]*\n(.*?)(?=^## |\Z)", text, re.S | re.M)
    return match.group(1).strip() if match else None


def listing_fields(text: str, version: str) -> dict[str, str]:
    """The localization attributes App Store Connect should carry for ``version``.

    "What's New" comes from the section whose heading names this version; a
    release with no iPhone notes of its own gets the line that says so.
    """
    news = re.search(
        rf"^## What's New[^\n]*: {re.escape(version)}[ \t]*\n(.*?)(?=^## |\Z)", text, re.S | re.M
    )
    fields = {
        "whatsNew": news.group(1).strip()
        if news
        else f"Improvements and fixes, in step with Huske for Mac {version}."
    }
    limits = {"whatsNew": 4000, "description": 4000, "promotionalText": 170, "keywords": 100}
    for key, heading in (
        ("description", "Description"),
        ("promotionalText", "Promotional text"),
        ("keywords", "Keywords"),
    ):
        body = listing_section(text, heading)
        if not body:
            die(f"listing.md has no `## {heading}` section")
        fields[key] = body
    for key, value in fields.items():
        size = len(value.encode()) if key == "keywords" else len(value)
        if size > limits[key]:
            die(f"listing.md: {key} is {size} long, the limit is {limits[key]}")
    return fields


# ---------------------------------------------------------------------------
# App Store Connect API
# ---------------------------------------------------------------------------


class Client:
    def __init__(self, key_id: str, issuer: str, key: str, *, dry_run: bool) -> None:
        self.key_id, self.issuer, self.key, self.dry_run = key_id, issuer, key, dry_run

    def _token(self) -> str:
        import jwt  # pyjwt[crypto]; only the live client needs it

        now = int(time.time())
        return jwt.encode(
            {"iss": self.issuer, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
            self.key,
            algorithm="ES256",
            headers={"kid": self.key_id},
        )

    def call(
        self,
        method: str,
        path: str,
        body: dict[str, Any] | None = None,
        query: dict[str, str] | None = None,
    ) -> dict[str, Any]:
        url = API + path
        if query:
            url += "?" + urllib.parse.urlencode(query)
        if self.dry_run and method != "GET":
            print(f"  [dry run] {method} {path}")
            return {"data": {"id": "dry-run", "attributes": {}}}
        for attempt in range(5):
            request = urllib.request.Request(
                url,
                method=method,
                data=json.dumps(body).encode() if body else None,
                headers={
                    "Authorization": f"Bearer {self._token()}",
                    "Content-Type": "application/json",
                },
            )
            try:
                with urllib.request.urlopen(request, timeout=60) as response:
                    raw = response.read()
                return json.loads(raw) if raw else {}
            except urllib.error.HTTPError as error:
                detail = error.read().decode(errors="replace")
                if (error.code == 429 or error.code >= 500) and attempt < 4:
                    time.sleep(20 * (attempt + 1))
                    continue
                raise ApiError(method, path, error.code, detail) from error
            except urllib.error.URLError:
                if attempt == 4:
                    raise
                time.sleep(20)
        raise AssertionError("unreachable")


class ApiError(RuntimeError):
    def __init__(self, method: str, path: str, status: int, detail: str) -> None:
        self.status = status
        try:
            errors = json.loads(detail)["errors"]
            detail = "; ".join(f"{e.get('title')}: {e.get('detail')}" for e in errors)
        except (ValueError, KeyError, TypeError):
            pass
        super().__init__(f"{method} {path} → HTTP {status}: {detail}")


def relation(kind: str, ident: str) -> dict[str, Any]:
    return {"data": {"type": kind, "id": ident}}


def state_of(version: dict[str, Any]) -> str:
    attributes = version["attributes"]
    return str(attributes.get("appStoreState") or attributes.get("appVersionState"))


def submissions_query(states: str) -> dict[str, str]:
    return {"filter[app]": APP_ID, "filter[platform]": "IOS", "filter[state]": states}


def versions(client: Client) -> list[dict[str, Any]]:
    return list(
        client.call(
            "GET",
            f"/v1/apps/{APP_ID}/appStoreVersions",
            query={"filter[platform]": "IOS", "limit": "10"},
        ).get("data", [])
    )


def wait_for_build(client: Client, version: str, build: str, timeout_s: int) -> str:
    """The id of the processed build, waiting while Apple works on it."""
    deadline = time.time() + timeout_s
    while True:
        found = client.call(
            "GET",
            "/v1/builds",
            query={
                "filter[app]": APP_ID,
                "filter[version]": build,
                "filter[preReleaseVersion.version]": version,
            },
        ).get("data", [])
        state = found[0]["attributes"]["processingState"] if found else "NOT_LISTED"
        if state == "VALID":
            return str(found[0]["id"])
        if state in ("INVALID", "FAILED"):
            die(f"Apple rejected build {build} while processing it ({state}); see the email")
        if time.time() > deadline:
            die(f"build {build} is still {state} after {timeout_s // 60} minutes; rerun this job")
        print(f"build {build}: {state}, waiting")
        time.sleep(60)


def release_approved(client: Client, version: dict[str, Any]) -> None:
    print(f"releasing approved version {version['attributes']['versionString']}")
    client.call(
        "POST",
        "/v1/appStoreVersionReleaseRequests",
        {
            "data": {
                "type": "appStoreVersionReleaseRequests",
                "relationships": {
                    "appStoreVersion": relation("appStoreVersions", version["id"])
                },
            }
        },
    )


def cancel_submissions(client: Client, version: dict[str, Any], states: str) -> None:
    """Take whatever is in review (or unresolved) back, and wait until it is editable."""
    pending = client.call(
        "GET",
        "/v1/reviewSubmissions",
        query=submissions_query(states),
    ).get("data", [])
    for submission in pending:
        print(f"cancelling review submission {submission['id']}")
        client.call(
            "PATCH",
            f"/v1/reviewSubmissions/{submission['id']}",
            {
                "data": {
                    "type": "reviewSubmissions",
                    "id": submission["id"],
                    "attributes": {"canceled": True},
                }
            },
        )
    if client.dry_run or not pending:
        return
    for _ in range(60):
        current = next(v for v in versions(client) if v["id"] == version["id"])
        if state_of(current) in EDITABLE_STATES:
            return
        time.sleep(10)
    die("the old submission did not leave review within 10 minutes; rerun this job")


def set_release_after_approval(client: Client, version_id: str) -> None:
    client.call(
        "PATCH",
        f"/v1/appStoreVersions/{version_id}",
        {
            "data": {
                "type": "appStoreVersions",
                "id": version_id,
                "attributes": {"releaseType": "AFTER_APPROVAL"},
            }
        },
    )


def prepare_version(client: Client, version: str) -> str | None:
    """The id of an editable ``version``, or None when there is nothing to do."""
    listed = versions(client)
    target = next((v for v in listed if v["attributes"]["versionString"] == version), None)
    if target and state_of(target) in DONE_STATES:
        print(f"{version} is already {state_of(target)}")
        return None
    if target and state_of(target) == "PENDING_DEVELOPER_RELEASE":
        release_approved(client, target)
        return None

    # An approved version nobody released blocks the next one.
    for other in listed:
        if state_of(other) == "PENDING_DEVELOPER_RELEASE":
            release_approved(client, other)

    current = target or next(
        (v for v in listed if state_of(v) in EDITABLE_STATES | IN_REVIEW_STATES), None
    )
    if current is None:
        print(f"creating version {version}")
        created = client.call(
            "POST",
            "/v1/appStoreVersions",
            {
                "data": {
                    "type": "appStoreVersions",
                    "attributes": {
                        "platform": "IOS",
                        "versionString": version,
                        "releaseType": "AFTER_APPROVAL",
                    },
                    "relationships": {"app": relation("apps", APP_ID)},
                }
            },
        )
        return str(created["data"]["id"])

    if state_of(current) in IN_REVIEW_STATES:
        cancel_submissions(client, current, "WAITING_FOR_REVIEW,IN_REVIEW")
    elif state_of(current) in ("REJECTED", "METADATA_REJECTED", "INVALID_BINARY"):
        cancel_submissions(client, current, "UNRESOLVED_ISSUES")
    if current["attributes"]["versionString"] != version:
        print(f"renaming version {current['attributes']['versionString']} → {version}")
        client.call(
            "PATCH",
            f"/v1/appStoreVersions/{current['id']}",
            {
                "data": {
                    "type": "appStoreVersions",
                    "id": current["id"],
                    "attributes": {"versionString": version},
                }
            },
        )
    return str(current["id"])


def write_listing(client: Client, version_id: str, fields: dict[str, str]) -> None:
    if client.dry_run and version_id == "dry-run":
        print(f"  [dry run] would write {', '.join(fields)}")
        return
    localizations = client.call(
        "GET", f"/v1/appStoreVersions/{version_id}/appStoreVersionLocalizations"
    ).get("data", [])
    localization = next((x for x in localizations if x["attributes"]["locale"] == LOCALE), None)
    if localization is None:
        die(f"the version has no {LOCALE} localization")
    client.call(
        "PATCH",
        f"/v1/appStoreVersionLocalizations/{localization['id']}",
        {
            "data": {
                "type": "appStoreVersionLocalizations",
                "id": localization["id"],
                "attributes": fields,
            }
        },
    )


def submit(client: Client, version_id: str) -> None:
    open_submissions = client.call(
        "GET",
        "/v1/reviewSubmissions",
        query=submissions_query("READY_FOR_REVIEW"),
    ).get("data", [])
    if open_submissions:
        submission_id = open_submissions[0]["id"]
    else:
        submission_id = client.call(
            "POST",
            "/v1/reviewSubmissions",
            {
                "data": {
                    "type": "reviewSubmissions",
                    "attributes": {"platform": "IOS"},
                    "relationships": {"app": relation("apps", APP_ID)},
                }
            },
        )["data"]["id"]
    try:
        client.call(
            "POST",
            "/v1/reviewSubmissionItems",
            {
                "data": {
                    "type": "reviewSubmissionItems",
                    "relationships": {
                        "reviewSubmission": relation("reviewSubmissions", submission_id),
                        "appStoreVersion": relation("appStoreVersions", version_id),
                    },
                }
            },
        )
    except ApiError as error:
        if error.status != 409:  # already an item of this submission
            raise
        print(f"note: {error}")
    client.call(
        "PATCH",
        f"/v1/reviewSubmissions/{submission_id}",
        {
            "data": {
                "type": "reviewSubmissions",
                "id": submission_id,
                "attributes": {"submitted": True},
            }
        },
    )


def run(client: Client, version: str, build: str, fields: dict[str, str], wait_s: int) -> None:
    listed = versions(client)
    print(
        "App Store versions: "
        + ", ".join(f"{v['attributes']['versionString']} {state_of(v)}" for v in listed[:4])
    )
    target = next((v for v in listed if v["attributes"]["versionString"] == version), None)
    build_id = wait_for_build(client, version, build, wait_s)

    if target and state_of(target) in IN_REVIEW_STATES:
        attached = client.call("GET", f"/v1/appStoreVersions/{target['id']}/build").get("data")
        if attached and attached["id"] == build_id:
            print(f"{version} ({build}) is already {state_of(target)}; keeping it")
            set_release_after_approval(client, target["id"])
            print("it releases itself once approved")
            return

    version_id = prepare_version(client, version)
    if version_id is None:
        return
    set_release_after_approval(client, version_id)
    write_listing(client, version_id, fields)
    client.call(
        "PATCH",
        f"/v1/appStoreVersions/{version_id}/relationships/build",
        relation("builds", build_id),
    )
    submit(client, version_id)
    print(f"submitted {version} ({build}); it releases itself once approved")


def read_key() -> str:
    if encoded := os.environ.get("APPLE_API_KEY_P8"):
        return base64.b64decode(encoded).decode()
    if path := os.environ.get("ASC_KEY_PATH"):
        return Path(path).read_text(encoding="utf-8")
    die("set APPLE_API_KEY_P8 (base64) or ASC_KEY_PATH")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", required=True, help="marketing version, e.g. 0.20.0")
    parser.add_argument("--build", required=True, help="build number, e.g. 20270105.930")
    parser.add_argument("--wait", type=int, default=3600, help="seconds to wait for processing")
    parser.add_argument("--dry-run", action="store_true", help="read only")
    args = parser.parse_args()

    fields = listing_fields(LISTING.read_text(encoding="utf-8"), args.version)
    key_id = os.environ.get("APPLE_API_KEY_ID") or die("set APPLE_API_KEY_ID")
    issuer = os.environ.get("APPLE_API_ISSUER_ID") or die("set APPLE_API_ISSUER_ID")
    client = Client(key_id, issuer, read_key(), dry_run=args.dry_run)
    try:
        run(client, args.version, args.build, fields, args.wait)
    except ApiError as error:
        die(str(error))
    return 0


if __name__ == "__main__":
    sys.exit(main())
