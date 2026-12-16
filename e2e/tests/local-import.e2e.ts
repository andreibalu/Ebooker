import { expect, type Screen } from 'e2e';
import { createAgentDeviceClient } from 'agent-device';
import { execFileSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, readdirSync, rmSync } from 'node:fs';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
import { NATIVE_WORKER_SESSION } from '../session.js';
import { test, tapVisibleCenter, dragUntilVisible, waitUntilStill } from './native-actions.js';
import { addMedia, appDataPath, bundle, terminate, udid } from '../support/simulator.js';

// Slice 08: folders and Open In reach the import sheet, the sheet edits the track list and the
// cover, and the copy runs off the main thread with progress and Cancel. The fixture hooks
// (`-e2e-import-folder`, `-e2e-open-in`) generate their own audio, so no file is copied in.
const fixture = ['-e2e-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO', '-shelvesSource', 'librivox'];
const reset = [...fixture, '-e2e-reset-fixture'];
const folderName = 'Harbour Disc Set';
const folderLaunch = [...reset, '-e2e-import-folder', folderName];
/** The folder fixture in natural order. Every subfolder track carries its folder because two titles match. */
const naturalOrder = ['Disc 1 · Chapter 1', 'Disc 1 · Chapter 2', 'Disc 1 · Chapter 10', 'Disc 2 · Chapter 1'];
const photo = fileURLToPath(new URL('../fixtures/cover.png', import.meta.url));
/** 65 s of silence tagged title "Chapter 1" and album_artist "Frank Herbert", with no album or artist. */
const genericTitleAudio = fileURLToPath(new URL('../fixtures/generic-title.m4a', import.meta.url));
const evidenceDirectory = '/tmp/unpaged-s08-e2e';

type Locator = ReturnType<Screen['getByTestId']>;

/** Keeps a simulator screenshot outside Git, next to the run's other evidence. */
function evidence(name: string): void {
  mkdirSync(evidenceDirectory, { recursive: true });
  execFileSync('xcrun', ['simctl', 'io', udid(), 'screenshot', join(evidenceDirectory, `${name}.png`)], { stdio: 'ignore' });
}

async function openImportSheet(screen: Screen): Promise<void> {
  await tapVisibleCenter(screen.getByTestId('importButton'));
  await expect(screen.getByText('Import Audiobook').first()).toBeVisible({ timeout: 30_000 });
  // The sheet is still rising when its title appears, and a swipe sent then misses it.
  await waitUntilStill(screen.getByTestId('importSheetCancel'));
}

/** A form row (`Files`, `Total length`) reads as one node named "label, value". */
async function expectDetail(screen: Screen, label: 'Files' | 'Total length', value: string): Promise<void> {
  await expect(screen.getByLabel(`${label}, ${value}`).first()).toBeVisible();
}

/** The titles among `titles` that are on screen, top to bottom. */
async function visibleOrder(screen: Screen, titles: string[]): Promise<string[]> {
  const found: { title: string; y: number }[] = [];
  for (const title of titles) {
    const locator = screen.getByText(title, { exact: true }).first();
    if (!(await locator.isVisible())) continue;
    const box = await locator.boundingBox();
    if (box) found.push({ title, y: box.y });
  }
  return found.sort((a, b) => a.y - b.y).map((entry) => entry.title);
}

/** Drags the sheet's form up until its track rows fill the screen (the tracks sit below the fold). */
async function scrollToTracks(screen: Screen): Promise<void> {
  await dragUntilVisible(screen, screen.getByText('Imported Files').first(), 6, 200);
  await screen.swipe({ from: { x: 8, y: 640 }, to: { x: 8, y: 300 } });
}

async function pan(from: { x: number; y: number }, to: { x: number; y: number }): Promise<void> {
  await createAgentDeviceClient({ session: NATIVE_WORKER_SESSION })
    .interactions.pan({ x: from.x, y: from.y, dx: to.x - from.x, dy: to.y - from.y, durationMs: 900 });
}

