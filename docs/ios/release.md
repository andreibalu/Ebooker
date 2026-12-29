# iOS release and submission

Read this before bumping a version, archiving, uploading to App Store Connect, starting an Xcode Cloud build or submitting for review. Releases go out from the command line, not Xcode's Organizer.

## Credentials

The repo is public. App Store Connect credentials live only on the owner's Mac: `~/.appstoreconnect/issuer_id` and `~/.appstoreconnect/private_keys/AuthKey_<KEYID>.p8` (the key id is the filename). Several keys may be present; `scripts/xcode-cloud-build.sh` uses the first one that can read the app, and `ASC_KEY_ID` picks one explicitly. Key ids, issuer ids and key contents never enter a commit, a log or a PR.

App Store Connect app id: `6761081641`.

## Signing App Store Connect requests

`scripts/asc-api.sh METHOD PATH [BODY]` makes one signed call and prints the JSON, including Apple's `errors` array on failure. Source it to get `api` and `json` in a script, as `scripts/xcode-cloud-build.sh` does. Percent-encode brackets in query strings (`filter%5Bversion%5D=126`), because curl treats bare `[ ]` as a glob.

It signs the ES256 JWT like this: `openssl dgst -sha256 -sign` over `header.payload`, then convert openssl's DER `SEQUENCE{INTEGER r, INTEGER s}` to raw `r||s` (32 bytes each) with stdlib Python. That needs nothing beyond the system's openssl and Python. Off-the-shelf snippets assume `jwt` or `cryptography` modules, which the host may not have.

## Steps

The usual release ships `main` through Xcode Cloud: steps 1 and 2, then `scripts/xcode-cloud-build.sh External`, then step 5. Steps 3 and 4 are for a local archive.

1. **Version.** Check first whether the current version is live (`appStoreState` `READY_FOR_SALE`). If it is, the next release needs a bump. Bump `MARKETING_VERSION` in `project.pbxproj` and `VERSION` together. Set `CURRENT_PROJECT_VERSION` above the highest build App Store Connect already holds for that marketing version.
2. **Tests.** Run the full native E2E suite and the retained Swift tests, serially (see `AGENTS.md` → Testing), on the dedicated `Unpaged e2e` simulator. All green. These local runs are the release gate (see Xcode Cloud below):

   ```bash
   export E2E_SIMULATOR_UDID=<Unpaged e2e udid> E2E_BUILD_DIR=<scratch>/e2e-build E2E_TELEMETRY_DISABLED=1
   npm --prefix e2e ci && npm --prefix e2e run build:install && npm --prefix e2e run typecheck && npm --prefix e2e test
   xcodebuild -project Pageless.xcodeproj -scheme Pageless -destination "platform=iOS Simulator,id=$E2E_SIMULATOR_UDID" \
     -configuration Debug -derivedDataPath <scratch>/dd -resultBundlePath <scratch>/tests.xcresult test -parallel-testing-enabled NO
   ```

   The build and E2E suite take about 40 minutes, and the Swift tests a few more. `xcrun xcresulttool get test-results summary --path <scratch>/tests.xcresult` gives the Swift totals.
3. **Archive and export.** `xcodebuild archive` (Release, `-destination generic/platform=iOS`), then `xcodebuild -exportArchive` with an `ExportOptions.plist` of `method: app-store-connect`, `signingStyle: automatic`, `manageAppVersionAndBuildNumber: false`.
4. **Upload.** `xcrun altool --validate-app`, then `--upload-app`, against `<export-dir>/Pageless.ipa` (the file, not the export directory).
5. **Submit.** Wait for the build's `processingState` to reach `VALID`, attach it to the version, and submit. Check that the build's `preReleaseVersion` is the new marketing version before attaching it.

The App Store Connect web UI is a slow single-page app that often renders blank in a narrow browser pane. The REST API is faster for the last mile:

1. `POST /v1/appStoreVersions` (`platform: IOS`, `versionString`, `releaseType: AFTER_APPROVAL`) once the live version needs a successor. The new version copies description, keywords, promotional text and screenshots from the live one, in every locale. What's New starts empty.
2. Refresh the drafts in `store-listing/`, with What's New for every locale the listing has. `node scripts/store-listing.mjs diff <version>` shows what would change, and `push <version>` writes the text and the support, marketing and privacy URLs. It refuses a version that can't be edited and a What's New that already shipped. It leaves screenshots alone and never submits.
3. `PATCH /v1/appStoreVersions/{id}/relationships/build`.
4. Reuse the open `reviewSubmission`, or `POST /v1/reviewSubmissions` when none is open. Then `POST /v1/reviewSubmissionItems` with the version. The first item POST right after creating a submission can fail once, and a retry succeeds.
5. `PATCH` the submission with `submitted: true`. The version reads `WAITING_FOR_REVIEW` once it is in. An in-app purchase submitted with the version becomes a second `reviewSubmissionItem` on the same submission.

Screenshot display types in the API lag device names: the 6.9" set (1320×2868) has uploaded as `APP_IPHONE_67` while `APP_IPHONE_69` was rejected, and the 6.5" set is `APP_IPHONE_65`. If an upload is rejected for its display type, try the neighbouring type.

## Beyond the build

- The IAP review screenshot and review notes match the shipping UI. A screenshot that still shows removed copy is a review risk.
- The public docs (`support.md`, `privacy-policy.md`, `EULA.md`) and their Gists reflect the release (see `AGENTS.md` → Hard rules).
- Release notes are saved on the version.
- The support, marketing and privacy policy URLs of every locale point at `https://getunpaged.app/…`. A new version copies the previous one's, and those up to 1.8.0 use the old `github.io` address, which only redirects. They can be edited only before the version is submitted.
- `store-listing/` holds the drafted listing text for the next version.

