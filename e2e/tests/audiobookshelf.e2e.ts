import { expect, type Screen } from 'e2e';
import type { Device } from '@e2e-dev/mobile';
import { test, tapVisibleCenter, longPressVisibleTop, expandSheet } from './native-actions.js';
import { openConnectSheet, signIn, type Keyboard } from '../support/abs-signin.js';
import { appDataPath, bundle, terminate, writeAppBool } from '../support/simulator.js';
import { existsSync, readFileSync, readdirSync, rmSync, statSync } from 'node:fs';
import { join } from 'node:path';
import {
  ABS_API_KEY, startFakeAudiobookshelf, type FakeAudiobookshelf,
} from '../support/fake-audiobookshelf.js';

// `-e2e-online` lets NetworkMonitor report a connection; the fixture is offline by default.
// The fixture keeps its ABS login in a separate Keychain item that `-e2e-reset-fixture` clears.
const fixture = ['-e2e-fixture', '-e2e-online', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO', '-shelvesSource', 'librivox'];
const reset = [...fixture, '-e2e-reset-fixture'];
// Once connected, the Shelves tab shows the server instead of LibriVox.
const onServer = ['-e2e-fixture', '-e2e-online', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO', '-shelvesSource', 'audiobookshelf'];

const supportPath = () => join(appDataPath(), 'Library', 'Application Support');
const manifests = () => {
  const root = join(supportPath(), 'ABSDownloads');
  return existsSync(root) ? readdirSync(root).filter((name) => name.endsWith('.json')).map((name) => readFileSync(join(root, name), 'utf8')) : [];
};
function assertNoCachedTokens(root: string): void {
  if (!existsSync(root)) return;
  for (const entry of readdirSync(root)) {
    const path = join(root, entry);
    if (statSync(path).isDirectory()) assertNoCachedTokens(path);
    else {
      const value = readFileSync(path, 'utf8');
      expect(value).not.toContain('e2e-access-token');
      expect(value).not.toContain('e2e-refresh-token');
      expect(value).not.toContain('e2e-api-key');
    }
  }
}

async function withServer(body: (server: FakeAudiobookshelf) => Promise<void>) {
  const server = await startFakeAudiobookshelf();
  try { await body(server); } finally { await server.close(); }
}

test('signing in shows the server shelf, filters it, and switches libraries', async ({ device, screen, nativeKeyboard }) => {
  await withServer(async (server) => {
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    await expect(screen.getByTestId('abs.browse')).toBeVisible({ timeout: 30_000 });
    await expect(screen.getByRole('button', 'The Fixture Hobbit, by E2E Tolkien')).toBeVisible({ timeout: 30_000 });
    // Dune is 12 s into 30 s on the server, so Continue Listening leads with it. Its All Books tile
    // carries the same progress, so the name matches twice.
    await expect(screen.getByText('Continue Listening', { exact: true })).toBeVisible();
    await expect(screen.getByRole('button', 'Dune of Fixtures, by E2E Herbert, 40 percent listened').first()).toBeVisible();
    // The poetry book lives in the other book library.
    await expect(screen.getByText('Collected Test Poems')).toBeHidden();

    await screen.getByTestId('abs.browse.search').fill('Tolkien');
    await expect(screen.getByRole('button', 'The Fixture Hobbit, by E2E Tolkien')).toBeVisible();
    await expect(screen.getByRole('button', /^Dune of Fixtures, /)).toBeHidden();
    await screen.getByTestId('abs.browse.search').fill('no such title');
    await expect(screen.getByText(/No titles, authors, narrators or series match/).first()).toBeVisible();
    await screen.getByLabel('Clear search').tap();

    await screen.getByTestId('abs.browse.libraryMenu').tap();
    // Podcast libraries are never offered.
    await expect(screen.getByRole('button', 'Podcasts')).toBeHidden();
    await screen.getByRole('button', 'Poetry Shelf').tap();
    await expect(screen.getByRole('button', 'Collected Test Poems, by E2E Dickinson')).toBeVisible({ timeout: 30_000 });

    // The login and the chosen library survive a relaunch; nothing asks to sign in again.
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await screen.getByTestId('shelvesTab').tap();
    await expect(screen.getByRole('button', 'Collected Test Poems, by E2E Dickinson')).toBeVisible({ timeout: 30_000 });
    expect(server.requests.filter((line) => line.startsWith('POST /login'))).toHaveLength(1);
  });
});

test('a server book is added, streams with the token, reports progress, and is removed from Unpaged only', {
  timeout: 300_000,
}, async ({ device, screen, nativeKeyboard }) => {
  await withServer(async (server) => {
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);

    // Dune's server position comes along when it is opened.
    await tapVisibleCenter(screen.getByRole('button', /^Dune of Fixtures, by E2E Herbert/).first());
    await expect(screen.getByTestId('abs.detail.title')).toHaveText('Dune of Fixtures');
    await expect(screen.getByTestId('abs.detail.status')).toContainText('40% listened');
    await screen.getByRole('button', 'Back').first().tap();

    await tapVisibleCenter(screen.getByRole('button', 'The Fixture Hobbit, by E2E Tolkien').first());
    await expect(screen.getByText('Read by E2E Narrator').first()).toBeVisible();
    await screen.getByTestId('abs.detail.add').tap();
    await expect(screen.getByText('In your Library', { exact: true })).toBeVisible({ timeout: 30_000 });
    await expect(screen.getByTestId('abs.detail.add')).toBeHidden();

    await screen.getByTestId('abs.detail.play').tap();
    await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback', { timeout: 30_000 });
    await expect(screen.getByTestId('player.title')).toHaveText('The Fixture Hobbit Part 1');
    await expect(screen.getByTestId('player.smartMoments.downloadRequired')).toBeVisible();
    // AVPlayer cannot send headers, so the stream URL carries the session token at play time.
    const tokens = server.audioTokens('abs-hobbit');
    expect(tokens.length).toBeGreaterThan(0);
    expect(tokens.every((token) => token === 'e2e-access-token')).toBe(true);
    await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:0[2-9] of 00:30$/, { timeout: 15_000 });
    await screen.getByTestId('player.playPause').tap();
    await expect.poll(() => server.progressPatches.filter((patch) => patch.itemID === 'abs-hobbit' && patch.currentTime > 0).length,
      { timeout: 15_000 }).toBeGreaterThan(0);
    const patch = server.progressPatches.filter((entry) => entry.itemID === 'abs-hobbit').at(-1)!;
    expect(patch.duration).toBe(60);
    expect(patch.isFinished).toBe(false);
    await screen.getByRole('button', 'Close player').tap();
    // The detail now reads the saved position and offers to resume.
    await expect(screen.getByTestId('abs.detail.listened')).toHaveText(/^\d+% listened$/);
    await expect(screen.getByTestId('abs.detail.play')).toHaveAccessibleName('Resume');
    await screen.getByRole('button', 'Back').first().tap();

    // The mini player overlaps the tab bar's hit test, so tap the tab's uncovered center.
    await tapVisibleCenter(screen.getByTestId('libraryTab'));
    // The card is badged as a stream ("Playing, " leads while it is the current book).
    const card = screen.getByRole('button', /The Fixture Hobbit, E2E Tolkien, .*Stream$/).first();
    await expect(card).toBeVisible();
    await longPressVisibleTop(card);
    await screen.getByRole('button', 'Remove from Library').tap();
    await expect(screen.getByText(/stays on your Audiobookshelf server/).first()).toBeVisible();
    await screen.getByRole('button', 'Remove from Library').last().tap();
    await expect(screen.getByText('The Fixture Hobbit').first()).toBeHidden();
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await screen.getByTestId('libraryTab').tap();
    await expect(screen.getByText('The Fixture Hobbit').first()).toBeHidden();
    expect(server.requests.some((line) => line.startsWith('DELETE'))).toBe(false);
  });
});