/** Removes row `index` in edit mode: its red minus, then the Delete button that slides in. */
async function deleteTrack(screen: Screen, index: number, rowsBefore: number): Promise<void> {
  const row = await screen.getByTestId(`importTrackRow-${index}`).first().boundingBox();
  if (!row) throw new Error(`No row ${index}`);
  const minus = screen.getByTestId('minus.circle.fill');
  let target: Locator | undefined;
  for (let candidate = 0; candidate < rowsBefore; candidate += 1) {
    const box = await minus.nth(candidate).boundingBox();
    if (box && Math.abs(box.y + box.height / 2 - (row.y + row.height / 2)) < 30) { target = minus.nth(candidate); break; }
  }
  if (!target) throw new Error(`No remove control beside row ${index}`);
  await tapVisibleCenter(target);
  await tapVisibleCenter(screen.getByRole('button', 'Delete').last());
  await expect(screen.getByTestId(`importTrackRow-${rowsBefore - 1}`)).toBeHidden();
}

test('a picked folder lists nested tracks in natural order, counts skipped files, and takes the folder name as title', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: folderLaunch });
  await openImportSheet(screen);
  await expect(screen.getByPlaceholder('Title')).toHaveValue(folderName);
  await expectDetail(screen, 'Files', '4');
  await expectDetail(screen, 'Total length', '12m');
  await scrollToTracks(screen);
  evidence('01-folder-sheet');
  // Chapter 2 precedes Chapter 10 and Disc 1 precedes Disc 2, with the disc prefixing every track.
  expect(await visibleOrder(screen, naturalOrder)).toEqual(naturalOrder);
  await expect(screen.getByText('Chapter 10.wav').first()).toBeVisible();
  // Hidden files, __MACOSX and notes.txt never become tracks; the unreadable broken.mp3 is the one skip.
  await expect(screen.getByTestId('importSkippedFiles')).toHaveText("1 file skipped because Unpaged couldn't read it.");
  for (const junk of ['notes', '.DS_Store', '._x', 'broken']) {
    await expect(screen.getByText(junk, { exact: false })).toBeHidden();
  }
});

test('tracks reorder and delete with the count and length following, Save needs a track, and the saved book keeps the edited order', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: folderLaunch });
  await openImportSheet(screen);
  await scrollToTracks(screen);
  await tapVisibleCenter(screen.getByTestId('importTracksEdit'));
  await expect(screen.getByTestId('importTracksEdit')).toHaveAccessibleName('Done');

  await deleteTrack(screen, 1, 4);
  // Disc 2 · Chapter 1 moves above everything: the handle drags it past the two rows over it.
  const handle = await screen.getByLabel('Reorder Disc 2 · Chapter 1').first().boundingBox();
  const top = await screen.getByText('Disc 1 · Chapter 1', { exact: true }).first().boundingBox();
  if (!handle || !top) throw new Error('Edit mode shows no reorder handle');
  await pan({ x: handle.x + handle.width / 2, y: handle.y + handle.height / 2 }, { x: handle.x + handle.width / 2, y: top.y - 10 });
  await expect.poll(async () => (await visibleOrder(screen, naturalOrder))[0]).toBe('Disc 2 · Chapter 1');
  evidence('02-edited-tracks');
  await tapVisibleCenter(screen.getByTestId('importTracksEdit'));
  await expect(screen.getByTestId('importTracksEdit')).toHaveAccessibleName('Edit');
  expect(await visibleOrder(screen, naturalOrder)).toEqual(['Disc 2 · Chapter 1', 'Disc 1 · Chapter 1', 'Disc 1 · Chapter 10']);
  // Drag down only while the row is off screen: a drag on a form already at its top dismisses the sheet.
  await dragUntilVisible(screen, screen.getByLabel(/^Files, \d+$/).first(), 6, -300);
  await expectDetail(screen, 'Files', '3');
  await expectDetail(screen, 'Total length', '10m');

  await tapVisibleCenter(screen.getByTestId('importSheetSave'));
  await expect(screen.getByText('Import Audiobook').first()).toBeHidden({ timeout: 60_000 });
  await screen.getByTestId('libraryTab').tap();
  await tapVisibleCenter(screen.getByText(folderName).first());
  await screen.getByText('3 tracks').first().tap();
  await dragUntilVisible(screen, screen.getByText('Disc 1 · Chapter 10', { exact: true }).first(), 12, 200);
  expect(await visibleOrder(screen, naturalOrder)).toEqual(['Disc 2 · Chapter 1', 'Disc 1 · Chapter 1', 'Disc 1 · Chapter 10']);
  evidence('03-saved-track-list');
});