## Internal build after a feature

Standing request (owner, 2026-11-29): every feature merged to `main` goes to internal TestFlight so the owner can try it.

1. **CloudKit schema first.** When the feature adds or changes a synced SwiftData field or model, deploy the schema to the Production CloudKit environment before building. TestFlight and App Store builds sync against Production, and records carrying fields Production doesn't have fail to sync. Development learns a field only when a Debug build with sync on saves a record carrying it, so it can lag the code: on 2026-11-30 it was missing twelve `Audiobook` fields and Production had no record types at all. In CloudKit Console (container `iCloud.andreibaludev.Pageless`):
   - Compare each Development record type with the synced models. A property becomes `CD_<name>`; `Bool` and `Int` are `INT64`, `Date` is `TIMESTAMP`.
   - Add missing fields on the record type's page with the "+" beside Record Fields (Add New Field: name and type), then Save Changes. The page is React: a scripted click on the "+" needs dispatched mouse events, and the name and type need the native value setter plus an `input`/`change` event, or Done stays disabled. Exporting and re-importing the schema also works, but Import Schema replaces all of Development with the file.
   - Deploy Schema Changes, read the diff, then check Production's field counts. Production fields can never be removed, so nothing unintended may be in the diff.
   - The agent signs in itself (owner, 2026-11-30), with a local Playwright Chromium; T3's preview browser drops a pasted password. The account is the owner's row in `~/.config/real-account-simulators/devices.tsv`. Claude Code's permission check blocks a script that reads the Keychain password, so ask the owner once for the password and once for the two-factor code, each with `request_secret` (`delivery: "file"`). On 2026-12-03 these mistakes cost four passwords and four codes; avoid them:
     - Run one long-lived browser process that takes commands (sign in, type code, click, evaluate, screenshot), not a one-shot script. A one-shot script that exits on a wrong or late code throws the session away, and the next try needs a new password and code.
     - Run only one browser on the profile. Kill leftovers before launching: a second process holds `SingletonLock` or grabs the code file.
     - Read the one-use password file only after the browser is up, so a failed launch doesn't spend it.
     - Submit the account and password by clicking `#sign-in` inside the `aid-auth-widget-iFrame`. Enter on the still-animating field does nothing.
     - Screenshot after every step and look before acting.
     Quit the browser and delete its profile afterwards.

   A feature with no synced-schema change skips this step.
2. Point `dev` at the merged commit: `git push origin <main sha>:refs/heads/dev` (add `--force` when `dev` holds other commits).
3. `scripts/xcode-cloud-build.sh Internal`.
4. Find the new build under `/v1/builds` (`filter%5Bapp%5D=<app id>`, newest first) and wait for `processingState` `VALID`. If the upload fails with ITMS-90186 or ITMS-90062, the marketing version is already approved: bump `VERSION` and the pbxproj (Steps → 1), merge, and start again.
5. Write "What to Test" on the build's `betaBuildLocalizations` entry (`PATCH` its `whatsNew`, or `POST /v1/betaBuildLocalizations` with locale `en-US` when none exists). Write for a tester, not a changelog: the feature in a sentence, then short steps for what to try and what should happen, including settings to flip and edge cases (no Plus, streaming books, offline). Mention anything a simulator couldn't verify. Keep it under 4,000 characters.
6. Report the build number to the owner.

## Xcode Cloud

TestFlight and App Store builds start only when the owner asks; pushes start none. The `PR` workflow is the exception: it runs the Swift tests on pull requests that change iOS files and uploads nothing (`AGENTS.md` → Pull request checks), so leave it out of releases. `scripts/xcode-cloud-build.sh` with no argument lists each workflow, whether it starts on push, and the branch it builds. With a workflow name it starts that workflow on its branch: `External` tests and archives for the App Store, `Internal` archives for internal TestFlight. `Internal` builds the `dev` branch, so point `dev` at the commit to ship first (`git push origin <sha>:refs/heads/dev`, adding `--force` when `dev` holds older commits).

The `External` workflow builds `main`, so merge the version bump before starting it. An External run has three actions, and only the archive decides a release:

- `Test - iOS` runs the Swift tests on several simulators with `xcodebuild test-without-building`. Its first StoreKit purchase hung on every destination until build 130: that command launches the test host without the scheme's StoreKit file, so the host bought against the Sandbox and waited on a sign-in sheet. The `PagelessStoreKitSetup` bundle now loads the configuration first (`docs/ios/purchases.md` → Local StoreKit testing), and the action has passed since build 131. If this action fails, read its failures through `/v1/ciBuildActions/{id}/issues` (the action named exactly `Test - iOS`, not the TestFlight one) and its logs through `/v1/ciBuildActions/{id}/artifacts`. Then fix the cause or tell the owner. The local serial run in step 2 is still the gate.
- `Archive - iOS` uploads the build. Once it succeeds, the build appears under `/v1/builds` and processes to `VALID` within minutes.
- `TestFlight External Testing - iOS` can stay `RUNNING` for a long time, and it leaves the run without a completion status. Poll the build's `processingState`, not the run.

`ci_scripts/ci_post_clone.sh` rewrites `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in the cloned pbxproj on every Xcode Cloud build, from `VERSION`, the branch and `CI_BUILD_NUMBER`; read it for the exact rule. App Store Connect rejects a marketing version of more than three numbers (the upload fails at "Preparing build for App Store Connect"), so a three-part `VERSION` such as `1.8.0` is used as is on every branch. Xcode Cloud therefore ignores the committed pbxproj values (they matter for local archives) and `VERSION` decides the marketing version. Once a version is approved, bump `VERSION` (and the pbxproj, for local archives) before the next build, or its upload fails with ITMS-90186 / ITMS-90062.