test('an API key connects, Settings shows the server, and Disconnect forgets it', async ({ device, screen, nativeKeyboard }) => {
  await withServer(async (server) => {
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await screen.getByTestId('abs.connect.mode.apiKey').tap();
    await screen.getByTestId('abs.connect.server').fill(server.serverURL);
    await screen.getByTestId('abs.connect.server').press('Enter');
    await nativeKeyboard.typeFocusedText(ABS_API_KEY);
    await nativeKeyboard.submitFocused();
    await expect(screen.getByRole('button', 'The Fixture Hobbit, by E2E Tolkien')).toBeVisible({ timeout: 30_000 });
    expect(server.requests).toContain('POST /api/authorize');

    await screen.getByTestId('settingsButton').tap();
    // Sources lead Settings; the row's status line names the connected server.
    await expect(screen.getByTestId('settings.audiobookshelf.status')).toContainText('127.0.0.1');
    await tapVisibleCenter(screen.getByRole('button', /^Audiobookshelf Server/));
    await expect(screen.getByTestId('abs.settings.host')).toContainText('127.0.0.1:47378');
    // The half-height sheet ends at the Sync Bookmarks section; Disconnect is below it.
    await screen.scrollUntilVisible(screen.getByTestId('abs.settings.disconnect'));
    await tapVisibleCenter(screen.getByTestId('abs.settings.disconnect'));
    await tapVisibleCenter(screen.getByTestId('abs.settings.disconnect.confirm').last());
    await expect(screen.getByTestId('abs.settings.connect')).toBeVisible();

    // Nothing is remembered: Shelves falls back to LibriVox, and the source menu offers setup.
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await screen.getByTestId('shelvesTab').tap();
    await expect(screen.getByTestId('abs.browse')).toBeHidden();
    await screen.getByTestId('shelvesTab').tap();
    await screen.getByRole('button', /Audiobookshelf/).tap();
    await expect(screen.getByTestId('abs.connect.server')).toBeVisible();
  });
});

test('a wrong password is reported on the password field and saves nothing', async ({ device, screen, nativeKeyboard }) => {
  await withServer(async (server) => {
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL, 'not-the-password');
    await expect(screen.getByTestId('abs.connect.password.error')).toBeVisible({ timeout: 30_000 });
    await expect(screen.getByTestId('abs.browse')).toBeHidden();
    expect(server.requests.filter((line) => line.startsWith('GET /api/'))).toHaveLength(0);
  });
});

test('plain http to a public host warns before any credential is sent', async ({ device, screen, nativeKeyboard }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openConnectSheet(screen);
  // example.com subdomains do not resolve, so even Continue cannot leak the dummy password.
  await signIn(screen, nativeKeyboard, 'http://abs.example.com', 'dummy-password');
  await expect(screen.getByText(/abs\.example\.com uses plain http:\/\//).first()).toBeVisible();
  await tapVisibleCenter(screen.getByTestId('abs.connect.insecure.cancel').last());
  await expect(screen.getByText(/uses plain http:\/\//)).toBeHidden();
  await expect(screen.getByTestId('abs.connect.server')).toBeVisible();

  await screen.getByRole('button', 'Connect').tap();
  await tapVisibleCenter(screen.getByTestId('abs.connect.insecure.continue').last());
  await expect(screen.getByText(/Can't reach abs\.example\.com/).first()).toBeVisible({ timeout: 45_000 });
});

test('an unreachable server shows cached shelves, and Retry refreshes once it is back', async ({ device, screen, nativeKeyboard }) => {
  let server = await startFakeAudiobookshelf();
  try {
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    await expect(screen.getByRole('button', 'The Fixture Hobbit, by E2E Tolkien')).toBeVisible({ timeout: 30_000 });
    await server.close();

    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await screen.getByTestId('shelvesTab').tap();
    await expect(screen.getByTestId('abs.browse.offline')).toBeVisible({ timeout: 45_000 });
    await screen.scrollUntilVisible(screen.getByRole('button', 'The Fixture Hobbit, by E2E Tolkien'));
    await expect(screen.getByRole('button', 'The Fixture Hobbit, by E2E Tolkien')).toBeVisible();
    await screen.scrollUntilVisible(screen.getByTestId('abs.browse.retry'));
    server = await startFakeAudiobookshelf();
    await screen.getByTestId('abs.browse.retry').tap();
    await expect(screen.getByRole('button', 'The Fixture Hobbit, by E2E Tolkien')).toBeVisible({ timeout: 30_000 });
  } finally {
    await server.close();
  }
});

test('cached shelves keep the offline banner when progress answers after the item listing fails', async ({ device, screen, nativeKeyboard }) => {
  const server = await startFakeAudiobookshelf();
  try {
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    await expect(screen.getByRole('button', 'The Fixture Hobbit, by E2E Tolkien')).toBeVisible({ timeout: 30_000 });

    // Browse fetches items and progress together. The items request falls back to the saved
    // shelves first; the progress request then succeeds, and must not hide the offline banner.
    server.itemsFailure = true;
    server.progressListDelayMS = 1_500;
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await screen.getByTestId('shelvesTab').tap();
    await expect(screen.getByTestId('abs.browse.offline')).toBeVisible({ timeout: 45_000 });
    await screen.scrollUntilVisible(screen.getByRole('button', 'The Fixture Hobbit, by E2E Tolkien'));
    await expect(screen.getByRole('button', 'The Fixture Hobbit, by E2E Tolkien')).toBeVisible();
  } finally {
    await server.close();
  }
});

async function addAndPlayHobbit(screen: Screen) {
  await tapVisibleCenter(screen.getByRole('button', 'The Fixture Hobbit, by E2E Tolkien').first());
  await screen.getByTestId('abs.detail.add').tap();
  await expect(screen.getByText('In your Library', { exact: true })).toBeVisible();
  await screen.getByTestId('abs.detail.play').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
}

async function resumeHobbit(screen: Screen) {
  await screen.getByTestId('shelvesTab').tap();
  await tapVisibleCenter(screen.getByRole('button', /The Fixture Hobbit, by E2E Tolkien/).first());
  await screen.getByTestId('abs.detail.play').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
}

test('ABS durable progress delivers only the latest failed position after relaunch', async ({ device, screen, nativeKeyboard }) => {
  await withServer(async (server) => {
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    server.setProgressFailure(500);
    await addAndPlayHobbit(screen);
    await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:0[3-9] of 00:30$/);
    await screen.getByTestId('player.playPause').tap();
    const value = await screen.getByTestId('player.scrubber').inputValue();
    expect(server.progressPatches).toHaveLength(0);
    server.setProgressFailure(null);
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await expect.poll(() => server.progressPatches.length).toBe(1);
    const patch = server.progressPatches[0];
    const seconds = Number(value.match(/^00:(\d+) of /)?.[1]);
    expect(Math.abs(patch.currentTime - seconds)).toBeLessThan(2);
    expect(patch.isFinished).toBe(false);
  });
});

test('ABS durable progress keeps a legacy local position played after the server position', async ({ device, screen, nativeKeyboard }) => {
  await withServer(async (server) => {
    await device.openApp(bundle, { relaunch: true, launchArguments: [...reset, '-resumeBacktrackSeconds', '0'] });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    const beforePlay = Date.now();
    await addAndPlayHobbit(screen);
    await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:0[3-9] of 00:30$/);
    await screen.getByTestId('player.playPause').tap();
    terminate(bundle);
    // Another device saved 0:45 before this listening session; the local row has no write timestamp.
    server.setProgress('abs-hobbit', 45, beforePlay - 60_000);
    await device.openApp(bundle, { relaunch: true,
      launchArguments: [...onServer, '-resumeBacktrackSeconds', '0', '-e2e-abs-legacy-progress'] });
    await resumeHobbit(screen);
    await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:(0\d|1[0-2]) of 00:30$/);
    await screen.getByTestId('player.playPause').tap();
  });
});

test('Play Latest Book resumes an ABS book from its saved marker, not an earlier current position', async ({ device, screen, nativeKeyboard }) => {
  await withServer(async (server) => {
    await device.openApp(bundle, { relaunch: true, launchArguments: [...reset, '-resumeBacktrackSeconds', '0'] });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    await addAndPlayHobbit(screen);
    await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:(0[6-9]|1\d) of 00:30$/, { timeout: 20_000 });
    await screen.getByTestId('player.playPause').tap();
    const saved = Number((await screen.getByTestId('player.scrubber').inputValue()).match(/^00:(\d+) of /)?.[1]);
    terminate(bundle);
    // As after replaying the opening: the current position sits well behind the saved marker.
    const args = [...onServer, '-resumeBacktrackSeconds', '0', '-e2e-abs-rewind-current', '1'];
    await device.openApp(bundle, { relaunch: true, launchArguments: args });
    await device.home();
    writeAppBool('intent.playLatestBook', true);
    await device.openApp(bundle, { launchArguments: args });
    await expect(screen.getByTestId('miniPlayer.title')).toHaveText('The Fixture Hobbit', { timeout: 15_000 });
    await screen.getByTestId('miniPlayer.playPause').tap();
    await tapVisibleCenter(screen.getByTestId('miniPlayer.title'));
    // inputValue reads once, so wait for the player cover to arrive.
    await expect(screen.getByTestId('player.scrubber')).toBeVisible();
    const resumed = Number((await screen.getByTestId('player.scrubber').inputValue()).match(/^00:(\d+) of /)?.[1]);
    expect(resumed).toBeGreaterThanOrEqual(saved - 1);
  });
});

test('ABS durable progress never sends a queued position as a different user on the same server', async ({ device, screen, nativeKeyboard }) => {
  await withServer(async (server) => {
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    server.setProgressFailure(500);
    await addAndPlayHobbit(screen);
    await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:0[3-9] of 00:30$/);
    await screen.getByTestId('player.playPause').tap();
    await expect.poll(() => server.requests.filter((line) => line === 'PATCH /api/me/progress/abs-hobbit').length)
      .toBeGreaterThan(0);
    terminate(bundle);
    // The password session expires; the person reconnects the same server with another user's API key.
    server.sessionRevoked = true;
    server.setProgressFailure(null);
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await screen.getByTestId('shelvesTab').tap();
    await tapVisibleCenter(screen.getByTestId('abs.browse.reconnect'));
    await screen.getByTestId('abs.connect.mode.apiKey').tap();
    await screen.getByTestId('abs.connect.server').fill(server.serverURL);
    await screen.getByTestId('abs.connect.server').press('Enter');
    await nativeKeyboard.typeFocusedText(ABS_API_KEY);
    await nativeKeyboard.submitFocused();
    await expect(screen.getByRole('button', 'The Fixture Hobbit, by E2E Tolkien')).toBeVisible({ timeout: 30_000 });
    expect(server.requests).toContain('POST /api/authorize');
    await new Promise((resolve) => setTimeout(resolve, 5_000));
    expect(server.progressPatches).toHaveLength(0);
  });
});

test('ABS durable progress drops a queued stale position after newer server progress', async ({ device, screen, nativeKeyboard }) => {
  await withServer(async (server) => {
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    server.setProgressFailure(500);
    await addAndPlayHobbit(screen);
    await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:0[3-9] of 00:30$/);
    await screen.getByTestId('player.playPause').tap();
    await expect.poll(() => server.requests.filter((line) => line === 'PATCH /api/me/progress/abs-hobbit').length)
      .toBeGreaterThan(0);
    expect(server.progressPatches).toHaveLength(0);
    // Stop all local reports before placing the other device's newer position on the server.
    terminate(bundle);
    server.setProgress('abs-hobbit', 45, Date.now() + 60_000);
    server.setProgressFailure(null);
    const requestCount = server.requests.length;
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await expect.poll(() => server.requests.slice(requestCount).includes('GET /api/me/progress/abs-hobbit')).toBe(true);
    await expect(screen.getByTestId('libraryTab')).toBeVisible();
    expect(server.getProgress('abs-hobbit')).toBe(45);
    expect(server.progressPatches).toHaveLength(0);
  });
});

