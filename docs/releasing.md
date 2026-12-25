# Releasing Notch Companion

Open a pull request, check its preview, merge. GitHub then re-checks the merged
source, ad-hoc signs the app and publishes the ZIP as the latest release. No Apple
developer account is needed.

## Everyday workflow

1. **Branch and PR.** Run the relevant local checks, push, and open a PR against `main`.
2. **Preview.** CI runs the two halves of `scripts/check.sh` side by side, as the
   jobs `Offline tests` and `App build`. `App build` attaches an artifact named
   `notch-companion-preview-pr-<PR>-…` (ZIP, `SHA256SUMS`, `release.json`) to the
   run for 7 days. The app is labeled **Preview**, is built from the PR's merge
   revision, and can never be published as a release. It can appear before the
   tests finish. Fix red checks before merging.
3. **Merge.** Merging an app-affecting change authorizes release publication; there
   is no extra approval step. Agents may merge only when the user authorizes
   merging that task.
4. **Confirm.** Check the Actions run and the
   [release](https://github.com/TimHerder/notch-companion/releases). A merge alone
   doesn't mean the release succeeded.

Repository rulesets require a pull request to change `main` (no approvals, so the
maintainer merges their own PRs) and block force-pushes and deletion of `main`.
Release tags `v*` can be created but never moved or deleted. Green checks aren't
required by a ruleset yet, though the fixed job names now allow it, so "review and
green checks before merging" stays a habit. Only the owner is a collaborator, PR
creation is limited to collaborators, and external contributions are closed
([policy](../CONTRIBUTING.md)).

## Which merges release

A release needs both jobs green on `main` for the merge commit of a merged PR. A
direct push to `main` never releases. Only changes to these paths release:

- `Sources/**`, `app/**`, `Package.swift`, `Package.resolved`, `LICENSE`
- `scripts/build-app.sh`, `scripts/release.py`, `scripts/ci-release.py`

Changes to other files are still checked but don't publish, and they don't
publish an earlier failed app change either. To ship that change, rerun its
workflow or merge the next app-affecting PR. Release runs on `main` queue rather
than cancel. If a newer commit already has a release tag, an older queued commit
is skipped. PR runs cancel outdated runs for the same PR.

A green run covers the offline tests, signature and bundle checks. It doesn't
cover signed-in agent behavior, physical notch interaction or Gatekeeper on
another Mac. Track those in [verification](verification.md), and keep the
authenticated Mac mini off hosted jobs.

## When GitHub cannot allocate a Mac

Sometimes GitHub never gives a job a `macos-26` runner and gives up after about 15
minutes (no runner assigned, no steps run, and the annotation *"The job was not
acquired by Runner of type hosted even after multiple attempts"*). The
`Recover runner allocation` workflow then retries up to three times. It reruns just
that job, or the whole run if both Mac jobs were affected or if keeping `App build`
on `main` would keep an old version plan. Recovery applies only to
`main` pushes, and to open collaborator PRs whose head hasn't changed.

Anything else stays failed for you to investigate: a failed test, build or
publish, a manual cancellation or an unknown error, also when it happens beside an
unallocated job. Recovery has `actions: write` only, checks out default-branch
code, and never runs PR code or downloaded artifacts. If GitHub changes its error
message, recovery stops instead of guessing.

There is no Intel fallback. It was removed on 2026-12-26: 18 of its last 18 check
runs failed or were cancelled, mostly at the 30-minute limit.

## Versions

Versions are `YYYY.M.D-rN` (e.g. `2026.10.28-r2`). The date is the time the
workflow was created, in Europe/Berlin, and the build number increases across
every release. CI reads the existing tags to pick the next unused counter and
writes `build/ci-version.json` (`NOTCH_VERSION_FILE`). There are no bot commits.
`app/version.json` is only a fallback for local builds.

The bundle stores the date in `CFBundleShortVersionString`, the build in
`CFBundleVersion`, and the full version in `NotchCompanionReleaseVersion`. Each
release's annotated tag and packaged `release.json` record the version, build,
commit, run and PR.

To rebuild a release, check out its tag and confirm `release.json` names that
commit. Copy just its `version` and `build` into `build/rebuild-version.json`, then:

```sh
NOTCH_VERSION_FILE=build/rebuild-version.json ./scripts/build-app.sh
```

This uses the same source and version, though the bytes may differ. Never
upload a rebuild over a published ZIP.

## Pipeline and retries

`scripts/ci-release.py` runs in three stages: `plan` (preview, release or
nothing, plus the version), `package` (zips the already-checked app), and
`publish` (eligible `main` releases only). `scripts/release.py` remains an
optional manual tool. `publish` runs on Linux: packaging verified the signature,
resources and architecture on macOS, and the publisher checks the manifest and
checksums of those same bytes.

Both Mac jobs cache `.build` holding only the pinned dependency, saved before any
app code compiles. The key covers the Xcode path, `Package.swift` and
`Package.resolved`, so a changed Xcode or dependency starts fresh.

Published tags and assets are permanent. A retry may complete the same release,
but it never moves a tag or replaces different bytes. After each write the
publisher re-reads GitHub for up to about 30 seconds, because GitHub's release
and asset lists can lag a write; it never repeats the write while waiting.

- **Publish failed after checks passed:** rerun only the failed publish job. It
  reuses the original artifact. Rerunning the whole workflow rebuilds the app,
  and the new bytes are refused if the release already has assets.
- **Publish says the publication plan changed:** another release landed first.
  Nothing was published, so rerun all jobs to plan a new version.
- **Checks failed:** investigate, then rerun. Source fixes go through a new PR.
- **Mismatched metadata or assets:** investigate and make a new release. Never
  force-push, or delete a published release.

There is no in-app updater. Users replace the app once their sessions are idle.

## License and history

The build copies [LICENSE](../LICENSE) into `Contents/Resources/LICENSE` before
signing. This repository starts from a single reviewed snapshot. Earlier history
lives in the private `notch-companion-private` and `notch-companion-prerelease`
archives, including their PRs, tags and releases. Never merge or push their commits,
branches or tags here.

## Public repository

The maintainer made the repository public on 2026-11-08, before the full
[release acceptance](verification.md#release-acceptance) had passed. The accepted
gaps are listed in the [verification record](verification.md). At the switch, all
pushed branches and tags were pattern-scanned for credentials and author emails,
private vulnerability reporting was turned on, PR creation stayed limited to
collaborators, and the rulesets above were added.

Releases, Actions logs and artifacts are public too. Keep credentials, personal
paths and private session content out of them.

Developer ID signing and notarization, universal binaries and an in-app updater
are future options. No workflow changes repository visibility.
