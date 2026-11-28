import { expect } from 'e2e';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { test, tapVisibleCenter } from './native-actions.js';
import { bundle, iosMajorVersion } from '../support/simulator.js';
import { startFakeAudiobookshelf } from '../support/fake-audiobookshelf.js';
import { openConnectSheet, signIn } from '../support/abs-signin.js';

const fixture = ['-e2e-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO',
  '-shelvesSource', 'librivox', '-e2e-fake-recap', 'The traveller reached the harbour.',
  '-resumeBacktrackSeconds', '0'];

// The card is universal: it renders for every listener. The AI recap is a layer on top of it, so
// these scenarios (which fake the recap provider) assert the card everywhere and the recap text only
// where the AI gates hold (iOS 26+, the recap setting on).
for (const scenario of ['five days', 'resume', 'dismissal persists', 'today', 'setting off', 'cached recap',
  'cached recap within tolerance']) {
  test(`welcome-back recap: ${scenario}`, async ({ app, device, screen }) => {
    const args = [...fixture, '-e2e-welcome-days', scenario === 'today' ? '0' : '5'];
    if (scenario === 'setting off') args.push('-welcomeBackRecaps', 'NO');
    if (scenario.startsWith('cached recap')) args.push('-e2e-persisted-recap', 'A cached harbour recap.');
    // Saved progress (200s) is 30s past this anchor, inside the 60-second tolerance.
    if (scenario === 'cached recap within tolerance') args.push('-e2e-persisted-recap-anchor', '170');
    await device.openApp(bundle, { relaunch: true, launchArguments: [...args, '-e2e-reset-fixture'] });
    await screen.getByTestId('book.card.E2E-Listening-Book').tap();
    if (scenario === 'today') {
      // Not away long enough: no card at all, and nothing generated.
      await expect(screen.getByTestId('welcomeBack.card')).toBeHidden();
      await expect(screen.getByTestId('welcomeBack.providerCalls')).toHaveText('0');
      await app.screenshot('welcome-back-today');
      return;
    }
    const aiRecap = scenario !== 'setting off' && iosMajorVersion() >= 26;
    await expect(screen.getByTestId('welcomeBack.card')).toBeVisible();
    await expect(screen.getByTestId('welcomeBack.elapsed')).toHaveText('You last listened 5 days ago');
    if (aiRecap) {
      await expect(screen.getByTestId('welcomeBack.text')).toHaveText(
        scenario.startsWith('cached recap') ? 'A cached harbour recap.' : 'The traveller reached the harbour.');
      await expect(screen.getByTestId('welcomeBack.providerCalls')).toHaveText(scenario.startsWith('cached recap') ? '0' : '1');
    } else {
      // Older runtimes and the recap setting off keep the card (position, moment) and drop only the recap.
      await expect(screen.getByTestId('welcomeBack.headline')).toHaveText('Where you left off');
      await expect(screen.getByTestId('welcomeBack.text')).toBeHidden();
      await expect(screen.getByTestId('welcomeBack.providerCalls')).toHaveText('0');
    }
    await app.screenshot(`welcome-back-${scenario.replaceAll(' ', '-')}`);
    if (scenario === 'resume') {
      await screen.getByTestId('welcomeBack.resume').tap();
      await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
      await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^03:[0-5]\d of 05:00$/);
      await app.screenshot('welcome-back-resumed-position');
    }
    if (scenario === 'cached recap within tolerance' && aiRecap) {
      // Opening the detail must not have discarded the saved recap: a relaunch reuses it.
      await device.openApp(bundle, { relaunch: true, launchArguments: args });
      await screen.getByTestId('book.card.E2E-Listening-Book').tap();
      await expect(screen.getByTestId('welcomeBack.text')).toHaveText('A cached harbour recap.');
      await expect(screen.getByTestId('welcomeBack.providerCalls')).toHaveText('0');
      await app.screenshot('welcome-back-cached-after-relaunch');
    }
    if (scenario === 'dismissal persists') {
      await screen.getByTestId('welcomeBack.notNow').tap();
      await expect(screen.getByTestId('welcomeBack.card')).toBeHidden();
      await device.openApp(bundle, { relaunch: true, launchArguments: args });
      await screen.getByTestId('book.card.E2E-Listening-Book').tap();
      await expect(screen.getByTestId('welcomeBack.card')).toBeHidden();
      await expect(screen.getByTestId('welcomeBack.providerCalls')).toHaveText('0');
      await app.screenshot('welcome-back-dismissed-after-relaunch');
    }
  });
}

