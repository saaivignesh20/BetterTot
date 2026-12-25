# BetterTot Release Runbook

BetterTot ships as an ad-hoc-signed macOS application in a ZIP and an unsigned
installer package. Tagged builds are stored as repository-scoped GitHub
Actions artifacts. A maintainer may also publish those verified files to
GitHub Releases. The automated workflow does not use Apple credentials,
notarize either artifact, create a GitHub Release, or publish a Homebrew Cask.

## Release Scope

- Releases remain development builds until Developer ID signing and
  notarization are available.
- The application is universal (`arm64` and `x86_64`) and ad-hoc signed.
- The ZIP, installer package, and SHA-256 checksum are retained by GitHub
  Actions for 90 days.
- Apple Developer Program access and App Store access are not required.
- Public GitHub Release assets are not notarized macOS distributions.
- Do not publish 0.7.0 from the tagged workflow. It is ad-hoc signed there, so iCloud
  Keychain does not work. First add signing and notarization on the maintainer's Mac.
  This waits until Apple corrects the name on the developer account.

## Prerequisites

- Xcode 27 for a full local candidate. Builds made with an SDK older than
  macOS 26 leave out Liquid Glass and Ask AI.
- Apache 2.0 `LICENSE` and `NOTICE` files committed.
- The version in `VERSION` matches `docs/releases/<version>.md`.
- The full automated suite passes.
- The release commit is pushed to `main`.

Complete the manual checklist before sharing an artifact outside the repository
maintainers.

## Local Candidate

Build and verify the same ad-hoc artifact locally:

```sh
scripts/release.sh
```

The command runs the complete test suite and creates:

```text
dist/release/BetterTot-<version>.zip
dist/release/BetterTot-<version>.pkg
dist/release/BetterTot-<version>.sha256
```

This artifact-only command never changes the installed application. During
local development, build the app and installer package, safely update
`/Applications/BetterTot.app`, and relaunch the installed copy with:

```sh
scripts/build-and-install.sh
```

To use iCloud Keychain, the app needs a Developer ID signature and a Developer ID
provisioning profile. Without them it is ad-hoc signed and asks for the password:

```sh
BETTERTOT_SIGN_IDENTITY="Developer ID Application" \
BETTERTOT_PROVISIONING_PROFILE="$HOME/.bettertot-signing/BetterTot.provisionprofile" \
scripts/build-and-install.sh
```

The local update routine validates the source and existing bundle identifiers
and signatures, stages the replacement under `/Applications`, and keeps the
previous copy until the atomic replacement verifies. Because local builds are
ad-hoc signed, signature validation detects corruption but does not establish
publisher identity. The routine does not request elevation;
use the normal installer package when `/Applications` is not writable.
If macOS denies the terminal permission to ask BetterTot to quit, quit the app
manually and rerun the command; no replacement occurs before BetterTot exits.

Verify an existing artifact independently:

```sh
scripts/verify-release.sh \
  --version "$(tr -d '[:space:]' < VERSION)" \
  --directory dist/release
```

## Create the Tag

1. Confirm `main` is clean and synchronized with `origin/main`.
2. Run `scripts/release.sh`.
3. Create an annotated tag matching `VERSION`.
4. Push the tag.

```sh
version="$(tr -d '[:space:]' < VERSION)"
git tag -a "v$version" -m "BetterTot $version"
git push origin "v$version"
```

The `Tagged Build` workflow rejects a mismatched version, missing legal files,
missing release notes, or a tag outside `main` history. It then runs the full
suite, builds and verifies the ZIP and installer, and uploads these files:

```text
BetterTot-<version>.zip
BetterTot-<version>.pkg
BetterTot-<version>.sha256
release-notes.md
TAGGED-BUILD-NOTICE.txt
```

The workflow has read-only repository permissions and receives no Apple
credentials. It intentionally does not create a GitHub Release.

## Publish the GitHub Release

After the annotated tag is pushed and the `Tagged Build` workflow succeeds,
download its artifact, verify it, and publish those files with the curated
notes:

```sh
version="$(tr -d '[:space:]' < VERSION)"
sha="$(git rev-parse "v$version^{commit}")"
run="$(gh run list --workflow release.yml --commit "$sha" --limit 1 \
  --json databaseId --jq '.[0].databaseId')"
gh run download "$run" --name "BetterTot-v$version-$sha" --dir "dist/tagged-$version"
scripts/verify-release.sh --version "$version" --directory "dist/tagged-$version"
gh release create "v$version" \
  "dist/tagged-$version/BetterTot-$version.zip" \
  "dist/tagged-$version/BetterTot-$version.pkg" \
  "dist/tagged-$version/BetterTot-$version.sha256" \
  --title "BetterTot $version" \
  --notes-file "docs/releases/$version.md" \
  --verify-tag
```

Do not publish artifacts built from a different commit than the release tag.
Keep the ad-hoc signing and notarization limitations visible in the release
notes.

## Installation

Download the assets from the GitHub Release or the tagged artifact from its
GitHub Actions run and verify both distributables:

```sh
shasum -a 256 -c BetterTot-<version>.sha256
```

Open `BetterTot-<version>.pkg` for the standard Installer flow, or extract the
ZIP and move `BetterTot.app` to `/Applications` manually. Both install the same
verified application bundle.

The bundled checksum detects transfer or storage corruption. Artifact
authenticity depends on downloading it from the expected tagged workflow run;
the ad-hoc signature does not establish a developer identity.

Because the app is ad-hoc signed and the installer is unsigned, with neither
artifact notarized, macOS may require an explicit local approval through
Privacy & Security settings. Never disable Gatekeeper globally.

To upgrade, quit BetterTot and replace the application in `/Applications`.
Pads remain under `~/Library/Application Support/BetterTot/` and are not part
of the application bundle.

## Uninstall

Quit BetterTot and move the app to Trash. To remove all user data too,
separately delete:

```text
~/Library/Application Support/BetterTot/
~/Library/Preferences/org.bettertot.BetterTot.plist
```

Deleting Application Support permanently removes pads, journals, and backups.

## Future Public Distribution

Developer ID signing, Apple notarization, clean-Mac Gatekeeper acceptance, and
Homebrew publishing require a separate explicit release decision. Add those
controls as a protected workflow rather than expanding the current ad-hoc tag
job.
