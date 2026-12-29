#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# ///
"""Ship a huske release with one command.

    uv run scripts/ship.py 0.20.0            # release it
    uv run scripts/ship.py 0.20.0 --install  # ... and put it on this Mac
    uv run scripts/ship.py 0.20.0 --dry-run  # say where it stands, change nothing

The steps, each skipped when already done, so a run that stops (a failing test,
a closed laptop) is resumed by running the same command again:

1. open the release-prep PR (``release.py``), wait for CI, merge it;
2. open the promotion PR ``develop`` -> ``main``, wait for CI, merge it;
3. tag ``main`` and create the GitHub release (``release-finalize.py``);
4. follow what the release starts: PyPI, the signed app, the Homebrew tap, the
   iPhone upload and its App Store submission;
5. merge the back-merge PR, check the site, and verify the published app.

Jobs that GitHub dropped for lack of a runner are rerun. Anything else that
fails stops the run and says where.

It works in throwaway clones, so it does not care what your checkouts are doing.
It needs ``git``, ``gh`` (signed in), ``uv``, and macOS for the app check.
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
import tempfile
import time
import tomllib
import urllib.request
from collections import Counter
from collections.abc import Callable
from pathlib import Path
from typing import Any, NoReturn

ROOT = Path(__file__).resolve().parents[1]
REPO = "tiagomoraes/huske"
TEAM_ID = "QD5A8CZK76"
SITE_VERSION_URL = "https://huske.tiagomoraes.cloud/version.js"
TAG_WORKFLOWS = ("release.yml", "ios-app-store.yml")
NO_RUNNER = "not acquired by Runner"
MAX_RERUNS = 10
POLL_S = 60
DEADLINE_S = 6 * 3600


class Stop(RuntimeError):
    """The release cannot go on without a person."""


def die(message: str) -> NoReturn:
    raise Stop(message)


def log(message: str) -> None:
    print(f"[{time.strftime('%H:%M:%S')}] {message}", flush=True)


def run(*args: str, check: bool = True, cwd: Path | None = None) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(list(args), text=True, capture_output=True, cwd=cwd)
    if check and result.returncode != 0:
        die(f"`{' '.join(args)}` failed:\n{(result.stderr or result.stdout).strip()}")
    return result


def stream(*args: str, cwd: Path) -> None:
    """Run a release script, its output in ours."""
    if subprocess.run(list(args), cwd=cwd).returncode != 0:
        die(f"`{' '.join(args)}` failed (see above)")


def gh_json(*args: str) -> Any:
    """`gh ... ` parsed as JSON, retried through GitHub's occasional 5xx."""
    for attempt in range(5):
        result = run("gh", *args, check=False)
        if result.returncode == 0:
            return json.loads(result.stdout or "null")
        if attempt < 4:
            time.sleep(10 * (attempt + 1))
    die(f"`gh {' '.join(args)}` failed: {result.stderr.strip()}")


def wait_until(what: str, probe: Callable[[], Any], timeout_s: int, every_s: int = 15) -> Any:
    deadline = time.time() + timeout_s
    while True:
        if value := probe():
            return value
        if time.time() > deadline:
            die(f"gave up waiting for {what}")
        time.sleep(every_s)


# ---------------------------------------------------------------------------
# Versions, tags and pull requests
# ---------------------------------------------------------------------------


def version_key(version: str) -> tuple[int, ...]:
    return tuple(int(part) for part in version.split("."))


def version_on(branch: str) -> str:
    text = run(
        "gh", "api", "-H", "Accept: application/vnd.github.raw",
        f"repos/{REPO}/contents/pyproject.toml?ref={branch}",
    ).stdout
    return str(tomllib.loads(text)["project"]["version"])


def tag_exists(version: str) -> bool:
    return run("gh", "api", f"repos/{REPO}/git/ref/tags/v{version}", check=False).returncode == 0


def find_pr(head: str, base: str, state: str = "open") -> dict[str, Any] | None:
    found = gh_json(
        "pr", "list", "--repo", REPO, "--head", head, "--base", base, "--state", state,
        "--json", "number,title,state",
    )
    return found[0] if found else None


def create_pr(head: str, base: str, title: str, body: str) -> int:
    url = run(
        "gh", "pr", "create", "--repo", REPO, "--head", head, "--base", base,
        "--title", title, "--body", body,
    ).stdout.strip()
    log(f"opened {url}")
    return int(url.rsplit("/", 1)[-1])