test('ABS durable progress resumes from a newer server position five minutes ahead', async ({ device, screen, nativeKeyboard }) => {
  const server = await startFakeAudiobookshelf(47378, true);
  try {
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    await addAndPlayHobbit(screen);
    await screen.getByTestId('player.playPause').tap();
    await expect.poll(() => server.progressPatches.length).toBeGreaterThan(0);
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    server.setProgress('abs-hobbit', 300);
    const patchCount = server.progressPatches.length;
    await resumeHobbit(screen);
    await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^05:0\d of 06:00$/);
    await screen.getByTestId('player.playPause').tap();
    await expect.poll(() => server.progressPatches.length).toBeGreaterThan(patchCount);
    const resumedPatches = server.progressPatches.slice(patchCount).filter((patch) => patch.itemID === 'abs-hobbit');
    expect(resumedPatches.length).toBeGreaterThan(0);
    expect(resumedPatches.every((patch) => patch.currentTime >= 300)).toBe(true);
  } finally { await server.close(); }
});

test('ABS durable progress keeps a newer local rewind', async ({ device, screen, nativeKeyboard }) => {
  const server = await startFakeAudiobookshelf(47378, true);
  try {
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    server.setProgress('abs-hobbit', 300, Date.now() - 60_000);
    await addAndPlayHobbit(screen);
    await screen.getByTestId('player.playPause').tap();
    server.setProgressFailure(500);
    const scrubber = screen.getByTestId('player.scrubber');
    const box = await scrubber.boundingBox();
    if (!box) throw new Error('Scrubber has no bounds');
    const y = box.y + box.height * 0.75;
    await screen.swipe({ from: { x: box.x + box.width * 0.83, y }, to: { x: box.x + box.width * 0.2, y } });
    await expect(scrubber).toHaveValue(/^(00|01|02):\d\d of 06:00$/);
    await screen.getByTestId('player.playPause').tap();
    await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
    await screen.getByTestId('player.playPause').tap();
    server.setProgress('abs-hobbit', 300, Date.now() - 60_000);
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await resumeHobbit(screen);
    await expect(scrubber).toHaveValue(/^(00|01|02):\d\d of 06:00$/);
  } finally { await server.close(); }
});

test('ABS durable progress sends finished state', { timeout: 180_000 }, async ({ device, screen, nativeKeyboard }) => {
  await withServer(async (server) => {
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    await addAndPlayHobbit(screen);
    await expect.poll(() => server.progressPatches.some((patch) => patch.itemID === 'abs-hobbit' && patch.isFinished),
      { timeout: 90_000 }).toBe(true);
    expect(server.progressPatches.at(-1)?.currentTime).toBe(60);
  });
});

test('ABS downloads show progress, play after an offline relaunch, and return to streaming', { timeout: 300_000 }, async ({ device, screen, nativeKeyboard, app }) => {
  await withServer(async (server) => {
    server.audioDelayMS = 4_000;
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    await tapVisibleCenter(screen.getByRole('button', 'The Fixture Hobbit, by E2E Tolkien').first());
    await screen.getByTestId('abs.detail.add').tap();
    await expect(screen.getByTestId('abs.ai.downloadRequired')).toBeVisible();
    await screen.getByTestId('abs.download.start').tap();
    await expect(screen.getByTestId('abs.download.progress')).toBeVisible();
    const jobs = manifests();
    expect(jobs).toHaveLength(1);
    expect(jobs[0]).not.toContain('e2e-access-token');
    expect(jobs[0]).not.toContain('e2e-refresh-token');
    await app.screenshot('abs-download-progress');
    await expect(screen.getByTestId('abs.download.remove')).toBeVisible({ timeout: 60_000 });
    await expect(screen.getByTestId('abs.ai.downloadRequired')).toBeHidden();
    assertNoCachedTokens(join(appDataPath(), 'Library', 'Caches', 'Audiobookshelf'));
    await server.close();
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await screen.getByTestId('shelvesTab').tap();
    await expect(screen.getByTestId('abs.browse.offline')).toBeVisible({ timeout: 45_000 });
    await app.screenshot('abs-offline-cached-shelves');
    await expect(screen.getByText('Continue Listening', { exact: true })).toBeVisible();
    // The tile's name now ends in the download badge.
    const tile = screen.getByRole('button', /^The Fixture Hobbit, by E2E Tolkien, Downloaded/).first();
    await screen.scrollUntilVisible(tile);
    await tapVisibleCenter(tile);
    await expect(screen.getByTestId('abs.download.remove')).toBeVisible();
    await screen.getByTestId('abs.detail.play').tap();
    await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback', { timeout: 30_000 });
    await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:0[2-9] of 00:30$/, { timeout: 15_000 });
    await expect(screen.getByTestId('player.smartMoments.downloadRequired')).toBeHidden();
    await app.screenshot('abs-downloaded-offline-playback');
    await screen.getByTestId('player.playPause').tap();
    await screen.getByRole('button', 'Close player').tap();
    await screen.getByTestId('abs.download.remove').tap();
    await expect(screen.getByTestId('abs.download.start')).toBeVisible();
    await expect(screen.getByTestId('abs.ai.downloadRequired')).toBeVisible();
    await expect(screen.getByTestId('abs.detail.play')).toBeDisabled();
    await app.screenshot('abs-download-removed-streaming');
  });
});

