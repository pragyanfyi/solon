# 5. Tag-based releases instead of release-please

- Status: Accepted
- Date: 2026-12-23
- Implementation: planned. The release workflow is issue #5; until it lands, pushing a tag only creates the tag.

## Context

The repo setup playbook (from the `unfold` web app) uses release-please: it keeps a release PR open with the version bump and `CHANGELOG.md`, and merging it creates the release. Resources that release-please creates with the default `GITHUB_TOKEN` do not trigger other workflows ([release-please-action README](https://github.com/googleapis/release-please-action/blob/27f1e904f8f8/README.md), "GitHub Credentials", read 2026-12-23). Our branch protection requires checks on every PR, so release PRs would need a GitHub App or personal token, adding an App, a variable and a secret to maintain.

On 2026-12-23 we read the `.github/workflows` directory of eight popular open-source Mac apps, at these revisions:

| Project | Revision | Release approach seen |
| --- | --- | --- |
| [Rectangle](https://github.com/rxhanson/Rectangle/tree/79a922da41a8/.github/workflows) | `79a922da41a8` | CI build only |
| [IINA](https://github.com/iina/iina/tree/196d9ba7e721/.github/workflows) | `196d9ba7e721` | CI, spelling, issue automation only |
| [Ice](https://github.com/jordanbaird/Ice/tree/11edd39115f3/.github/workflows) | `11edd39115f3` | Lint only |
| [Maccy](https://github.com/p0deje/Maccy/tree/4f63376667ef) | `4f63376667ef` | No workflows |
| [MonitorControl](https://github.com/MonitorControl/MonitorControl/tree/21f88557399d) | `21f88557399d` | No workflows |
| [CodeEdit](https://github.com/CodeEditApp/CodeEdit/tree/fa2aebd86373/.github/workflows) | `fa2aebd86373` | Manually started (`workflow_dispatch`) release workflow |
| [Stats](https://github.com/exelban/stats/tree/9b0796cf8e1a/.github/workflows) | `9b0796cf8e1a` | Build, notarize and publish on tag push |
| [AltTab](https://github.com/lwouis/alt-tab-macos/tree/88e404ca3722/.github/workflows) | `88e404ca3722` | semantic-release on every merge |

None uses release-please. Where no release workflow exists, releases appear to be made by hand; we did not confirm that with the maintainers.

Solon ships discrete, signed app builds, not continuous deploys, and has one maintainer.

## Decision

- A release will be made by pushing an annotated `vX.Y.Z` tag on a commit on `main`. A workflow triggered by the tag will build, sign, notarize and publish it (issue #5).
- The version lives only in the tag. Release builds will pass `MARKETING_VERSION` from the tag.
- The build number (`CURRENT_PROJECT_VERSION`) will be the commit count of the tagged commit. `main` has linear history (enforced by the "Protect main" ruleset), so a later commit always has a higher count. The workflow will refuse a tag unless its commit comes strictly after the previous release's commit, so each release's build number is higher than the last. Sparkle needs this to order updates: it compares the incrementing `CFBundleVersion` to find the latest version ([Sparkle documentation](https://sparkle-project.org/documentation/); [Publishing an update](https://sparkle-project.org/documentation/publishing/); both read 2026-12-24).
- `project.yml` keeps `MARKETING_VERSION: 0.0.0` for local builds.
- Release notes will be GitHub's generated notes: a list of merged pull requests, contributors and a full-changelog link ([GitHub docs](https://docs.github.com/en/repositories/releasing-projects-on-github/automatically-generated-release-notes), read 2026-12-24). Our PR titles already follow Conventional Commits. There is no `CHANGELOG.md`.
- The maintainer picks the SemVer bump by hand (`docs/operations/releasing.md`).
- Two tag rulesets: only admins may create `v*` tags, and nobody, admins included, may update or delete them.

## Consequences

- No GitHub App, no release PRs, no bot commits on `main`.
- Choosing a version number is a manual step and can be wrong. Low risk with one maintainer, and fixed by the next release.
- Re-releasing the same commit under a new version is not possible, and neither is releasing an older commit; a new release needs at least one new commit after the previous release.
- Deleting a mistaken tag requires temporarily excluding that one tag from the immutability ruleset, a deliberate step (`docs/operations/releasing.md`).
- No changelog file in the repo; the GitHub Releases page is the changelog.
- This departs from the playbook for this repo only.