test('removing every track disables Save and zeroes the count, and Cancel adds no book', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: folderLaunch });
  await openImportSheet(screen);
  await scrollToTracks(screen);
  await tapVisibleCenter(screen.getByTestId('importTracksEdit'));
  for (let remaining = naturalOrder.length; remaining > 0; remaining -= 1) await deleteTrack(screen, 0, remaining);
  await expect(screen.getByTestId('importSheetSave')).toBeDisabled();
  await tapVisibleCenter(screen.getByTestId('importTracksEdit'));
  await expect(screen.getByTestId('importTracksEdit')).toBeDisabled();
  evidence('04-no-tracks');
  await expectDetail(screen, 'Files', '0');
  await expectDetail(screen, 'Total length', '0m');
  await tapVisibleCenter(screen.getByTestId('importSheetCancel'));
  await expect(screen.getByText('Import Audiobook').first()).toBeHidden();
  await screen.getByTestId('libraryTab').tap();
  await expect(screen.getByText(folderName)).toBeHidden();
  await expect(screen.getByTestId('importButton')).toBeEnabled();
});

test('removing the only file of a plain import asks for at least one file', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...reset, '-e2e-import'] });
  await openImportSheet(screen);
  await screen.swipe({ from: { x: 8, y: 640 }, to: { x: 8, y: 300 } });
  await tapVisibleCenter(screen.getByTestId('importTracksEdit'));
  await deleteTrack(screen, 0, 1);
  await expect(screen.getByText('Add at least one file to import.').first()).toBeVisible();
  await expect(screen.getByTestId('importSheetSave')).toBeDisabled();
});

test('the cover is reachable, a picked photo replaces the generated cover, and Use Original Cover brings it back', async ({ device, screen }) => {
  addMedia(photo);
  await device.openApp(bundle, { relaunch: true, launchArguments: folderLaunch });
  await openImportSheet(screen);
  await expect(screen.getByTestId('importCoverButton')).toBeVisible();
  await expect(screen.getByTestId('importUseOriginalCover')).toBeHidden();
  await tapVisibleCenter(screen.getByTestId('importCoverButton'));
  // The system picker lives in another process; its first grid cell is the newest photo.
  await delay(2_000);
  const firstPhoto = screen.getByTestId('PXGGridLayout-Info').first();
  await expect(firstPhoto).toBeVisible({ timeout: 20_000 });
  await delay(500);
  await tapVisibleCenter(firstPhoto);
  await expect(screen.getByText('Pinch to zoom  ·  Drag to reposition').first()).toBeVisible({ timeout: 15_000 });
  await tapVisibleCenter(screen.getByRole('button', 'Use Photo'));
  await expect(screen.getByRole('button', 'Use Photo')).toBeHidden();
  await expect(screen.getByTestId('importUseOriginalCover')).toBeVisible();
  evidence('05-picked-cover');
  await tapVisibleCenter(screen.getByTestId('importUseOriginalCover'));
  await expect(screen.getByTestId('importUseOriginalCover')).toBeHidden();
  await expect(screen.getByText(`Cover for ${folderName}`).first()).toBeVisible();
});

test('a long copy shows progress and the book lands', { timeout: 600_000 }, async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...folderLaunch, '-e2e-import-folder-megabytes', '1500'] });
  const before = bookFolders();
  await openImportSheet(screen);
  await tapVisibleCenter(screen.getByTestId('importSheetSave'));
  await expect(screen.getByTestId('importProgress')).toBeVisible({ timeout: 20_000 });
  evidence('06-copy-progress');
  await expect(screen.getByText('Import Audiobook').first()).toBeHidden({ timeout: 300_000 });
  await screen.getByTestId('libraryTab').tap();
  await expect(screen.getByText(folderName).first()).toBeVisible();
  purgeNewBookFolders(before);
});