test('cancelling an ABS download keeps the book streaming across relaunch', async ({ device, screen, nativeKeyboard, app }) => {
  await withServer(async (server) => {
    server.audioDelayMS = 30_000;
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    await tapVisibleCenter(screen.getByRole('button', 'The Fixture Hobbit, by E2E Tolkien').first());
    await screen.getByTestId('abs.detail.add').tap();
    await screen.getByTestId('abs.download.start').tap();
    await expect(screen.getByTestId('abs.download.progress')).toBeVisible();
    await screen.getByTestId('abs.download.cancel').tap();
    await expect(screen.getByTestId('abs.download.start')).toBeVisible();
    await expect(screen.getByTestId('abs.download.remove')).toBeHidden();
    await expect.poll(() => manifests().length).toBe(0);
    await expect.poll(() => readdirSync(join(supportPath(), 'ABSDownloads')).length).toBe(0);
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await screen.getByTestId('shelvesTab').tap();
    await tapVisibleCenter(screen.getByRole('button', 'The Fixture Hobbit, by E2E Tolkien').first());
    await expect(screen.getByTestId('abs.download.start')).toBeVisible();
    await expect(screen.getByTestId('abs.ai.downloadRequired')).toBeVisible();
    await app.screenshot('abs-cancelled-download-remains-streaming');
  });
});

test('missing downloaded ABS files return the book to streaming after relaunch', async ({ device, screen, nativeKeyboard, app }) => {
  await withServer(async (server) => {
    server.audioDelayMS = 2_000;
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    await tapVisibleCenter(screen.getByRole('button', 'The Fixture Hobbit, by E2E Tolkien').first());
    const audioRoot = join(supportPath(), 'Audiobooks');
    const previousFolders = new Set(existsSync(audioRoot) ? readdirSync(audioRoot) : []);
    await screen.getByTestId('abs.download.start').tap();
    await expect(screen.getByTestId('abs.download.progress')).toBeVisible();
    const job = JSON.parse(manifests()[0]) as { tracks: { id: string }[] };
    expect(job.tracks).toHaveLength(2);
    await expect(screen.getByTestId('abs.download.remove')).toBeVisible({ timeout: 60_000 });
    terminate(bundle);
    const absFolder = readdirSync(audioRoot).find((name) => !previousFolders.has(name) && existsSync(join(audioRoot, name, '0.wav')));
    expect(absFolder).toBeTruthy();
    rmSync(join(audioRoot, absFolder!), { recursive: true });
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await screen.getByTestId('libraryTab').tap();
    await expect(screen.getByRole('button', /The Fixture Hobbit, E2E Tolkien, .*Stream$/).first()).toBeVisible({ timeout: 30_000 });
    await tapVisibleCenter(screen.getByRole('button', /The Fixture Hobbit, E2E Tolkien, .*Stream$/).first());
    await expect(screen.getByTestId('abs.download.start')).toBeVisible();
    await expect(screen.getByTestId('abs.ai.downloadRequired')).toBeVisible();
    await app.screenshot('abs-missing-files-returned-to-streaming');
  });
});

test('ABS storage controls keep downloads on disconnect and remove all audio with confirmation', { timeout: 300_000 }, async ({ device, screen, nativeKeyboard, app }) => {
  await withServer(async (server) => {
    server.audioDelayMS = 2_000;
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    await tapVisibleCenter(screen.getByRole('button', 'The Fixture Hobbit, by E2E Tolkien').first());
    await screen.getByTestId('abs.download.start').tap();
    await expect(screen.getByTestId('abs.download.remove')).toBeVisible({ timeout: 60_000 });
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await screen.getByTestId('settingsButton').tap();
    await tapVisibleCenter(screen.getByRole('button', /^Audiobookshelf Server/));
    await screen.scrollUntilVisible(screen.getByTestId('abs.settings.downloadSize'));
    await expect(screen.getByTestId('abs.settings.downloadSize')).toHaveText(/Downloaded audio: (?!Zero KB|0 bytes|0 KB).+/);
    await tapVisibleCenter(screen.getByTestId('abs.settings.disconnect'));
    await expect(screen.getByRole('button', 'Keep Downloads and Disconnect').last()).toBeVisible();
    await expect(screen.getByTestId('abs.settings.disconnect.removeDownloads').last()).toBeVisible();
    await tapVisibleCenter(screen.getByTestId('abs.settings.disconnect.confirm').last());
    await expect(screen.getByTestId('abs.settings.connect')).toBeVisible();
    await server.close();
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await screen.getByTestId('libraryTab').tap();
    await tapVisibleCenter(screen.getByRole('button', /The Fixture Hobbit, E2E Tolkien/).first());
    await expect(screen.getByTestId('abs.download.remove')).toBeVisible();
    await screen.getByTestId('book.play').tap();
    await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback', { timeout: 30_000 });
    await app.screenshot('abs-kept-download-plays-after-disconnect');
    await screen.getByTestId('player.playPause').tap();
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await screen.getByTestId('settingsButton').tap();
    await tapVisibleCenter(screen.getByRole('button', /^Audiobookshelf Server/));
    await screen.scrollUntilVisible(screen.getByTestId('abs.settings.removeDownloads'));
    await tapVisibleCenter(screen.getByTestId('abs.settings.removeDownloads'));
    await expect(screen.getByText('Your books, progress, moments, and EQ stay in Unpaged. Audio will stream from your server.')).toBeVisible();
    // The dialog presents as a popover with no Cancel button; tapping outside it cancels.
    // iOS lists one dismiss region per presentation level; the popover's is the last.
    const dismissRegion = screen.getByTestId('PopoverDismissRegion').last();
    const dismissBox = await dismissRegion.boundingBox();
    if (!dismissBox) throw new Error('Confirmation popover dismiss region has no bounds');
    await dismissRegion.tap({ position: { x: dismissBox.width / 2, y: 80 } });
    await expect(screen.getByTestId('abs.settings.removeDownloads.confirm')).toBeHidden();
    await expect(screen.getByTestId('abs.settings.removeDownloads')).toBeEnabled();
    await tapVisibleCenter(screen.getByTestId('abs.settings.removeDownloads'));
    await tapVisibleCenter(screen.getByTestId('abs.settings.removeDownloads.confirm').last());
    await expect(screen.getByTestId('abs.settings.removeDownloads')).toBeDisabled();
    await expect(screen.getByTestId('abs.settings.downloadSize')).toHaveText(/Downloaded audio: (Zero KB|0 bytes|0 KB)/);
    await app.screenshot('abs-all-downloads-removed');
  });
});

const seriesOrder = ['abs-series-one', 'abs-series-half', 'abs-series-two', 'abs-series-ten', 'abs-series-none'];

test('ABS browse: series reading order', async ({ device, screen, nativeKeyboard, app }) => {
  await withServer(async (server) => {
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    await screen.getByTestId('abs.browse.series').tap();
    await screen.getByTestId('abs.series.row.series-fixture').tap();
    expect(server.requests.some((request) => request.includes('/series?page=1'))).toBe(true);
    for (let index = 0; index < seriesOrder.length; index++) {
      const row = screen.getByTestId(`abs.group.book.${seriesOrder[index]}`);
      await screen.scrollUntilVisible(row);
      await expect(row).toHaveAccessibleName(new RegExp(`^${index + 1},`));
    }
    await app.screenshot('abs-series-reading-order');
    await screen.getByTestId('abs.group.book.abs-series-none').tap();
    await expect(screen.getByTestId('abs.detail.title')).toHaveText('Unnumbered Tale');
  });
});

