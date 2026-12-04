import { expect, type Screen } from 'e2e';
import { test, tapVisibleCenter, longPressVisibleTop } from './native-actions.js';
import { startFakeLibriVox, type FakeLibriVox } from '../support/fake-librivox.js';
import { bundle, openURL } from '../support/simulator.js';

const base = ['-e2e-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO', '-shelvesSource', 'librivox'];
// The fixture never runs the 20k catalog sync. These argument-domain defaults declare the
// seeded rows a complete local catalog, which is what unlocks local search and the filters.
const catalogReady = ['-librivox.lastCatalogSyncDate', String(Math.floor(Date.now() / 1000)), '-librivox.genresBackfillDone', 'YES'];

/** Mirrors BrowseLibriVoxViewModel.curatedClassicIDs and its `dayOfYear % count` choice. */
const curatedTitles = [
  'Adventures of Sherlock Holmes', 'Pride and Prejudice', 'Jane Eyre', 'Frankenstein, or The Modern Prometheus',
  'Dracula', 'Treasure Island', 'War of the Worlds', 'Tale of Two Cities',
];
function todaysPickTitle(now = new Date()): string {
  // Count calendar days in UTC. Local midnights differ by an hour across a daylight saving change,
  // which made the count one short between midnight and 1 a.m. from spring to autumn.
  const today = Date.UTC(now.getFullYear(), now.getMonth(), now.getDate());
  const dayOfYear = (today - Date.UTC(now.getFullYear(), 0, 1)) / 86_400_000 + 1;
  return curatedTitles[dayOfYear % curatedTitles.length];
}

test('daily pick, collections and Other Recordings browse from the offline cache', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...base, '-e2e-reset-fixture'] });
  await screen.getByTestId('shelvesTab').tap();
  const pick = todaysPickTitle();
  // The hero card is one accessible button: "TODAY'S PICK · 6H 20M, <title>, by <author>, <blurb>".
  await expect(screen.getByRole('button', new RegExp(`^TODAY'S PICK · [^,]+, ${pick}, by `)).first()).toBeVisible();

  // Collections are a horizontal rail; swipe along the rail itself until the card shows.
  const rail = await screen.getByRole('button', /^Ancient Wisdom, \d+ books$/).boundingBox();
  if (!rail) throw new Error('Collections rail has no bounds');
  const loveAndSociety = screen.getByRole('button', /^Love & Society, \d+ books$/);
  for (let attempt = 0; attempt < 6 && !(await loveAndSociety.isVisible()); attempt++) {
    const y = rail.y + rail.height / 2;
    await screen.swipe({ from: { x: 360, y }, to: { x: 60, y } });
  }
  await tapVisibleCenter(loveAndSociety);
  for (const title of ['Pride and Prejudice', 'Jane Eyre', 'Persuasion', 'Sense and Sensibility', 'Emma', 'Wuthering Heights']) {
    await screen.scrollUntilVisible(screen.getByText(title, { exact: true }).first());
  }
  await screen.scrollUntilVisible(screen.getByText('Pride and Prejudice', { exact: true }).first());
  await tapVisibleCenter(screen.getByText('Pride and Prejudice', { exact: true }).first());
  await screen.scrollUntilVisible(screen.getByText('Other Recordings').first());
  await screen.scrollUntilVisible(screen.getByText('Version 2').first());
  await tapVisibleCenter(screen.getByText('Version 2').first());
  await expect(screen.getByText('Pride and Prejudice (version 2)').first()).toBeVisible();
  // The alternate's own section points back at the original recording.
  await screen.scrollUntilVisible(screen.getByText('Original').first());
});

test('language, genre and length filters narrow the local catalog', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...base, ...catalogReady, '-e2e-reset-fixture'] });
  await screen.getByTestId('shelvesTab').tap();
  await expect(screen.getByText('Filters available when offline search is ready.')).toBeHidden();

  // Filter labels render small caps, so the accessible text is upper-case.
  await screen.getByText('LANGUAGE', { exact: true }).first().tap();
  await screen.getByRole('button', 'German').tap();
  await expect(screen.getByText('Die Verwandlung').first()).toBeVisible();
  await expect(screen.getByText('Jane Eyre', { exact: true }).first()).toBeHidden();
  await screen.getByText('GERMAN', { exact: true }).first().tap();
  await screen.getByRole('button', 'All Languages').tap();

  await screen.getByText('GENRE', { exact: true }).first().tap();
  await screen.getByRole('button', 'Detective Fiction').tap();
  await expect(screen.getByText('Adventures of Sherlock Holmes').first()).toBeVisible();
  await expect(screen.getByText('Persuasion', { exact: true })).toBeHidden();
  await screen.getByText('DETECTIVE FICTION', { exact: true }).first().tap();
  await screen.getByRole('button', 'All Genres').tap();

  await screen.getByText('LENGTH', { exact: true }).first().tap();
  await screen.getByRole('button', '1–3 hrs').tap();
  await expect(screen.getByText('Die Verwandlung').first()).toBeVisible();
  await expect(screen.getByText('Dracula', { exact: true })).toBeHidden();
});

