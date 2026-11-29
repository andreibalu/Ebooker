# Slice 06 notes: Equalizer DSP and audio defaults

Temporary. Fold durable rules into `docs/ios/playback.md` before merge, then delete.

## Spec correction

The spec says `equalizerConfiguration` is "already a JSON backing field". It isn't: `Audiobook`
stores EQ in four optional synced columns (`_eqEnabled`, `_eqPreampDB`, `_eqPresetRaw`,
`_eqBandGainsJSON`, `Models/Audiobook.swift`). Persisting Mono and Leveling per book adds
synced columns, so this is a CloudKit schema change.

## Decisions (settled after decision review)

Two Opus 5.5 `high` reviews (the Neon review was skipped, see Run log). Both accepted the
direction; the amendments below are folded in. The proposals they replace are in this file's
git history (`017627a`).

D1. **Tap activation and stage order.** One pure predicate, `EqualizerConfiguration.isProcessing`
(`isEnabled || preampDB > 0 || monoDownmix || loudnessLeveling`), used by the tap, the player's
EQ button and the tests. All inactive: return right after `GetSourceAudio` (bit-exact
passthrough). Per frame: mono downmix → EQ biquads (only when `isEnabled`) → loudness leveler →
Volume Boost gain → soft limiter. Gain budget: with Leveling on, makeup plus Boost is capped at
+12 dB total (effective boost = `min(boost, 12 − makeup)`), so the soft clipper isn't driven
by +18 dB. Switching Mono or Leveling on or off crossfades from the old to the new signal over
one callback block. Turning the bands on (false → true) zeroes the biquad delays first, so
they never resume from stale state.

D2. **Realtime safety.**
- No Swift class, `Array` or other refcounted value is touched on the audio thread.
- Shared **parameters** are a plain struct (`EqualizerTapParameters`: enabled, mono, leveling,
  boost dB, gains as a fixed 5-tuple, and a `generation: UInt64`) in raw allocated memory, with
  `os_unfair_lock` in its own `UnsafeMutablePointer<os_unfair_lock>`. Main thread writes under
  the lock and bumps `generation`. Nothing is computed inside the lock.
- The audio thread calls `os_unfair_lock_trylock`. On success it copies the struct into its
  per-tap snapshot; on failure it keeps the previous snapshot. It never blocks.
- **DSP state is per tap**, not shared: biquad delays (`maxChannels × bandCount`), coefficients
  for this tap's sample rate, leveler envelope and gain, smoothed boost gain, and the last seen
  generation live in a raw-memory struct allocated in `tapInit` (not realtime) and freed in
  `tapFinalize`. `tapStorage` points at it; it holds a pointer to the shared parameters.
  `tapPrepare` sets sample rate and channel count, recomputes coefficients and resets delays.
  When the snapshot's generation changes, the tap recomputes its 5 coefficients for its own
  rate (a few trig calls, no allocation). This also fixes the old race where one item's
  `prepare` rewrote the delays another tap was rendering.
- Boost is applied through a one-pole smoother (~20 ms) so drag ticks don't zipper.
- Any non-finite output resets that tap's delays and leveler state and outputs silence for the
  block. The leveler envelope is floored (1e-10) before `log10`. Denormals: low risk on arm64,
  no flush needed.
- Non-interleaved (one buffer per channel) and interleaved (`mNumberChannels > 1`) buffers go
  through one path addressing `(frame, channel)` via a stack table of base pointers and
  strides (fixed `maxChannels` tuple). Channels beyond `maxChannels` pass through untouched.
- Mono averages all processed channels and writes the mean to each; one channel is a no-op.
- The math lives in a pure, allocation-free `EqualizerDSP` that unit tests drive with
  synthetic buffers; the C callbacks are thin wrappers around it.
- Invariant to record: `EqualizerTapContext.release()` frees the shared parameter block in the
  service's `deinit`; that is safe only because the service lives as long as the app.

