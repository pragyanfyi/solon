# Releasing

Releases are automated by [release-please](https://github.com/googleapis/release-please). Nobody tags by hand and nobody edits `CHANGELOG.md`.

## How it works

1. PRs are squash-merged to `main` with Conventional Commit titles.
2. On every push to `main`, the `Release Please` workflow reads the commits since the last release and opens or updates a single **release PR** (`chore(release): X.Y.Z`) with the version bump and the generated `CHANGELOG.md`.
3. When a maintainer merges the release PR, release-please creates the `vX.Y.Z` tag and the GitHub Release.

Signing, notarization, the Sparkle appcast and the Homebrew cask are planned as a job in the same workflow that runs only when a release was created (issue #5). Until then a release has no downloadable app.

| Commit type | Effect while `0.x` | Effect from `1.0.0` |
| --- | --- | --- |
| `feat` | minor (0.1.0 → 0.2.0) | minor |
| `fix`, `perf` | patch | patch |
| `feat!` / `BREAKING CHANGE:` | minor (`bump-minor-pre-major`) | major |
| `docs`, `chore`, `ci`, `build`, `test`, `style` | none, hidden from changelog | none |

### Where the version lives

| File | Updated by |
| --- | --- |
| `.release-please-manifest.json` | release-please (its record of the last release) |
| `version.txt` | release-please (`simple` release type) |
| `apps/macos/project.yml` → `MARKETING_VERSION` | release-please, via the `# x-release-please-version` comment on that line. Do not remove the comment. |

The build number (`CURRENT_PROJECT_VERSION`) is not stored: the release build will set it to the commit count (`git rev-list --count HEAD`), so it always increases, which Sparkle requires.

## Why a GitHub App token

Events created with the default `GITHUB_TOKEN` do not trigger other workflows. A release PR opened with it would never run `Check`, `DCO` or `Validate PR title`, and branch protection would block it forever. The workflow therefore uses a short-lived token minted from a GitHub App. For the same reason, release building runs inside this workflow rather than in a separate "on release published" workflow.

## One-time setup: GitHub App

1. GitHub → **Settings → Developer settings → GitHub Apps → New GitHub App**.
2. Fields:
   - Name: `Solon Release Bot` (must be globally unique; add a suffix if taken)
   - Homepage URL: `https://github.com/pragyanfyi/solon`
   - Webhook: **uncheck Active**
   - Repository permissions: **Contents: Read and write**, **Pull requests: Read and write**, **Issues: Read and write** (release-please manages labels), Metadata: Read (automatic)
   - Where can this app be installed: **Only on this account**
3. Create the app. Note the **Client ID** (starts with `Iv`), not the numeric App ID.
4. On the app page, under **Private keys**, choose **Generate a private key**. A `.pem` file downloads. Ignore "Client secrets" (OAuth only).
5. **Install App** on your account, selecting **only** the `solon` repository. (Later, also select `homebrew-tap` so releases can update the cask.)
6. Store the credentials in the repo:

   ```sh
   gh variable set RELEASE_APP_CLIENT_ID --repo pragyanfyi/solon --body "<client id>"
   gh secret set RELEASE_APP_PRIVATE_KEY --repo pragyanfyi/solon < path/to/downloaded.pem
   ```
7. Delete the downloaded `.pem` from your machine.

## Operating it

- **First release:** nothing is released until there is a `feat` or `fix` commit. The manifest starts at `0.0.0`, which release-please treats as unset, so `initial-version: 0.1.0` sets the first version.
- **Force a version:** add a `Release-As: 0.1.0` footer to a commit on `main`.
- **Re-run:** push any commit, or re-run the workflow from the Actions tab.
- **Never** edit `CHANGELOG.md`, `version.txt` or the manifest manually.

## Troubleshooting

| Symptom | Likely cause |
| --- | --- |
| `create-github-app-token` fails | Variable or secret missing, or the App is not installed on this repo |
| Release PR opens but has no checks | The PR was opened by `GITHUB_TOKEN`; check the workflow uses the App token |
| Release PR title check fails | `pull-request-title-pattern` in `release-please-config.json` must stay `chore(release): ${version}` |
| App shows the wrong version | The `# x-release-please-version` comment was removed from `project.yml` |
