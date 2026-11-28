# Slice 04 notes: Sleep Timer Comfort

Temporary. Fold the durable parts into `docs/ios/playback.md` and delete this file before merge.

## Decisions

Adopted after the decision review: Opus 5.5 `high` is the review of record, with Gemini 4 Neon `high` beside it. `(review)` marks a change either asked for.

### Fade

1. **Mechanism.** `AVPlayer.volume` on `AudioPlayerManager.player`, never the system volume. Not an `EqualizerTap` gain: the tap is on every audio-bearing item but bypassed when the EQ is off. It gets a nil mix for assets with no audio track, runs on the realtime thread, and slice 06 is about to rewrite its gating (review: the earlier reason was wrong).
   - A pure `SleepFadePolicy`:
     - `window(forArmedSeconds:)` returns `min(12, armed * 0.25)`.
     - `volume(remaining:window:)` is an equal-power curve, 1 at `remaining >= window` and 0 at 0.
   - A 10 Hz stepper `Task` recomputes `remaining` from `sleepTimerEndsAt - now` on every tick, so it never relies on one long sleep (review).
   - It changes the volume only while `isPlaying` (review).
   - While `player.isExternalPlaybackActive` is true, it skips the fade, and expiry is a plain hard stop. Audio-only AirPlay 2 routes go through the audio session and should fade. That's a device check (review).
2. **Restore points (review).** One `restoreFullVolume()` helper, called:
   - at the very top of `play()`, before its early returns;
   - in `load()`;
   - on extend, cancel/Off and any new timer;
   - in `unloadIfCurrent` and `markCurrentBookFinished` (both already go through `setSleepTimer(nil)`);
   - for a manual pause, in `pauseInternal`, so route-loss pauses restore too.

   The expiry pause does **not** restore right away (an audible pop while the buffer drains). The next `play()` restores.
   **Play inside the fade window** of a running minute timer restores full volume and pushes `sleepTimerEndsAt` to at least `now + window`, so the fade restarts from full volume.
   A fade at volume 0 leaves `timeControlStatus`, `lastAudibleAt` and `isPlaybackActive` as they were, so interruptions and route loss behave as in slice 03.
3. **End of chapter.** The same 10 Hz stepper, started while `sleepAtChapterEnd` once `chapterSleepRemaining <= window + 1` (the periodic observer only ticks at 1 Hz, review).
   - It reads the live `player.currentTime()` when no seek or target is pending.
   - The window is `min(12, chapter wall-clock remaining at arm or retarget * 0.25)`.
   - `refreshChapterSleepBoundary()` recomputes the window and restores 1.0 whenever the boundary moves out of the window.
   - `forwardPlaybackEndTime` still does the hard stop.

### Rewind on expiry

4. **Minute timers only**, and only when `isPlaybackActive` captured *before* the expiry `pause()` is true with no load pending. Otherwise there's no rewind: `pause()` abandons a pending load, and `currentTime` belongs to the old item (review). It also skips a finished book.
   - **Setting.** `@AppStorage("sleepTimerRewindSeconds")` (Double): Off/15/30/60, default 30. The picker is in `SleepTimerSheet`'s options section.
   - **Applying it.** `RewindPosition.target` plus the slice 03 non-destructive penalty rule (keeps a running penalty, starts none; the marker never moves back).
     - Same track: `seek`.
     - Another track: `navigate(autoplay: false)`.
   - **The anchor survives (review: today `seek` and `navigate` clear it).** Add a `clearsSmartRewindAnchor: Bool = true` parameter, or capture the anchor the expiry pause set and set it again after the rewind. Same-track: restore it after the seek. Cross-track: thread a `breakStart` through `navigate` into `load`. A unit test covers both paths.
   - **Stacking.** The next Play applies the Smart Rewind tier on top. Sleep rewind covers dozing before expiry, and Smart Rewind covers the break. Documented.
   - **Persist and ABS (review).** After the rewind, `persistPlayback(force: true)` and `reportAudiobookshelfProgress()`, so ABS carries the rewound position. A cross-track rewind holds a `beginBackgroundTask` until it commits.
