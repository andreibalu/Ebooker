import { mkdirSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { expect, type Locator, type Screen } from 'e2e';
import { test, tapVisibleCenter, expandSheet } from './native-actions.js';
import { appDataPath, bundle, grantPrivacy, resetPrivacy, terminate, waitUntilRunning } from '../support/simulator.js';

// Slice 10: the Settings essentials. Shortcuts, voice permissions, downloaded audio, the version
// and the Support link are all reachable from the Settings root, and none of them prompts.
// Slice 11: Shortcuts is an explainer with no link out, and Downloaded audio opens a per-book list.
const fixture = ['-e2e-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO'];
const reset = [...fixture, '-e2e-reset-fixture'];
const stagingFile = (): string => join(appDataPath(), 'Library', 'Application Support', 'ABSDownloads', 'e2e-settings-storage.bin');

/**
 * Brings a row above Downloaded audio on screen: Downloaded audio first (`scrollUntilVisible` finds it
 * reliably), then short drags back up. A synthesized fling can carry the System card past the screen
 * between two checks, and a 140-point drag moves less than a row's height.
 */
async function revealAboveStorage(screen: Screen, target: Locator): Promise<void> {
  if (await target.isVisible()) return;
  await openSettingsRow(screen, 'settings.storage');
  for (let step = 0; step < 12 && !(await target.isVisible()); step += 1) {
    await screen.swipe({ from: { x: 200, y: 460 }, to: { x: 200, y: 600 } });
  }
  await expect(target).toBeVisible();
}

async function openSettingsRow(screen: Screen, id: string): Promise<Locator> {
  const row = screen.getByTestId(id);
  // Open the sheet only from the library; inside Settings the row may just be below the fold.
  if (await screen.getByTestId('settingsButton').isVisible()) {
    await tapVisibleCenter(screen.getByTestId('settingsButton'));
    await expect(screen.getByTestId('settings.readingActivity')).toBeVisible();
  }
  await screen.scrollUntilVisible(row);
  await expect(row).toBeVisible();
  return row;
}

/** "12.3 MB" → bytes, using ByteCountFormatter's decimal `.file` units; "None" → 0. */
async function storageBytes(row: Locator): Promise<number> {
  await expect(row).not.toHaveValue('Counting');
  const value = (await row.inputValue()).trim();
  if (value === 'None') return 0;
  const match = /^([\d.,]+)\s*(bytes|KB|MB|GB)$/.exec(value);
  if (!match) throw new Error(`Unexpected storage value "${value}"`);
  const scale = { bytes: 1, KB: 1e3, MB: 1e6, GB: 1e9 }[match[2] as 'bytes' | 'KB' | 'MB' | 'GB'];
  return Number(match[1].replace(',', '.')) * scale;
}

test.afterEach(() => {
  rmSync(stagingFile(), { force: true });
});

test('Settings shows Shortcuts, permissions, downloaded audio, Support and the version', async ({ device, screen, app }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });

  // The Open To segments report which one is selected.
  await tapVisibleCenter(screen.getByTestId('settingsButton'));
  await expect(screen.getByTestId('settings.home.Library')).toBeSelected();
  await expect(screen.getByTestId('settings.home.Shelves')).not.toBeSelected();

  // Each App Shortcut is explained with a phrase to say; nothing opens the Shortcuts app.
  await expandSheet(screen);
  await revealAboveStorage(screen, screen.getByTestId('settings.shortcuts.saveMoment'));
  await expect(screen.getByText('Shortcuts & Action Button').first()).toBeVisible();
  await expect(screen.getByTestId('settings.shortcuts.saveMoment')).toHaveValue('Say: Save a moment in Unpaged');
  for (const id of ['settings.shortcuts.playLatest', 'settings.shortcuts.playBook', 'settings.shortcuts.actionButton']) {
    await revealAboveStorage(screen, screen.getByTestId(id));
  }
  await expect(screen.getByTestId('settings.shortcuts.playLatest')).toHaveValue('Say: Play my latest book in Unpaged');
  await expect(screen.getByText(/Action Button › Shortcut/).first()).toBeVisible();
  await expect(screen.getByTestId('settings.shortcuts.link')).toHaveCount(0);
  await app.screenshot('settings-shortcuts');

  for (const id of ['settings.permissions.openSettings', 'settings.permissions.microphone', 'settings.permissions.speech']) {
    await openSettingsRow(screen, id);
  }
  await expect(screen.getByTestId('settings.permissions.microphone')).toHaveValue(/^(Allowed|Off|Not asked)$/);
  await expect(screen.getByTestId('settings.permissions.speech')).toHaveValue(/^(Allowed|Off|Not asked)$/);

  const storage = await openSettingsRow(screen, 'settings.storage');
  await expect(storage).toHaveValue(/^(None|[\d.,]+\s*(bytes|KB|MB|GB))$/);
  await app.screenshot('settings-system-section');

  await openSettingsRow(screen, 'settings.version');
  await expect(screen.getByTestId('settings.version')).toHaveText(/^Unpaged \d+(\.\d+)* \(\d+\)$/);
  await expect(screen.getByTestId('settings.support')).toBeVisible();
  await expect(screen.getByTestId('settings.privacy')).toBeVisible();
  await expect(screen.getByTestId('settings.terms')).toBeVisible();
  await app.screenshot('settings-about');
});