D3. **Leveler.** Named constants in the DSP file. RMS envelope on the linked signal (mean of
squares across channels), attack 30 ms, release 800 ms, threshold −24 dBFS, ratio 3:1, soft knee
6 dB, makeup +6 dB. Gate: below −55 dBFS the gain holds instead of rising, so pauses and breaths
aren't pumped. Gain math once per 32-frame block, interpolated across the block. A new tap seeds
its leveler gain from the last gain the previous tap published (a shared `Float` the audio thread
writes; one tap renders at a time), so a file boundary in a multi-file book doesn't restart at
full makeup. Constants get one listening pass on real speech before merge.
Speed: the tap is `PreEffects`; confirm with a DEBUG log of frames per wall-clock second at 2×.
If it sees source time, time constants follow the content, which is fine; record that in
playback.md.

D4. **Mono and Leveling per book.** `EqualizerConfiguration` gains `monoDownmix` and
`loudnessLeveling` (default `false`) with a hand-written `init(from:)` using `decodeIfPresent`,
so JSON without the keys decodes (only the new default key stores this JSON). Two new optional
synced columns, `_eqMonoDownmix: Bool?` and `_eqLoudnessLeveling: Bool?`, mapped in
`equalizerConfiguration`'s getter and setter (nil reads `false`). `SchemaCompatibilityTests`
must pass. Restore and merge keep the surviving record's EQ, so a restored book's EQ beats a
seeded default; no extra copy sites.

D5. **Sheet UX.**
- Volume Boost is its own active card: always enabled, audible with the EQ off.
- Mono Audio and Loudness Leveling are switches in a **"Clarity"** card (not "Voice", which
  collides with the "Voice Boost" preset). Each is independent of the EQ switch.
- The EQ switch governs only presets and bands; those cards stay dimmed and disabled while it
  is off, and the band slider keeps its `isEnabled` guard. Its subtitle drops "boost quiet books".
- Order: Volume Boost, Clarity, Equalizer switch, Presets, Manual EQ, Reset to Flat, defaults
  actions. Reset to Flat stays enabled with the EQ off and resets bands, preset and Boost; it
  leaves the EQ, Mono and Leveling switches alone.
- The distortion warning shows when the effective post-gain exceeds 9 dB (Boost, plus makeup
  with Leveling on).
- The player's EQ button is filled when `isProcessing`, and gets an accessibility value
  ("On"/"Off").
- Rejected: moving Volume Boost auto-enables the EQ.

D6. **Drag-end persistence.** `setPreamp(_:persist:)` and `setBandGain(_:dB:persist:)` default
`persist: true`; `persist()` becomes internal and saves only when the config changed since the
last save. Both EQ sliders gain `onCommit`, fired when the drag ends, is cancelled or the
slider disappears. VoiceOver steps, toggles and presets persist immediately.
`AudioEqualizerService.bind(to:)` flushes any pending change to the old book before binding
the new one.

D7. **Global defaults.** Device-local keys `defaultPlaybackRate` (Double, 1.0) and
`defaultEqualizerConfigurationJSON` (String via `EqualizerConfigurationCodec`, `.flat`), named in
`Models/PlaybackSettings.swift`. One `AudioDefaults` enum (Services) reads them and seeds a new
row (`apply(to:)`; speed through the existing `playbackRate:` init parameter). Seeded only on
the **new-row branch** of the six creation sites (`LibraryImportService`, `StreamingLibraryService`,
`LibriVoxDownloadService`, `FreeBookDownloadService`, `AudiobookshelfLibraryService`,
`CarPlayCoordinator`): never when a site reuses an existing or streaming row, never on orphan
adoption, never on CloudKit arrivals, never on E2E fixture books. `-e2e-reset-fixture` clears
both keys.

