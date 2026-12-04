import { execFileSync } from 'node:child_process';
import { mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { expect, type Locator, type Screen } from 'e2e';
import { test, tapVisibleCenter } from './native-actions.js';
import { bundle, setSystemAppearance, terminate, udid } from '../support/simulator.js';
import { downloadedAudioIDs as ids, filesIn, onDisk, transactionPath } from '../support/downloaded-audio.js';

// Slice 13: Settings → Downloaded audio → Other files. `-e2e-downloaded-audio` (E2EDownloadedAudioFixtures)
// writes real files with real dates, so every guard (claims, recency, the iCloud gate, Restore) runs on
// what is on disk, not on a stub.
const base = [
  '-e2e-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO', '-e2e-downloaded-audio',
  // Follow the simulator's appearance, whatever an earlier test stored in Settings → Appearance.
  '-appAppearance', 'system',
];
const reset = [...base, '-e2e-reset-fixture'];
// Sync on, before CloudKit's first import: the fixture never reaches CloudKit, so this is how the gate shows.
const syncWaiting = [...reset, '-e2e-downloaded-audio-sync-waiting', '-e2e-icloud-account', '-iCloudSyncEnabled', 'YES'];
const syncImported = [...base, '-e2e-icloud-account', '-iCloudSyncEnabled', 'YES'];
const evidenceDirectory = '/tmp/unpaged-s13-e2e-evidence';

/** Keeps a simulator screenshot outside Git, next to the run's other evidence. */
function evidence(name: string): void {
  mkdirSync(evidenceDirectory, { recursive: true });
  execFileSync('xcrun', ['simctl', 'io', udid(), 'screenshot', join(evidenceDirectory, `${name}.png`)], { stdio: 'ignore' });
}

const pause = (ms: number): Promise<void> => new Promise((resolve) => setTimeout(resolve, ms));

/** Settings sheet → Downloaded audio, waiting for the first scan. */
async function openDownloadedAudio(screen: Screen): Promise<void> {
  await tapVisibleCenter(screen.getByTestId('settingsButton'));
  const row = screen.getByTestId('settings.storage');
  await screen.scrollUntilVisible(row);
  await tapVisibleCenter(row);
  await expect(screen.getByTestId('downloadedAudio.total')).not.toHaveValue('Counting', { timeout: 30_000 });
}

async function openOtherFiles(screen: Screen): Promise<void> {
  const other = screen.getByTestId('downloadedAudio.other');
  await screen.scrollUntilVisible(other);
  await tapVisibleCenter(other);
  await expect(screen.getByTestId('otherFiles.header')).toBeVisible();
}

const otherRow = (screen: Screen, name: string): Locator => screen.getByTestId(`otherFiles.row.${name}`).first();

/** A row below the fold is found by scrolling; the list is a plain scroll view. */
async function reveal(screen: Screen, target: Locator): Promise<Locator> {
  if (await target.isVisible()) return target;
  try {
    await screen.scrollUntilVisible(target);
  } catch {
    await screen.scrollUntilVisible(target, { direction: 'up' });
  }
  return target;
}

/** Swipes a row left, far enough to reveal its red button but short of a full swipe. */
async function swipeRowOpen(screen: Screen, row: Locator): Promise<void> {
  await expect(row).toBeVisible();
  const box = await row.boundingBox();
  if (!box) throw new Error('Row has no bounds');
  const y = box.y + box.height / 2;
  await screen.swipe({ from: { x: box.x + box.width * 0.85, y }, to: { x: box.x + box.width * 0.55, y } });
}

/** The folder's bytes show under one of the two records (the active, lower-id one). */
async function visibleTwin(screen: Screen): Promise<'E2E Twin One' | 'E2E Twin Two'> {
  for (const title of ['E2E Twin One', 'E2E Twin Two'] as const) {
    const row = screen.getByTestId(`downloadedAudio.row.${title}`);
    try {
      await screen.scrollUntilVisible(row);
      return title;
    } catch {
      await screen.scrollUntilVisible(screen.getByTestId('downloadedAudio.total'), { direction: 'up' });
    }
  }
  throw new Error('Neither twin record is listed');
}

test.afterEach(() => {
  setSystemAppearance('light');
  terminate(bundle);
});

test('Downloaded audio lists each source, and Other files names every entry in light and dark', {
  timeout: 300_000,
}, async ({ device, screen }) => {
  setSystemAppearance('light');
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openDownloadedAudio(screen);

  for (const title of ['E2E The Listening Book', 'E2E LibriVox Book', 'E2E Audiobookshelf Book']) {
    await reveal(screen, screen.getByTestId(`downloadedAudio.row.${title}`));
    await expect(screen.getByTestId(`downloadedAudio.row.${title}`)).toHaveValue(/^[\d.,]+\s*(KB|MB)$/);
  }
  // Its folder is empty (the files sit in a backup), so the book has no bytes to list.
  await expect(screen.getByTestId('downloadedAudio.row.E2E Restore Book')).toHaveCount(0);
  await expect(screen.getByText('Swipe left on a book to remove it from this iPhone.').first()).toBeVisible();
  await pause(1_000);
  evidence('downloaded-audio-light');

  await openOtherFiles(screen);
  await expect(screen.getByText(/isn't part of any book in your library/).first()).toBeVisible();
  const named = ['Leftover Saga', 'Orphan Backup Chapter', 'Unfinished library change', 'Restore Part One',
    'Fresh Backup Chapter', 'Claimed Saga', 'Free book download in progress'];
  for (const name of named) await reveal(screen, otherRow(screen, name));
  // Audiobookshelf names its files by position ("0.mp3"), so the row's name is that file's and the
  // kind leads its detail line. Found by the kind, which either way is in the row's label.
  await reveal(screen, screen.getByText(/^Unfinished Audiobookshelf download · 2 files/).first());

  // What each may do. A deletable row carries no status; the others say why not.
  await expect(otherRow(screen, 'Restore Part One')).toHaveValue(/Belongs to E2E Restore Book/);
  await expect(otherRow(screen, 'Fresh Backup Chapter')).toHaveValue(/In use/);
  await expect(otherRow(screen, 'Claimed Saga')).toHaveValue(/In use/);
  await expect(otherRow(screen, 'Free book download in progress')).toHaveValue(/In use/);
  for (const name of ['Leftover Saga', 'Orphan Backup Chapter', 'Unfinished library change']) {
    await expect(otherRow(screen, name)).not.toHaveValue(/In use|Belongs to|Waiting for iCloud/);
  }
  await screen.scrollUntilVisible(screen.getByTestId('otherFiles.header'), { direction: 'up' });
  await pause(1_000);
  evidence('other-files-light');

  setSystemAppearance('dark');
  await pause(2_000);
  evidence('other-files-dark');
  await tapVisibleCenter(screen.getByTestId('settings.back'));
  await expect(screen.getByTestId('downloadedAudio.total')).toBeVisible();
  await screen.scrollUntilVisible(screen.getByTestId('downloadedAudio.row.E2E The Listening Book'), { direction: 'up' });
  await pause(1_000);
  evidence('downloaded-audio-dark');
});

test('A backup that belongs to a book offers Restore, not Delete, and Restore brings the book back', {
  timeout: 300_000,
}, async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openDownloadedAudio(screen);
  await openOtherFiles(screen);

  const row = await reveal(screen, otherRow(screen, 'Restore Part One'));
  await expect(row).toHaveValue(/Belongs to E2E Restore Book/);
  await expect(screen.getByTestId('otherFiles.delete.Restore Part One')).toHaveCount(0);
  expect(filesIn('Audiobooks', 'E2E-Restore-Book')).toEqual([]);

  await tapVisibleCenter(screen.getByTestId('otherFiles.restore.Restore Part One'));
  await tapVisibleCenter(screen.getByTestId('otherFiles.confirmRestore'));
  await expect(otherRow(screen, 'Restore Part One')).toBeHidden({ timeout: 30_000 });

  // The files are back where the book looks for them, and the transaction left nothing behind.
  expect(filesIn('Audiobooks', 'E2E-Restore-Book').sort()).toEqual(['001-Restore_Part_One.wav', '002-Restore_Part_Two.wav']);
  expect(onDisk(...transactionPath(ids.restoreBackup))).toBe(false);

  await tapVisibleCenter(screen.getByTestId('settings.back'));
  const restored = screen.getByTestId('downloadedAudio.row.E2E Restore Book');
  await reveal(screen, restored);
  await expect(restored).toHaveValue(/^[\d.,]+\s*(KB|MB)$/);
});

test('Delete All removes only what is deletable, and the total drops', {
  timeout: 300_000,
}, async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openDownloadedAudio(screen);
  await openOtherFiles(screen);
  const total = screen.getByTestId('otherFiles.total');
  const before = await total.inputValue();

  const deleteAll = screen.getByTestId('otherFiles.deleteAll');
  await reveal(screen, deleteAll);
  await tapVisibleCenter(deleteAll);
  await tapVisibleCenter(screen.getByTestId('otherFiles.confirmDelete'));
  await expect(otherRow(screen, 'Leftover Saga')).toBeHidden({ timeout: 30_000 });

  // Gone: the leftover folder, both unmatched backups and the abandoned Audiobookshelf staging.
  expect(onDisk('Audiobooks', ids.leftover)).toBe(false);
  expect(onDisk(...transactionPath(ids.oldBackup))).toBe(false);
  expect(onDisk(...transactionPath(ids.labelledBackup))).toBe(false);
  expect(onDisk('ABSDownloads', ids.abandonedABS)).toBe(false);
  // Kept: the backup that belongs to a book, the one made seconds ago, the claimed destination, the
  // job's manifest and its staging, and every book's files.
  expect(onDisk(...transactionPath(ids.restoreBackup))).toBe(true);
  expect(onDisk(...transactionPath(ids.freshBackup))).toBe(true);
  expect(onDisk('Audiobooks', ids.claimedDestination)).toBe(true);
  expect(onDisk('DownloadJobs', 'Manifests', `${ids.finalizingAttempt}.json`)).toBe(true);
  for (const folder of ['E2E-DA-LibriVox', 'E2E-DA-ABS', 'E2E-Twin-Folder', 'E2E-Listening-Book']) {
    expect(filesIn('Audiobooks', folder).length).toBeGreaterThan(0);
  }

  for (const name of ['Restore Part One', 'Fresh Backup Chapter', 'Claimed Saga']) {
    await reveal(screen, otherRow(screen, name));
  }
  expect(await total.inputValue()).not.toBe(before);
  // Nothing deletable is left, so there is nothing for the button to do.
  await reveal(screen, screen.getByTestId('otherFiles.deleteAll'));
  await expect(screen.getByTestId('otherFiles.deleteAll')).toBeDisabled();
});

test('With sync on and no CloudKit import yet, Other files waits instead of deleting', {
  timeout: 300_000,
}, async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: syncWaiting });
  await openDownloadedAudio(screen);
  await openOtherFiles(screen);

  await expect(screen.getByText(/Waiting for iCloud/).first()).toBeVisible();
  await expect(otherRow(screen, 'Leftover Saga')).toHaveValue(/Waiting for iCloud/);
  await expect(screen.getByTestId('otherFiles.delete.Leftover Saga')).toHaveCount(0);
  const waitingDeleteAll = await reveal(screen, screen.getByTestId('otherFiles.deleteAll'));
  await expect(waitingDeleteAll).toBeDisabled();
  expect(onDisk('Audiobooks', ids.leftover)).toBe(true);

  // The same files with sync on and an import done are deletable: the gate is the only difference.
  terminate(bundle);
  await device.openApp(bundle, { relaunch: true, launchArguments: syncImported });
  await openDownloadedAudio(screen);
  await openOtherFiles(screen);
  await expect(otherRow(screen, 'Leftover Saga')).not.toHaveValue(/Waiting for iCloud/);
  const deleteAll = await reveal(screen, screen.getByTestId('otherFiles.deleteAll'));
  await expect(deleteAll).toBeEnabled();
});

