# Releasing Markneat

Markneat ships as a GitHub Release with a `Markneat.app.zip` asset containing an Apple silicon, Developer ID–signed, notarized `Markneat.app`, plus `Markneat.dSYMs.zip` for symbolicating its crash reports. Running copies of Markneat find new releases through the in-app updater, which shows each release's notes. The updater reads GitHub's releases without signing in, so the repository must stay public.

## Versioning

The version lives in `Resources/Info.plist`, and the iOS and watch apps' plists are generated with the same numbers:

- `CFBundleShortVersionString`: the `X.Y.Z` release version.
- `CFBundleVersion`: an integer build number that must increase with every release, and with every upload to App Store Connect.

To release, run `./scripts/bump-version.sh X.Y.Z`, which raises both, commit as `Release Markneat vX.Y.Z`, and push to `main`. CI creates the tag; never push release tags yourself.

For another upload of the same version, `./scripts/bump-version.sh --build` raises the build number alone.

Before archiving the iOS app, run that script, or `./scripts/ios/build.sh` when the numbers are already right: Xcode copies none itself.

## Release builds

`.github/workflows/release.yml` builds on every push to `main` and on manual runs. `scripts/ci/detect-release-version.py` picks the mode:

| Mode | Trigger | Notarizes | Result |
| --- | --- | --- | --- |
| `release` | Push to `main` when publishing is enabled and the current version has no `vX.Y.Z` tag on origin | Yes | Tag and GitHub Release |
| `canary` | Any other push to `main`, including one held back by the publish gate | No | Actions artifact holding `Markneat.app` |
| `dry-run` | Manual `workflow_dispatch` | Yes | Actions artifact holding `Markneat.app.zip` |

- With publishing enabled, a push publishes the current version whenever its tag is missing, which covers the first release and retrying a failed one.
- The tag is pushed only after signing, verification, notarization, stapling, packaging, and release-note generation succeed.
- Release notes are written by Copilot CLI from the commits since the previous release (or the whole history for the first one), condensed to one imperative bullet per user-facing feature or improvement. They're written before the build, in a job of their own that has none of the signing secrets. The workflow pins the CLI's version; raise it by hand, to one that has been out a few weeks.
- A newer canary cancels an unfinished one. Release and dry run builds are never cancelled.
- The release-only steps (release notes, tag, GitHub Release) first run at the first publish; a dry run skips them.

### Publish gate

Publishing is off until the `RELEASES_ENABLED` repository variable is `true`. While it is unset or anything else, a push that would release builds a canary instead and says so in a notice, though the version is still validated as a release. To publish:

```sh
gh variable set RELEASES_ENABLED --body true -R afollestad/Markneat
git commit --allow-empty -m "Release Markneat vX.Y.Z"   # or the commit that bumps Info.plist
git push origin main
```

Release runs don't wait for CI, so check the commit is green before a push that publishes. Delete the variable (`gh variable delete RELEASES_ENABLED -R afollestad/Markneat`) to hold releases again.

### Failed releases

