import { mkdirSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { expect, type Locator, type Screen } from 'e2e';
import { test, tapVisibleCenter } from './native-actions.js';
import { appDataPath, bundle, grantPrivacy, resetPrivacy, terminate, waitUntilRunning } from '../support/simulator.js';

// Slice 10: the Settings essentials. Shortcuts, voice permissions, downloaded audio, the version
// and the Support link are all reachable from the Settings root, and none of them prompts.
const fixture = ['-e2e-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO'];
const reset = [...fixture, '-e2e-reset-fixture'];
const stagingFile = (): string => join(appDataPath(), 'Library', 'Application Support', 'ABSDownloads', 'e2e-settings-storage.bin');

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

  await openSettingsRow(screen, 'settings.shortcuts.link');
  await expect(screen.getByText('Shortcuts & Action Button').first()).toBeVisible();
  await expect(screen.getByText(/Save Moment or Play Latest Book/).first()).toBeVisible();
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