test('ABS browse: collection order', async ({ device, screen, nativeKeyboard }) => {
  await withServer(async (server) => {
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    await screen.getByTestId('abs.browse.collections').tap();
    await screen.getByTestId('abs.collection.row.collection-fixture').tap();
    await expect(screen.getByTestId('abs.group.book.abs-dune')).toHaveAccessibleName(/^1, Dune/);
    await expect(screen.getByTestId('abs.group.book.abs-hobbit')).toHaveAccessibleName(/^2, The Fixture Hobbit/);
  });
});

for (const kind of ['author', 'narrator'] as const) {
  test(`ABS browse: ${kind} page`, async ({ device, screen, nativeKeyboard }) => {
    await withServer(async (server) => {
      await device.openApp(bundle, { relaunch: true, launchArguments: reset });
      await openConnectSheet(screen);
      await signIn(screen, nativeKeyboard, server.serverURL);
      await screen.scrollUntilVisible(screen.getByTestId('abs.book.abs-hobbit').first());
      await tapVisibleCenter(screen.getByTestId('abs.book.abs-hobbit').first());
      await screen.getByTestId(`abs.detail.${kind}`).first().tap();
      await screen.scrollUntilVisible(screen.getByTestId('abs.group.book.abs-series-one'));
      await expect(screen.getByTestId('abs.group.book.abs-series-one')).toBeVisible();
      await screen.scrollUntilVisible(screen.getByTestId('abs.group.book.abs-hobbit'));
      await expect(screen.getByTestId('abs.group.book.abs-hobbit')).toBeVisible();
      await expect(screen.getByTestId('abs.group.book.abs-dune')).toBeHidden();
      expect(server.requests.some((request) => request.includes(`filter=${kind}s.`))).toBe(true);
    });
  });
}

for (const [value, shown, hidden] of [
  ['all', 'abs-hobbit', 'abs-poems'],
  ['notStarted', 'abs-hobbit', 'abs-dune'],
  ['inProgress', 'abs-dune', 'abs-hobbit'],
  ['finished', 'abs-series-ten', 'abs-dune'],
] as const) {
  test(`ABS browse: progress ${value}`, async ({ device, screen, nativeKeyboard, app }) => {
    await withServer(async (server) => {
      await device.openApp(bundle, { relaunch: true, launchArguments: reset });
      await openConnectSheet(screen);
      await signIn(screen, nativeKeyboard, server.serverURL);
      await screen.getByTestId('abs.browse.progressFilter').tap();
      await screen.getByTestId(`abs.browse.progress.${value}`).tap();
      await screen.scrollUntilVisible(screen.getByTestId(`abs.book.${shown}`).first());
      await expect(screen.getByTestId(`abs.book.${shown}`).first()).toBeVisible();
      await expect(screen.getByTestId(`abs.book.${hidden}`).first()).toBeHidden();
      await app.screenshot(`abs-progress-${value}-shelf`);
      await screen.scrollUntilVisible(screen.getByTestId('abs.browse.search'));
      await screen.getByTestId('abs.browse.search').fill(value === 'inProgress' ? 'Herbert' : 'Tolkien');
      await screen.scrollUntilVisible(screen.getByTestId(`abs.book.${shown}`).first());
      await expect(screen.getByTestId(`abs.book.${shown}`).first()).toBeVisible();
      await screen.scrollUntilVisible(screen.getByTestId('abs.browse.search'));
      await screen.getByTestId('abs.browse.search').fill('no such title');
      await expect(screen.getByTestId(`abs.book.${shown}`).first()).toBeHidden();
      await app.screenshot(`abs-progress-${value}-search`);
    });
  });
}

test('ABS browse: offline cached series', async ({ device, screen, nativeKeyboard, app }) => {
  const server = await startFakeAudiobookshelf();
  try {
    await device.openApp(bundle, { relaunch: true, launchArguments: reset });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    await screen.getByTestId('abs.browse.series').tap();
    await screen.getByTestId('abs.series.row.series-fixture').tap();
    await expect(screen.getByTestId('abs.group.book.abs-series-one')).toBeVisible();
    await server.close();
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await screen.getByTestId('shelvesTab').tap();
    await expect(screen.getByTestId('abs.browse.offline')).toBeVisible({ timeout: 45_000 });
    await screen.getByTestId('abs.browse.series').tap();
    await screen.getByTestId('abs.series.row.series-fixture').tap();
    await expect(screen.getByTestId('abs.group.offline').last()).toBeVisible({ timeout: 45_000 });
    await expect(screen.getByTestId('abs.group.book.abs-series-one')).toHaveAccessibleName(/^1,.*Book 1/);
    await app.screenshot('abs-offline-series');
    assertNoCachedTokens(join(appDataPath(), 'Library', 'Caches', 'Audiobookshelf'));
  } finally { await server.close(); }
});

// Browse polish: series link, progress and downloads on shelves, sort, search, View in Library.

async function signInToShelf(device: Device, screen: Screen, keyboard: Keyboard, server: FakeAudiobookshelf) {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openConnectSheet(screen);
  await signIn(screen, keyboard, server.serverURL);
  await expect(screen.getByTestId('abs.browse.search')).toBeVisible({ timeout: 30_000 });
}

async function search(screen: Screen, query: string) {
  const field = screen.getByTestId('abs.browse.search');
  await screen.scrollUntilVisible(field);
  await field.fill(query);
  // Return drops the keyboard, which would otherwise cover the second row of results.
  await field.press('Enter');
}

/** The ids of the shown tiles in reading order: top row first, then left to right. */
async function tileOrder(screen: Screen, ids: string[]): Promise<string[]> {
  const placed: { id: string; x: number; y: number }[] = [];
  for (const id of ids) {
    const box = await screen.getByTestId(`abs.book.${id}`).first().boundingBox();
    if (!box) return [];
    placed.push({ id, x: box.x, y: box.y });
  }
  return placed.sort((a, b) => (Math.abs(a.y - b.y) > 20 ? a.y - b.y : a.x - b.x)).map((tile) => tile.id);
}

async function chooseSort(screen: Screen, sort: 'title' | 'recentlyAdded' | 'author' | 'duration') {
  await tapVisibleCenter(screen.getByTestId('abs.browse.sort'));
  await screen.getByTestId(`abs.browse.sort.${sort}`).tap();
}

test('ABS detail: series rows name the series, with the book number when there is one', async ({ device, screen, nativeKeyboard, app }) => {
  await withServer(async (server) => {
    await signInToShelf(device, screen, nativeKeyboard, server);
    for (const [query, id, title, row] of [
      ['Volume Two', 'abs-series-two', 'Volume Two', 'Book 2 · Fixture Saga'],
      ['Unnumbered', 'abs-series-none', 'Unnumbered Tale', 'Fixture Saga'],
      ['Hobbit', 'abs-hobbit', 'The Fixture Hobbit', null],
    ] as const) {
      await search(screen, query);
      await tapVisibleCenter(screen.getByTestId(`abs.book.${id}`).first());
      await expect(screen.getByTestId('abs.detail.title')).toHaveText(title);
      // The ids come with the expanded item, so the row appears once that has loaded.
      await expect(screen.getByTestId('abs.detail.add')).toBeVisible();
      const series = screen.getByTestId('abs.detail.series');
      if (row) {
        await expect(series).toHaveAccessibleName(row);
        await app.screenshot(`abs-detail-series-${id}`);
      } else {
        await expect(screen.getByText('Read by E2E Narrator').first()).toBeVisible();
        await expect(series).toBeHidden();
      }
      await screen.getByTestId('BackButton').first().tap();
    }
  });
});

test('ABS detail: a series row opens that series on top of the book', async ({ device, screen, nativeKeyboard, app }) => {
  await withServer(async (server) => {
    await signInToShelf(device, screen, nativeKeyboard, server);
    await search(screen, 'Volume Two');
    await tapVisibleCenter(screen.getByTestId('abs.book.abs-series-two').first());
    const link = screen.getByTestId('abs.detail.series');
    await expect(link).toHaveAccessibleName('Book 2 · Fixture Saga');
    await tapVisibleCenter(link);
    await settle(2_000);
    await app.screenshot('abs-after-series-tap');
    // The series screen must be what the tap shows, not something waiting under the detail.
    await expect(screen.getByTestId('abs.detail.title')).toBeHidden();
    await expect(screen.getByTestId('abs.group.book.abs-series-one')).toHaveAccessibleName(/^1, Volume One,/);
    await expect(screen.getByTestId('abs.group.book.abs-series-two')).toHaveAccessibleName(/^3, Volume Two,.*Book 2/);
    await screen.getByTestId('BackButton').first().tap();
    await expect(screen.getByTestId('abs.detail.title')).toHaveText('Volume Two');
  });
});