# ---------------------------------------------------------------------------
# Checks and runs
# ---------------------------------------------------------------------------


def check_state(rollup: list[dict[str, Any]]) -> tuple[list[str], list[dict[str, Any]]]:
    """(names still running, checks that failed) of a PR's status check rollup.

    A name that succeeded in one run is not failed because another run of it
    was cancelled or starved: the same commit passed it.
    """
    pending: list[str] = []
    failed: list[dict[str, Any]] = []
    passed: set[str] = set()
    for check in rollup:
        name = check.get("name") or check.get("context") or "?"
        if "state" in check:  # a commit status rather than a check run
            conclusion = check["state"]
            done = conclusion not in ("PENDING", "EXPECTED")
        else:
            conclusion = check.get("conclusion") or ""
            done = check.get("status") == "COMPLETED"
        if not done:
            pending.append(name)
        elif conclusion in ("SUCCESS", "NEUTRAL", "SKIPPED"):
            passed.add(name)
        else:
            failed.append({"name": name, "url": check.get("detailsUrl") or check.get("targetUrl")})
    return (
        [n for n in pending if n not in passed],
        [c for c in failed if c["name"] not in passed],
    )


def run_id_of(url: str | None) -> str | None:
    match = re.search(r"/actions/runs/(\d+)", url or "")
    return match.group(1) if match else None


def real_failures(run_id: str) -> list[str]:
    """Names of the run's failed jobs that failed for a reason other than capacity."""
    jobs = gh_json("api", f"repos/{REPO}/actions/runs/{run_id}/jobs?filter=latest&per_page=100")
    broken = []
    for job in jobs["jobs"]:
        if job["conclusion"] not in ("failure", "cancelled", "timed_out"):
            continue
        notes = gh_json("api", f"repos/{REPO}/check-runs/{job['id']}/annotations")
        if not any(NO_RUNNER in (note.get("message") or "") for note in notes):
            broken.append(job["name"])
    return broken


def rerun(run_id: str, reruns: Counter[str]) -> None:
    broken = real_failures(run_id)
    if broken:
        die(
            f"failed: {', '.join(broken)} — https://github.com/{REPO}/actions/runs/{run_id}\n"
            "Fix it, then run this again."
        )
    if reruns[run_id] >= MAX_RERUNS:
        die(f"run {run_id} got no runner after {MAX_RERUNS} reruns; try again later")
    reruns[run_id] += 1
    log(f"no runner for run {run_id}; rerunning ({reruns[run_id]})")
    # Refused when rerun-capacity.yml got there first, which is just as good.
    run("gh", "run", "rerun", run_id, "--failed", "--repo", REPO, check=False)


def merge_pr(number: int) -> None:
    reruns: Counter[str] = Counter()
    merge_attempts = 0
    deadline = time.time() + DEADLINE_S
    log(f"PR #{number}: waiting for checks")
    while time.time() < deadline:
        pr = gh_json(
            "pr", "view", str(number), "--repo", REPO, "--json",
            "state,mergeable,mergeStateStatus,statusCheckRollup,url",
        )
        if pr["state"] == "MERGED":
            log(f"PR #{number}: merged")
            return
        if pr["state"] != "OPEN" or pr["mergeable"] == "CONFLICTING":
            die(f"PR {pr['url']} is closed or has conflicts")
        if pr["mergeStateStatus"] == "BEHIND":
            run("gh", "pr", "update-branch", str(number), "--repo", REPO, check=False)
            time.sleep(POLL_S)
            continue
        pending, failed = check_state(pr["statusCheckRollup"] or [])
        # No check yet is not "passed": only GitHub saying CLEAN makes it so.
        if pending or (not pr["statusCheckRollup"] and pr["mergeStateStatus"] != "CLEAN"):
            time.sleep(POLL_S)
            continue
        if failed:
            for run_id in {run_id_of(c["url"]) for c in failed}:
                if run_id is None:
                    die(f"checks failed on {pr['url']}: {', '.join(c['name'] for c in failed)}")
                rerun(run_id, reruns)
            time.sleep(POLL_S)
            continue
        # A merge commit, always: squashing the promotion loses main's ancestry.
        result = run("gh", "pr", "merge", str(number), "--repo", REPO, "--merge", check=False)
        if result.returncode != 0:
            merge_attempts += 1
            if merge_attempts > 5:
                die(f"could not merge {pr['url']}: {result.stderr.strip()}")
        time.sleep(15)
    die(f"PR #{number} did not become mergeable in time")


