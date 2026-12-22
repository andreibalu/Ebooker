# Unpaged mobile end-to-end tests

This directory uses [tester-army/e2e](https://github.com/tester-army/e2e) with its native iOS mobile engine. `package-lock.json` pins the packages and native mobile backend. They are development tools and are not linked into the app. You need Node >=22.12, Xcode, and an installed simulator runtime.

`agent-device` is pinned above the version `@e2e-dev/mobile` asks for, through `overrides` in `package.json`. iOS 27.2 exposes a transparent full-screen `Toolbar` node, and the older driver read it as covering every control under it, so taps and fills failed as "covered by another visible element". Keep the override until the pinned engine ships a driver that handles those toolbar hosts.

Tests use deterministic locators and assertions. They need no AI model, subscription, API key, App Store purchase, or external account. `purchases.e2e.ts` buys only against the local `Products.storekit` configuration. The npm test/list scripts disable e2e telemetry. DEBUG fixture launches use separate local model storage and download manifests. They seed audio/catalog/activity and use no CloudKit sync. See the fixture source and [coverage matrix](COVERAGE.md) for exact scope.

## Run

Create a dedicated simulator once. Never select a personal simulator:

```sh
xcrun simctl create 'Unpaged e2e' com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro com.apple.CoreSimulator.SimRuntime.iOS-27-0
export E2E_SIMULATOR_UDID='<the returned UDID>'
npm --prefix e2e ci
npm --prefix e2e run build:install
npm --prefix e2e run typecheck
npm --prefix e2e run list
npm --prefix e2e test
```

Turn off password AutoFill on the new simulator once. AutoFill shows the Passwords bar above the keyboard. The bar leaves XCTest without keyboard focus, so typing in the Audiobookshelf password field fails. These commands set the device restriction in the simulator's own data folder and reboot only that simulator:

```sh
profiles=~/Library/Developer/CoreSimulator/Devices/$E2E_SIMULATOR_UDID/data/Library/UserConfigurationProfiles
for f in UserSettings.plist EffectiveUserSettings.plist PublicInfo/PublicEffectiveUserSettings.plist; do
  plutil -extract restrictedBool xml1 -o /dev/null "$profiles/$f" 2>/dev/null || plutil -insert restrictedBool -dictionary "$profiles/$f"
  plutil -remove restrictedBool.allowPasswordAutoFill "$profiles/$f" 2>/dev/null
  plutil -insert restrictedBool.allowPasswordAutoFill -xml '<dict><key>value</key><false/></dict>' "$profiles/$f"
done
xcrun simctl shutdown "$E2E_SIMULATOR_UDID"; xcrun simctl boot "$E2E_SIMULATOR_UDID"
```

The build script checks that the selected simulator name starts with `Unpaged e2e`. It boots that simulator, builds Debug with isolated scratch DerivedData, and installs the app. Set `E2E_BUILD_DIR` to retain or reuse a chosen scratch directory. The printed `build.log` contains diagnostics. Test listing skips simulator inventory checks and needs no device. Test execution never chooses a simulator implicitly. It assumes the app is installed. For tests that call `device.installApp()`, `E2E_APP_PATH` optionally names a build.

Launch tests with `-e2e-fixture`. Each test's reset helper adds `-e2e-reset-fixture` to its initial launch. Later `app.restart()` calls preserve data, so persistence assertions remain meaningful. One worker and zero retries expose failures without overlapping simulator interaction.

For preference tests, change the value through the UI. A launch argument such as `-appAppearance system` or `-skipBackSeconds 30` overrides the persisted value in UserDefaults' argument domain. The test then cannot make a meaningful preference-change assertion.

Wait for an Xcode test process to exit before starting another run on the same simulator. Failure diagnostics can keep the process alive after all test cases finish. Its cleanup can then shut down the simulator during the next run. During diagnosis, `-collect-test-diagnostics never` skips the optional sysdiagnose collection but keeps the test log and result bundle.

Run one flow from this directory:

```sh
E2E_TELEMETRY_DISABLED=1 npx e2e run tests/native-flows.e2e.ts --grep 'playback'
```

During preparation, the upstream mobile runner warms its XCTest driver and may open the app without launch arguments. The dedicated simulator keeps this warm-up separate from existing user libraries. Unless you set `AGENT_DEVICE_STATE_DIR`, the driver keeps runtime metadata/cache in `~/.agent-device`. These are local test-driver files, not app dependencies. That shared state includes a long-lived daemon that keeps the `TMPDIR` of whichever session started it. Once that folder is deleted, every test fails with `snapshot failed: xcodebuild build-for-testing failed`, and the runner log (`~/.agent-device/sessions/*/runner.log`) shows `couldNotFindTmpDir`. Set `AGENT_DEVICE_STATE_DIR` to a folder in your scratch directory to get a fresh daemon. The first run in it prepares the driver again, which takes about a minute.

Reports go to `e2e/.e2e/report.json`, `junit.xml`, and `summary.md`. Failures retain screenshots. Git ignores generated evidence, dependencies, and `.env*`. Keep useful run evidence outside Git. Record actual counts and limitations in the coverage matrix. Do not claim device-only flows passed.

The installed upstream documentation is available offline at `node_modules/e2e/docs/`. Start with `mobile.mdx`, `reference/mobile.mdx`, `reference/screen.mdx`, and `reference/expect.mdx`. Run `npm --prefix e2e run doctor` to diagnose the driver. In a filesystem sandbox, simulator services and the driver daemon may need a scoped execution approval. A sandbox connection error does not prove that the simulator is broken.

## Suites that need more than an installed app

`onboarding`, `player`, `moments`, `cover`, `local-import`, `library`, `library-search-filters`, `free-books`, `audiobookshelf` and `purchases` use system UI, StoreKit and local fake servers.

- `purchases.e2e.ts` needs `E2E_BUILD_DIR`. `resetStoreKitLedger()` in `support/simulator.ts` runs the hosted `PagelessTests/StoreKitLedgerReset` test from that build's `.xctestrun`. storekitd keeps the local StoreKit ledger in memory across launches. `SKTestSession` is the only supported way to clear it. That `xcodebuild` passes `-parallel-testing-enabled NO` because parallel testing runs on a simulator clone and shuts down the e2e simulator. `resetStoreKitLedger({ failPurchases: true })` arms a simulated network failure through `TEST_RUNNER_E2E_STOREKIT_FAIL`. The next plain reset clears it. The reset suite runs only when `E2E_STOREKIT_FAIL` is set, which `resetStoreKitLedger()` always does. It turns the payment sheet back on, so in an ordinary Swift test run it would leave the next purchase in `StoreKitTransactionTests` waiting for a tap.
- A system process owns the StoreKit payment sheet, so it does not appear in the app's accessibility tree. Tests press it by coordinates (`sheet` in `purchases.e2e.ts`). The points fit the 402x874 iPhone 18 Pro simulator. Other device types need new points. The payment sheet rises seconds after the tap that requests it, later on a busy Mac or a freshly booted simulator, so `pressSheet` waits until a screenshot shows its blue confirm button (`screenColor` in `support/simulator.ts`) instead of sleeping a fixed time. A press that lands before the sheet leaves the purchase waiting forever. StoreKit's "You're all set." alert ignores `device.alert('accept')`, so tap its OK button. `cover.e2e.ts` locates the PhotosPicker grid through the accessibility tree: `pickNewestPhoto` taps the first `PXGGridLayout-Info` cell, which is the newest photo.
- Answer every system alert. Permission, StoreKit, and "Open in Unpaged?" alerts stay on screen after relaunch and fail every later test. Reboot the dedicated simulator to clear them. `onboarding.e2e.ts` resets permissions with `simctl privacy reset` and answers the real prompts. `simctl privacy grant` terminates the app, so returning from Settings starts a cold relaunch.
- `support/fake-librivox.ts` serves the 14 fixture catalog rows and generated chapter audio on localhost. It supports `Range` requests for streaming. `startFakeLibriVox({ trackSeconds, audioDelayMs })` sets the chapter length and holds each audio response. `failAudio` and `failSearch` inject HTML 500 errors. `free-books.e2e.ts` points the DEBUG `-e2e-librivox-feed` override at this server.
- `support/fake-audiobookshelf.ts` serves an Audiobookshelf server at 127.0.0.1:47378. It has two book libraries, one podcast library, three books, and 30-second WAV tracks. It accepts the fixed login `e2e-reader` / `e2e-password` and API key `e2e-api-key`. Five `lib-main` books form the series Fixture Saga: list responses name it only in `seriesName`, expanded items also carry `series` with its id. `GET /api/me` returns the user's id, token and bookmarks, and the bookmark routes behave like the real server: a time matches only exactly, POST at an existing time overwrites its title, PATCH or DELETE on a missing time is a 404 and an empty title is a 400. Tests seed, remove and read server bookmarks (`seedBookmark`, `removeBookmark`, `bookmarks`), read every bookmark request (`bookmarkCalls`) and change a server's own copy of an item (`updateItem`). It records every request, every progress PATCH, and the token on each audio request. Loopback is a private host, so plain http raises no warning.
- `player.e2e.ts` copies `PagelessTests/Fixtures/chaptered.m4b` into the app's fixture folder after a reset launch. It then imports the file with `-e2e-import-file chaptered.m4b`.
- `local-import.e2e.ts` builds most of its audio through the folder hooks. Its tag-naming case copies `fixtures/generic-title.m4a` (silence tagged title "Chapter 1" and album artist "Frank Herbert") into the app's fixture folder under a long book file name. It adds `fixtures/cover.png` to the photo library for its cover case, and takes screenshots outside Git (`/tmp/unpaged-s08-e2e/`). Its two big-copy cases write up to 12 GB into the app's `Audiobooks` folder and delete what they add, so keep about 15 GB free. A Cancel that lands after the copy or the prepare has finished fails the case: the driver needs a few seconds per action, so the sizes in the hook rows are tuned to this Mac.
- `cover.e2e.ts` adds `fixtures/cover.png` (a 600x400 red and blue split) to the simulator's photo library on every run. It is always the newest photo.
- `support/simulator.ts` also opens URLs on the simulator (`openURL`) and writes the app's defaults from outside (`writeAppBool`). This stands in for the Play Latest Book App Intent.
- `support/fixture-ids.ts` holds the fixed UUIDs the DEBUG seed gives `E2E The Listening Book`, its `E2E First Moment`, and with `-e2e-moment-search` the hidden `E2E Missing Audio` book and its `E2E Orphan` moment (`E2EFixtures.FixtureID`; keep the two in step). Every other seeded row still gets a random id. `deep-links.e2e.ts` builds `unpaged://book/<id>` and `unpaged://moment/<id>` links from them.

DEBUG-only launch hooks:

| Hook | Effect |
| --- | --- |
| `-e2e-fake-recap <text>` | Uses a deterministic recap provider and segment transcriber, bypassing AI/Plus/local-AI gates only for welcome-back recaps on iOS 26+. `welcomeBack.providerCalls` exposes generation calls. Leave it out to see the universal card every listener gets. `-welcomeBackCards NO` hides that card and `-welcomeBackRecaps NO` keeps it without a recap. |
| `-e2e-transcript-file <path>` | Replaces only the welcome-back segment transcriber with the file's text, and shows the card without Plus or the local-AI setting. The recap model and its availability stay real. Use it to qualify the on-device model on a simulator without a speech asset. |
| `-e2e-moment-transcript-file <path>` | Smart save transcribes to the file's text instead of the audio, and turns on without Plus or the AI settings. The model and its availability stay real. |
| `-e2e-moment-analysis declined` | Every smart-save analysis declines, on any iOS, for the fallback name and notice. Turns smart save on like the transcript hook. |
| `-e2e-welcome-days <n>` | On initial fixture seeding, sets the listening book's last-played date n days ago and saved/current progress to 200 seconds. |
| `-e2e-welcome-streaming` | On initial seeding, adds `E2E Streaming Book`: a free LibriVox book kept as a stream (no files here, two chapters at unreachable 127.0.0.1:9 URLs), saved 200 s in and last played five days ago (or `-e2e-welcome-days <n>` days). It shows the universal welcome-back card on a streaming book without touching a network or `E2E Server Book`. |
| `-e2e-welcome-server-book` | On initial seeding, adds `E2E Server Book`: a streaming Audiobookshelf book (no files here, item id `abs-hobbit` from the fake server, track at unreachable 127.0.0.1:9), saved 200 s in and last played five days ago (or `-e2e-welcome-days <n>` days). Signed in to the fake server it is online; without a connection it is offline. Don't combine with `-e2e-moment-search`, which seeds another `E2E Server Book`. |
| `-e2e-persisted-recap <text>` | With welcome-days seeding, stores a matching recap at the saved position. |
| `-e2e-persisted-recap-anchor <seconds>` | Anchors that recap at this position instead (saved progress is 200 s). |
| `-e2e-abs-legacy-progress` | Clears each Audiobookshelf book's local progress write timestamp, as saved by builds before it existed. |
| `-e2e-abs-rewind-current <seconds>` | Saves each Audiobookshelf book's current position as its marker, then sets the current position to this value. |
| `-e2e-welcome-threshold-days <n>` | Overrides the three-day return threshold for this DEBUG fixture launch. |
| `-e2e-fixture` | Opens the separate fixture store and seeds it once. |
| `-e2e-reset-fixture` | Deletes the fixture store (fake iCloud Drive folder included), saved scene state, the fixture Audiobookshelf login, onboarding preference keys, the sleep timer's rewind, last-used and shake settings, and the iCloud sync and audio preferences, the Welcome-back cards switch, the AI Features toggles, the global audio defaults (`defaultPlaybackRate`, `defaultEqualizerConfigurationJSON`), the library's saved search scope, Hide Finished switch, sort options and sort directions (`librarySearchScope`, `libraryHideFinished`, `librarySortOption`, `favoritesSortOption`, `librarySortReversed`, `favoritesSortReversed`), the Audiobookshelf sort and bookmark-sync switch, scopes and delete outbox (`absBrowseSort`, `abs.bookmarkSync.enabled`, `abs.bookmarkSync.scopes`, `abs.bookmarkOutbox`) and the LibriVox sort and Saved for Later list (`librivoxSort`, `librivox.wishlistIDs`) before seeding. |
| `-e2e-online` | Lets NetworkMonitor report a connection. The fixture is offline otherwise. Audiobookshelf bookmark sync runs only with a connection. |
| `-e2e-librivox-feed <url>` | Sends LibriVox feed requests to `<url>`. |
| `-e2e-rating-stub` | Counts rating-prompt requests in the on-screen `ratingPrompt.requests` label instead of raising the system sheet. |
| `-e2e-rating-install-days <n>` | Backdates the rating prompt's first-launch record by n days. Without it a fixture launch is a first day and never asks. |
| `-e2e-rating-finished-hours-ago <n>` | Records a book finished n hours ago, the prompt's positive moment, without playing one. |
| `-e2e-rating-poll-seconds <n>` | Slows the rating prompt's watch (default two seconds; it needs two calm polls). Gives "nothing yet" assertions margin on a slow simulator. |
| `-e2e-rating-near-end` | On initial seeding, leaves four seconds of the listening book, so one tap on Play finishes it. |
| `-e2e-rating-seed-listening` | On initial seeding, adds four listening days of an hour each: the prompt's habit signal. |
| `-e2e-reading-streak-yesterday` | On initial seeding, skips the default today session and seeds a 3-day streak ending yesterday so the Reading Activity card shows streak-grace copy. |
| `-e2e-sleep-timer-seconds <n>` | Makes every minute sleep-timer choice last n seconds, and every +5/+15 extend add n seconds. Last used still records the real choice. |
| `-e2e-smart-rewind-elapsed <seconds>` | Replaces every measured Smart Rewind break (in-session anchor and fresh load) on fixture launches. |
| `-guide-clean-library` | On initial seeding, adds only the LibriVox catalog rows and no audiobooks, so the library starts empty. Used for marketing-site screen recordings. |
| `-e2e-import` | Makes the import button hand a file to the import pipeline instead of opening the Files picker. |
| `-e2e-import-file <name>` | Picks `<name>` from the fixture folder for `-e2e-import`. Without it, the app generates a 123-second WAV. |
| `-e2e-open-in <name>[,<name>…]` | Hands each named file in the fixture folder to the router once at launch, as Open In does on a cold launch. Names resolve like `-e2e-import-file`, and a name with no file there gets a generated WAV (3 s, 4 s, 5 s… in order), so the test copies nothing in. Files outside an app Inbox count as opened in place and are never written. |
| `-e2e-open-in-late <name>[,<name>…]` / `-e2e-open-in-late-after <seconds>` | The same hand-over after that many seconds (default 8), so a second Open In reaches the app while the first one's import sheet is up (the refusal case). |
| `-e2e-import-folder <name>` | Makes the import button hand the pipeline a folder `<name>` in the fixture folder (it implies `-e2e-import`). A folder that exists is used as it is. Otherwise the app builds a two-disc book: `Disc 1/Chapter 1`, `Chapter 2`, `Chapter 10` and `Disc 2/Chapter 1` as 1, 2, 4 and 5 minute WAVs, plus `.DS_Store`, `notes.txt`, `__MACOSX/._x.wav` and a `broken.mp3` that is not audio (the one skipped file). |
| `-e2e-import-folder-files <n>` | With `-e2e-import-folder`, builds `n` two-second WAVs instead (`Track 001.wav`…). 500 keeps preparing busy for several seconds, long enough to Cancel from the banner. |
| `-e2e-import-folder-megabytes <n>` | With `-e2e-import-folder`, builds three sparse `n` MB WAVs (`Part 1.wav`…; `n` under 4096) instead. Creating them is instant and the copy reads and writes every byte, at about 1.7 GB a second on this Mac. 1500 shows copy progress; 4000 runs long enough to Cancel mid-copy. The tests delete the books they leave. |
| `-e2e-icloud-account` | Reports a signed-in iCloud account to `IcloudSyncGate`, so the free sync toggle, its relaunch rule and every sync-on surface run. The store stays local: fixture launches never use CloudKit. Without it the fixture reads as signed out. |
| `-e2e-icloud-drive` | Swaps the iCloud Drive container for `E2EFixtures/FakeICloudDrive/Audiobooks/` (`E2ECloudAudioBackend`). Copied-in files upload on a clock and evicted or seeded files download on a clock. Without it iCloud Drive reads as off. |
| `-e2e-icloud-upload-seconds <n>` / `-e2e-icloud-download-seconds <n>` | Sets how long one fake upload or download takes (defaults 1.5 and 2). |
| `-e2e-icloud-full` | Fails every fake upload with iCloud's quota error. |
| `-e2e-cloud-audio` | On seeding, adds two own books synced without audio: `E2E Cloud Book`, whose audio another device stored in the fake container, and `E2E Locate Book`, whose audio it didn't. |
| `-e2e-icloud-drive-delay <n>` | Holds the fake container lookup for `n` seconds, as iCloud Drive does early in a launch. Work from that window waits in `CloudAudioStore`'s queue. |
| `-e2e-icloud-race` | Lands an identical copy at each destination just before this device's copy, as when another device stores the same book at the same moment. |
| `-e2e-other-device-flags` | Each launch, writes into every synced record the opposite of what this device's files say, the way another device's sync (or an older app) leaves the legacy download flag. |
| `-e2e-forget-device-downloads` | With `-e2e-other-device-flags`, drops this device's per-device download answers, as on the first launch after the update. |
| `-e2e-other-device-import-after <n>` | With `-e2e-other-device-flags`, writes the flags again after `n` seconds and runs what a finished CloudKit import runs. Each pass is logged to `E2EFixtures/other-device-imports.json` with every book's files, download answer and library membership. |
| `-e2e-moment-search` | On initial seeding, adds the rows moment search has to tell apart: `E2E Missing Audio` (an orphan hidden from the Library), `E2E Partial Audio` (its second chapter's file is missing) and `E2E Server Book` (streaming, from a disconnected Audiobookshelf server), plus seven moments across them and the two standard books. |
| `-e2e-marketing` | On initial seeding, adds the catalog rows and the public-domain demo library for App Store screenshots (`E2EMarketingLibrary.swift`) instead of the standard books. See `screenshots/README.md`. |
| `-e2e-library-mix` | On initial seeding, adds eight books beside the two standard ones, so every library filter, sort and list has something to split on: `E2E Finished Book` (finished; its author "Zoë Müller" folds to "zoe muller"), `E2E In Progress Book` (a progress marker, in "Road Trip"), `E2E Listened Only Book` (20 s in with no progress marker, in Up Next), `E2E Harbour One` / `Two` / `Ten` (series "Harbour Chronicles", books 1, 2 and 10; all in "Harbour Reads", One also in "Road Trip"), `E2E Free Stream Book` (a LibriVox stream) and `E2E Shelf Server Book` (a streaming Audiobookshelf book, item id `e2e-shelf-server`). The streams point at unreachable 127.0.0.1:9, so a Play fails fast, and are offline anyway. Don't combine with `-e2e-moment-search` or `-e2e-welcome-server-book` (other `E2E Server Book` rows). The grid is lazy, so a test scrolls a card into view before asserting it. |
| `-e2e-search-play-delay <seconds>` | Holds playback start for a Play tapped on a book search row, so a test can close the search sheet, or send a `unpaged://library/downloads` link, before the request to open the player arrives (`library-search-filters.e2e.ts`). |
| `-e2e-root-width <points>` | Narrows the whole app to that width, centred, so the 402 pt simulator shows the 320 pt layout of an iPhone SE or Display Zoom. Sheets keep the real width. The root view applies it with `.e2eRootWidth()` (`E2EFixtures.swift`, DEBUG only), and `accessibility-layout.e2e.ts` measures against the narrowed window. |
| `-e2e-download-cards` | Every launch: replaces the LibriVox download coordinator with a scripted one and holds an Audiobookshelf job, so every Library download card state shows without a network (`E2EFixtures.DownloadCards`). On initial seeding it adds `Treasure Island` (catalog 449, a stream, downloading at 42 %), `Frankenstein, or The Modern Prometheus` (381, a stream whose download failed; Retry runs it to 100 % in about three seconds) and `E2E Download Server Book` (Audiobookshelf, held at 63 %, never transfers). Fresh downloads of `War of the Worlds` (436, 18 %) and `Dracula` (271, preparing until cancelled) show as placeholder cards. `library-download-cards.e2e.ts` uses it. |
| `-e2e-download-cards-finish <seconds>` | With `-e2e-download-cards`, runs Treasure Island and War of the Worlds to 100 % that long after launch. War of the Worlds then becomes a streaming free book (`E2E-Download-436`) and its placeholder leaves. |
| `-e2e-downloaded-audio` | On initial seeding, empties `Audiobooks/`, `ABSDownloads/`, `DownloadJobs/` and `LegacyFreeBookDownloadJobs/` (files from earlier runs would read as recent leftovers) and writes every Settings → Downloaded audio → Other files case with real files, dates and records (`E2EDownloadedAudioFixtures`): a leftover folder with an m4a tagged "Leftover Saga" and an unmatched transaction backup (both 3 days old, deletable); `E2E Restore Book` with an empty folder and a transaction backup of its two files (Restore, no delete); a backup moved just now from old files (the transaction folder is new, so "In use"); `E2E Twin One` and `E2E Twin Two` sharing one `folderName`; a finalizing LibriVox job's manifest, staging and a destination folder tagged "Claimed Saga" (claimed, never deletable); abandoned `ABSDownloads/<id>/` staging; and a book from each source with files (`E2E The Listening Book` own, `E2E LibriVox Book`, `E2E Audiobookshelf Book`). A sync-on launch counts as imported (`CloudKitImportStatus.markImportSucceeded`) because fixture launches never reach CloudKit. `downloaded-audio.e2e.ts` uses it, and `support/downloaded-audio.ts` repeats its ids. |
| `-e2e-downloaded-audio-sync-waiting` | With `-e2e-downloaded-audio`, skips that import marker. Launched also with `-e2e-icloud-account -iCloudSyncEnabled YES`, it is sync on before the first CloudKit import, so Other files keeps every delete off ("Waiting for iCloud…"). |
| `-e2e-ai-unsupported-device` | Reports an iPhone that can't run Apple Intelligence to `AppleIntelligenceCapability`. |

A new book that should pick up the global audio defaults comes from a production creation site, never from the fixture seed (seeded books are exempt by design). `-e2e-import` with the Import button is the cheapest one: `equalizer-defaults.e2e.ts` sets a default through the speed and equalizer sheets or Settings, imports a book, and checks it starts with them.

Fixture mode Settings also shows "Seed Reading Activity · 7/30/113 days" and "Clear Reading Activity".

```sh
E2E_BUILD_DIR=/private/tmp/unpaged-e2e-build npm --prefix e2e run build:install
E2E_BUILD_DIR=/private/tmp/unpaged-e2e-build npm --prefix e2e test
```

## iOS 18 smoke

Select an installed iOS 18 simulator whose name starts with `Unpaged e2e`. Build/install the same Debug app and run the verified five-case filter:

```sh
export E2E_SIMULATOR_UDID='<dedicated iOS 18 simulator UDID>'
npm --prefix e2e run build:install
npm --prefix e2e test -- --grep 'onboarding Shelves|local playback advances|offline Shelves|Plus purchase|equalizer is reachable'
```

This covers all seven onboarding scenes, local playback/manual moment persistence, offline Shelves, purchase/restore surface reachability, and EQ reachability. See the coverage matrix for actual run evidence. These checks do not exercise Apple Intelligence on iOS 18.

## Optional on-device model check

`smart-save.e2e.ts` and `welcome-back.e2e.ts` each have an opt-in test that runs the real model: smart save names passages, the welcome-back card recaps them. Simulators use the host Mac's model, so Apple Intelligence must be on for the Mac and the runtime must be iOS 26 or later. Match the runtime to the host: on macOS 27, an iOS 26.5 simulator reports the model available but fails every request, so every passage falls back. iOS 27.0 runs the model. The smart-save test fails, rather than skipping, when a passage gets the fallback name. The recap test fails when the card hides (a failed recap) or the headline ends mid-phrase.

```sh
E2E_REAL_MODEL=1 E2E_AI_CORPUS=<passages.json> E2E_AI_IDS=<id,id> E2E_AI_RESULTS=<results.json> \
  npm --prefix e2e test -- tests/smart-save.e2e.ts
E2E_REAL_MODEL=1 E2E_AI_CORPUS=<passages.json> E2E_AI_IDS=<id,id> E2E_AI_RESULTS=<recaps.json> \
  npm --prefix e2e test -- tests/welcome-back.e2e.ts --grep 'on-device model'
```

`E2E_AI_CORPUS` is a JSON array of `{ "id", "book", "moment", "recap" }`: smart save reads `moment`, the recap test `recap`. Without it each test uses one built-in passage. The passage sets in `tools/ai-harness/corpus/` have this shape, so a few ids from `heldout.json` make a quick in-app check. `E2E_AI_RESULTS` receives each name or recap. Keep results outside Git.

## Optional live catalog check

After the offline suite completes, opt into public network reads on the same dedicated simulator:

```sh
E2E_LIVE_CATALOG=1 E2E_TELEMETRY_DISABLED=1 npm --prefix e2e test -- tests/live-catalog.e2e.ts
```

This profile adds `-e2e-online` to the fixture launch. The DEBUG fixture skips full catalog synchronization. The test uses the real title search and track request. It plays and stops a sample, adds a streaming book locally, verifies its row after relaunch, and starts real stream playback. It begins a download and checks the shared Library cancellation control. It cancels immediately, requests the download once more, and cancels again. It does not download an entire audiobook. Service outages fail this test. Report them as network coverage limitations. Without opt-in, the live test is explicitly skipped.

A few simulator accessibility references incorrectly report visible Settings controls as covered. After a visibility assertion and a fresh native bounding-box read, `tests/native-actions.ts` uses the framework's documented `tap({ position })` action. The tap point is the control's current center, with no hardcoded screen coordinates. Direct native-driver probes confirmed that controls respond at those bounds. Semantic taps remain the default, including for onboarding rail navigation. A node counts as visible while its sheet, cover or kinetic scroll is still moving, so `tapVisibleCenter` waits for the box to hold still (`waitUntilStill`) before it presses. The mini player covers the bottom of the last library row. The locator long-press rejects a covered center, so `longPressVisibleTop` presses near the card's top edge through the native client. Navigation Back buttons use the previous screen's title as their label. Tests find them with `getByTestId('BackButton')`. After a slow accessibility query the driver can fall back to a snapshot that lists some nodes twice, so `toBeHidden` checks on text and single-control taps in alerts use `.first()` or `.last()`.

On this simulator, secure-field locator typing refocuses an invalid accessibility reference or attempts masked-value confirmation. The ABS test moves from Username with the keyboard's Next action, then types without a focus assertion because XCTest does not report focus on that secure field. `nativeKeyboard.typeFocusedDummyCredential` types a fixed dummy string through the pinned native client. `submitFocused` presses Go without refocusing another field. `typeFocusedText` uses the same operation for the moment's fixture character name, then checks its value. This avoids a locator fill retry that can insert text twice. The backend records these actions in its session log. Helper errors retain their source location in the E2E failure report. `session.ts` shares the mobile session prefix and enforces one worker. The helper joins slot `0` of that same session. To increase workers, replace that explicit session routing.

EQ tests expand the native sheet before manipulating controls because the clipped medium sheet can overrun XCTest accessibility capture. After its action, the helper reads the current native Sheet Grabber bounds and verifies Expanded or native geometry. iOS 18 omits the detent value. Its reachability case accepts a half sheet only when both required controls' native bounds are fully visible. It then runs the same functional visibility assertions. The enabled toggle targets its inner native switch. If a watchdog has poisoned the dedicated driver, shut down and reboot only that simulator before a new run. Do not restart unrelated simulator sessions or the global daemon.
