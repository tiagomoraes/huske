# Release playbook

The complete reference is [`docs/releasing.md`](releasing.md). This document
is the operational checklist: the one command, what runs by itself, and what
still needs a person.

## Ship a release

Write the release notes under `## Unreleased` in `CHANGELOG.md` (and, when the
iPhone app changed, a `## What's New (4000): X.Y.Z` section in
`ios/AppStore/listing.md`), merge them to `develop`, then:

```bash
uv run scripts/ship.py X.Y.Z             # --install also updates this Mac
uv run scripts/ship.py X.Y.Z --dry-run   # where the release stands; changes nothing
```

It needs `git`, `gh` signed in as a maintainer, `uv`, and macOS for the app
check. It works in throwaway clones, so your checkouts are not touched. If it
stops, fix what it names and run the same command again: every finished step is
skipped.

## What happens

| Step | Done by |
|---|---|
| Release-prep PR to `develop` (version, CHANGELOG, website, README pin) | `ship.py` → `release.py`; merged when CI passes |
| Promotion PR `develop` → `main`, titled `release: vX.Y.Z` | `ship.py`; merged with a merge commit when CI passes |
| Tag and GitHub release | `ship.py` → `release-finalize.py` |
| PyPI, signed and notarized `Huske.app.zip` | `release.yml` |
| Homebrew tap: formula, build from source, `brew test`, push | `release.yml`, job `homebrew` |
| Website | `pages.yml`, on the push to `main` |
| iPhone build, upload, and submission for App Review | `ios-app-store.yml`, jobs `upload` and `submit` |
| Back-merge `main` → `develop` | `back-merge.yml`; merged when its diff is empty |
| Jobs GitHub dropped for lack of a runner | `rerun-capacity.yml` |
| Published app is Developer ID, notarized and stapled | `ship.py` |

The iPhone version releases itself once Apple approves it. Submitting a new one
while an older one is still in review takes the older one back and replaces it;
an approved version still waiting for release is released first.

## What still needs a person

- **Release notes.** The website entry is converted from the CHANGELOG as is;
  keep bullets short, or tighten them in the release-prep PR before it merges.
- **New App Store art**, when the iPhone UI changed: screenshots and the header
  carry over from the previous version. Render with `ios/AppStore/art/capture.sh`
  and `render.sh` and upload them in App Store Connect before shipping.
- **App Review rejections**: answer in App Store Connect.
- **Legal agreements, expired certificates, profiles or keys.** The jobs fail
  and say which ([`releasing.md`](releasing.md#macos-app-signing-and-notarization)).
- **A real CI failure.** `ship.py` stops and links the run.

## Retrying one part

```bash
# The Homebrew tap, for a release already out
gh workflow run release.yml -f homebrew_version=X.Y.Z

# The App Store submission, for a build already uploaded
gh workflow run ios-app-store.yml -f submit_version=X.Y.Z -f submit_build=YYYYMMDD.HHMM
#   add -f dry_run=true to only see what it would do
```

A job that failed in a release run can also be rerun from the Actions page.

## By hand

If `ship.py` cannot be used, the steps are the same:

```bash
git switch develop && git pull --ff-only
python scripts/release.py X.Y.Z            # opens the release-prep PR; merge it
gh pr create --base main --head develop --title "release: vX.Y.Z" \
  --body "Promotes develop to main for huske vX.Y.Z."
#   merge with "Create a merge commit", never squash or rebase
python scripts/release-finalize.py X.Y.Z   # tag, GitHub release
#   the workflows do the rest; merge the back-merge PR with a merge commit
```

Why a merge commit: the back-merge brings `main`'s tip into `develop` as
ancestry. A squashed promotion has no such tip, and every later
`develop -> main` PR shows "out of date".

The tap by hand (under Python 3.13, the formula's interpreter):

```bash
python3.13 scripts/update-homebrew-tap.py X.Y.Z
brew install --build-from-source tiagomoraes/huske/huske
brew test tiagomoraes/huske/huske
cd "$(brew --repo tiagomoraes/huske)"
git add Formula/huske.rb && git commit -m "Update huske to vX.Y.Z" && git push
```

## Hotfix flow

Hotfixes start from `main`, not `develop`:

```bash
git fetch origin --prune --tags
git switch main && git pull --ff-only
git switch -c hotfix/<short-fix>
# ...edit, bump version (patch), update CHANGELOG, commit...
gh pr create --base main --head hotfix/<short-fix> --title "hotfix: <short fix>"
```

After that merges, `uv run scripts/ship.py X.Y.Z` tags `main` and carries on
from there. The back-merge workflow recognises both `release: v…` and
`hotfix:…` titles.

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `release-finalize.py` says "main HEAD is not a merge commit" | Promotion PR was squashed | The release is unaffected, but the back-merge adds no ancestry. Open the next release from `develop` rebased onto `main`. |
| PyPI publish fails | Trusted publisher not configured, or the workflow was renamed | [`releasing.md` → PyPI Trusted Publishing](releasing.md#pypi-trusted-publishing) |
| `homebrew` job fails to build | A new dependency has no wheel, or needs a system library | Fix the formula in the tap by hand, then rerun with `homebrew_version` |
| `homebrew` job fails to push | The tap deploy key was removed | [`releasing.md` → Homebrew](releasing.md#homebrew) |
| `submit` job fails | Apple refused a step; the message is Apple's | Fix it in App Store Connect or `listing.md`, then rerun the job |
| `Huske.app.zip` is ad-hoc signed | A signing secret is missing or empty; the build job degrades instead of failing | Restore the secret and ship a patch release |
| Notarization fails | Apple rejected it, or the certificate or API key expired | Read the printed `notarytool log`, fix, rerun `Release` from the tag |

Never swap an asset on a published release, or move a release tag: fix forward
with a patch release.