def follow_workflow(workflow: str, tag: str) -> bool:
    """Wait for the tag's run of ``workflow``; True if every job passed."""

    def find() -> str | None:
        runs = gh_json(
            "run", "list", "--repo", REPO, "--workflow", workflow, "--branch", tag,
            "--event", "release", "--limit", "1", "--json", "databaseId",
        )
        return str(runs[0]["databaseId"]) if runs else None

    run_id = wait_until(f"the {workflow} run of {tag}", find, 900)
    reruns: Counter[str] = Counter()
    log(f"{workflow}: https://github.com/{REPO}/actions/runs/{run_id}")
    deadline = time.time() + DEADLINE_S
    while time.time() < deadline:
        state = gh_json("run", "view", run_id, "--repo", REPO, "--json", "status,conclusion")
        if state["status"] == "completed":
            if state["conclusion"] == "success":
                log(f"{workflow}: passed")
                return True
            try:
                rerun(run_id, reruns)
            except Stop as error:
                log(str(error))
                return False
        time.sleep(POLL_S)
    log(f"{workflow}: still running after {DEADLINE_S // 3600} h")
    return False


# ---------------------------------------------------------------------------
# The steps
# ---------------------------------------------------------------------------


def clone(work: Path, branch: str) -> Path:
    url = run("git", "-C", str(ROOT), "remote", "get-url", "origin").stdout.strip()
    target = work / branch
    run("git", "clone", "--quiet", "--branch", branch, url, str(target))
    return target


def release_prep(version: str, work: Path) -> None:
    branch = f"release/v{version}"
    if found := find_pr(branch, "develop"):
        merge_pr(found["number"])
        return
    exists = run(
        "git", "-C", str(ROOT), "ls-remote", "--heads", "origin", branch, check=False
    ).stdout.strip()
    if exists:
        number = create_pr(branch, "develop", f"chore: release v{version}", f"Release v{version}.")
    else:
        # The PR's own CI is the test gate, so the script does not run them here.
        stream(sys.executable, "scripts/release.py", version, "--skip-tests",
               cwd=clone(work, "develop"))
        number = wait_until("the release PR", lambda: find_pr(branch, "develop"), 120)["number"]
    merge_pr(number)


def promote(version: str) -> None:
    title = f"release: v{version}"  # back-merge.yml reads this title
    found = find_pr("develop", "main")
    if found is None:
        number = create_pr("develop", "main", title, f"Promotes develop to main for huske v{version}.")
    else:
        number = found["number"]
        if found["title"] != title:
            run("gh", "pr", "edit", str(number), "--repo", REPO, "--title", title)
    merge_pr(number)


def back_merge(version: str, work: Path) -> None:
    branch = f"chore/sync-main-after-v{version}"

    def find() -> dict[str, Any] | None:
        return find_pr(branch, "develop", state="all")

    try:
        found = wait_until("the back-merge PR", find, 300)
    except Stop:
        stream(sys.executable, "scripts/release-finalize.py", version, "--wait", "0",
               cwd=clone(work / "again", "main"))
        found = wait_until("the back-merge PR", find, 60)
    if found["state"] == "OPEN":
        merge_pr(found["number"])
    else:
        log(f"back-merge PR #{found['number']}: {found['state'].lower()}")


def site_shows(version: str) -> bool:
    def probe() -> bool:
        try:
            request = urllib.request.Request(
                f"{SITE_VERSION_URL}?v={int(time.time())}", headers={"User-Agent": "huske-ship"}
            )
            with urllib.request.urlopen(request, timeout=20) as response:
                return f'window.HUSKE_VERSION = "{version}"' in response.read().decode()
        except OSError:
            return False

    try:
        wait_until(f"the site to show {version}", probe, 600, every_s=30)
    except Stop as error:
        log(str(error))
        return False
    log(f"site: shows {version}")
    return True