test('Permissions show live status without prompting and Open Settings leaves for iOS Settings', async ({ device, screen }) => {
  resetPrivacy('all');
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openSettingsRow(screen, 'settings.permissions.speech');
  await expect(screen.getByTestId('settings.permissions.microphone')).toHaveValue('Not asked');
  await expect(screen.getByTestId('settings.permissions.speech')).toHaveValue('Not asked');

  // Granting from outside terminates the app; the row reads the new status on the next open,
  // and still nothing prompted (an alert would cover the sheet).
  grantPrivacy('microphone');
  await device.openApp(bundle, { relaunch: true, launchArguments: fixture });
  await openSettingsRow(screen, 'settings.permissions.speech');
  await expect(screen.getByTestId('settings.permissions.microphone')).toHaveValue('Allowed');
  await expect(screen.getByTestId('settings.permissions.speech')).toHaveValue('Not asked');

  // The button sits above the status lines; scroll back up to it.
  const openSettings = screen.getByTestId('settings.permissions.openSettings');
  if (!(await openSettings.isVisible())) await screen.scrollUntilVisible(openSettings, { direction: 'up' });
  await tapVisibleCenter(openSettings);
  expect(await waitUntilRunning('com.apple.Preferences')).toBe(true);
  terminate('com.apple.Preferences');
  resetPrivacy('all');
});

test('Downloaded audio counts the Audiobookshelf staging folder', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  const before = await storageBytes(await openSettingsRow(screen, 'settings.storage'));

  // 20 MB of staged Audiobookshelf audio, written from outside like a finished download.
  terminate(bundle);
  mkdirSync(join(stagingFile(), '..'), { recursive: true });
  writeFileSync(stagingFile(), Buffer.alloc(20_000_000, 1));

  await device.openApp(bundle, { relaunch: true, launchArguments: fixture });
  const after = await storageBytes(await openSettingsRow(screen, 'settings.storage'));
  // Rounding to the formatter's three significant digits leaves some slack.
  expect(after - before).toBeGreaterThan(18_000_000);
  expect(after - before).toBeLessThan(23_000_000);
});

test('Downloaded audio lists the books behind the total, with unclaimed files as Other', async ({ device, screen, app }) => {
  // Start from the reset fixture so the run doesn't depend on the test before it.
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  // A stray staged file no download owns belongs to no book.
  terminate(bundle);
  mkdirSync(join(stagingFile(), '..'), { recursive: true });
  writeFileSync(stagingFile(), Buffer.alloc(20_000_000, 1));
  await device.openApp(bundle, { relaunch: true, launchArguments: fixture });

  const storage = await openSettingsRow(screen, 'settings.storage');
  const rootTotal = await storageBytes(storage);
  await tapVisibleCenter(storage);

  const total = screen.getByTestId('downloadedAudio.total');
  await expect(total).toBeVisible();
  // The page's total is the root row's figure, and the fixture book is listed under it.
  expect(await storageBytes(total)).toBe(rootTotal);
  const book = screen.getByTestId('downloadedAudio.row.E2E The Listening Book');
  await expect(book).toBeVisible();
  await expect(book).toHaveValue(/^[\d.,]+\s*(KB|MB)$/);
  const other = screen.getByTestId('downloadedAudio.other');
  await screen.scrollUntilVisible(other);
  expect(await storageBytes(other)).toBeGreaterThan(18_000_000);
  await app.screenshot('settings-downloaded-audio');

  // Back returns to the Settings root.
  await tapVisibleCenter(screen.getByTestId('settings.back'));
  await expect(screen.getByTestId('settings.storage')).toBeVisible();
});
