# Unpaged — Support

_Last updated: December 3, 2026_

Unpaged is a free, private audiobook player for iPhone and CarPlay, built for iOS 18 and later, and for Android 8.0 and later. Android users: see [Unpaged for Android](#unpaged-for-android) first. This page is the support hub — start here if something isn't working or if you have a question.

**Contact:** [andrei.baluta@yahoo.com](mailto:andrei.baluta@yahoo.com)

I read every message. Please include your iOS version and iPhone model so I can reproduce the issue faster.

## Frequently asked questions

### How do I add my own audiobooks?

Open Unpaged, tap **+**, and pick audio files or a whole folder from Files, iCloud Drive, or any provider connected to the Files app. Unpaged reads MP3, M4B, M4A, AAC, FLAC and WAV. You can also open a file in Unpaged from the Files app, the share sheet or AirDrop: choose **Unpaged** from the list of apps, and several files sent together arrive as one book.

When you pick a folder, Unpaged adds every audio file inside it, including subfolders, in natural order: `Chapter 2` comes before `Chapter 10`, and `Disc 1` before `Disc 2`. Hidden files and non-audio files are left out, and files Unpaged can't read are skipped and counted at the bottom of the list. A folder holds up to 500 audio files. Several files are ordered by filename. Before you save, you can:

- drag tracks into a different order, or remove ones you don't want (tap **Edit** next to **Imported Files**);
- change the title and author, which start from the files' tags or the folder's name;
- tap the cover to choose a photo from your library.

Files and folders stored in iCloud Drive are downloaded first if they aren't on your iPhone yet. Unpaged copies the audio into its own storage and never changes or deletes your originals. A big book can take a while to copy: keep Unpaged open, or audio playing, until it finishes. Tap **Cancel** at any time to stop, and nothing is added.

If the selected files exactly match an audiobook already active in your library, Unpaged shows **Already in Library** instead of creating a duplicate. Renaming or moving the same files does not create another copy.

### Where do the free books come from?

The **Shelves** tab streams or downloads public-domain audiobooks from [LibriVox](https://librivox.org). Over 20,000 titles are cached locally for fast browsing. You can stream a book without downloading it, or download for offline listening.

The catalog is saved gradually in the background. Search and filters stay available while it is being prepared: title and genre searches can use LibriVox directly, while language and length filters also work on the books already saved. You can sort results by **Relevance** (while searching), **Title**, **Shortest**, or **Longest**, tap **Clear** to reset active filters, and spot books already in your library, downloaded, or finished by their status icons. A notice identifies partial results until the full catalog is ready. Leaving the app pauses catalog preparation after the current page; returning resumes from the saved page.

Tap the bookmark button on any LibriVox book's details to add it to **Saved for Later**, a rail at the top of the Shelves tab. Your Saved for Later list stays on this iPhone and is not synced or restored by iCloud.

Download progress stays visible in both **Shelves** and **Library**, even if you navigate away from the book. In **Library**, a downloading book's cover dims and shows a progress ring, like an app downloading on the Home Screen; a book that isn't in your library yet appears at the start of the grid until it finishes. Downloads continue while Unpaged is suspended in the background and reconnect to their saved progress if iOS relaunches the app. Tap the ring to cancel a download, or to retry or remove a failed one; in Shelves, use the buttons in the downloads list.

On supported iOS versions, Unpaged also shows one download Live Activity on the Lock Screen. Compatible iPhones show the same progress in the Dynamic Island. Multiple book downloads are combined into one activity; tap it to open **Library** at your downloading books. You can disable Live Activities in **Settings → Unpaged → Live Activities** without disabling background downloads.

At the top of the tab, **Collections** are hand-picked shelves of classics grouped by theme — for example Gothic & Horror, Detective & Mystery, or Short Listens you can finish in an afternoon. Every collection book streams, downloads, and samples exactly like the rest of the free catalog.

### Can I use my Audiobookshelf server?

Unpaged keeps the latest unsent listening position on this iPhone and retries when you reconnect or reopen the app. Before resuming, it checks for newer server progress with a short timeout. Updates more than 30 seconds apart follow the newer timestamp, including intentional rewinds. Disconnecting clears unsent progress.

Yes. If you run [Audiobookshelf](https://www.audiobookshelf.org) (or someone shares a server with you), open the **Shelves** tab, tap **Shelves** again to open the source menu, and choose **Audiobookshelf** — or go to **Settings → Audiobookshelf Server**. Enter your server address (for example `https://abs.example.com`) and either sign in with your username and password or paste an API key.

- **API keys** are created in Audiobookshelf under **Settings → API Keys**. A new key may need to be switched on there before Unpaged can use it.
- **Browsing:** Shelves shows your book libraries with **Continue Listening**, **Recently Added**, and the full library with search and sorting (**Title**, **Recently Added**, **Author**, or **Duration**). If your server has several book libraries, tap the library name to switch. Podcast libraries aren't shown.
- **Browsing:** open Series for books in reading order, including fractional book numbers, or Collections for the order saved on your server. On a book's details, tap an author, narrator, or series name to see those books in the current library, or tap **View in Library** if you've already added it. The progress filter shows All, Not started, In progress, or Finished and works together with search. Browsed series, collections, and person pages remain available from saved data when your server is unreachable.
- **Listening:** tap **Play** on a book to add it to your Library as a streaming book and start listening. Choose **Download** in Shelves or Library details to save the audio on this iPhone for offline listening. Downloads show progress — including in the Dynamic Island and Lock Screen Live Activity alongside any free-book downloads — and support cancel and retry, including after relaunch. Streaming needs a reachable server. Your position is sent back to the server when you pause, leave the app, or finish, so other Audiobookshelf apps pick up where you left off.
- **Bookmark sync (optional):** turn on **Sync Bookmarks** in **Settings → Audiobookshelf Server** (off by default) to sync moments on Audiobookshelf books two-way with your server's bookmarks. Only moment titles and their positions in the book are synced. Notes and transcripts are never sent. Removing an Audiobookshelf book from your Library never deletes bookmarks on your server.
- **Addresses:** both `https://` and plain `http://` addresses work, including servers on your local network (for example `http://192.168.1.20:13378` or `http://nas.local:13378`) and over a VPN such as Tailscale (for example `http://nas.your-tailnet.ts.net:13378` or `http://100.101.102.103:13378`). iOS will ask to allow **Local Network** access the first time you reach a server on your home network. If you enter a plain `http://` address for a server on the public internet, Unpaged warns you before signing in, because your password and listening activity would travel unencrypted; HTTPS (for example via a reverse proxy or Tailscale HTTPS certificates) is recommended for remote access. If a VPN address stops working, check that the VPN is switched on.
- **Privacy:** your login stays on this iPhone, in the Keychain. **Settings → Audiobookshelf Server → Disconnect** removes it. Books you added stay in your Library. Disconnect asks whether to keep or remove downloads; kept downloads still play offline. Streaming needs you to reconnect.

Removing an Audiobookshelf book from your Library only removes it from Unpaged; it stays on your server and you can add it again from Shelves. **Remove Download** keeps the book, progress, moments, and EQ and returns to streaming. **Settings → Audiobookshelf Server** shows downloaded audio size and offers **Remove All Downloads**. Downloaded server books support on-device recaps and smart moments when Apple Intelligence is available.

### Can I resume from a widget or Control Center?

Add Unpaged’s **Continue Listening** widget from the Home Screen or Lock Screen widget gallery. It shows your last played book and listening progress. Tap it to open Unpaged and resume; the medium Home Screen widget also has a **Play / Pause** button that starts or pauses playback without opening the app. After removing that book, the widget shows your next most recently played book. Before you play a book, it opens your library.

On iOS 18 and later, you can also add Unpaged's **Play / Pause**, **Save Moment**, and **Sleep Timer** controls to Control Center or the Lock Screen.

### How do I navigate chapters?

Open the player and tap **Chapters** to jump to a chapter. The previous and next chapter buttons follow chapter markers embedded in supported M4B/M4A/MP3 files, chapter metadata supplied by Audiobookshelf, or individual tracks in a multi-file book. Files without chapter markers use one chapter per track. Audiobookshelf chapter metadata can also come from a saved item detail when the server is unreachable. When a single file contains multiple chapters, tap the **Full Book / Chapter** pill below the scrubber to switch between scrubbing the whole file or just the current chapter.

### How do Smart Rewind, cross-track skip, and Undo jump work?

- **On Resume (Smart Rewind):** Choose your maximum rewind in **Settings → On Resume**. Short pauses under 30 seconds resume right where you left off, breaks up to 5 minutes rewind up to 10 seconds, and longer breaks rewind the full setting.
- **Skip Backward:** Skipping backward near the start of a file crosses seamlessly into the end of the previous file.
- **Undo jump:** After scrubbing the timeline or jumping to another chapter, a **Back to…** pill appears briefly so you can tap to return to where you were.

### Can I fine-tune playback speed or manage book progress?

Open the player's speed menu to pick a preset from **0.8× to 3×**, or choose **Fine-Tune Speed…** to dial any speed from **0.5× to 3×** in **0.05×** steps. Remaining-time readouts in the player and on the book's detail page adjust automatically for the book's speed. To edit a book's title and author, mark a book as finished, or reset its progress (while keeping your saved moments), long-press the book in your library or tap the **⋯** button on its detail screen.

### How do Volume Boost, Mono Audio and Loudness Leveling work?

Tap **EQ** in the player. Three controls work whether or not the **Equalizer** switch is on:

- **Volume Boost** raises a quiet recording by up to 12 dB, past what the volume buttons give you. A very high boost can distort quiet passages, and the sheet warns you.
- **Mono Audio** plays the left and right channels as one. It helps if you listen with a single earbud, or if an older stereo recording puts the narrator in one ear.
- **Loudness Leveling** gently lifts quiet passages and holds loud ones back, so you reach for the volume buttons less. It works on speech and stays quiet during pauses. When it is on, it shares one loudness limit with Volume Boost, so a high boost may sound smaller than its number.

The **Equalizer** switch controls only the presets and the five-band **Manual EQ** underneath. **Reset to Flat** clears the bands, the preset and the boost, and leaves Mono Audio, Loudness Leveling and the switch as you set them. These settings belong to each book and sync with it if you use iCloud Sync. They apply to downloaded and streamed books alike, Audiobookshelf included.

### Can I set a default speed and equalizer for new books?

Yes. In the speed sheet (**Fine-Tune Speed…**) and in the equalizer sheet, tap **Set as Default** to make this book's speed, or its whole equalizer setup (Volume Boost, Mono Audio and Loudness Leveling included), what every book you add from then on starts with. You can also pick **Default Speed** in **Settings → Playback**, and **Reset Audio Defaults** there returns both to 1× and a flat equalizer. Books already in your library, and books restored from iCloud, keep their own settings.

**Apply to All Books** changes every book you have, including archived ones, to this book's speed or equalizer setup, and makes it the default too. It asks first and says how many books are in your library; archived books change too. If you use Unpaged on two iPhones, a book that is playing on the other iPhone can write its own speed back, so apply it again there if a book looks unchanged. Defaults stay on the iPhone where you set them.

### Can I save a moment or play a book with Siri or the Action Button?

Yes. Unpaged includes **Save Moment**, **Play Latest Book**, and **Play a Book** App Shortcuts in the Shortcuts app. You can say *"Save a moment in Unpaged"* or *"Play `<book title>` in Unpaged"* to Siri, or assign **Save Moment** or **Play Latest Book** to your iPhone's **Action Button** or **Back Tap** without opening the app. **Save Moment** uses your **Save Moment Offset** setting and can also accept an optional note from a Shortcut. **Settings → Shortcuts & Action Button** lists each shortcut with a phrase to say. To put one on the Action Button, open iOS **Settings → Action Button**, choose **Shortcut**, then pick an Unpaged action.

### Can playback stop at the end of a chapter?

Yes. Tap **Sleep Timer** in the player and choose **End of chapter**. It shows the time remaining and pauses at the current chapter's end without starting the next chapter. Seeking or jumping to another chapter moves the timer to that chapter's end. Pausing manually keeps it armed. It works with downloaded and streaming books, including while the app is in the background.

### How does the sleep timer work?

Tap **Sleep Timer** in the player. Choose a 5, 15, 30 or 60 minute timer, **End of chapter**, or **Custom…** for any length from 1 to 180 minutes. **Last used** arms your previous choice in one tap. While a minute timer runs, **+5 min** and **+15 min** add time, and **Cancel** turns the timer off.

- **Fade out.** The book fades out gently over the last few seconds instead of stopping abruptly. For a minute timer, pressing Play, extending or cancelling brings the volume straight back; **End of chapter** keeps fading to the chapter's end.
- **Rewind on expiry.** When a minute timer runs out while you're listening, Unpaged steps back a little (30 seconds by default; 15, 60 or Off under **Options**) so you pick up before you drifted off. Your usual **On Resume** rewind still applies when you press Play.
- **Shake to extend.** Turn it on under **Options**, then shake your iPhone to add 10 minutes while the timer runs. For 30 seconds after the timer stops your book, a shake also resumes playback with a new 10-minute timer, as long as Unpaged stays on screen. It's off by default.

### How do I track my listening activity?

Open **Settings → Reading Activity** (or tap the **Activity** card on **Favorites**) to view your listening streaks, heatmap, and top books, set an optional daily listening goal, and share a summary card (with no book titles).

### How do I change the app's appearance?

Open **Settings → Appearance** and choose **System**, **Light**, or **Dark**. Light and Dark apply regardless of your iPhone's appearance setting; System follows it. The choice also applies to sheets and onboarding and is remembered across launches.

### Can I choose a different narrator for a free book?

Often, yes. Many classics were recorded more than once by LibriVox volunteers. When other recordings of the same book exist, the book's detail page shows an **Other Recordings** section listing every alternative version in the same language — each with its length and a 20-second sample button that starts after the usual LibriVox intro so you can compare narrators before downloading. This works both from the Shelves tab and from a free book already in your library.

### Why don't covers load for some LibriVox books?

LibriVox cover URLs are inconsistent, so Unpaged intentionally generates a clean letter-template cover for every book in the free catalog. This is by design — your library stays visually consistent.

### What are the AI features?

Apple Intelligence (on-device only) powers two features:

- **AI Bookmarks** — when you save a moment, the app transcribes the audio around it and generates a name, a key quote, characters mentioned, and a mood tag.
- **AI Recap** — when you return to a book after a break, the app writes a short two-line recap of where you left off.

AI generation and transcription run entirely on your iPhone. If primary transcription fails, Unpaged can use Apple's older Speech fallback only when on-device recognition is supported. Audio and transcripts are not sent to speech servers, Unpaged, or any developer-operated server. First use may download Apple's on-device speech model for your language; once installed, the primary path works offline.

### Do AI features require a paid unlock?

Apple Intelligence moment naming and recaps are included with **Unpaged Plus**, an auto-renewing monthly (US$2.99) or yearly (US$14.99) subscription. Each plan includes a seven-day introductory offer when Apple makes it available to your Apple ID; the price and offer shown by Apple at purchase apply. The rest of the app — playback, bookmarks without AI, library, Shelves, CarPlay, EQ and iCloud Sync — is always free. Existing AI Features unlock purchases remain recognized without expiration, and active legacy iCloud Sync subscriptions remain recognized as Unpaged Plus while active. Plus features work only on an iPhone that supports Apple Intelligence; on other iPhones the Plus screen says so above the plans.

### Which devices support the AI features?

The AI features rely on Apple Intelligence, which requires:

- iPhone 15 Pro / Pro Max, or any iPhone 16 (or later)
- Apple Intelligence enabled in **Settings → Apple Intelligence & Siri**

On iPhones running iOS 18–25, or on iOS 26 iPhones without Apple Intelligence, the AI buttons are hidden and the rest of the app works normally.

### Does Unpaged work in CarPlay?

Yes. Browse your library, play and pause, skip between tracks, and save bookmarks (named with the current chapter and time). Hands-free voice search lets you ask for a book by name while driving — say the title and Unpaged searches your own library first, then your connected Audiobookshelf server, then free books.

### Does Unpaged work offline?

Anything you've downloaded plays offline, including LibriVox and Audiobookshelf titles. Audiobookshelf shelves you have browsed are saved on this iPhone; if the server is unreachable, an offline banner identifies the saved content. Adding, streaming, and downloading require a reachable server. Cached browsing may be unavailable if iOS clears its cache.

### How do I restore my purchases on a new device?

As long as you're signed in with the same Apple ID, Unpaged Plus and recognized legacy purchases reactivate through the **Plus** button (sparkles icon) at the top of the library → **Restore purchases**. You can change or cancel a Plus subscription from the same screen (**Manage Subscription**) or in your Apple ID subscription settings.

The optional **Buy me a coffee** purchase is a consumable tip. It has no entitlement and cannot be restored; you can buy it again whenever you want.

### Can I buy you a coffee?

Yes. Open **Settings → Buy me a coffee** to make an optional, one-time support purchase through the App Store. The price is shown in your local currency by Apple. It does not unlock features, add content, or provide any other benefit, and you can make the same purchase again later.

### How do I delete an audiobook?

Long-press the book cover in your library and choose **Delete**.

- **With iCloud Sync on**, this removes the audio from *this iPhone* but keeps the book in your **iCloud Library** — your progress, bookmarks, recaps, and equalizer settings stay safely backed up, and you can restore the book anytime (see "How do I restore my library" below). If you stored the book's audio in iCloud, the audio stays there too, and you can download it again. A book is only ever permanently erased from iCloud when you swipe to delete it inside your **iCloud Library** (**Settings → iCloud Library**); that also deletes its audio from iCloud.
- **With iCloud Sync off**, you choose whether to remove the book from Unpaged only, or also delete its imported audio files from local storage. Nothing is backed up.

**Free books work the same way.** With iCloud Sync on, removing a free (LibriVox) book from your library keeps its progress and bookmarks in your **iCloud Library**. There are two ways to pick up where you left off:

- **Re-add it from the Shelves tab.** Because every free book carries its LibriVox ID, Unpaged recognises and reuses its iCloud record automatically, restoring progress, bookmarks, favorites, and equalizer settings whether you stream it or download it. It never creates a second copy of the same LibriVox recording.
- **From iCloud Library.** Open **Settings → iCloud Library**, find it under **Removed free books**, and tap **Stream**.

With sync off, removing a free book simply takes it out of your library; you can always add it again from the **Shelves** tab.

### Will my bookmarks and progress sync to other devices?

Yes, for free. iCloud Sync needs no subscription, only an iCloud account on your iPhone. Turn on **Sync library with iCloud** when the welcome tour offers it, or later in **Settings → iCloud Sync**. Sync is off until you turn it on. The toggle controls the next launch: after either turning sync on or turning it off, quit and reopen Unpaged so its iCloud-backed store can be selected. Until relaunch, this launch keeps its existing sync state and its backup/delete behavior stays unchanged. Your titles, covers, progress, bookmarks (moments), recaps, equalizer settings, favorites, and listening-activity history then sync privately to the iPhones you're signed in to with the same Apple ID. Audio files stay on each device unless you store them in iCloud — see the next FAQ. Which books are downloaded is up to each iPhone: downloading a book on one iPhone, or removing it from one, never changes what another iPhone has.

If you subscribed to Unpaged Plus or the older iCloud Sync subscription for sync, nothing changes for you: sync keeps working, and your subscription keeps the Apple Intelligence features until it ends. You can manage or cancel it in your Apple ID subscription settings.

### Can I keep my audiobooks' audio in iCloud too?

Yes. With iCloud Sync on, open **Settings → iCloud Sync** and turn on **Store audio in iCloud**. Unpaged copies the audio of the books you imported into its private iCloud Drive folder, so your other iPhones — or this one after a reinstall — can download a book from **iCloud Library** instead of finding the file again. When you turn it on, Unpaged offers to store every book already on this iPhone and shows roughly how much iCloud storage they use; after that, each book you add is stored automatically. You can also store or remove a single book from its detail screen.

- It needs iCloud Drive turned on for your Apple Account and for Unpaged, both in **Settings → [your name] → iCloud**.
- Audio counts toward your iCloud storage. If iCloud is full, the book's detail screen says so, and the upload finishes once there's room.
- Uploads and downloads run in the background over Wi-Fi, or over cellular when iCloud Drive may use cellular data (**Settings → Cellular → iCloud Drive**).
- Free LibriVox books and Audiobookshelf books aren't copied, because they download again from their source.
- The setting applies to the iPhone you turn it on. A book stored from one iPhone can be downloaded on any of them.
- Turning the setting off asks whether to keep the audio already in iCloud or remove it from iCloud on all your devices. Removing a book's audio never removes the book or this iPhone's copy.
- Turning iCloud Sync off asks the same question when audio is stored. With sync off, **Settings → iCloud Sync** still shows audio left in iCloud and offers **Remove Audio from iCloud**.

### How do I know a book is backed up to iCloud?

When iCloud Sync is on, every book shows a small **iCloud checkmark** — on its cover in the library and as a "Backed up to iCloud" line on its detail screen. The checkmark covers the book's record; an **Audio in iCloud** card on the detail screen says whether its audio is stored too. **Settings → iCloud Library** (also under **Settings → iCloud Sync**) shows a complete list of everything that's backed up. When sync is off, the badge doesn't appear, because nothing is being backed up.

### How do I restore my library on a new iPhone (or after reinstalling)?

1. Sign in to the same iCloud account on the new device and install Unpaged.
2. Turn on **Sync library with iCloud** in the welcome tour or in **Settings → iCloud Sync**, then quit and reopen Unpaged. Within a minute or two your library titles and metadata will appear.
3. Open **Settings → iCloud Library** to see **every book you've ever added** — nothing is hidden. Books are grouped so you can tell at a glance what's backed up and what's on this device:
   - **On this iPhone** — books whose audio is downloaded here (your own imports and downloaded free books). These show a checkmark; they're safe in iCloud and ready to play offline.
   - **Streaming** — free books and Audiobookshelf books you're keeping as streaming entries. No download, but fully backed up. Audiobookshelf books play again on a new iPhone once you connect the same server there.
   - **In iCloud only** — your own imports that synced down without their audio. If you stored the book's audio in iCloud, tap **Download** and it comes back with its bookmarks and progress. Otherwise tap **Locate…**, pick the same audio file from Files / iCloud Drive, and Unpaged will fingerprint-match it. If the file matches, your bookmarks and progress flow straight back onto it. If it doesn't match exactly, Unpaged asks you to explicitly confirm adoption before replacing the cloud book's audio.
   - **Removed free books** — free books you removed from your library. Tap **Stream** to bring one back instantly, or open it and re-download for offline listening. Your bookmarks, progress, EQ, and recaps are already restored.
4. You can also just re-import a book the normal way (tap **+** in the library) — if the file matches an iCloud copy, Unpaged offers to restore it for you on the spot.
5. If you added a book as new and only later realized it has an older iCloud backup, open the book and tap the **iCloud** button in the top-right corner to pick the matching entry and pull its progress and bookmarks onto your copy. (The button appears only when iCloud Sync is on and there's a matching backup to merge into.)

Your iCloud Library keeps every book forever — it's only emptied when you swipe to delete a row inside the **iCloud Library**, which permanently removes that book from iCloud on all your devices.

### How do I search my library?

Tap the magnifying glass at the top of **My Library**. The sheet has two parts, **Books** and **Moments**, and remembers the one you used last. What you've typed stays when you switch between them.

- **Books** finds books in your library by title, author, series or list name. Every word you type must match, and spelling works without accents, so "muller" finds "Müller". With nothing typed you see the books you played most recently. Tap a book to open its page, or tap its **Play** button to start listening. Books you've only streamed are included; a streaming book can't play while you're offline, and its Play button says so.
- **Moments** searches your saved moments across every book. Search by moment name, note, quote, character, category, mood, book title, author, or words from the spoken transcript saved with a moment. When only the transcript matches, the result shows a short snippet around the match. Multiple words must all match. With no search text, you see your recent moments. Tap a result to play from its saved track and time. Moments from removed books or books whose audio is missing remain searchable; restore the audio before playing them. Streaming results need an internet connection.

Your library books (title, author, series) and saved moments (name, quote, note) also appear in **iPhone Spotlight search**. Tap a result to open the book or highlight the moment in Unpaged. You can turn Spotlight indexing off in **iOS Settings → Unpaged → Search**.

### Where do I check permissions and downloaded audio size?

In Unpaged's **Settings** sheet under **System**:

- **Shortcuts & Action Button** — lists Unpaged's Siri and Shortcuts actions (**Save Moment**, **Play Latest Book**, **Play a Book**) with a phrase to say for each, and how to put one on the Action Button.
- **Permissions** — shows your current **Microphone** and **Speech Recognition** status and links to **iOS Settings** (**Open Settings**) if you want to change them.
- **Downloaded audio** — shows the total storage used on this iPhone by your imported, LibriVox, and Audiobookshelf downloads. Tap it to see which books make up the total, largest first; a book still downloading from Audiobookshelf is marked **Downloading**. Audio you downloaded from iCloud counts under its book. To free space, swipe left on a book and tap the trash button (or press and hold it in your Library). Unpaged asks first. Removing a book here always deletes its audio from this iPhone: an Audiobookshelf book keeps streaming from your server, a LibriVox book can be downloaded again from Shelves, and with iCloud sync on your own book stays in your iCloud Library. With sync off, your own book is deleted together with its audio, because the audio is the book.
  - **Other files** lists audio that isn't part of any book in your library. It is usually left over from a book you removed on another device or an import that didn't finish, so it takes up space on this iPhone without showing in your library. Each item is named from the audio itself when it can be, and you can delete it to free the space; deleting it only affects this iPhone. **Delete All** at the bottom removes everything on the page that is safe to remove.
  - An item marked **In use** is recent or still being used, so it can't be deleted yet. A backup of one of your books, marked with the book's name, offers **Restore** instead of Delete, which puts its audio back. If iCloud sync is on, deleting stays off with "Waiting for iCloud…" until your library has finished syncing on this iPhone; open Unpaged and try again in a moment.

The app version and build number appear at the bottom of the Settings sheet.

### How do I filter and sort my library?

On **My Library**, a row of buttons under the tabs narrows the books you see. Swipe it sideways if it doesn't all fit.

- **Status:** All, In Progress, Not Started or Finished. **Hide Finished** in the same menu keeps finished books out of the list while Status is All, and Unpaged remembers that choice. A book counts as in progress once you've listened to any of it.
- **Availability:** All, Downloaded (ready to play offline) or Streaming.
- **Source:** All, My Files, LibriVox or Audiobookshelf. It appears only when your library holds books from more than one place.
- **List:** a list you made, or **Up Next** (see below).
- **Sort:** Recently Played, Title, Author, Duration, Date Added or **Remaining Time** (the books you can finish soonest first). **Reverse Order** flips the sort, separately for My Library and Favorites. Tapping the tab's own name (**My Library** or **Favorites**) opens the same sort menu.

Filters combine. **Clear** (or **Clear Filters** when nothing matches) puts them all back. Status, Availability, Source and List start fresh each time you open Unpaged. The number at the top still counts every book in your library, whatever the filters hide. A book you open from a filtered list stays open even if listening moves it out of that filter.

### Can I keep books in a series?

Yes. Open a book, tap the **⋯** button and choose **Edit Details**, then fill in **Series** and **Book #** (numbers like 1, 2 or 2.5 all work). The book's page shows "Series name · Book 2", and search finds the book by its series. With **Sort → Author**, a series' books sit together under their author in book order. Books from your Audiobookshelf server arrive with the series the server has for them; if you change a book's series, Unpaged keeps your version, and if you clear it, the server's series fills back in. Free LibriVox books can't be edited, so they have no series.

### What are lists and Up Next?

Lists are your own groups of books, like "Road trip" or "Kids". **Up Next** is the one every library has: put books there that you want to listen to soon.

- Touch and hold a book and choose **Add to Up Next** (or **Remove from Up Next**), or choose **Lists…** to pick lists, or make a new one, for that book. The **Lists** row on a book's page does the same.
- In **Lists…**, tap a list's **⋯** button to rename it or delete it. Renaming changes it on every book that's on it, and deleting a list never removes the books.
- The **List** button on My Library shows only the books on a list, and search finds books by their list names. A list is there while at least one book in My Library is on it.
- Lists, series and book numbers sync with iCloud like the rest of your library. If you remove an Audiobookshelf book from your library, Unpaged forgets the lists it was on.

### Share a moment or export a book's moments

On iPhone, touch and hold a moment on a book's page and choose **Share Moment**, or open the moment and tap the share button. Unpaged makes a quote card image from the cover, the quote (or the moment's name and note), the chapter and time, and the book's title and author, and opens the iOS share sheet. To keep every moment from a book, open the book's moments list and tap **Export Moments…** at the top of the list (it appears when the book has at least one moment). You get a Markdown file named after the book, with pinned moments first, then the rest in book order, each with its quote, note, tags, characters and spoken transcript. Both are shared only where you send them, and nothing leaves your iPhone until you choose where it goes.

### Welcome-back cards and recaps

After three or more days away from an unfinished book, Unpaged shows a **Welcome back** card above the playback controls. It is free for everyone and works for your own books, free LibriVox books and Audiobookshelf books. The card itself needs no internet, though an Audiobookshelf book you stream rather than download shows it only while you're connected, since it can't play offline. The book needs at least three minutes of saved progress. The card says how long it has been, where you left off (the chapter, how far through the book you are and how much is left) and your latest moment from before that point. **Resume** continues from your saved place, backed up by your On Resume setting; **Not now** hides the card until your next listening session and another break. For an Audiobookshelf book played on another device, the card shows this iPhone's saved place, and Resume may continue from a newer place on your server.

With Unpaged Plus and local AI enabled on an Apple Intelligence-compatible iPhone running iOS 26 or later, a downloaded book's card can also show a short recap of the story so far. The recap uses only audio before your saved listening point and runs on your iPhone. The card and Resume work while it loads, and if a recap cannot be prepared the card simply stays as it is.

To turn the cards off, go to **Settings → Playback → Welcome-back cards**. To keep the cards but skip the AI recap, turn off **Welcome-back recaps** in **Settings → AI Features**.

## Unpaged for Android

Unpaged for Android runs on Android 8.0 or later and is free, with no purchases. It has your own audiobooks, LibriVox free books, Audiobookshelf streaming, moments, chapters, a sleep timer, a per-book equalizer, Reading Activity and Android Auto. It does not have iCloud Sync, Unpaged Plus, the coffee tip, widgets, end-of-chapter sleep, moment search or Audiobookshelf downloads.

### How do I add audiobooks on Android?

In **Library**, tap **+** (Import Audiobook) and pick MP3, M4B, M4A, AAC, FLAC, OGG, Opus or WAV files from any storage provider. Unpaged copies the audio into its own storage and never changes or deletes your originals. Keep Unpaged open until the import finishes.

### How do I move my library to a new Android phone?

Leave **Settings → Back Up Library** on and turn on Backup by Google in Android settings. When you set up a new phone and restore from that backup, or use a direct phone-to-phone transfer, your library, progress, moments and settings come back. Audio is not backed up: free books stream or download again, and books you imported show **Audio Missing** until you import the same files, when Unpaged offers to restore them with their progress and moments.

### Which Android phones support the AI features?

Smart moment names and recaps need a phone with Gemini Nano, such as a Pixel 9 or later or a recent Samsung Galaxy S. **Settings → On-device AI** shows whether your phone is supported. The features are off by default and need a one-time 60 MB speech model download. They run entirely on your phone. Every other feature works on all phones.

### Does Unpaged work with Android Auto?

Yes. Your favorites, library, free books and the current book's chapters appear in Android Auto. You can play, pause, skip, change chapters, change speed and save a moment from the car screen, and ask Google Assistant to play a book on Unpaged.

When you report an Android problem, include your phone model and Android version (**Settings → About phone**).

## Troubleshooting

### A file I imported won't play

On iPhone, Unpaged plays MP3, M4B, M4A, AAC, FLAC and WAV. Ogg and Opus files can't be picked in Files on iPhone. Convert them to one of these formats first. DRM-protected files (Audible `.aax`, Apple Books) are not supported — Unpaged cannot decrypt them.

### Playback stutters or skips on a downloaded book

Try closing and reopening the app. If the issue persists, delete and re-import the book — the underlying file may be corrupt.

### CarPlay voice search isn't working

Voice search needs Microphone and Speech Recognition permissions. Unpaged asks for both during the welcome flow on your iPhone — if you skipped that step or declined, go to **Settings → Unpaged** and enable them. The CarPlay screen itself cannot show permission prompts, which is why we ask on the iPhone first.

### Apple Intelligence isn't generating bookmark names

Confirm your iPhone supports Apple Intelligence (iPhone 15 Pro/Pro Max or any iPhone 16+) and that it's turned on in **Settings → Apple Intelligence & Siri**. The feature also requires the on-device model to be fully downloaded — this can take time after a fresh iOS install or update. The first AI bookmark or recap can be slower while iOS downloads its on-device speech model for your language; once installed, the primary AI path works offline.

If Apple Intelligence can't summarize a particular passage, the bookmark still opens with a simple name built from the chapter and the character mentioned most (for example "Elizabeth in Chapter 34"), and a short note explains why. You can edit the name or save it as is; the transcript is kept, so moment search still finds it. Smart naming needs the book downloaded: a bookmark in a streamed book opens with the chapter and time as its name.

### How do I manage the Unpaged Plus introductory offer?

The offer and renewal price for the selected monthly or yearly plan are shown by Apple before purchase. Manage or cancel it from the **Plus** button at the top of the library → **Manage Subscription**, or in your Apple ID subscription settings. Existing AI Features unlock purchases remain recognized without expiration; an older iCloud Sync subscription grants Plus while active.

## Privacy

Unpaged does not collect, sell, or share your personal data with the developer. Optional features communicate directly with Apple (on iPhone), Google (on Android), LibriVox, Internet Archive, Hugging Face and your own Audiobookshelf server as described in the [Privacy Policy](https://gist.github.com/andreibalu/aca2af2e2176cc453175f708b2481262).

## Reporting a bug or requesting a feature

Email [andrei.baluta@yahoo.com](mailto:andrei.baluta@yahoo.com) with:

- A short description of what happened (or what you'd like to see)
- iOS version (Settings → General → About → Software Version, must be iOS 18 or later)
- iPhone model (e.g. iPhone 15 Pro)
- Unpaged version (shown at the bottom of the Settings sheet)
- Screenshots or a screen recording if relevant

Thanks for using Unpaged.
