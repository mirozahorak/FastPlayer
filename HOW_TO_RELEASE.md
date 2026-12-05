# How to release a signed and notarized FastPlayer

For maintainers. This builds, signs, notarizes and publishes a Developer ID release on GitHub.
Contributors don't need any of it: a plain clone builds and runs with ad hoc signing.

Nothing private lives in this repository. Your team ID, signing identity and notarization
credentials stay in ignored local files and in the keychain:

| Private item | Where it lives | Template in the repo |
|---|---|---|
| Team ID and signing identity for Xcode builds | `Config/Signing.local.xcconfig` | `Config/Signing.local.xcconfig.example` |
| Export options (Developer ID) | `exportOptions.local.plist` | `exportOptions.example.plist` |
| Notarization credentials: an App Store Connect API key, or an Apple ID with an app-specific password | The `asc` CLI's keychain login, or the keychain profile `FastPlayerNotary` | none: never write them in a file |

## Prerequisites

- Xcode 26 or later, macOS 15.7 or later
- Apple Developer Program membership, with a **Developer ID Application** certificate in the
  login keychain (`security find-identity -v -p codesigning`)
- GitHub CLI (`gh`), signed in

## 1. One-time setup

```bash
cp Config/Signing.local.xcconfig.example Config/Signing.local.xcconfig
cp exportOptions.example.plist exportOptions.local.plist
```

Put your Team ID in both files. Then set up notarization **one** of these two ways. Both keep
the secret in the keychain, never in a file or your shell history.

- **App Store Connect API key (recommended).** Create a Team key at App Store Connect ›
  Users and Access › Integrations › App Store Connect API, download the `.p8` once, and sign
  in the [`asc` CLI](https://github.com/rudrankriyam/App-Store-Connect-CLI) with it. `asc`
  moves the key into the keychain; delete the downloaded `.p8` afterwards.

  ```bash
  brew install asc
  asc auth login --name FastPlayer --key-id KEY_ID --issuer-id ISSUER_ID --private-key ~/Downloads/AuthKey_KEY_ID.p8
  asc auth doctor
  ```

- **Apple ID with an app-specific password.** The command prompts for the password (create
  one at account.apple.com › Sign-In and Security › App-Specific Passwords):

  ```bash
  xcrun notarytool store-credentials FastPlayerNotary --apple-id YOUR_APPLE_ID --team-id YOUR_TEAM_ID
  ```

`scripts/build-release.sh` uses the `FastPlayerNotary` profile when it exists, and `asc`
otherwise.

## 2. Bump the version and build number

Every release needs a new `MARKETING_VERSION` and a higher `CURRENT_PROJECT_VERSION`:

```bash
agvtool new-marketing-version X.Y.Z
agvtool next-version -all
```

About FastPlayer reads both values from the bundle. Add the release to `CHANGELOG.md`.

## 3. Test

```bash
Tests/run-regressions.sh
```

## 4. Build the signed, notarized DMG

```bash
scripts/build-release.sh
```

The script archives a Release build, exports it with your Developer ID (from
`exportOptions.local.plist`), notarizes and staples the app, then packs it into
`build/release/FastPlayer-X.Y.Z.dmg` with an Applications shortcut. The DMG is signed,
notarized and stapled too, and a `.sha256` checksum is written next to it. `build/` is ignored
by git: release files go to GitHub Releases, not into the repository.

Use `--skip-notarize` for a signed test build. If notarization fails, read Apple's log:
`asc notarization log --id SUBMISSION-ID` or
`xcrun notarytool log SUBMISSION-ID --keychain-profile FastPlayerNotary`.

## 5. Publish

Write the release notes from `CHANGELOG.md`, then:

```bash
gh release create vX.Y.Z build/release/FastPlayer-X.Y.Z.dmg build/release/FastPlayer-X.Y.Z.dmg.sha256 \
  --title "FastPlayer X.Y.Z" --notes-file RELEASE_NOTES.md
gh release view vX.Y.Z
```

## Before every push

- `git status` shows no `Config/Signing.local.xcconfig`, `exportOptions.local.plist`, `build/`,
  `.p12`, `.cer` or provisioning profiles.
- Search the diff for secrets: `git diff --cached | grep -iE 'password|apple-id|[a-z]{4}-[a-z]{4}-[a-z]{4}-[a-z]{4}'`
  should print nothing.

## Mac App Store (not set up)

The Developer ID route above is the only working one. A Mac App Store submission would also need
an App Store Connect record, an `app-store-connect` export options file with Apple Distribution
signing, privacy policy and support URLs, store screenshots and a description, and the App Privacy
answer ("Data Not Collected", which matches the code and `PrivacyInfo.xcprivacy`). The sandbox,
hardened runtime, privacy manifest and 1024 px icon are already in place.