test('ABS browse: All Books and series rows show progress, and a download is badged', {
  timeout: 300_000,
}, async ({ device, screen, nativeKeyboard, app }) => {
  await withServer(async (server) => {
    await signInToShelf(device, screen, nativeKeyboard, server);
    const dune = 'Dune of Fixtures, by E2E Herbert, 40 percent listened';
    // Scoped to the All Books grid, so the Continue Listening rail cannot satisfy it.
    const allBooks = screen.getByTestId('abs.browse.grid');
    await screen.scrollUntilVisible(allBooks.getByRole('button', dune).first());
    await app.screenshot('abs-all-books-progress');

    await search(screen, 'Hobbit');
    await tapVisibleCenter(screen.getByTestId('abs.book.abs-hobbit').first());
    await screen.getByTestId('abs.download.start').tap();
    await expect(screen.getByTestId('abs.download.remove')).toBeVisible({ timeout: 60_000 });
    await screen.getByTestId('BackButton').first().tap();
    await expect(screen.getByTestId('abs.book.abs-hobbit').first())
      .toHaveAccessibleName('The Fixture Hobbit, by E2E Tolkien, Downloaded');
    await app.screenshot('abs-downloaded-badge-search');
    // A book that was never downloaded carries no badge.
    await search(screen, 'Dune');
    await expect(screen.getByTestId('abs.book.abs-dune').first()).toHaveAccessibleName(dune);

    // Author pages are book lists too: their rows show the badge and progress.
    await search(screen, 'Hobbit');
    await tapVisibleCenter(screen.getByTestId('abs.book.abs-hobbit').first());
    await screen.getByTestId('abs.detail.author').first().tap();
    const hobbitRow = screen.getByTestId('abs.group.book.abs-hobbit');
    await screen.scrollUntilVisible(hobbitRow);
    await expect(hobbitRow).toHaveAccessibleName(/The Fixture Hobbit, by E2E Tolkien, Downloaded$/);
    const finishedRow = screen.getByTestId('abs.group.book.abs-series-ten');
    await screen.scrollUntilVisible(finishedRow);
    await expect(finishedRow).toHaveAccessibleName(/Volume Ten, by E2E Tolkien, Finished$/);
    await app.screenshot('abs-group-progress-and-download');
    // The row hands its progress to the detail screen.
    await tapVisibleCenter(finishedRow);
    await expect(screen.getByTestId('abs.detail.title')).toHaveText('Volume Ten');
    await expect(screen.getByTestId('abs.detail.status')).toContainText(/Finished|100% listened/);
  });
});

test('ABS browse: sort orders results by title, recency, author and duration, and persists', {
  timeout: 300_000,
}, async ({ device, screen, nativeKeyboard, app }) => {
  await withServer(async (server) => {
    // Four volumes whose title, date added, author and length orders all differ.
    server.updateItem('abs-series-one', { addedAt: 1_700_000_900_000, author: 'E2E Zed', trackSeconds: 40 });
    server.updateItem('abs-series-two', { addedAt: 1_700_000_800_000, author: 'E2E Abbott', trackSeconds: 20 });
    server.updateItem('abs-series-half', { addedAt: 1_700_000_700_000, author: 'E2E Quill', trackSeconds: 30 });
    server.updateItem('abs-series-ten', { addedAt: 1_700_000_600_000, author: 'E2E Moss', trackSeconds: 50 });
    const volumes = ['abs-series-half', 'abs-series-one', 'abs-series-ten', 'abs-series-two'];
    const orders = {
      title: volumes,
      recentlyAdded: ['abs-series-one', 'abs-series-two', 'abs-series-half', 'abs-series-ten'],
      author: ['abs-series-two', 'abs-series-ten', 'abs-series-half', 'abs-series-one'],
      duration: ['abs-series-two', 'abs-series-half', 'abs-series-one', 'abs-series-ten'],
    } as const;
    await signInToShelf(device, screen, nativeKeyboard, server);
    await search(screen, 'Volume');
    await expect(screen.getByTestId('abs.browse.sort')).toHaveAccessibleName('Sort: Title');
    await expect.poll(() => tileOrder(screen, volumes)).toEqual([...orders.title]);
    for (const sort of ['recentlyAdded', 'author', 'duration'] as const) {
      await chooseSort(screen, sort);
      await expect.poll(() => tileOrder(screen, volumes)).toEqual([...orders[sort]]);
      await app.screenshot(`abs-sort-${sort}`);
    }

    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await screen.getByTestId('shelvesTab').tap();
    await expect(screen.getByTestId('abs.browse.search')).toBeVisible({ timeout: 30_000 });
    await search(screen, 'Volume');
    await expect(screen.getByTestId('abs.browse.sort')).toHaveAccessibleName('Sort: Duration');
    await expect.poll(() => tileOrder(screen, volumes)).toEqual([...orders.duration]);

    // All Books follows the same sort: by duration its first row is the three shortest titles.
    await screen.getByLabel('Clear search').tap();
    const grid = screen.getByTestId('abs.browse.grid');
    const sortControl = screen.getByTestId('abs.browse.sort');
    await screen.scrollUntilVisible(sortControl);
    await chooseSort(screen, 'recentlyAdded');
    await screen.scrollUntilVisible(grid.getByTestId('abs.book.abs-series-two').first());
    await expect.poll(async () => {
      const first = await grid.getByTestId('abs.book.abs-series-one').first().boundingBox();
      const second = await grid.getByTestId('abs.book.abs-series-two').first().boundingBox();
      return !!first && !!second && Math.abs(first.y - second.y) < 20 && first.x < second.x;
    }).toBe(true);
    await app.screenshot('abs-all-books-recently-added');
  });
});

test('ABS browse: search matches narrators and series names', async ({ device, screen, nativeKeyboard, app }) => {
  await withServer(async (server) => {
    await signInToShelf(device, screen, nativeKeyboard, server);
    // Only Volume Two has this narrator.
    await search(screen, 'Other Narrator');
    await expect(screen.getByTestId('abs.book.abs-series-two').first()).toBeVisible();
    await expect(screen.getByText('1 RESULT', { exact: true })).toBeVisible();
    await app.screenshot('abs-search-narrator');
    // The list response names the series only in `seriesName`; case and accents don't matter.
    await search(screen, 'fixture sága');
    await expect(screen.getByText('5 RESULTS', { exact: true })).toBeVisible();
    for (const id of seriesOrder) {
      await screen.scrollUntilVisible(screen.getByTestId(`abs.book.${id}`).first());
    }
    await expect(screen.getByTestId('abs.book.abs-hobbit')).toBeHidden();
    await expect(screen.getByTestId('abs.book.abs-dune')).toBeHidden();
    await app.screenshot('abs-search-series');
  });
});

test('ABS detail: View in Library opens the added book', async ({ device, screen, nativeKeyboard, app }) => {
  await withServer(async (server) => {
    await signInToShelf(device, screen, nativeKeyboard, server);
    await search(screen, 'Hobbit');
    await tapVisibleCenter(screen.getByTestId('abs.book.abs-hobbit').first());
    await expect(screen.getByTestId('abs.detail.add')).toBeVisible();
    await expect(screen.getByTestId('abs.detail.viewInLibrary')).toBeHidden();
    await screen.getByTestId('abs.detail.add').tap();
    const view = screen.getByTestId('abs.detail.viewInLibrary');
    await expect(view).toBeVisible({ timeout: 30_000 });
    await app.screenshot('abs-detail-view-in-library');
    await tapVisibleCenter(view);
    await settle(2_000);
    await app.screenshot('abs-after-view-in-library-tap');
    // The Library detail must be what the tap shows, not something waiting under this screen.
    await expect(view).toBeHidden();
    await expect(screen.getByTestId('book.actions')).toBeVisible();
    await expect(screen.getByTestId('book.play')).toBeVisible();
    await screen.getByTestId('BackButton').first().tap();
    await expect(screen.getByTestId('abs.detail.viewInLibrary')).toBeVisible();
  });
});

