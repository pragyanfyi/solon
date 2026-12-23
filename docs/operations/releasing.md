# Releasing

Solon is released by pushing a version tag. There are no release PRs and no version-bump commits. See ADR 0005 for why.

> **Status:** the release workflow is not built yet (issue #5). Until it is, pushing a tag does nothing beyond creating the tag. Everything below the first section describes the planned pipeline.

## Cutting a release

1. Make sure `main` is green and contains everything you want to ship. The commit you tag must not already have a release tag: every release needs at least one new commit (see "Build numbers" below).
2. Choose the version (SemVer, `0.x` while Solon is young):

   | Since the last release, `main` has… | Bump | Example |
   | --- | --- | --- |
   | only `fix` / `perf` PRs | patch | 0.3.0 → 0.3.1 |
   | any `feat` PR, or a breaking change while `0.x` | minor | 0.3.1 → 0.4.0 |
   | a breaking change after `1.0.0` | major | 1.4.2 → 2.0.0 |

   To see what changed: `git log --oneline $(git describe --tags --abbrev=0)..origin/main`.
3. Tag the commit on `main` and push the tag:

   ```sh
   git switch main && git pull
   git tag -a v0.2.0 -m "v0.2.0"
   git push origin v0.2.0
   ```
4. Watch the `Release` workflow in the Actions tab. When it finishes, check the GitHub Release, and that Sparkle offers the update to an older installed build.

Never move or delete a published `v*` tag. Installed copies and the Homebrew cask point at it. To fix a bad release, ship a new patch version.

## What the release workflow will do (issue #5)

Triggered by pushing a `v*` tag:

1. Check out the tag and verify it points to a commit on `main` that carries no other `v*` tag.
2. Archive a Release build (arm64) with:
   - `MARKETING_VERSION` = the tag without the `v` (`v0.2.0` → `0.2.0`)
   - `CURRENT_PROJECT_VERSION` = `git rev-list --count HEAD` (see "Build numbers")
3. Sign with the Developer ID Application certificate, notarize with `notarytool`, and staple.
4. Zip the app, sign the zip with Sparkle's EdDSA key, and generate `appcast.xml`.
5. Create the GitHub Release with notes generated from merged PR titles, and attach `Solon.zip` and `appcast.xml`. Sparkle's feed URL is `https://github.com/pragyanfyi/solon/releases/latest/download/appcast.xml`.
6. Update the cask in `pragyanfyi/homebrew-tap`.

### Secrets it will need

| Secret | What it is |
| --- | --- |
| `DEVELOPER_ID_CERT_P12` / `DEVELOPER_ID_CERT_PASSWORD` | The Developer ID Application certificate, exported as `.p12` (base64) |
| `NOTARY_KEY_P8` / `NOTARY_KEY_ID` / `NOTARY_ISSUER_ID` | An App Store Connect API key for notarization |
| `SPARKLE_ED_PRIVATE_KEY` | The Sparkle EdDSA private key. **Back it up.** If it is lost, installed copies cannot verify future updates. |
| `HOMEBREW_TAP_TOKEN` | A fine-grained token that can push to `pragyanfyi/homebrew-tap` only |

These are used only by the tag-triggered workflow, never by pull request runs.

## Build numbers

Sparkle orders updates by build number, so every release needs a higher one than the last. The build number is the commit count of the tagged commit. Because `main` has linear history, a later commit always has a higher count. Two tags on the same commit would share a count, so the workflow will refuse a tag on a commit that already has a release tag.

## Versions in local builds

`project.yml` sets `MARKETING_VERSION: 0.0.0`, so a local or CI build reports 0.0.0. Only release builds carry a real version.

## Tag protection

`scripts/setup-repo.sh` applies two rulesets to `v*` tags:

- **Release tags: admins create** — only repository admins can create them.
- **Release tags: immutable** — nobody, admins included, can update or delete them.

If a tag was pushed by mistake and nothing was published from it, an admin can delete it by temporarily disabling "Release tags: immutable" in Settings → Rules, then re-enabling it.
