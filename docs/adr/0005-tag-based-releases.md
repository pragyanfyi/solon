# 5. Tag-based releases instead of release-please

- Status: Accepted
- Date: 2026-12-23

## Context

The repo setup playbook (from the `unfold` web app) uses release-please: it keeps a release PR open with the version bump and `CHANGELOG.md`, and merging it creates the release. Because branch protection requires checks, release PRs must be opened with a GitHub App token, which adds an App, a variable and a secret to maintain.

On 2026-12-23 we checked how popular open-source Mac apps release, by reading their workflow files: Rectangle, IINA, Ice, Maccy, CodeEdit, Stats, AltTab and MonitorControl. None uses release-please. Stats builds, notarizes and publishes when a tag is pushed. CodeEdit uses a manually started workflow. AltTab releases automatically on every merge with semantic-release. The others' workflows only build or lint, so releases appear to be done by hand.

Solon ships discrete, signed app builds, not continuous deploys, and has one maintainer.

## Decision

- A release is made by pushing an annotated `vX.Y.Z` tag on a commit on `main`. A workflow triggered by the tag builds, signs, notarizes and publishes it (issue #5).
- The version lives only in the tag. Release builds pass `MARKETING_VERSION` from the tag and set `CURRENT_PROJECT_VERSION` to the commit count. `project.yml` keeps `0.0.0` for local builds.
- Release notes are GitHub's generated notes from merged PR titles, which already follow Conventional Commits. There is no `CHANGELOG.md`.
- The maintainer picks the SemVer bump by hand (`docs/operations/releasing.md`).
- A tag ruleset stops `v*` tags from being updated or deleted, and lets only admins create them.

## Consequences

- No GitHub App, no release PRs, no bot commits on `main`.
- Choosing a version number is a manual step and can be wrong. Low risk with one maintainer, and easy to correct with the next release.
- No changelog file in the repo; the GitHub Releases page is the changelog.
- This departs from the playbook for this repo only.