test('a failed download retries, completes, and plays from disk with the server gone', {
  timeout: 300_000,
}, async ({ device, screen }) => {
  let feed: FakeLibriVox | undefined = await startFakeLibriVox();
  try {
    const online = [...base, '-e2e-online', '-e2e-librivox-feed', feed.feedURL];
    // The first chapter request fails with an HTML 500, like an archive.org hiccup.
    feed.failAudio('449', 1, 500);
    await device.openApp(bundle, { relaunch: true, launchArguments: [...online, '-e2e-reset-fixture'] });
    await openFromSearch(screen, 'Treasure Island');
    await screen.scrollUntilVisible(screen.getByRole('button', 'Download Free Book'));
    await tapVisibleCenter(screen.getByRole('button', 'Download Free Book'));

    await expect(screen.getByRole('button', 'Try Again').first()).toBeVisible({ timeout: 60_000 });
    expect(feed.audioRequests('449').length).toBeGreaterThanOrEqual(1);
    await tapVisibleCenter(screen.getByRole('button', 'Try Again').first());
    await expect(screen.getByText('Added to Your Library').first()).toBeVisible({ timeout: 90_000 });
    // One failed attempt plus both chapters on the retry.
    expect(feed.audioRequests('449').length).toBeGreaterThanOrEqual(3);

    await feed.close();
    feed = undefined;
    await device.openApp(bundle, { relaunch: true, launchArguments: base });
    await screen.getByTestId('libraryTab').tap();
    await tapVisibleCenter(screen.getByText('Treasure Island', { exact: true }).first());
    await screen.getByTestId('book.play').tap();
    await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback', { timeout: 30_000 });
    await expect(screen.getByText('Connecting to stream…')).toBeHidden();

    // A downloaded free book is removed with "Remove Download", which also unloads it.
    await screen.getByRole('button', 'Close player').tap();
    await screen.getByRole('button', 'Back').first().tap();
    const card = screen.getByRole('button', /Treasure Island, Robert Louis Stevenson/).first();
    await longPressVisibleTop(card);
    await screen.getByRole('button', 'Remove Download').tap();
    await expect(screen.getByText('Remove Download?').first()).toBeVisible();
    await screen.getByRole('button', 'Remove Download').last().tap();
    await expect(screen.getByText('Treasure Island', { exact: true }).first()).toBeHidden();
    await expect(screen.getByTestId('miniPlayer.title')).toBeHidden();
    await device.openApp(bundle, { relaunch: true, launchArguments: base });
    await screen.getByTestId('libraryTab').tap();
    await expect(screen.getByText('Treasure Island', { exact: true }).first()).toBeHidden();
  } finally {
    await feed?.close();
  }
});

async function openFromSearch(screen: Screen, title: string) {
  await screen.getByTestId('shelvesTab').tap();
  await screen.getByRole('textbox').fill(title);
  await screen.getByRole('textbox').press('Enter');
  // A result row reads "01, <title>, <author>, <length> · <size>".
  const row = screen.getByRole('button', new RegExp(`^\\d+, ${title}, `)).first();
  await expect(row).toBeVisible({ timeout: 30_000 });
  await tapVisibleCenter(row);
}

