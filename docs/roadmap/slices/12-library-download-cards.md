# Slice 12 — Library download cards

**Owner's request (2026-12-04):** while a book downloads, its Library card should show progress the way the Home Screen shows an app downloading: the icon dimmed with a thin circular ring.

**Platform:** iOS. **Branch:** `feat/12-library-download-cards`.

## Scope (decided, D5–D10)

- **D5. Overlay on every card with a LibriVox or Audiobookshelf download.** The cover dims (~45 % black scrim, slight desaturation). A stroked ring sits in the centre: a low-opacity track and a progress arc clockwise from 12 o'clock (not a pie), with a small stop square. Preparing spins a short arc. iCloud audio downloads are excluded; those books are hidden from the Library tab. One `LibraryDownloadState?` per book (phase and progress rounded to whole percent) goes to the card, so the grid doesn't redraw on every byte callback. The arc's `trim` animates briefly between updates; nothing runs per frame. The card's folder size refreshes when a download finishes.
- **D6. The pinned downloads sections leave the Library tab.** Fresh LibriVox downloads (no book yet) become placeholder cards at the start of the grid, keyed by catalog id, with title and author from the entry and the catalog cache and a generated cover. Placeholders ignore filters and sort, and a placeholder whose catalog id a visible book already carries is dropped. The empty state accounts for placeholders. `unpaged://library/downloads` scrolls to the first downloading card or placeholder. A shared `matchedGeometryEffect` id pairs a placeholder with the card that replaces it. Failures and their text move onto the card. A placeholder tap opens the LibriVox detail screen. Shelves keeps its list.
- **D7. Interactions.** The card still pushes `LibraryBookRoute`. The ring is a `Button` in an `.overlay` on the link, ≥44 pt, clear of the heart. Tap → "Cancel Download?" (Cancel Download / Keep Downloading). Failed → retry glyph; tap → Retry Download / Remove. The context menu and VoiceOver actions offer the same. The card's accessibility value reads "Downloading, 42 percent" or "Download failed". No pause.
- **D8. Completion.** The arc fills to 100 %, then the overlay fades and scales out and the cover un-dims with `AppMotion.stateChangeAnimation` (no bounce, no haptic). Audiobookshelf exposes a brief observable completing state. Reduce Motion: opacity only, the indeterminate arc still.
- **D9. E2E.** A DEBUG fixture seeds deterministic download states without a network; a new test asserts overlay, placeholder, failure and the cancel dialog, with light and dark screenshots. `accessibility-layout.e2e.ts` still passes.
- **D10. Docs.** `library.md`, `free-books.md` → Downloads, `audiobookshelf.md`, `system-surfaces.md` (the downloads link), `support.md`.

## Decisions made during implementation

- **Percent mirrors on the managers.** `LibriVoxDownloadManager.libraryEntries` and `ABSDownloadManager.libraryProgress` hold progress floored to whole percent and are reassigned only when it changes. The Library tab reads them instead of `entries` and `fractions`, so `ContentView`'s body (not only the cards) stops re-running on every byte. `ABSDownloadManager.preparing` and its two-second completion entries became observed for the card's preparing and completing states.
- **Caption wording** follows the Home Screen's label: "Waiting…", the percent, "Cancelling…", "Failed", with the failure text on two lines under it.
- **The menu's failed action is "Remove Failed Download"**, not "Remove": the same menu already has Remove Download, which deletes a free book's audio. The dialog says "Remove", where the title gives the context.
- **The dialogs hang off the ring**, so iOS 27's popover-style confirmation points at it. Their Keep Downloading / Not Now buttons show only where the system shows a cancel button.
- **Audiobookshelf can't cancel while it checks the connection** (no job exists yet), so its ring is disabled for that moment.
- **Placeholders sort by title.** Download entries carry no start time.
- **The cover stack is pinned to the cover height**, and a card fills its grid row with the listening bar on the bottom edge. Before, a taller neighbour in the row stretched the cover stack's Spacers and pushed the heart button off the cover; the failure line made rows uneven enough to show it.
- **The cover blurs under the scrim** (owner's design note after the first screenshots): a 45 % scrim left a generated cover's title readable behind the ring, and the retry arrow collided with it. A dark material in the overlay hid the heart and the cover's colour, so the blur (radius 6, saturation 0.55) moved onto the cover image inside the card and the overlay keeps a plain 42 % black scrim over cover and badges.
- **A finished card shows its size at once.** "Downloaded" truncated beside the duration for the two seconds a LibriVox entry lingers, so `.complete` drops the caption and re-measures the folder.
- **The E2E fixture** (`-e2e-download-cards`) swaps in a scripted LibriVox coordinator (`E2EDownloadCardsCoordinator`) rather than seeding manager state, so cancel, retry and completion run through the manager's shipping coordinator paths. The Audiobookshelf job is held by a DEBUG `e2eHold`, which `schedule` skips. `AppDelegate` gained the two DEBUG call sites.

## Not covered by a simulator

The ring against real background transfers (`URLSession` background sessions, relaunch restoration) needs a physical iPhone; the simulator run drives the scripted coordinator.