D8. **Set as Default and Apply to All Books.**
- Both sheets get "Set as Default" (writes this book's speed, or its full EQ config including
  Mono and Leveling, to the default; inline confirmation text, no alert) and "Apply to All
  Books" (alert with Cancel / Apply; copy names the value and says it also becomes the default
  for new books; the count is books in the active library, `isInActiveLibrary`).
- Apply writes every `Audiobook` row (archived and cloud-only included), skips rows already
  holding the value, saves once, and sets the default. The loaded book goes through the live
  path (`AudioPlayerManager` / `AudioEqualizerService`) so a pending persist can't overwrite it.
- Cross-device: last write wins per book. A book playing on another device can write its old
  speed back on its next progress save; documented, not solved in this slice.
- `SettingsView` → Playback: "Default Speed" with `SettingsInlinePicker` (player presets), plus
  "Reset Audio Defaults" when either default isn't 1.0× / flat. Reset writes the explicit
  default values. The sheet actions are hidden when no book is loaded.

D9. **Scope.** iOS only (Android parity later). No ABS progress sync change. `support.md` gets
FAQ copy; privacy and EULA unaffected. `docs/ios/playback.md`: Equalizer and Playback speed, and
Sleep timer → Fade (line "the tap is bypassed with the EQ off" is now wrong; the fade writes
`AVPlayer.volume` after the tap, so the leveler can't undo it). Check whether Audiobookshelf
streams reach the tap (HLS?) before support copy promises Mono or Leveling there.

## API contract between layers

- `EqualizerConfiguration`: `monoDownmix`, `loudnessLeveling`, `isProcessing`,
  `effectiveBoostDB` (D1 budget), `static let levelerMakeupDB`.
- `AudioEqualizerService` (`@Published`): `monoDownmix`, `loudnessLeveling`, `isProcessing`;
  `setMonoDownmix(_:)`, `setLoudnessLeveling(_:)`, `setPreamp(_:persist:)`,
  `setBandGain(_:dB:persist:)`, `persist()`, `currentConfiguration()` (internal),
  `setAsDefault()`, `applyToAllBooks(modelContext:) throws -> Int`.
- `AudioPlayerManager`: `setPlaybackRateAsDefault()`, `applyPlaybackRateToAllBooks(modelContext:) throws -> Int`.
- `AudioDefaults`: `playbackRate`, `equalizerConfiguration` (get/set), `apply(to: Audiobook)`,
  `reset()`, `isCustomized`.
- Keys: `PlaybackSettingKey.defaultPlaybackRate`, `.defaultEqualizerConfigurationJSON`.
- `EqualizerTapContext.update(with: EqualizerConfiguration)` keeps its signature.

## Tests (planned)

- Unit (`PagelessTests`): pure DSP over synthetic Float32 buffers through the same processing
  function the tap calls: (a) boost applies with bands off; (b) mono gives identical L/R equal
  to the mean, non-interleaved and interleaved; (c) leveler raises a −40 dBFS tone, reduces a
  −3 dBFS burst, never exceeds ±1.0 after the limiter; (d) all-off is bit-exact passthrough;
  (e) legacy config JSON and nil columns decode Mono/Leveling as `false`; plus
  `SchemaCompatibilityTests`.
- E2E: Volume Boost + Mono + Leveling persist across relaunch with the EQ off; Set as Default
  seeds a newly added book; Apply to All changes another book; accessibility layout at large
  text for both sheets.

## Run log

- 2026-11-29: Antigravity Neon decision review skipped: individual quota reached (resets in
  about 106 h). A second Opus 5.5 `high` review on the other Claude account took its place.
  Antigravity roles in this slice go to Claude.

## Implementation notes

### Model and service layer

- `Audiobook`: `_eqMonoDownmix`, `_eqLoudnessLeveling` (optional synced columns), mapped in
  `equalizerConfiguration`. `SchemaCompatibilityTests` passes.
- `AudioDefaults` (`Services/AudioDefaults.swift`): static `playbackRate`, `equalizerConfiguration`,
  `isCustomized`, `apply(to:)`, `reset()` on the standard store, each with an `in: UserDefaults`
  variant for tests. `write(rate:to:)` and `write(equalizer:to:)` are the shared Apply to All rows
  rule: write rows that differ, skip equal rows, return the count written. Seeded at the six
  new-row branches only.
- `AudioEqualizerService`: `setMonoDownmix(_:)`, `setLoudnessLeveling(_:)`,
  `setPreamp(_:persist:)`, `setBandGain(_:dB:persist:)`, internal `persist()` (saves only when the
  configuration differs from `lastPersisted`), internal `currentConfiguration()`, `setAsDefault()`,
  `applyToAllBooks(modelContext:) throws -> Int`. `bind(to:)` calls `persist()` for the old book
  first. `persist()` skips a deleted or detached book. `isProcessing` is refreshed in
  `refreshTapCoefficients()`.
- `AudioPlayerManager`: `setPlaybackRateAsDefault()`, `applyPlaybackRateToAllBooks(modelContext:) throws -> Int`.

Decisions for gaps:
- Both `applyToAll…` methods return the number of rows actually **written**, not books in the
  active library. The alert's count (D8) comes from the view's own `isInActiveLibrary` count.
- The bound book is written like every other row (in the fetched rows) from live state; no
  second path. `lastPersisted` is set to the applied value, so a later `persist()` is a no-op.
- `AudioDefaults` clamps the stored speed on read (`normalizedPlaybackRate`) and falls back to
  flat on unreadable JSON.
- Not done, not mine: `-e2e-reset-fixture` must clear `defaultPlaybackRate` and
  `defaultEqualizerConfigurationJSON` in `Pageless/App/E2EFixtures.swift`.
- New tests: `AudioDefaultsTests` (column mapping, default round trip and fallbacks, seeding,
  apply-to-all skip rule).

### DSP layer

- `EqualizerConfiguration` (`Models/EqualizerSettings.swift`): `monoDownmix`, `loudnessLeveling`
  (memberwise init keeps the four-argument form), hand-written `init(from:)` with
  `decodeIfPresent`, `isProcessing`, `effectiveBoostDB`, `levelerMakeupDB = 6`,
  `maxTotalGainDB = 12`. The EQ model types are now `nonisolated` (the target defaults to
  `MainActor`), so the audio thread can read `EqualizerBand.frequencyHz` and the tap parameters
  can be built from a configuration anywhere.
- `Services/EqualizerDSP.swift`: `EqualizerTapParameters` (plain value, gains as a 5-tuple,
  `generation`; `init(configuration:generation:)` uses `effectiveBoostDB`), `EqualizerLevelerSeed`,
  `EqualizerDSPState` (raw memory), and `EqualizerDSP.makeState / destroyState / prepare /
  setParameters / process(_:bufferList:frameCount:)`. Leveler constants are named there.
- `Services/EqualizerTap.swift`: shared block `EqualizerTapShared` (separately allocated
  `os_unfair_lock`, parameters, pointer to the leveler seed). `update(with:)` builds the
  parameters outside the lock, bumps the generation, and only assigns under it. `tapInit` allocates
  per-tap storage and DSP state, `tapFinalize` frees them, `tapPrepare` takes the lock (not
  realtime) and resets the DSP for the new rate, `tapProcess` uses `trylock` and keeps the previous
  snapshot on contention. `EqualizerTapContext.release()` invariant is in the type's doc comment.
- Tests: `EqualizerDSPTests` (a–d, f–i of the brief, through `EqualizerDSP.process` with real
  `AudioBufferList`s) and `EqualizerConfigurationDecodingTests` (e, plus the round trip,
  `isProcessing` and the gain budget). The DSP tests failed to compile before the DSP existed
  (red run); the decoding tests came after the model change, because the brief ordered that
  commit first for the other layers.

**D3 speed answer (measured).** DEBUG launch argument `-dsp-log-rate` logs frames per
wall-clock second every 2 s (`Logger` subsystem `andreibaludev.Pageless`, category
`EqualizerTap`; nothing runs without the argument). iPhone 17 Simulator, iOS 27.0, fixture book
(8 kHz): 1× → ratio 1.00 (≈8,000 frames/s), 2× → ratio 2.00 (≈16,010 frames/s). The
`PreEffects` tap sees **source time**: time-pitch runs after it, so at 2× the leveler's attack and
release take half as long in wall-clock time. Accepted per D3; record in playback.md.

Decisions for gaps:
- **Leveler seed carries the envelope too**, not only the gain. Seeding the gain alone does
  nothing once the envelope (starting at the floor) crosses the gate, because the gain is a pure
  function of the envelope; with both seeded, a new file continues where the last one stopped.
  Without a seed (or when toggling Leveling on with none) the envelope is primed from the first
  32-frame chunk and the gain set from the curve, so it doesn't start at full makeup.
- **Gate holds** means the gain doesn't change at all below −55 dBFS (neither rises nor falls).
- **A fresh tap starts at its targets**: no crossfade or Boost ramp on the first block after
  `prepare`; crossfades are only for toggles while playing.
- **Passthrough** waits until Mono and Leveling have faded out and the Boost smoother reached
  unity, so turning the last stage off fades instead of jumping.
- **Channel table** lives in the per-tap raw state (`channelBases` / `channelStrides`, sized
  `maxChannels`), filled each callback. Same effect as D2's stack tuple, without a tuple
  subscript; still no allocation on the audio thread.
- **Mono** writes `mean * w + x * (1 − w)`, so a settled downmix is bit-identical on every
  channel (`x + (mean − x)` isn't).
- **Non-finite output** silences the processed channels for the whole block and resets delays,
  leveler and Boost smoother (Boost snaps to its target). Passthrough copies whatever came in,
  NaN included, to stay bit-exact.
- The soft limiter clamps its knee term so it can never exceed ±1.0 in Float rounding.
- The DEBUG rate log calls `Logger` from the audio thread, which isn't realtime-safe. It is
  DEBUG-only and off unless `-dsp-log-rate` is passed.

### UI layer

- `EqualizerSheet`: card order Volume Boost, Clarity (Mono Audio, Loudness Leveling), Equalizer
  switch, Presets, Manual EQ, Reset to Flat, defaults actions. Boost is never dimmed or disabled.
  The EQ subtitle is "Shape the tone with presets and bands". The distortion warning uses
  `currentConfiguration().effectiveBoostDB` plus `levelerMakeupDB` with Leveling on (> 9 dB).
- Both EQ sliders take `onChange` (drag tick, `persist: false`), `onAccessibilityChange`
  (VoiceOver step, `persist: true`) and `onCommit` (`equalizer.persist()`), fired when the drag
  ends, is cancelled (the `@GestureState` reset) or the slider disappears mid-drag.
- `AudioDefaultsActions` (in `EqualizerSheet.swift`, used by both sheets): "Set as Default"
  turns into a disabled "Default for New Books" row with a checkmark while the current value
  equals the stored default. That is the inline confirmation, and it reverts when the value
  changes. "Apply to All Books" opens an alert (Cancel / Apply). Its count is the view's
  `isInActiveLibrary` count. After applying, the row's caption reports the rows written
  ("Updated 1 book", "Every book already matches") or "Couldn't apply. Try again." on a throw.
  Hidden when `player.currentAudiobook == nil`. Capped at `accessibility2`.
- `PlaybackSpeedSheet`: `ViewThatFits` replaced by one `ScrollView` with
  `.scrollBounceBehavior(.basedOnSize)`. `ViewThatFits` picked the non-scrolling layout at the
  medium detent and clipped the new card. `PlaybackSpeedSheet.presets` is now `static`, and
  Settings → Default Speed offers the same list plus the stored default when it is another
  speed (Set as Default takes any slider value).
- `SettingsView` → Playback: "Default Speed" (`SettingsInlinePicker`, which gained an optional
  `identifier:`), then "Reset Audio Defaults" while `AudioDefaults.isCustomized`. The view
  watches both keys with `@AppStorage` so the row appears and disappears live. Reset runs
  without confirmation: it changes only what new books get, never an existing book.
- Player EQ button: `filled: equalizer.isProcessing`, `accessibilityValue` "On"/"Off".
- AX-size fixes: the Volume Boost caption spans the card under the title and readout row.
  The Manual EQ card is capped at `accessibility1`, and its labels are `lineLimit(1)`
  (before this, "230" broke into "23 / 0" at AX5).
- Accessibility identifiers: `equalizer.boost`, `equalizer.mono`, `equalizer.leveling`
  (on the `Toggle`; the switch is its child), `equalizer.reset`, `equalizer.setDefault`,
  `equalizer.applyAll`, `equalizer.applyAll.confirm` (the alert button; may not reach the AX
  tree, so tap "Apply" by label), `speed.setDefault`, `speed.applyAll`,
  `speed.applyAll.confirm`, `settings.defaultSpeed`, `settings.resetAudioDefaults`.
  `setDefault` carries `accessibilityValue` "Default" once it matches.
- Settings rows use fixed point sizes, the same as the rows already there, so they don't
  grow with Dynamic Type.

### E2E and docs layer

- `Pageless/App/E2EFixtures.swift`: `-e2e-reset-fixture` removes `defaultPlaybackRate` and
  `defaultEqualizerConfigurationJSON` (plain string keys, so the file built before the model layer
  landed; they match `PlaybackSettingKey`). No new hook: a new book that should be seeded comes
  from a production creation site. `-e2e-import` with the Import button goes through
  `LibraryImportService`, so no fixture seeding path touches the defaults.
- `e2e/tests/equalizer-defaults.e2e.ts` (7 cases, see `e2e/COVERAGE.md`), two new cases in
  `accessibility-layout.e2e.ts` plus a Settings case, and the old EQ tests follow the new sheet
  order (Volume Boost and Clarity first, so presets can sit below the fold). `native-actions.ts`
  gained `dragUntilVisible` (a short raw drag; `scrollUntilVisible` skipped Settings rows and
  overshoots tall accessibility-size rows) and its iOS 18 reachability check now looks for
  `equalizer.boost` and `equalizer.mono`, which lead the sheet.
- Test fixes that were real layout consequences, not flakes: the band-slider test's off-thumb
  swipe started in the home-indicator zone because the longer sheet leaves the band slider flush
  against the bottom edge, so it now scrolls the slider clear first. The accessibility checks for
  the new cards use "not squeezed" (wide enough, not a letter per line), not the iCloud check's
  "wider than tall", because card titles legitimately wrap to two or three lines at XXXL.
- Apply to All's result caption reads "Updated N books" (UI layer), and the speed alert is
  "Play All Books at N×?", so the tests match those strings.
- `docs/ios/playback.md`: Equalizer rewritten (activation predicate, tap rules, gain budget, sheet,
  compatibility), new Global audio defaults section, Playback speed and Sleep timer → Fade
  corrected. The measured tap speed behavior (source time at 2×) comes from the DSP layer's note.
- `support.md`: two FAQs (Volume Boost, Mono Audio and Loudness Leveling; defaults and Apply to
  All). Audiobookshelf claim: every playable track is a plain file URL (`contentUrl` through
  `AVURLAsset`), never HLS, and `makeAudioMix` runs for every item in `load()`, so the tap reaches
  Audiobookshelf streams. Only the fake Audiobookshelf server was run, never a real one.
- Decision for a gap: the audio defaults are described as device-local in `support.md`, and the
  FAQ says restored and existing books keep their own settings, because D7 says so.
- Not run: a real listening pass for the leveler constants, two-device Apply to All, a physical
  device.