test('a book added to the library streams from the feed and "Remove from Library" takes it out', {
  timeout: 300_000,
}, async ({ device, screen }) => {
  const feed = await startFakeLibriVox();
  try {
    const online = [...base, '-e2e-online', '-e2e-librivox-feed', feed.feedURL];
    await device.openApp(bundle, { relaunch: true, launchArguments: [...online, '-e2e-reset-fixture'] });
    await openFromSearch(screen, 'Jane Eyre');
    await screen.scrollUntilVisible(screen.getByRole('button', 'Add to Library'));
    await tapVisibleCenter(screen.getByRole('button', 'Add to Library'));
    await expect(screen.getByText('Added to Your Library').first()).toBeVisible({ timeout: 30_000 });
    // Adding writes no audio: nothing is fetched until the book plays.
    expect(feed.audioRequests('133')).toHaveLength(0);

    await tapVisibleCenter(screen.getByRole('button', 'View in Library'));
    await screen.getByTestId('book.play').tap();
    await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback', { timeout: 30_000 });
    expect(feed.audioRequests('133').length).toBeGreaterThan(0);
    await screen.getByRole('button', 'Close player').tap();
    // Back buttons carry the previous screen's title, so find them by identifier.
    await screen.getByTestId('BackButton').first().tap();
    await screen.getByTestId('BackButton').first().tap();

    await tapVisibleCenter(screen.getByTestId('libraryTab'));
    await longPressVisibleTop(screen.getByRole('button', /Jane Eyre, Charlotte Brontë, .*Stream$/).first());
    await screen.getByRole('button', 'Remove from Library').tap();
    await expect(screen.getByText('Remove from Library?').first()).toBeVisible();
    await screen.getByRole('button', 'Remove from Library').last().tap();
    await expect(screen.getByText('Jane Eyre', { exact: true }).first()).toBeHidden();
    await expect(screen.getByTestId('miniPlayer.title')).toBeHidden();
    await device.openApp(bundle, { relaunch: true, launchArguments: online });
    await screen.getByTestId('libraryTab').tap();
    await expect(screen.getByText('Jane Eyre', { exact: true }).first()).toBeHidden();
  } finally {
    await feed.close();
  }
});

test('the sample plays from 30 seconds in, stops on tap, and stops by itself after 20 seconds', {
  timeout: 300_000,
}, async ({ device, screen }) => {
  // The sample starts 30 seconds into chapter 1 and lasts 20, so chapters must outlast 50 seconds.
  const feed = await startFakeLibriVox({ trackSeconds: 60 });
  try {
    await device.openApp(bundle, { relaunch: true, launchArguments: [...base, '-e2e-online', '-e2e-librivox-feed', feed.feedURL, '-e2e-reset-fixture'] });
    await openFromSearch(screen, 'Dracula');
    const play = screen.getByRole('button', 'Play 20s Sample');
    const stop = screen.getByRole('button', 'Stop Sample');
    await tapVisibleCenter(play);
    await expect(stop).toBeVisible({ timeout: 30_000 });
    expect(feed.requests.some((path) => path.startsWith('/api/feed/audiotracks') && path.includes('project_id=271'))).toBe(true);
    expect(feed.audioRequests('271').length).toBeGreaterThan(0);
    await tapVisibleCenter(stop);
    await expect(play).toBeVisible();

    await tapVisibleCenter(play);
    await expect(stop).toBeVisible({ timeout: 30_000 });
    await expect(play).toBeVisible({ timeout: 40_000 });
  } finally {
    await feed.close();
  }
});

test('the downloads link opens Library at the download, and cancelling it leaves nothing behind', {
  timeout: 300_000,
}, async ({ device, screen }) => {
  // Each chapter takes 30 seconds to start arriving, so the download stays in progress.
  const feed = await startFakeLibriVox({ audioDelayMs: 30_000 });
  try {
    const online = [...base, '-e2e-online', '-e2e-librivox-feed', feed.feedURL];
    await device.openApp(bundle, { relaunch: true, launchArguments: [...online, '-e2e-reset-fixture'] });
    await openFromSearch(screen, 'War of the Worlds');
    await screen.scrollUntilVisible(screen.getByRole('button', 'Download Free Book'));
    await tapVisibleCenter(screen.getByRole('button', 'Download Free Book'));
    await expect(screen.getByRole('button', 'Cancel').first()).toBeVisible({ timeout: 30_000 });

    openURL('unpaged://library/downloads');
    // iOS may ask before a link from outside opens the app.
    const open = screen.getByRole('button', 'Open');
    await expect.poll(() => open.isVisible(), { timeout: 3_000 }).toBe(true).catch(() => undefined);
    if (await open.isVisible()) await open.tap();
    // A fresh download has no book yet, so Library shows a placeholder card with its ring.
    const placeholder = screen.getByTestId('library.download.placeholder.436');
    await expect(placeholder).toBeVisible({ timeout: 15_000 });
    await expect(placeholder).toHaveAccessibleName(/^War of the Worlds, /);
    await tapVisibleCenter(screen.getByTestId('library.download.ring.436'));
    // The ring and the dialog's button share a name; the dialog's comes last.
    await tapVisibleCenter(screen.getByRole('button', 'Cancel Download').last());
    await expect(placeholder).toBeHidden({ timeout: 30_000 });
    await expect(screen.getByText('War of the Worlds', { exact: true })).toBeHidden();

    await device.openApp(bundle, { relaunch: true, launchArguments: online });
    await screen.getByTestId('libraryTab').tap();
    await expect(screen.getByText('War of the Worlds', { exact: true })).toBeHidden();
  } finally {
    await feed.close();
  }
});