5. **Interruption bug (review, existing).** If a timer expires during a call, `.ended` with `shouldResume` still calls `play()`. Expiry (minute and chapter) resets the interruption controller's `wasPlayingBeforeInterruption`. A unit test covers it.

### Sheet, extend, custom, last used

6. **Extend.** `extendSleepTimer(by:)` sets the end to `max(currentEnd, now) + delta`. It re-creates the stepper and restores volume, and it never writes `lastSleepTimerSeconds` (review). In E2E fixture launches with `-e2e-sleep-timer-seconds N`, an extend adds N seconds. It applies to minute timers only. While a minute timer runs, the sheet shows +5 min, +15 min and Cancel; for End of chapter it shows Cancel only.
7. **`SleepTimerSheet`** replaces the menu, with the calm look of `PlaybackSpeedSheet`. It uses a custom header with the navigation bar hidden and no `NavigationStack` toolbar, because the toolbar makes E2E hit-testing flaky on iOS 27 (review).
   - **Contents:**
     - the presets;
     - "Custom…" from 1 to 180 min, in 1-min steps to 30 and 5-min steps beyond, through a pure `SleepTimerDurationScale`;
     - the "Last used" chip;
     - the extend and cancel row;
     - an options section with the rewind picker and the shake toggle.
   - **Dismissal.** A preset, a custom Start or the chip arms the timer and dismisses the sheet. Extend and Cancel keep it open.
   - **Kept identifiers.** It keeps `player.sleep` (the quick-action button, whose labels "Sleep Timer" and "End of chapter" stay), `player.sleep.endOfChapter` and `player.sleep.<seconds>`.
   - **New identifiers.** It adds `player.sleep.off`, `player.sleep.custom`, `player.sleep.custom.start`, `player.sleep.extend5`, `player.sleep.extend15`, `player.sleep.lastUsed`, `player.sleep.rewind` and `player.sleep.shake`.
   - `setSleepTimer(seconds:)` accepts any finite positive value. `SleepTimerOption` stays the list of presets.
8. **Last used.** `@AppStorage("lastSleepTimerSeconds")` (0 means none, End of chapter is -1) is written on every arm with the user's choice, *before* the DEBUG override replaces it (review). The chip reads "Last used: 45 min" or "Last used: End of chapter". `E2EFixtures` reset clears the three new keys (review).

### Shake

9. **`SleepTimerShakeDetector`** sits behind a protocol.
   - **Detection.** `CMMotionManager` accelerometer at 20 Hz. A shake is two peaks of |a| − 1 g above about 2.3 g within 0.8 s, followed by a 2 s cooldown (review). No `Info.plist` key is needed.
   - **Setting.** `@AppStorage("sleepTimerShakeToExtend")`, default off, toggled in the sheet. It starts and stops live when toggled while a timer is armed (review).
   - **When it runs.** Only while a timer is armed, plus a 30 s grace after a natural expiry. The grace holds a `beginBackgroundTask`, and its expiration handler stops the detector (review).
   - **Stopping.** It stops on cancel, the end of the grace, a manual `play()`, a new timer, `unloadIfCurrent`, `markCurrentBookFinished` and `willTerminate`. Off never starts a grace.
   - **What a shake does.** It adds 10 min:
     - a minute timer is extended;
     - End of chapter becomes a minute timer that ends 10 min after the chapter end on the wall clock;
     - in the grace it plays (Smart Rewind gives 0 for a break under 30 s) and arms a 10-min timer.
   - **Feedback.** It restores the volume and plays a light haptic.
   - **Copy.** "Shake to add 10 minutes. Works while the timer runs; after it stops, keep Unpaged on screen."

### Docs and tests

10. **Docs.**
    - `docs/ios/playback.md`: the Sleep timer section.
    - `support.md`: replace the stale wording at line 70, and add the sheet, extend, rewind and shake. Then update the mirror Gist.
    - `privacy-policy.md`: one sentence near line 14 saying shake-to-extend reads motion on the device only while a timer runs and stores nothing. Then the Gist.
    - `e2e/README.md` and `e2e/COVERAGE.md`.
    - No synced schema or EULA change.
