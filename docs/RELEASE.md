# BetterTot Release Runbook

Public releases are built, signed and notarized on the maintainer's Mac, then
uploaded to GitHub Releases. Apple keys never leave that Mac. The `Tagged Build`
workflow builds the same tag without Apple credentials, to check the tagged source.
Its files are ad-hoc signed, cannot use iCloud Keychain, and must not be published.

## Prerequisites

- Xcode 27, or its Command Line Tools with `--skip-tests` after CI passed the same
  commit. Builds made with an SDK older than macOS 26 leave out Liquid Glass and Ask AI.
- The version in `VERSION` matches `docs/releases/<version>.md`.
- `Developer ID Application` and `Developer ID Installer` identities in the login
  keychain, and the `BetterTot Developer ID` provisioning profile.
- A notarytool profile. The command asks for an app-specific password from
  [account.apple.com](https://account.apple.com) and keeps it in the keychain:

```sh
xcrun notarytool store-credentials bettertot --apple-id <apple-id> --team-id 5MFAHP7Z2N
```

- The [manual checklist](MANUAL_TESTING.md) is complete.

## Local Builds

Without any settings, `scripts/release.sh` makes an ad-hoc signed app and an unsigned
installer in `dist/release`. To build BetterTot and update the copy in
`/Applications`, run:

```sh
BETTERTOT_SIGN_IDENTITY="Developer ID Application" \
BETTERTOT_PROVISIONING_PROFILE="$HOME/.bettertot-signing/BetterTot.provisionprofile" \
scripts/build-and-install.sh
```

Without the two settings the copy is ad-hoc signed and cannot use iCloud Keychain.
The script checks the new copy before it replaces the old one, and does not ask for
administrator rights. If macOS does not let the terminal quit BetterTot, quit it and
run the command again.

## Publish a Release

1. Merge the release commit to `main` and check that CI passed.
2. Create and push an annotated tag. Wait for the `Tagged Build` workflow to pass.
   It rejects a wrong version, missing notes or legal files, and tags outside `main`.

```sh
version="$(tr -d '[:space:]' < VERSION)"
git tag -a "v$version" -m "BetterTot $version"
git push origin "v$version"
```

3. Build, sign and notarize from the tagged commit with no local changes. The build
   number comes from the workflow run, so it always goes up.

```sh
number="$(gh run list --workflow release.yml --branch "v$version" --limit 1 \
  --json number --jq '.[0].number')"
BETTERTOT_SIGN_IDENTITY="Developer ID Application" \
BETTERTOT_INSTALLER_IDENTITY="Developer ID Installer" \
BETTERTOT_PROVISIONING_PROFILE="$HOME/.bettertot-signing/BetterTot.provisionprofile" \
BETTERTOT_NOTARY_PROFILE=bettertot \
scripts/release.sh --build-number "$number"
```

   The script stops if Apple rejects a file or Gatekeeper does not accept it. To see
   why Apple rejected a file, run
   `xcrun notarytool log <id> --keychain-profile bettertot`.

4. Publish the files:

```sh
gh release create "v$version" \
  "dist/release/BetterTot-$version.zip" \
  "dist/release/BetterTot-$version.pkg" \
  "dist/release/BetterTot-$version.sha256" \
  --title "BetterTot $version" \
  --notes-file "docs/releases/$version.md" \
  --verify-tag
```

5. Download the installer with the website button and open it.

## Certificates

Both certificates end on 2028-01-24. Published files keep working after that, because
their signatures are timestamped. New releases need new certificates. The keychain
items of existing users belong to the Team ID, so new certificates do not affect them.

## Uninstall

Quit BetterTot and move the app to Trash. To remove all user data too,
separately delete:

```text
~/Library/Application Support/BetterTot/
~/Library/Preferences/org.bettertot.BetterTot.plist
```

Deleting Application Support permanently removes pads, journals, and local backups.