test('Cancel while copying stops the copy and leaves no book or files behind', { timeout: 600_000 }, async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...folderLaunch, '-e2e-import-folder-megabytes', '4000'] });
  const before = bookFolders();
  // Other suites' fixtures (downloaded-audio's backups) can leave their own transaction folders.
  const transactionsBefore = transactionFolders();
  await openImportSheet(screen);
  // The copy runs at disk speed (about 1.7 GB a second here) and each driver tap takes a few
  // seconds, so three sparse 4 GB parts (a WAV header counts to 4 GiB) keep it running when Cancel lands. Plain taps, no waits.
  await screen.getByTestId('importSheetSave').tap();
  await screen.getByTestId('importSheetCancel').tap();
  await expect(screen.getByText('Import Audiobook').first()).toBeHidden({ timeout: 30_000 });
  await screen.getByTestId('libraryTab').tap();
  await expect(screen.getByText(folderName)).toBeHidden();
  await expect(screen.getByTestId('importButton')).toBeEnabled();
  await expect.poll(() => bookFolders(), { timeout: 15_000 }).toEqual(before);
  await expect.poll(() => transactionFolders(), { timeout: 15_000 }).toEqual(transactionsBefore);
  purgeNewBookFolders(before);
});

test('Cancel from the preparing banner leaves no book and re-enables the import button', async ({ device, screen }) => {
  // Preparing 500 files takes several seconds and each driver action a few, so the steps before Cancel
  // are single plain calls. A slower simulator that finishes preparing first fails at the banner.
  await device.openApp(bundle, { relaunch: true, launchArguments: [...folderLaunch, '-e2e-import-folder-files', '500'] });
  await screen.getByTestId('importButton').tap();
  await expect(screen.getByTestId('importButton')).toBeDisabled();
  await screen.getByTestId('importPreparingCancel').tap();
  await expect(screen.getByTestId('importPreparingBanner')).toBeHidden({ timeout: 15_000 });
  await expect(screen.getByTestId('importButton')).toBeEnabled();
  // Give a cancelled prepare that was not really stopped time to raise the sheet anyway.
  await delay(6_000);
  await expect(screen.getByText('Import Audiobook').first()).toBeHidden();
  await expect(screen.getByText(folderName)).toBeHidden();
});

test('Open In on a cold launch lands on the Library with one sheet holding both files', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...reset, '-e2e-open-in', 'Open In One.wav,Open In Two.wav'] });
  await expect(screen.getByText('Import Audiobook').first()).toBeVisible({ timeout: 30_000 });
  await expectDetail(screen, 'Files', '2');
  await scrollToTracks(screen);
  await expect(screen.getByText('Open In One.wav').first()).toBeVisible();
  await expect(screen.getByText('Open In Two.wav').first()).toBeVisible();
  evidence('08-open-in-sheet');
  await tapVisibleCenter(screen.getByTestId('importSheetCancel'));
  await expect(screen.getByText('Import Audiobook').first()).toBeHidden();
  // The selected tab carries the chevron; the fixture's home tab is Favorites, so this is a real move.
  await expect(screen.getByTestId('libraryTab').getByTestId('chevron.down')).toBeVisible();
  // The files were opened in place, so cancelling never touches them.
  expect(existsSync(join(appDataPath(), 'Library', 'Application Support', 'E2EFixtures', 'Open In One.wav'))).toBe(true);
});

test('an Open In that arrives while the sheet is up is refused inside the sheet and leaves the import alone', async ({ device, screen }) => {
  // The second file is delivered 6 s after launch, while the first file's sheet is open. The refusal must show
  // inside the sheet: the root alert can't present under it and would pop up stale after the sheet closes.
  await device.openApp(bundle, {
    relaunch: true,
    launchArguments: [...reset, '-e2e-open-in', 'Open In First.wav', '-e2e-open-in-late', 'Open In Late.wav', '-e2e-open-in-late-after', '6'],
  });
  await expect(screen.getByText('Import Audiobook').first()).toBeVisible({ timeout: 30_000 });
  await expect(screen.getByText('Finish the current import first.').first()).toBeVisible({ timeout: 45_000 });
  evidence('09-open-in-refused-in-sheet');
  await tapVisibleCenter(screen.getByRole('button', 'OK'));
  await expect(screen.getByText('Finish the current import first.')).toBeHidden();
  // The first import is untouched: still one file, and the late file never replaced it.
  await expectDetail(screen, 'Files', '1');
  await tapVisibleCenter(screen.getByTestId('importSheetCancel'));
  await expect(screen.getByText('Import Audiobook').first()).toBeHidden();
  // Nothing stale shows up after the sheet closes.
  await delay(2_000);
  await expect(screen.getByText('Finish the current import first.')).toBeHidden();
  await expect(screen.getByTestId('importButton')).toBeEnabled();
});