test('a search with no match says so, and a feed outage says the search failed', async ({ device, screen }) => {
  const feed = await startFakeLibriVox();
  try {
    await device.openApp(bundle, { relaunch: true, launchArguments: [...base, '-e2e-online', '-e2e-librivox-feed', feed.feedURL, '-e2e-reset-fixture'] });
    await screen.getByTestId('shelvesTab').tap();
    await screen.getByRole('textbox').fill('Qwertyuiop Zebra');
    await screen.getByRole('textbox').press('Enter');
    await expect(screen.getByText('Nothing on this shelf.').first()).toBeVisible({ timeout: 30_000 });

    feed.failSearch(10);
    await screen.getByRole('textbox').fill('Zebra Qwertyuiop');
    await screen.getByRole('textbox').press('Enter');
    await expect(screen.getByText('Couldn’t search LibriVox.').first()).toBeVisible({ timeout: 30_000 });
  } finally {
    await feed.close();
  }
});

async function searchShelves(screen: Screen, text: string) {
  await screen.getByRole('textbox').fill(text);
  await screen.getByRole('textbox').press('Enter');
}

/** A numbered result row, "01, <title>, <author>, …". */
const chartRow = (screen: Screen, position: number, title: string) =>
  screen.getByRole('button', new RegExp(`^0${position}, ${title}, `)).first();

async function chooseGenre(screen: Screen, genre: string) {
  await screen.getByText('GENRE', { exact: true }).first().tap();
  await screen.getByRole('button', genre).tap();
}

async function expectOrder(screen: Screen, titles: string[]) {
  for (const [index, title] of titles.entries()) await expect(chartRow(screen, index + 1, title)).toBeVisible();
}

async function openFirstResult(screen: Screen, title: string) {
  const row = screen.getByRole('button', new RegExp(`^\\d+, ${title}, `)).first();
  await expect(row).toBeVisible({ timeout: 30_000 });
  await tapVisibleCenter(row);
}

test('result and collection rows show In Library, Downloaded and Finished', {
  timeout: 300_000,
}, async ({ device, screen, app }) => {
  const feed = await startFakeLibriVox();
  try {
    const online = [...base, '-e2e-online', '-e2e-librivox-feed', feed.feedURL];
    await device.openApp(bundle, { relaunch: true, launchArguments: [...online, '-e2e-reset-fixture'] });
    const status = screen.getByTestId('librivox.row.status');
    await screen.getByTestId('shelvesTab').tap();
    await searchShelves(screen, 'Jane Eyre');
    await expect(screen.getByRole('button', /^01, Jane Eyre, /).first()).toBeVisible({ timeout: 30_000 });
    await expect(status).toBeHidden();
    await openFirstResult(screen, 'Jane Eyre');
    await screen.scrollUntilVisible(screen.getByRole('button', 'Add to Library'));
    await tapVisibleCenter(screen.getByRole('button', 'Add to Library'));
    await expect(screen.getByText('Added to Your Library').first()).toBeVisible({ timeout: 30_000 });
    await screen.getByTestId('BackButton').first().tap();
    await expect(status).toHaveAccessibleName('In Library');
    await app.screenshot('librivox-status-in-library');

    await searchShelves(screen, 'Treasure Island');
    await openFirstResult(screen, 'Treasure Island');
    await screen.scrollUntilVisible(screen.getByRole('button', 'Download Free Book'));
    await tapVisibleCenter(screen.getByRole('button', 'Download Free Book'));
    await expect(screen.getByText('Added to Your Library').first()).toBeVisible({ timeout: 90_000 });
    await screen.getByTestId('BackButton').first().tap();
    await expect(status).toHaveAccessibleName('Downloaded');
    await app.screenshot('librivox-status-downloaded');

    // A book that was never added carries no badge.
    await searchShelves(screen, 'Dracula');
    await expect(screen.getByRole('button', /^01, Dracula, /).first()).toBeVisible({ timeout: 30_000 });
    await expect(status).toBeHidden();

    await tapVisibleCenter(screen.getByTestId('libraryTab'));
    await longPressVisibleTop(screen.getByRole('button', /Jane Eyre, Charlotte Brontë/).first());
    await screen.getByRole('button', 'Mark as Finished').tap();
    await device.openApp(bundle, { relaunch: true, launchArguments: online });
    await screen.getByTestId('shelvesTab').tap();
    await searchShelves(screen, 'Jane Eyre');
    await expect(status).toHaveAccessibleName('Finished', { timeout: 30_000 });
    await app.screenshot('librivox-status-finished');

    // Collection rows carry the same badge.
    await device.openApp(bundle, { relaunch: true, launchArguments: online });
    await screen.getByTestId('shelvesTab').tap();
    const rail = await screen.getByRole('button', /^Ancient Wisdom, \d+ books$/).boundingBox();
    if (!rail) throw new Error('Collections rail has no bounds');
    const collection = screen.getByRole('button', /^Love & Society, \d+ books$/);
    for (let attempt = 0; attempt < 6 && !(await collection.isVisible()); attempt++) {
      const y = rail.y + rail.height / 2;
      await screen.swipe({ from: { x: 360, y }, to: { x: 60, y } });
    }
    await tapVisibleCenter(collection);
    const finished = screen.getByRole('button', /Jane Eyre.*Finished/).first();
    await screen.scrollUntilVisible(finished);
    await expect(finished).toBeVisible();
    await app.screenshot('librivox-status-collection');
  } finally {
    await feed.close();
  }
});