// The universal card needs no AI, no Plus and no network. These launches leave out -e2e-fake-recap
// and the AI settings, so what shows is what every listener sees.
const universal = ['-e2e-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO',
  '-shelvesSource', 'librivox', '-e2e-welcome-days', '5'];

test('welcome-back card: every listener sees where they left off, with their own latest moment', async ({ app, device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...universal, '-e2e-reset-fixture'] });
  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await expect(screen.getByTestId('welcomeBack.card')).toBeVisible();
  await expect(screen.getByTestId('welcomeBack.elapsed')).toHaveText('You last listened 5 days ago');
  await expect(screen.getByTestId('welcomeBack.headline')).toHaveText('Where you left off');
  // Saved 200 s into chapter 1 of a 600 s book: a third of it, a few minutes left.
  await expect(screen.getByTestId('welcomeBack.position')).toContainText('E2E Chapter 1');
  await expect(screen.getByTestId('welcomeBack.position')).toContainText(/33%/);
  await expect(screen.getByTestId('welcomeBack.position')).toContainText(/left/);
  // The latest moment at or before the saved position (the fixture's second, at 60 s), with its quote.
  await expect(screen.getByTestId('welcomeBack.moment')).toContainText('E2E Second Moment');
  await expect(screen.getByTestId('welcomeBack.moment')).toContainText('Every harbour keeps a light for strangers.');
  // No recap: the text row never exists without an AI recap, and nothing is loading.
  await expect(screen.getByTestId('welcomeBack.text')).toBeHidden();
  await expect(screen.getByTestId('welcomeBack.loading')).toBeHidden();
  await expect(screen.getByTestId('welcomeBack.resume')).toBeVisible();
  await expect(screen.getByTestId('welcomeBack.notNow')).toBeVisible();
  await app.screenshot('welcome-back-universal-card');
});

test('welcome-back card: Not now hides it and stays hidden after relaunch', async ({ app, device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...universal, '-e2e-reset-fixture'] });
  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await expect(screen.getByTestId('welcomeBack.card')).toBeVisible();
  await screen.getByTestId('welcomeBack.notNow').tap();
  await expect(screen.getByTestId('welcomeBack.card')).toBeHidden();
  await device.openApp(bundle, { relaunch: true, launchArguments: universal });
  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await expect(screen.getByTestId('book.play')).toBeVisible();
  await expect(screen.getByTestId('welcomeBack.card')).toBeHidden();
  await app.screenshot('welcome-back-universal-dismissed-after-relaunch');
});

test('welcome-back card: the Welcome-back cards setting off hides it', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true,
    launchArguments: [...universal, '-welcomeBackCards', 'NO', '-e2e-reset-fixture'] });
  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await expect(screen.getByTestId('book.play')).toBeVisible();
  await expect(screen.getByTestId('welcomeBack.card')).toBeHidden();
});

test('welcome-back card: Settings → Playback → Welcome-back cards persists and hides the card', async ({ app, device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...universal, '-e2e-reset-fixture'] });
  await screen.getByTestId('settingsButton').tap();
  const toggle = screen.getByTestId('settings.welcomeBackCards').getByRole('switch').last();
  await screen.scrollUntilVisible(screen.getByTestId('settings.welcomeBackCards'));
  // On by default.
  await expect(toggle).toBeChecked();
  await tapVisibleCenter(toggle);
  await expect(toggle).not.toBeChecked();
  await app.screenshot('welcome-back-setting-off');
  await device.openApp(bundle, { relaunch: true, launchArguments: universal });
  await screen.getByTestId('settingsButton').tap();
  await screen.scrollUntilVisible(screen.getByTestId('settings.welcomeBackCards'));
  await expect(toggle).not.toBeChecked();
  await tapVisibleCenter(screen.getByRole('button', 'Done'));
  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await expect(screen.getByTestId('book.play')).toBeVisible();
  await expect(screen.getByTestId('welcomeBack.card')).toBeHidden();
});