// Two-way bookmark sync. Hobbit is two 30-second tracks, so a server time of 42 is 12 s into Part 2.

const settle = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));
const profileReads = (server: FakeAudiobookshelf) => server.requests.filter((line) => line === 'GET /api/me').length;
const calls = (server: FakeAudiobookshelf, method: 'POST' | 'PATCH' | 'DELETE') =>
  server.bookmarkCalls.filter((call) => call.method === method);
const titles = (server: FakeAudiobookshelf) => server.bookmarks('abs-hobbit').map((bookmark) => bookmark.title);

async function openServerSettings(screen: Screen) {
  await tapVisibleCenter(screen.getByTestId('settingsButton'));
  await tapVisibleCenter(screen.getByRole('button', /^Audiobookshelf Server/));
  await screen.scrollUntilVisible(screen.getByTestId('abs.settings.syncBookmarks'));
}

const syncSwitch = (screen: Screen) => screen.getByTestId('abs.settings.syncBookmarks').getByRole('switch').last();

/** Turns Sync Bookmarks on in Settings, then relaunches onto the shelf. */
async function enableBookmarkSync(device: Device, screen: Screen, server: FakeAudiobookshelf) {
  await openServerSettings(screen);
  await expect(syncSwitch(screen)).not.toBeChecked();
  await tapVisibleCenter(syncSwitch(screen));
  await expect(syncSwitch(screen)).toBeChecked();
  await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
  await screen.getByTestId('shelvesTab').tap();
  await expect(screen.getByTestId('abs.browse.search')).toBeVisible({ timeout: 30_000 });
}

async function addHobbit(screen: Screen) {
  await tapVisibleCenter(screen.getByRole('button', /^The Fixture Hobbit, by E2E Tolkien/).first());
  await screen.getByTestId('abs.detail.add').tap();
  await expect(screen.getByText('In your Library', { exact: true })).toBeVisible({ timeout: 30_000 });
}

/** Adds and plays Hobbit, then pauses a few seconds in. Returns the paused position in seconds. */
async function pauseInsideHobbit(screen: Screen): Promise<number> {
  await addAndPlayHobbit(screen);
  const scrubber = screen.getByTestId('player.scrubber');
  await expect(scrubber).toHaveValue(/^00:(0[3-9]|1\d) of 00:30$/, { timeout: 20_000 });
  await screen.getByTestId('player.playPause').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Play playback');
  return Number((await scrubber.inputValue()).match(/^00:(\d+) of /)?.[1]);
}

/**
 * The runner sometimes can't confirm that a fill reached the moment-name field (ENGINE_FAILURE, field
 * holding none, part or all of the text). Check what the field holds and refill from empty if needed.
 */
async function fillMomentName(screen: Screen, name: string) {
  const field = screen.getByTestId('moment.name');
  for (let attempt = 0; ; attempt++) {
    try {
      await field.fill(name);
    } catch (error) {
      if (attempt >= 2) throw error;
    }
    if ((await field.inputValue()) === name) return;
    if (attempt >= 2) throw new Error(`moment name field holds "${await field.inputValue()}", not "${name}"`);
    await field.clear();
  }
}

async function saveMoment(screen: Screen, name: string) {
  await screen.getByTestId('player.saveMoment').tap();
  await fillMomentName(screen, name);
  // Done stays disabled until SwiftUI applies the typed name; a tap before that is dropped.
  await expect(screen.getByTestId('moment.done').last()).toBeEnabled();
  await tapVisibleCenter(screen.getByTestId('moment.done').last());
  await expect(screen.getByTestId('moment.done')).toBeHidden();
}

/** Relaunches and opens Hobbit's moments from the Library, which also runs a sync pass. */
async function openHobbitMoments(device: Device, screen: Screen, count: number) {
  await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
  await tapVisibleCenter(screen.getByTestId('libraryTab'));
  await tapVisibleCenter(screen.getByRole('button', /The Fixture Hobbit, E2E Tolkien/).first());
  await expect(screen.getByTestId('book.play')).toBeVisible();
  const label = screen.getByText(new RegExp(`^${count} moments?$`)).first();
  await expect(label).toBeAttached({ timeout: 30_000 });
  await screen.scrollUntilVisible(label);
  await tapVisibleCenter(label);
}

async function showMoment(screen: Screen, name: string) {
  const row = screen.getByText(name, { exact: true }).first();
  await screen.scrollUntilVisible(row);
  await expect(row).toBeVisible();
  return row;
}

async function renameMoment(screen: Screen, from: string, to: string) {
  await tapVisibleCenter(await showMoment(screen, from));
  await expandSheet(screen);
  await fillMomentName(screen, to);
  await expect(screen.getByTestId('moment.done').last()).toBeEnabled();
  await tapVisibleCenter(screen.getByTestId('moment.done').last());
  await expect(screen.getByTestId('moment.done')).toBeHidden();
  await showMoment(screen, to);
}

async function deleteMoment(screen: Screen, name: string) {
  const box = await (await showMoment(screen, name)).boundingBox();
  if (!box) throw new Error('Moment row has no bounds');
  const y = box.y + box.height / 2;
  // A short swipe: past about 0.58 of the row width a quick one deletes without showing the button.
  await screen.swipe({ from: { x: 330, y }, to: { x: 200, y } });
  await tapVisibleCenter(screen.getByLabel('Delete moment').first());
  await expect(screen.getByText(name, { exact: true })).toBeHidden();
}

test('ABS bookmarks: with Sync Bookmarks off nothing is read or written', {
  timeout: 300_000,
}, async ({ device, screen, nativeKeyboard, app }) => {
  await withServer(async (server) => {
    await signInToShelf(device, screen, nativeKeyboard, server);
    server.seedBookmark('abs-hobbit', 42, 'Server Cave');
    await openServerSettings(screen);
    await expect(syncSwitch(screen)).not.toBeChecked();
    await app.screenshot('abs-sync-bookmarks-off-by-default');
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await screen.getByTestId('shelvesTab').tap();
    await pauseInsideHobbit(screen);
    await saveMoment(screen, 'Local Only Moment');
    await openHobbitMoments(device, screen, 1);
    await expect(screen.getByText('Server Cave', { exact: true })).toBeHidden();
    await renameMoment(screen, 'Local Only Moment', 'Local Only Renamed');
    await deleteMoment(screen, 'Local Only Renamed');
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await screen.getByTestId('shelvesTab').tap();
    await tapVisibleCenter(screen.getByRole('button', /^The Fixture Hobbit, by E2E Tolkien/).first());
    await expect(screen.getByTestId('abs.detail.viewInLibrary')).toBeVisible();
    // Every trigger has fired by now: add, play, create, rename, delete, launch and both details.
    await settle(5_000);
    expect(profileReads(server)).toBe(0);
    expect(server.requests.filter((line) => line.includes('/api/me/item/'))).toHaveLength(0);
    expect(server.bookmarkCalls).toHaveLength(0);
    expect(titles(server)).toEqual(['Server Cave']);
  });
});