test('the sort menu orders filtered results by length and remembers the choice', async ({ device, screen, app }) => {
  const offline = [...base, ...catalogReady];
  await device.openApp(bundle, { relaunch: true, launchArguments: [...offline, '-e2e-reset-fixture'] });
  await screen.getByTestId('shelvesTab').tap();
  await chooseGenre(screen, 'Romance');
  const sort = screen.getByTestId('librivox.sort');
  await expect(sort).toHaveAccessibleName('Sort results, Title');
  await expectOrder(screen, ['Emma', 'Jane Eyre', 'Persuasion', 'Sense and Sensibility', 'Wuthering Heights']);

  const shortest = ['Persuasion', 'Sense and Sensibility', 'Wuthering Heights', 'Emma', 'Jane Eyre'];
  await tapVisibleCenter(sort);
  // Relevance is offered only while there is a text query.
  await expect(screen.getByRole('button', 'Relevance')).toBeHidden();
  await screen.getByRole('button', 'Shortest').tap();
  await expect(sort).toHaveAccessibleName('Sort results, Shortest');
  await expectOrder(screen, shortest);
  await app.screenshot('librivox-sort-shortest');

  await device.openApp(bundle, { relaunch: true, launchArguments: offline });
  await screen.getByTestId('shelvesTab').tap();
  await chooseGenre(screen, 'Romance');
  await expect(sort).toHaveAccessibleName('Sort results, Shortest');
  await expectOrder(screen, shortest);
  await tapVisibleCenter(sort);
  await screen.getByRole('button', 'Longest').tap();
  await expectOrder(screen, [...shortest].reverse());

  // A new text query starts on Relevance.
  await searchShelves(screen, 'Jane');
  await expect(sort).toHaveAccessibleName('Sort results, Relevance');
  await app.screenshot('librivox-sort-relevance');
});

test('the Clear pill resets language, genre and length and keeps the search text', async ({ device, screen, app }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...base, ...catalogReady, '-e2e-reset-fixture'] });
  await screen.getByTestId('shelvesTab').tap();
  const clear = screen.getByTestId('librivox.filters.clear');
  await expect(screen.getByText('LANGUAGE', { exact: true }).first()).toBeVisible();
  await expect(clear).toBeHidden();
  await screen.getByText('LANGUAGE', { exact: true }).first().tap();
  await screen.getByRole('button', 'German').tap();
  await expect(clear).toBeVisible();
  await chooseGenre(screen, 'Short Stories');
  await screen.getByText('LENGTH', { exact: true }).first().tap();
  await screen.getByRole('button', '1–3 hrs').tap();
  await expect(chartRow(screen, 1, 'Die Verwandlung')).toBeVisible();
  await app.screenshot('librivox-clear-pill');

  await tapVisibleCenter(clear);
  await expect(clear).toBeHidden();
  for (const label of ['LANGUAGE', 'GENRE', 'LENGTH']) {
    await expect(screen.getByText(label, { exact: true }).first()).toBeVisible();
  }
  // With no filter and no text the shelf is back.
  await expect(screen.getByRole('button', /^TODAY'S PICK · /).first()).toBeVisible();

  await searchShelves(screen, 'Jane Eyre');
  await expect(chartRow(screen, 1, 'Jane Eyre')).toBeVisible();
  await screen.getByText('LANGUAGE', { exact: true }).first().tap();
  await screen.getByRole('button', 'German').tap();
  await expect(screen.getByRole('button', /^\d+, Jane Eyre, /)).toBeHidden();
  await tapVisibleCenter(clear);
  await expect(chartRow(screen, 1, 'Jane Eyre')).toBeVisible();
  await expect(screen.getByRole('textbox')).toHaveValue('Jane Eyre');
});