The tag is pushed just before `gh release create`. If that last step fails, the tag exists without a release, and a re-run stops at detection because the tag is taken (or, if the push didn't change the version, builds a canary). Delete the tag, then re-run the workflow:

```sh
git push --delete origin vX.Y.Z
gh run rerun <run-id> -R afollestad/Markneat
```

### Canaries and dry runs

Download a canary (signed but not notarized, so clear the quarantine):

```sh
gh run list --workflow Release --branch main --limit 5 -R afollestad/Markneat
gh run download <run-id> --repo afollestad/Markneat -D ~/Downloads
xattr -dr com.apple.quarantine ~/Downloads/Markneat-canary-*/Markneat.app
```

Rehearse a release without publishing: `gh workflow run Release --ref main`. Its artifact holds the notarized `Markneat.app.zip`. The repository is public, so anyone signed in to GitHub can download a run's artifacts, canaries and dSYMs included.

Release builds run as `com.afollestad.markneat`, with your real workspaces and settings, and sync with CloudKit's Production environment, unlike the separate **Markneat Dev** identity of debug builds.

## CloudKit schema

Deploy the schema before anyone opens a canary or release. Debug builds create record types in CloudKit's Development environment; canaries and releases use Production, which has only what CloudKit Console → Schema → **Deploy Schema Changes…** promotes. Deploy again whenever a commit adds a record type or field, before opening a build of it. Production can never lose either.

Development holds only what Markneat Dev has saved, so before deploying, check it lists every record type in `SyncRecordType`, plus `cloudkit.share`, and every field in `CloudKitRecords.swift`: a workspace tombstone appears once a debug build removes a syncing workspace, the `asset` field once one syncs a file too large to send inline, over 500 KB (`SyncFileReader.inlineLimit`), the share type once one shares a note, `Placement` once one opens another account's share, `Pin` once one pins a note in an iCloud workspace, and `NotesLock` once one sets a notes password ([DEVELOPMENT.md](DEVELOPMENT.md#trying-sharing)).

## Secrets

Set these repository secrets (Settings → Secrets and variables → Actions, or `gh secret set`). Never commit signing material. Every build signs, so Release runs fail at `scripts/ci/check-secrets.sh`, which names whatever is missing, until the signing secrets exist; canaries skip the App Store Connect ones.

Apart from the provisioning profile, none of these values are app-specific, so other apps on the same team can use the same certificate and API key. GitHub never reveals stored secrets, though, so copy them from their sources rather than from another repository.

| Secret | Value |
| --- | --- |
| `APPLE_TEAM_ID` | Your 10-character team ID, shown in parentheses after the name of the `Developer ID Application` identity that `security find-identity -v -p codesigning` lists |
| `MACOS_CERTIFICATE_P12_BASE64` | Base64 of the Developer ID Application certificate and private key, exported as `.p12` |
| `MACOS_CERTIFICATE_PASSWORD` | The password chosen when exporting the `.p12` |
| `MACOS_KEYCHAIN_PASSWORD` | Any random string; CI uses it for its temporary keychain |
| `MACOS_PROVISIONING_PROFILE_BASE64` | Base64 of Markneat's Developer ID provisioning profile, which lets the release use iCloud and push |
| `APP_STORE_CONNECT_API_KEY_P8_BASE64` | Base64 of an App Store Connect API key (`AuthKey_<KEY_ID>.p8`) used for notarization |
| `APP_STORE_CONNECT_KEY_ID` | That key's ID, the `<KEY_ID>` in its file name |
| `APP_STORE_CONNECT_ISSUER_ID` | The issuer ID shown above the App Store Connect API keys list |

### Developer ID certificate

1. Confirm `security find-identity -v -p codesigning` lists **Developer ID Application: …**. If not, create one in Xcode → Settings → Accounts → Manage Certificates → **+** → Developer ID Application.
2. Run `./scripts/set-certificate-secrets.sh` and approve macOS's keychain prompts with your login password. It exports only the Developer ID identity, in the `.p12` format CI's `security import` accepts (it rejects OpenSSL 3+'s default with "MAC verification failed"), with a random password, and stops if the keychain holds more than one, an expired one included. It then imports the file exactly as CI does and sets `MACOS_CERTIFICATE_P12_BASE64` and `MACOS_CERTIFICATE_PASSWORD`. Pass `--dry-run` to check without changing secrets.
3. Set the remaining signing secrets:

   ```sh
   openssl rand -hex 24 | gh secret set MACOS_KEYCHAIN_PASSWORD -R afollestad/Markneat
   gh secret set APPLE_TEAM_ID -R afollestad/Markneat   # prompts for the team ID
   ```

### Provisioning profile

Releases embed a Developer ID provisioning profile, without which macOS won't let them use iCloud sync. `scripts/desktop/build.sh` refuses a signed release without a usable one, and `scripts/ci/verify-release-app.sh` checks the result. The app also claims the App Group `<team>.com.afollestad.markneat` for its widgets, which the profile must allow too: without it the group still works, but macOS marks the app's entitlements unvalidated. The extensions inside the app, for Quick Look and the widgets, need no profile: the build signs each with the same certificate and its own sandbox entitlements (`Config/Extensions/`), and the same script holds it to exactly those.

1. In Certificates, Identifiers & Profiles, the App ID `com.afollestad.markneat` needs **iCloud** (Include CloudKit support) with the container `iCloud.com.afollestad.markneat`, **Push Notifications**, which needs no certificate, and **App Groups**, which adds `<team>.*` to the Mac's profiles. Save the App ID after changing any of them.
2. Profiles → **+** → Distribution → **Developer ID**, for that App ID and the Developer ID Application certificate. Download it.
3. Run `./scripts/set-provisioning-profile-secret.sh <profile>`. It checks the profile as the build does (Developer ID, the App ID, your Developer ID certificate, the container, push and App Groups, at least 30 days left), then sets `MACOS_PROVISIONING_PROFILE_BASE64`. Pass `--dry-run` to check without changing the secret.

**Renew it before it expires.** Gatekeeper checks the profile at every launch, so installed copies stop opening when it expires, and the updater can't fix that. Every Release run, canaries included, fails at the build within 30 days of expiry. Regenerate the profile and reset its secret whenever the App ID's capabilities change or you renew the certificate (then rerun `set-certificate-secrets.sh` too).

### Notarization API key

1. In App Store Connect → Users and Access → Integrations → App Store Connect API → Team Keys, generate a key with the **Developer** role (this needs the Account Holder or Admin role, and the first visit may ask you to request access). The `.p8` downloads only once.
2. Check the key, then upload it with its key ID and the issuer ID shown on that page:

   ```sh
   xcrun notarytool history --key AuthKey_<KEY_ID>.p8 --key-id <KEY_ID> --issuer <ISSUER_ID>
   base64 -i AuthKey_<KEY_ID>.p8 | gh secret set APP_STORE_CONNECT_API_KEY_P8_BASE64 -R afollestad/Markneat
   gh secret set APP_STORE_CONNECT_KEY_ID -R afollestad/Markneat      # prompts for the key ID
   gh secret set APP_STORE_CONNECT_ISSUER_ID -R afollestad/Markneat   # prompts for the issuer ID
   ```

3. Store the `.p8` somewhere safe, such as a password manager, then delete the download. `.gitignore` excludes `*.p8`, but keep it out of the checkout anyway.