test('welcome-back card: a streaming free book shows it too', async ({ app, device, screen }) => {
  await device.openApp(bundle, { relaunch: true,
    launchArguments: [...universal, '-e2e-welcome-streaming', '-e2e-reset-fixture'] });
  // The library opens on Favorites; the streaming book isn't one.
  await screen.getByTestId('libraryTab').tap();
  await screen.scrollUntilVisible(screen.getByTestId('book.card.E2E-Streaming-Book'));
  await screen.getByTestId('book.card.E2E-Streaming-Book').tap();
  await expect(screen.getByTestId('welcomeBack.card')).toBeVisible();
  await expect(screen.getByTestId('welcomeBack.elapsed')).toHaveText('You last listened 5 days ago');
  await expect(screen.getByTestId('welcomeBack.headline')).toHaveText('Where you left off');
  await expect(screen.getByTestId('welcomeBack.position')).toContainText('E2E Stream Chapter 1');
  // The streaming book has no saved moments.
  await expect(screen.getByTestId('welcomeBack.moment')).toBeHidden();
  await expect(screen.getByTestId('welcomeBack.text')).toBeHidden();
  await app.screenshot('welcome-back-streaming-book');
});

// A streaming-only Audiobookshelf book can't resume without its server, so the card hides while
// the detail view is offline. The fixture is offline unless -e2e-online is passed, and "online"
// also needs a reachable server: the detail view's own item fetch decides, so this signs in to the
// fake server first. Neither launch taps Resume (the track URL points at the refusing port 9).
test('welcome-back card: a streaming server book hides it offline and shows it online', async ({ app, device, screen, nativeKeyboard }) => {
  const server = await startFakeAudiobookshelf();
  try {
    const base = ['-e2e-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO',
      '-shelvesSource', 'librivox', '-e2e-welcome-days', '5', '-e2e-welcome-server-book'];
    const openServerBook = async () => {
      await screen.getByTestId('libraryTab').tap();
      await screen.scrollUntilVisible(screen.getByTestId('book.card.E2E-Server-Book'));
      await screen.getByTestId('book.card.E2E-Server-Book').tap();
      await expect(screen.getByTestId('book.play')).toBeVisible();
    };
    // Sign in to the fake server; the login lives in the Keychain across the relaunches below.
    await device.openApp(bundle, { relaunch: true, launchArguments: [...base, '-e2e-online', '-e2e-reset-fixture'] });
    await openConnectSheet(screen);
    await signIn(screen, nativeKeyboard, server.serverURL);
    await expect(screen.getByTestId('abs.browse')).toBeVisible({ timeout: 30_000 });

    // Offline (no -e2e-online): hidden from the first frame, with the detail itself loaded.
    await device.openApp(bundle, { relaunch: true, launchArguments: base });
    await openServerBook();
    await expect(screen.getByTestId('welcomeBack.card')).toBeHidden();
    await app.screenshot('welcome-back-server-book-offline');

    // Online and signed in: the detail's item fetch reaches the server, and the card shows.
    server.requests.length = 0;
    await device.openApp(bundle, { relaunch: true, launchArguments: [...base, '-e2e-online'] });
    await openServerBook();
    await expect.poll(() => server.requests.some((request) => request.startsWith('GET /api/items/abs-hobbit')),
      { timeout: 30_000 }).toBe(true);
    await expect(screen.getByTestId('welcomeBack.card')).toBeVisible();
    await expect(screen.getByTestId('welcomeBack.elapsed')).toHaveText('You last listened 5 days ago');
    // The server logs a request before answering, so give the app time to handle the response:
    // a fetch that resolved as offline (failure or cached answer) would hide the card meanwhile.
    await new Promise((resolve) => setTimeout(resolve, 3_000));
    await expect(screen.getByTestId('welcomeBack.card')).toBeVisible();
    await app.screenshot('welcome-back-server-book-online');
  } finally { await server.close(); }
});