test('Swiping a book row removes its audio after a confirmation', {
  timeout: 300_000,
}, async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openDownloadedAudio(screen);

  const row = await reveal(screen, screen.getByTestId('downloadedAudio.row.E2E LibriVox Book'));
  await swipeRowOpen(screen, row);
  await tapVisibleCenter(screen.getByTestId('downloadedAudio.delete.E2E LibriVox Book'));
  // Nothing is deleted until the dialog is confirmed.
  expect(filesIn('Audiobooks', 'E2E-DA-LibriVox').length).toBeGreaterThan(0);
  await tapVisibleCenter(screen.getByTestId('removal.confirm').last());

  await expect(screen.getByTestId('downloadedAudio.row.E2E LibriVox Book')).toBeHidden({ timeout: 30_000 });
  expect(onDisk('Audiobooks', 'E2E-DA-LibriVox')).toBe(false);
  // The other sources stay.
  await expect(screen.getByTestId('downloadedAudio.row.E2E Audiobookshelf Book')).toBeVisible();
  expect(filesIn('Audiobooks', 'E2E-DA-ABS').length).toBeGreaterThan(0);
});

test('Removing one of two records that share a folder keeps the other record\'s audio', {
  timeout: 300_000,
}, async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openDownloadedAudio(screen);

  const owner = await visibleTwin(screen);
  const other = owner === 'E2E Twin One' ? 'E2E Twin Two' : 'E2E Twin One';

  await swipeRowOpen(screen, screen.getByTestId(`downloadedAudio.row.${owner}`));
  await tapVisibleCenter(screen.getByTestId(`downloadedAudio.delete.${owner}`));
  await tapVisibleCenter(screen.getByTestId('removal.confirm').last());

  // Only the record went. The audio is the other record's, so it stays, and the page now lists it there.
  await expect(screen.getByTestId(`downloadedAudio.row.${other}`)).toBeVisible({ timeout: 30_000 });
  expect(filesIn('Audiobooks', 'E2E-Twin-Folder')).toEqual(['001-twin.wav']);
});