test('ABS bookmarks: turning sync on pulls server bookmarks once and adopts a server rename', {
  timeout: 300_000,
}, async ({ device, screen, nativeKeyboard, app }) => {
  await withServer(async (server) => {
    await signInToShelf(device, screen, nativeKeyboard, server);
    server.seedBookmark('abs-hobbit', 42, 'Server Cave');
    await addHobbit(screen);
    expect(profileReads(server)).toBe(0);
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await screen.getByTestId('shelvesTab').tap();
    await enableBookmarkSync(device, screen, server);
    await expect.poll(() => profileReads(server)).toBeGreaterThan(0);

    await openHobbitMoments(device, screen, 1);
    await showMoment(screen, 'Server Cave');
    // 42 s into the book is 0:12 of the second track.
    await expect(screen.getByText(/0:12/).first()).toBeVisible();
    await app.screenshot('abs-bookmark-pulled-moment');

    // Another pass neither duplicates it nor writes it back.
    const reads = profileReads(server);
    await openHobbitMoments(device, screen, 1);
    await expect.poll(() => profileReads(server)).toBeGreaterThan(reads);
    await showMoment(screen, 'Server Cave');
    expect(server.bookmarkCalls).toHaveLength(0);

    server.seedBookmark('abs-hobbit', 42, 'Renamed On Server');
    await openHobbitMoments(device, screen, 1);
    await showMoment(screen, 'Renamed On Server');
    await expect(screen.getByText('Server Cave', { exact: true })).toBeHidden();
    expect(server.bookmarkCalls).toHaveLength(0);
    // GET /api/me carries the user's token, so it must never reach the response cache.
    assertNoCachedTokens(join(appDataPath(), 'Library', 'Caches', 'Audiobookshelf'));
  });
});

test('ABS bookmarks: a new moment is posted, a rename patches it and a delete removes it', {
  timeout: 300_000,
}, async ({ device, screen, nativeKeyboard, app }) => {
  await withServer(async (server) => {
    await signInToShelf(device, screen, nativeKeyboard, server);
    await enableBookmarkSync(device, screen, server);
    const paused = await pauseInsideHobbit(screen);
    await saveMoment(screen, 'Pushed Moment');
    await expect.poll(() => calls(server, 'POST').length).toBe(1);
    const post = calls(server, 'POST')[0];
    expect(post).toMatchObject({ itemID: 'abs-hobbit', title: 'Pushed Moment', status: 200 });
    const time = post.time as number;
    expect(Number.isInteger(time)).toBe(true);
    expect(Math.abs(time - paused)).toBeLessThanOrEqual(1);
    expect(titles(server)).toEqual(['Pushed Moment']);

    await openHobbitMoments(device, screen, 1);
    await renameMoment(screen, 'Pushed Moment', 'Pushed Renamed');
    await expect.poll(() => calls(server, 'PATCH').length).toBe(1);
    expect(calls(server, 'PATCH')[0]).toMatchObject({ time, title: 'Pushed Renamed', status: 200 });
    expect(titles(server)).toEqual(['Pushed Renamed']);
    await app.screenshot('abs-bookmark-renamed-moment');

    await deleteMoment(screen, 'Pushed Renamed');
    await expect.poll(() => calls(server, 'DELETE').length).toBe(1);
    expect(calls(server, 'DELETE')[0]).toMatchObject({ time, status: 200 });
    expect(titles(server)).toEqual([]);

    const reads = profileReads(server);
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await tapVisibleCenter(screen.getByTestId('libraryTab'));
    await tapVisibleCenter(screen.getByRole('button', /The Fixture Hobbit, E2E Tolkien/).first());
    await expect.poll(() => profileReads(server)).toBeGreaterThan(reads);
    await expect(screen.getByText('Pushed Renamed', { exact: true })).toBeHidden();
    await settle(3_000);
    expect(server.bookmarkCalls.map((call) => call.method)).toEqual(['POST', 'PATCH', 'DELETE']);
  });
});

test('ABS bookmarks: a server delete removes an untouched import and keeps renamed moments', {
  timeout: 300_000,
}, async ({ device, screen, nativeKeyboard, app }) => {
  await withServer(async (server) => {
    await signInToShelf(device, screen, nativeKeyboard, server);
    server.seedBookmark('abs-hobbit', 42, 'Server Cave');
    server.seedBookmark('abs-hobbit', 50, 'Server Ridge');
    await enableBookmarkSync(device, screen, server);
    await pauseInsideHobbit(screen);
    await saveMoment(screen, 'App Moment');
    await expect.poll(() => server.bookmarks('abs-hobbit').length).toBe(3);

    await openHobbitMoments(device, screen, 3);
    await renameMoment(screen, 'App Moment', 'App Moment Renamed');
    await expect.poll(() => titles(server)).toContain('App Moment Renamed');
    await showMoment(screen, 'Server Cave');
    await showMoment(screen, 'Server Ridge');

    // Another client deletes every bookmark. Then one imported moment is renamed here.
    for (const bookmark of server.bookmarks('abs-hobbit')) server.removeBookmark('abs-hobbit', bookmark.time);
    const posts = calls(server, 'POST').length;
    const reads = profileReads(server);
    await renameMoment(screen, 'Server Ridge', 'Kept Ridge');
    await expect.poll(() => profileReads(server)).toBeGreaterThan(reads);
    await expect(screen.getByText('Server Cave', { exact: true })).toBeHidden({ timeout: 15_000 });
    await showMoment(screen, 'Kept Ridge');
    await showMoment(screen, 'App Moment Renamed');

    await openHobbitMoments(device, screen, 2);
    await showMoment(screen, 'Kept Ridge');
    await showMoment(screen, 'App Moment Renamed');
    await app.screenshot('abs-bookmark-server-delete-keeps-renamed');
    await settle(5_000);
    // Detached moments are never pushed again.
    expect(calls(server, 'POST')).toHaveLength(posts);
    expect(calls(server, 'DELETE')).toHaveLength(0);
    expect(titles(server)).toEqual([]);
  });
});

test('ABS bookmarks: Remove from Library and adding again deletes nothing on the server', {
  timeout: 300_000,
}, async ({ device, screen, nativeKeyboard, app }) => {
  await withServer(async (server) => {
    await signInToShelf(device, screen, nativeKeyboard, server);
    server.seedBookmark('abs-hobbit', 42, 'Server Cave');
    await enableBookmarkSync(device, screen, server);
    await pauseInsideHobbit(screen);
    await saveMoment(screen, 'Pushed Moment');
    await expect.poll(() => titles(server)).toEqual(['Pushed Moment', 'Server Cave']);
    await openHobbitMoments(device, screen, 2);
    await showMoment(screen, 'Server Cave');

    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await tapVisibleCenter(screen.getByTestId('libraryTab'));
    const card = screen.getByRole('button', /The Fixture Hobbit, E2E Tolkien, .*Stream$/).first();
    await longPressVisibleTop(card);
    await screen.getByRole('button', 'Remove from Library').tap();
    await screen.getByRole('button', 'Remove from Library').last().tap();
    await expect(screen.getByText('The Fixture Hobbit').first()).toBeHidden();

    // A launch and a fresh add each run a pass over a library that no longer has the moments.
    await device.openApp(bundle, { relaunch: true, launchArguments: onServer });
    await screen.getByTestId('shelvesTab').tap();
    const reads = profileReads(server);
    await addHobbit(screen);
    await expect.poll(() => profileReads(server)).toBeGreaterThan(reads);
    await openHobbitMoments(device, screen, 2);
    await showMoment(screen, 'Pushed Moment');
    await showMoment(screen, 'Server Cave');
    await app.screenshot('abs-bookmarks-after-readd');
    await settle(3_000);
    expect(calls(server, 'DELETE')).toHaveLength(0);
    expect(calls(server, 'POST')).toHaveLength(1);
    expect(titles(server)).toEqual(['Pushed Moment', 'Server Cave']);
  });
});

test('ABS bookmarks: two moments in the same second make one bookmark', {
  timeout: 300_000,
}, async ({ device, screen, nativeKeyboard, app }) => {
  await withServer(async (server) => {
    await signInToShelf(device, screen, nativeKeyboard, server);
    await enableBookmarkSync(device, screen, server);
    await pauseInsideHobbit(screen);
    await saveMoment(screen, 'First Twin');
    await expect.poll(() => calls(server, 'POST').length).toBe(1);
    const reads = profileReads(server);
    await saveMoment(screen, 'Second Twin');
    await settle(5_000);
    expect(calls(server, 'POST')).toHaveLength(1);

    await openHobbitMoments(device, screen, 2);
    await expect.poll(() => profileReads(server)).toBeGreaterThan(reads);
    await showMoment(screen, 'First Twin');
    await showMoment(screen, 'Second Twin');
    await app.screenshot('abs-bookmarks-same-second');
    await settle(3_000);
    expect(server.bookmarkCalls.map((call) => call.method)).toEqual(['POST']);
    expect(titles(server)).toEqual(['First Twin']);
  });
});