11. **Tests.**
    - **E2E:**
      - custom duration;
      - +5 extend (the end moves later);
      - cancel (the button reads "Sleep Timer");
      - expiry rewind from a known position. Add a `-e2e-sleep-timer-rewind-seconds` hook if the 30 s default can't fit the compressed timer;
      - the existing minute and chapter sleep tests stay green.
    - **Unit tests:**
      - `SleepFadePolicy`;
      - `SleepTimerDurationScale`;
      - extend and convert arithmetic;
      - shake peak and cooldown;
      - the anchor surviving both rewind paths;
      - the interruption `.ended` after expiry not calling `play()`.
    - **Physical iPhone only:** shake, and the real background and AirPlay fade.

## Layer notes

(Each implementer adds a section below.)

### Core

Public API: `SleepTimerSettingsKey`, `SleepTimerRewindOption` (`defaultOption` = 30 s), `SleepTimerDurationScale` (`clamped` also snaps values above 30 to the nearest 5 min) in `Models/PlaybackSettings.swift`; `SleepFadePolicy` and `SleepTimerExtension` in `Services/SleepFadePolicy.swift`; `SleepTimerShakeDetecting`, `ShakePeakDetector` and `CoreMotionShakeDetector` in `Services/SleepTimerShakeDetector.swift`. On `AudioPlayerManager`: `setSleepTimer(seconds:)`, `extendSleepTimer(by:)`, `sleepTimerShakeSettingChanged()`, and `init(loadPreparation:shakeDetector:)` for injection.

Gaps decided here:

- **Load restore.** `load()` restores full volume at commit only when no fade is under way. A file boundary inside the window (a chapter spanning files, a natural track end) keeps fading instead of jumping to full for one tick. The load's own autoplay calls `play(reconcileABS: false, restartsSleepFade: false)`, so a track change inside the window doesn't count as the user's Play and doesn't push the end.
- **Chapter fade and Play.** Play inside a chapter fade restores 1.0, but the chapter stepper takes the level back down on its next tick. The boundary can't move, so only minute timers restart the fade.
- **Chapter window.** It is re-measured at arm and on every boundary refresh while no fade is running, and when the boundary itself changes. A refresh in the middle of a fade for the same boundary (a track commit or a chapter rebuild) keeps the window.
- **Chapter expiry** pauses and clears without restoring volume, like minute expiry. It resets the interruption controller and opens the shake grace unless the book finished.
- **Grace shake and the minute-timer stepper.** A shake in the grace arms the 10-min timer, then calls `play()`. Neither the grace arm, a shake extend nor a shake convert writes `lastSleepTimerSeconds`. Only `setSleepTimer` writes it, for the user's own choice.
- **The DEBUG override** applies to `extendSleepTimer(by:)` only, not to shakes, which are physical-device-only.
- **Persisting the cross-track rewind.** It relies on the load commit's existing `pauseCurrentItemWithoutInvalidatingLoad()`, which persists with `force` and reports ABS. `navigate` gained `breakStart:` and `completion:`, and the completion ends the background task. The same-track path persists and reports explicitly after its seek.
- **Invalid seconds.** `setSleepTimer` treats 0, a negative value other than -1, NaN and infinity as Off, and writes no last-used value for them.
- **No `-e2e-sleep-timer-rewind-seconds` hook.** E2E can set the rewind through the launch-argument domain (`-sleepTimerRewindSeconds 15`) or the sheet's picker, and can seed a start position of at least the rewind plus the compressed timer.
- **Not unit-tested,** because decision 11 doesn't list them: the manager's shake wiring (start/stop, grace, convert) and the fade stepper's timing. They need a physical iPhone or E2E.

### UI

Files: `Views/SleepTimerSheet.swift` (new), `Views/PlayerView.swift`, `Views/PlayerQuickActionDisplay.swift`.

Gaps decided here:

- **No `NavigationStack` in `SleepTimerSheet`.** The sheet renders a plain `VStack` with a custom header (`Sleep Timer` + `Done` pill using `Color(uiColor: .label)` so contrast stays crisp in both light and dark modes) and `.toolbar(.hidden, for: .navigationBar)` so no system toolbar node covers controls during iOS 27 E2E hit-testing. Verified zero `[covered]` nodes in `agent-device` snapshots.
- **Custom duration control.** `"Custom…"` (`player.sleep.custom`) expands inline to `minus` (`player.sleep.custom.decrement`) / readout (`player.sleep.custom.readout`) / `plus` (`player.sleep.custom.increment`) buttons stepped via `SleepTimerDurationScale` plus a full-width `Start` button (`player.sleep.custom.start`), avoiding a wide `Slider` and its E2E watchdog risk. Initializes to `SleepTimerDurationScale.clamped` of `lastSleepTimerSeconds` when positive, otherwise `20` min.
- **Last used formatting.** Added `PlayerQuickActionDisplay.lastUsedSleepTimerTitle(seconds:)`, returning `"Last used: End of chapter"` for `-1`, `"Last used: <N> min"` for finite positive values, and `nil` otherwise (hiding the chip). The UI never writes `lastSleepTimerSeconds`.
- **Rewind picker layout.** Uses a `Menu` (`player.sleep.rewind`) over `SleepTimerRewindOption.allCases` with `ViewThatFits(in: .horizontal)` so the title/caption and selected value stack cleanly without squeezing at 320 pt or accessibility text sizes.
- **Accessibility & Dynamic Type.** Preset buttons explicitly set `.accessibilityLabel(option.title)` so existing E2E queries (`getByRole('button', '15 minutes')`) keep matching. Fixed-geometry rows (header, active timer eyebrow/actions, 2-column preset grid, custom stepper) cap Dynamic Type to `.accessibility1` / `.accessibility2`, and all custom-card buttons use `.buttonStyle(.plain)` or `TactileScaleButtonStyle` to stay clean with Button Shapes.

### E2E & Docs

Files: `Pageless/App/E2EFixtures.swift`, `e2e/tests/player.e2e.ts`, `e2e/README.md`, `e2e/COVERAGE.md`, `docs/ios/playback.md`, `support.md`, `privacy-policy.md`.

Gaps decided here:

- **No new DEBUG hook.** The expiry-rewind test uses the shipping 30 s default (key unset after reset) with `-e2e-sleep-timer-seconds 4`. It skips to about 02:00 with `-skipForwardSeconds 60`, reads the scrubber before Play, measures wall-clock time to the expiry pause, and asserts the paused position is `before + played − 30` within ±1 s at each bound. A relaunch then shows the rewound position was saved.
- **Extend test** runs under `-e2e-sleep-timer-seconds 600`, so +5 min adds 600 s: the sheet's `player.sleep.remaining` moves from about 10:00 to about 20:00, well clear of the 1 s countdown tick.
- **Last used** is checked across a relaunch, so the chip proves the stored key, not view state. The custom test checks that a reset run shows no chip (decision 8's reset).
- **Existing minute and chapter tests** needed no change: a preset and End of chapter dismiss the sheet, and the presets keep their accessibility labels.
- **Docs.** `support.md` keeps the End-of-chapter FAQ and adds a "How does the sleep timer work?" answer. `privacy-policy.md` adds a bullet to "What stays on your device". The "Last updated" dates were left alone, as recent edits did. The orchestrator updates the Gists.
- **Reset race fixed in the test helper.** `waitForResetLaunch` waits for the seeded library after a reset launch, before the test copies `chaptered.m4b` in and relaunches. Without it, the chapter-sleep tests failed every time on this branch right after the M4B import test, with "Already in Library": the store kept the previous test's row and no reseed happened. They passed on `main` in the same order once, so the race is timing-dependent; the branch's launch path may be slower, but that isn't measured.
- **Results** (final run, revision in the PR evidence): `player.e2e.ts` 19 of 20, with the known `fine-tuned playback speed…` watchdog flake; `accessibility-layout.e2e.ts` 6 of 6.