test('swiping the import sheet down cancels the import and re-enables the import button', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: folderLaunch });
  await openImportSheet(screen);
  await screen.swipe({ from: { x: 200, y: 120 }, to: { x: 200, y: 820 } });
  await expect(screen.getByText('Import Audiobook').first()).toBeHidden({ timeout: 15_000 });
  await expect(screen.getByTestId('importButton')).toBeEnabled();
  await screen.getByTestId('libraryTab').tap();
  await expect(screen.getByText(folderName)).toBeHidden();
});

test('the single-file import button still imports one file into one book', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...reset, '-e2e-import'] });
  await openImportSheet(screen);
  await expect(screen.getByPlaceholder('Title')).toHaveValue('E2E Import');
  await expectDetail(screen, 'Files', '1');
  await expect(screen.getByTestId('importSkippedFiles')).toBeHidden();
  await tapVisibleCenter(screen.getByTestId('importSheetSave'));
  await expect(screen.getByText('Import Audiobook').first()).toBeHidden({ timeout: 60_000 });
  await screen.getByTestId('libraryTab').tap();
  await expect(screen.getByText('E2E Import').first()).toBeVisible();
});

test('one file with a generic title tag takes its filename and album artist, and a long name keeps the duration on one line', async ({ device, screen }) => {
  const bookName = '6. Chapterhouse Dune, Book 6 [17] (Unabridged)';
  const fileName = `${bookName}.m4a`;
  // A reset launch empties the fixture folder, so wait for launch to finish before copying the file.
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await expect(screen.getByTestId('importButton')).toBeVisible();
  copyFileSync(genericTitleAudio, join(appDataPath(), 'Library', 'Application Support', 'E2EFixtures', fileName));
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-import', '-e2e-import-file', fileName] });
  await openImportSheet(screen);
  await expect(screen.getByPlaceholder('Title')).toHaveValue(bookName);
  await expect(screen.getByPlaceholder('Author')).toHaveValue('Frank Herbert');
  await scrollToTracks(screen);
  evidence('10-generic-title-sheet');
  // The track takes the filename stem too, so "Chapter 1" is nowhere on the sheet.
  await expect(screen.getByText(bookName, { exact: true }).first()).toBeVisible();
  await expect(screen.getByText('Chapter 1', { exact: true })).toBeHidden();
  // A squeezed duration wraps into a tall, narrow column.
  const duration = await screen.getByText('01:05', { exact: true }).first().boundingBox();
  if (!duration) throw new Error('No duration on the track row');
  expect(duration.width).toBeGreaterThan(duration.height);
});

/** The imported books' folders (UUID names) in the app's Audiobooks directory. */
function bookFolders(): string[] {
  const root = join(appDataPath(), 'Library', 'Application Support', 'Audiobooks');
  if (!existsSync(root)) return [];
  return readdirSync(root).filter((name) => /^[0-9A-F]{8}-[0-9A-F-]{27}$/i.test(name)).sort();
}

/** Deletes the multi-gigabyte book a test imported, so the dedicated simulator's disk doesn't fill. */
function purgeNewBookFolders(before: string[]): void {
  terminate(bundle);
  const root = join(appDataPath(), 'Library', 'Application Support', 'Audiobooks');
  for (const name of bookFolders()) {
    if (!before.includes(name)) rmSync(join(root, name), { recursive: true, force: true });
  }
}

/** Transaction folders still on disk (committed ones wait for their cleanup, so none is expected at rest). */
function transactionFolders(): string[] {
  const root = join(appDataPath(), 'Library', 'Application Support', 'Audiobooks', '.transactions');
  return existsSync(root) ? readdirSync(root).sort() : [];
}
