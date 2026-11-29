# Slice 06 notes: Equalizer DSP and audio defaults

Temporary. Fold durable rules into `docs/ios/playback.md` before merge, then delete.

## Spec correction

The spec says `equalizerConfiguration` is "already a JSON backing field". It isn't: `Audiobook`
stores EQ in four optional synced columns (`_eqEnabled`, `_eqPreampDB`, `_eqPresetRaw`,
`_eqBandGainsJSON`, `Models/Audiobook.swift`). Persisting Mono and Leveling per book adds
synced columns, so this is a CloudKit schema change.

## Decisions (proposed, pending decision review)

D1. **Tap activation.** The render callback runs whenever any DSP stage is active:
`isEnabled` (bands), `preampDB > 0`, `monoDownmix`, or `loudnessLeveling`. Biquads run only
when `isEnabled`. All inactive: return straight after `GetSourceAudio` (bit-exact passthrough,
as today). Stage order per frame: mono downmix → EQ biquads → loudness leveler (gain from a
linked envelope across channels) → Volume Boost gain → soft limiter. Boost comes after the
leveler so the leveler doesn't undo it, and the limiter stays last.
Rejected: keep preamp first (today's order), because the leveler would then absorb most of it.

D2. **Realtime safety.** No Swift `Array` on the audio thread. Today's `coefficients` copy
retains a CoW buffer the main thread may then release-free on the audio thread, and
`processChannel` copies `delays` into a local `var`, so every callback allocates. Replace both
with fixed storage allocated once in `TapState` (`UnsafeMutablePointer` sized
`maxChannels × bandCount`, coefficients a fixed-size buffer of `bandCount`). The writer builds
coefficients outside the lock and copies them in under the lock; the reader copies them out
under the lock to a stack tuple or fixed buffer. `prepare` resets delays and leveler state
in place. The same code path handles non-interleaved buffers (one buffer per channel, the
AVPlayer norm) and interleaved buffers (one buffer, `mNumberChannels > 1`) by addressing
sample `(frame, channel)` through a per-callback base-pointer and stride table on the stack
(fixed `maxChannels` tuple). Mono downmix averages all channels (`sum / n`, for stereo
`(L + R) * 0.5`) and writes the mean to every channel; it does nothing for one channel.

D3. **Leveler constants** (named constants in `EqualizerTap.swift`, pure math in a
testable `LoudnessLeveler` struct with no allocation): RMS-style envelope on the linked
(max-of-channels squared) signal; attack 10 ms, release 300 ms; threshold −24 dBFS, ratio 3:1,
soft knee 6 dB; makeup +6 dB; gain smoothed per sample; upward gain capped by the makeup so
silence and noise floor are not pumped up further (no expander/upward compressor). Coefficients
`exp(-1 / (time * sampleRate))` recomputed in `prepare`. `log10`/`pow` once per 32-frame block
is acceptable; per-sample is also acceptable on Float32 at 48 kHz stereo.

D4. **Where Mono and Leveling live.** Per book, in `EqualizerConfiguration` (`monoDownmix`,
`loudnessLeveling`, decode missing keys as `false`) and two new optional synced columns
`_eqMonoDownmix: Bool?`, `_eqLoudnessLeveling: Bool?` (nil reads `false`). Additive optional
columns are lightweight-migration and CloudKit safe; `SchemaCompatibilityTests` must pass.
Rejected: device-wide `@AppStorage` for Mono (it describes the listener's earbuds, not the
book). Per book keeps one model; "Set as Default" and "Apply to All Books" cover the
"always mono" listener, and iOS has a system Mono Audio switch too.

D5. **Sheet UX.** Volume Boost becomes its own active control: always enabled, audible with
the EQ off. Mono Audio and Loudness Leveling are toggles in one "Voice" card next to Volume
Boost, each independent of the EQ switch. The EQ switch governs only presets and bands (those
two cards stay dimmed and disabled while it is off); its subtitle drops "boost quiet books".
Order: Volume Boost, Voice (Mono, Leveling), Equalizer switch, Presets, Manual EQ, Reset,
then the defaults actions. "Reset to Flat" resets bands, preset and Volume Boost (as today);
it leaves the EQ, Mono and Leveling switches alone. The player's EQ button shows filled
when any stage is active (`AudioEqualizerService.isProcessing`), not only when the EQ switch
is on. Rejected: moving Volume Boost auto-enables the EQ (hides the reason the bands changed
state and makes the switch lie).

D6. **Drag-end persistence.** `setPreamp(_:persist:)` and `setBandGain(_:dB:persist:)`
default `persist: true`. Sliders call `persist: false` while dragging and the service's
`persist()` (made internal) once when the drag ends, is cancelled or the sheet disappears,
the same `@GestureState` pattern as the speed slider. VoiceOver adjustable steps persist each
step. Toggles and presets persist immediately.

D7. **Global defaults storage.** Device-local `@AppStorage` keys `defaultPlaybackRate`
(Double, default 1.0) and `defaultEqualizerConfigurationJSON` (String via
`EqualizerConfigurationCodec`, default `.flat`), declared in `Models/PlaybackSettings.swift`.
Not synced, like every other setting. One `AudioDefaults` enum (Services) reads them from
`UserDefaults.standard` and seeds a new `Audiobook` (`apply(to:)`), used at every place that
creates a library book: `LibraryImportService.importAudiobook`, `StreamingLibraryService`,
`LibriVoxDownloadService`, `FreeBookDownloadService`, `AudiobookshelfLibraryService`,
`CarPlayCoordinator.addCatalogEntryAsStreamingAudiobook`. Not seeded: books that arrive from
CloudKit (they carry their synced values), a streaming book later downloaded into the same row,
and E2E fixture books unless a test hook asks. Existing books never change except through
"Apply to All Books".

D8. **Actions.** `PlaybackSpeedSheet` and `EqualizerSheet` each get "Set as Default"
(writes the current book's speed or full EQ config, Mono and Leveling included, to the
default; brief confirmation text, no alert) and "Apply to All Books" (alert: "Apply 1.5× to
all N books? This also becomes the default for new books." Cancel / Apply). Apply writes the
value to every `Audiobook` row in the synced store (archived and cloud-only included, so it
syncs to other devices), saves once, sets the default, and leaves the loaded book's live state
as is (it is the source). Speed apply goes through the model only, the player already has the
rate. `SettingsView` → Playback gets a "Default Speed" menu (the player presets) bound to
`defaultPlaybackRate`, plus a "Reset Audio Defaults" row when either default differs from
1.0× / flat. Both actions are hidden when no book is loaded.

D9. **Scope edges.** iOS only; Android parity is a later pass. No change to ABS progress
sync (ABS doesn't receive our speed). `support.md` gains the new FAQ copy; privacy and EULA
unaffected. `docs/ios/playback.md` → Equalizer and Playback speed replace the old "Volume
Boost applies only once the EQ is on" rule.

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