def download_app(version: str, work: Path) -> Path:
    """Download the published app and prove it is ours, signed and notarized."""
    folder = work / "app"
    folder.mkdir()
    run("gh", "release", "download", f"v{version}", "--repo", REPO,
        "--pattern", "Huske.app.zip", "--dir", str(folder))
    run("ditto", "-x", "-k", str(folder / "Huske.app.zip"), str(folder))
    app = folder / "Huske.app"
    run("codesign", "--verify", "--deep", "--strict", str(app))
    if f"TeamIdentifier={TEAM_ID}" not in run("codesign", "-dv", "--verbose=2", str(app)).stderr:
        die("the published app is not signed by our team (are the signing secrets set?)")
    run("xcrun", "stapler", "validate", str(app))
    if "Notarized Developer ID" not in run("spctl", "-a", "-vv", "-t", "exec", str(app)).stderr:
        die("Gatekeeper does not see the published app as notarized")
    log("app: Developer ID, notarized, stapled")
    return app


def install(version: str, app: Path) -> None:
    if run("pgrep", "-f", "huske run", check=False).returncode == 0:
        die("a recording is running; stop it, then run this again with --install")
    installed = Path("/Applications/Huske.app")
    run("osascript", "-e", 'tell application "Huske" to quit', check=False)
    wait_until(
        "Huske.app to quit",
        lambda: run("pgrep", "-f", f"{installed}/Contents/MacOS", check=False).returncode != 0,
        30,
        every_s=1,
    )
    if installed.exists():
        shutil.move(installed, Path.home() / ".Trash" / f"Huske {time.strftime('%H.%M.%S')}.app")
    run("ditto", str(app), str(installed))
    for attempt in range(5):  # PyPI's index lags its publish by a minute or two
        result = run(
            "uv", "tool", "install", "--force", "--refresh", "--python", "3.13",
            f"huske=={version}", check=False,
        )
        if result.returncode == 0:
            break
        if attempt == 4:
            die(f"could not install the engine: {result.stderr.strip()}")
        time.sleep(30)
    run("open", "-g", str(installed))
    log(f"installed app and engine {version} on this Mac")


def ship(version: str, *, put_on_this_mac: bool, dry_run: bool, work: Path) -> bool:
    released = tag_exists(version)
    on_main = version_on("main")
    on_develop = version_on("develop")
    log(f"develop {on_develop} · main {on_main} · tag v{version} {'exists' if released else 'missing'}")
    if not released and on_main != version and version_key(version) <= version_key(on_main):
        die(f"{version} is not newer than {on_main}, which is already on main")

    if dry_run:
        if released:
            log("would: follow the release workflows, back-merge, check the site and the app")
        elif on_main == version:
            log("would: tag main and create the GitHub release, then follow it")
        elif on_develop == version:
            log("would: promote develop to main, then release")
        else:
            log("would: open the release-prep PR, merge it, promote, then release")
        return True

    if not released:
        if on_main != version:
            if on_develop != version:
                release_prep(version, work)
            promote(version)
        stream(sys.executable, "scripts/release-finalize.py", version,
               "--wait", "0", "--skip-back-merge", cwd=clone(work, "main"))

    passed = {workflow: follow_workflow(workflow, f"v{version}") for workflow in TAG_WORKFLOWS}
    back_merge(version, work)
    passed["site"] = site_shows(version)
    if sys.platform == "darwin" and passed["release.yml"]:
        app = download_app(version, work)
        if put_on_this_mac:
            install(version, app)

    failed = [name for name, ok in passed.items() if not ok]
    if failed:
        log(f"v{version} is out, but these need a look: {', '.join(failed)}")
        return False
    log(f"v{version} is shipped")
    return True


def main() -> int:
    parser = argparse.ArgumentParser(description=(__doc__ or "").splitlines()[0])
    parser.add_argument("version", help="X.Y.Z")
    parser.add_argument("--install", action="store_true", help="also install it on this Mac")
    parser.add_argument("--dry-run", action="store_true", help="report only")
    args = parser.parse_args()
    version = args.version.lstrip("v")
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        parser.error(f"version {version!r} is not X.Y.Z")
    with tempfile.TemporaryDirectory(prefix="huske-ship-") as tmp:
        try:
            ok = ship(version, put_on_this_mac=args.install, dry_run=args.dry_run, work=Path(tmp))
        except Stop as error:
            log(f"stopped: {error}")
            return 1
        except KeyboardInterrupt:
            log("interrupted; run the same command to resume")
            return 130
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