test('Saved for Later keeps saved books across relaunch, newest first, without adding them', async ({ device, screen, app }) => {
  const offline = [...base, ...catalogReady];
  const rail = screen.getByTestId('librivox.savedForLater');
  const cards = screen.getByTestId('librivox.savedForLater.card');
  const bookmark = screen.getByTestId('librivox.detail.wishlist');
  const relaunch = async (extra: string[] = []) => {
    await device.openApp(bundle, { relaunch: true, launchArguments: [...offline, ...extra] });
    await screen.getByTestId('shelvesTab').tap();
    await expect(screen.getByRole('button', /^TODAY'S PICK · /).first()).toBeVisible();
  };
  for (const [title, extra] of [['Persuasion', ['-e2e-reset-fixture']], ['Dracula', []]] as const) {
    await device.openApp(bundle, { relaunch: true, launchArguments: [...offline, ...extra] });
    await openFromSearch(screen, title);
    await expect(bookmark).toHaveAccessibleName('Save for Later');
    await tapVisibleCenter(bookmark);
    await expect(bookmark).toHaveAccessibleName('Remove from Saved for Later');
  }

  await relaunch();
  await expect(rail).toBeVisible();
  await expect(cards).toHaveCount(2);
  await expect(cards.first()).toHaveAccessibleName(/Dracula/);
  await expect(cards.last()).toHaveAccessibleName(/Persuasion/);
  await app.screenshot('librivox-saved-for-later');
  // Saving a discovery does not put it in the Library.
  await tapVisibleCenter(screen.getByTestId('libraryTab'));
  await expect(screen.getByText('E2E The Listening Book').first()).toBeVisible();
  await expect(screen.getByText('Persuasion', { exact: true })).toBeHidden();

  await relaunch();
  await tapVisibleCenter(cards.last());
  await expect(bookmark).toHaveAccessibleName('Remove from Saved for Later');
  await tapVisibleCenter(bookmark);
  await expect(bookmark).toHaveAccessibleName('Save for Later');
  await screen.getByTestId('BackButton').first().tap();
  await expect(cards).toHaveCount(1);

  await relaunch();
  await expect(cards).toHaveCount(1);
  await expect(cards.first()).toHaveAccessibleName(/Dracula/);
  await tapVisibleCenter(cards.first());
  await tapVisibleCenter(bookmark);
  await screen.getByTestId('BackButton').first().tap();
  await expect(rail).toBeHidden();
  await relaunch();
  await expect(rail).toBeHidden();
});

test('a saved id that cannot be resolved shows as Unavailable until it is removed', async ({ device, screen, app }) => {
  const offline = [...base, ...catalogReady];
  // The argument-domain default stands in for a saved id whose book is gone from the catalog.
  await device.openApp(bundle, { relaunch: true,
    launchArguments: [...offline, '-librivox.wishlistIDs', '("999999")', '-e2e-reset-fixture'] });
  await screen.getByTestId('shelvesTab').tap();
  await expect(screen.getByText('Unavailable', { exact: true }).first()).toBeVisible();
  await app.screenshot('librivox-saved-unavailable');
  await tapVisibleCenter(screen.getByRole('button', 'Remove unavailable saved book'));
  await expect(screen.getByTestId('librivox.savedForLater')).toBeHidden();
  await device.openApp(bundle, { relaunch: true, launchArguments: offline });
  await screen.getByTestId('shelvesTab').tap();
  await expect(screen.getByRole('button', /^TODAY'S PICK · /).first()).toBeVisible();
  await expect(screen.getByTestId('librivox.savedForLater')).toBeHidden();
});