test('welcome-back card: Resume applies the On Resume rewind', async ({ app, device, screen }) => {
  // No -resumeBacktrackSeconds: the default 60 s Smart Rewind runs. Saved at 200 s, so playback
  // starts near 140 s (02:20) and not at the saved 200 s (03:20).
  await device.openApp(bundle, { relaunch: true, launchArguments: [...universal, '-e2e-reset-fixture'] });
  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await screen.getByTestId('welcomeBack.resume').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^02:[0-5]\d of 05:00$/);
  await app.screenshot('welcome-back-resumed-with-rewind');
});

// Opt in: needs Apple Intelligence on the host Mac (simulators use its model). Passages come from
// E2E_AI_CORPUS (a JSON array of {id, book, recap}) filtered by E2E_AI_IDS, or one built-in
// passage. E2E_AI_RESULTS receives each headline and recap the real model wrote.
test('welcome-back recap: the on-device model recaps fiction passages', {
  timeout: 1_800_000,
  skip: process.env.E2E_REAL_MODEL === '1' ? false : 'Set E2E_REAL_MODEL=1 to exercise the on-device model',
}, async ({ app, device, screen }) => {
  expect(iosMajorVersion(), 'the on-device model needs iOS 26 or later').toBeGreaterThanOrEqual(26);
  type Passage = { id: string; book: string; recap: string };
  const ids = (process.env.E2E_AI_IDS ?? '').split(',').filter(Boolean);
  const corpus: Passage[] = process.env.E2E_AI_CORPUS
    ? (JSON.parse(readFileSync(process.env.E2E_AI_CORPUS, 'utf8')) as Passage[]).filter((p) => !ids.length || ids.includes(p.id))
    : [{ id: 'harbour', book: 'Fixture', recap: 'The storm broke over the harbour at midnight, and nobody in the town slept. '
      + 'Ariadne climbed the lighthouse stairs with the lantern. "They will see it now," she told her brother Tomas, '
      + 'who had followed her up in the dark. Far out, a ship turned toward the light.' }];
  // The app reads transcript files straight from the host; keep them outside the repo.
  const dir = '/private/tmp/unpaged-e2e-recap';
  mkdirSync(dir, { recursive: true });
  const results: { id: string; headline: string; recap: string }[] = [];
  for (const passage of corpus) {
    const file = `${dir}/${passage.id}.txt`;
    writeFileSync(file, passage.recap);
    // A reset per passage, so the previous passage's stored recap is never reused.
    await device.openApp(bundle, { relaunch: true, launchArguments: ['-e2e-fixture', '-onboardingComplete', 'YES',
      '-startOnFreeBooks', 'NO', '-shelvesSource', 'librivox', '-resumeBacktrackSeconds', '0',
      '-e2e-welcome-days', '5', '-e2e-transcript-file', file, '-e2e-reset-fixture'] });
    await screen.getByTestId('book.card.E2E-Listening-Book').tap();
    await expect(screen.getByTestId('welcomeBack.text')).toBeVisible({ timeout: 60_000 });
    const headline = (await screen.getByTestId('welcomeBack.headline').textContent()) ?? '';
    const recap = (await screen.getByTestId('welcomeBack.text').textContent()) ?? '';
    results.push({ id: passage.id, headline, recap });
    if (results.length === 1) await app.screenshot('welcome-back-real-model');
  }
  if (process.env.E2E_AI_RESULTS) writeFileSync(process.env.E2E_AI_RESULTS, JSON.stringify(results, null, 1));
  for (const result of results) {
    expect(result.recap.length, `${result.id} recap`).toBeGreaterThan(20);
    expect(result.recap).not.toMatch(/^(I'm sorry|I cannot|I can't)/i);
    // Seen on the real model: a recap that echoed a transcript opening mid-sentence in lowercase.
    expect(result.recap, `${result.id} recap`).not.toMatch(/^\p{Ll}/u);
    expect(result.headline, `${result.id} headline`).not.toMatch(/\s(and|or|of|at|in|on|to|with|near|the|a)$/i);
  }
});
