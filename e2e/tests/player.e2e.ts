import { expect, type Screen } from 'e2e';
import { copyFileSync, mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test, tapVisibleCenter } from './native-actions.js';
import { appDataPath, bundle } from '../support/simulator.js';
import { createAgentDeviceClient } from 'agent-device';
import { NATIVE_WORKER_SESSION } from '../session.js';
import { setTimeout as delay } from 'node:timers/promises';

const fixture = ['-e2e-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO', '-shelvesSource', 'librivox'];

async function openListeningBookPaused(screen: Screen) {
  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await screen.getByTestId('book.play').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Play playback');
}

test('dragging the scrubber seeks, and VoiceOver reads the new position', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture'] });
  await openListeningBookPaused(screen);
  const scrubber = screen.getByTestId('player.scrubber');
  await expect(scrubber).toHaveValue(/^00:0\d of 05:00$/);
  const box = await scrubber.boundingBox();
  if (!box) throw new Error('Scrubber has no bounds');
  const y = box.y + box.height * 0.75;
  // A horizontal drag at the track's own height is full-speed scrubbing: a half-track drag
  // from 10% lands near the middle of 5:00 (the thumb follows the finger's travel).
  await screen.swipe({ from: { x: box.x + box.width * 0.1, y }, to: { x: box.x + box.width * 0.6, y } });
  await expect(scrubber).toHaveValue(/^(02:[0-5]\d|03:[0-1]\d) of 05:00$/);
  // The seek commits to the player: resuming continues from the new position.
  await screen.getByTestId('player.playPause').tap();
  await screen.getByTestId('player.playPause').tap();
  await expect(scrubber).toHaveValue(/^(02:[0-5]\d|03:[0-2]\d) of 05:00$/);
});

test('the sleep timer pauses playback when it expires', async ({ device, screen }) => {
  // DEBUG-only: every timer choice lasts 4 seconds in this launch.
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture', '-e2e-sleep-timer-seconds', '4'] });
  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await screen.getByTestId('book.play').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.sleep').tap();
  await screen.getByRole('button', '15 minutes').tap();
  await expect(screen.getByTestId('player.sleep')).not.toContainText('Sleep Timer');
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Play playback', { timeout: 15_000 });
  await expect(screen.getByTestId('player.sleep')).toContainText('Sleep Timer');
});

test('a custom sleep duration arms from the sheet, and Cancel turns the timer off', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture'] });
  await openListeningBookPaused(screen);
  await screen.getByTestId('player.sleep').tap();
  // A reset run has no remembered choice, so the Last used chip stays hidden.
  await expect(screen.getByTestId('player.sleep.lastUsed')).toBeHidden();
  await screen.getByTestId('player.sleep.custom').tap();
  const readout = screen.getByTestId('player.sleep.custom.readout');
  await expect(readout).toHaveText('20 min');
  await screen.getByTestId('player.sleep.custom.increment').tap();
  await expect(readout).toHaveText('21 min');
  await screen.getByTestId('player.sleep.custom.decrement').tap();
  await screen.getByTestId('player.sleep.custom.decrement').tap();
  await expect(readout).toHaveText('19 min');
  const start = screen.getByTestId('player.sleep.custom.start');
  await screen.scrollUntilVisible(start);
  await start.tap();
  // Start dismisses the sheet, and the quick action counts down from 19 minutes.
  await expect(start).toBeHidden();
  await expect(screen.getByTestId('player.sleep')).toContainText(/18:[3-5]\d|19:00/);

  await screen.getByTestId('player.sleep').tap();
  await expect(screen.getByTestId('player.sleep.remaining')).toHaveText(/^(18:[3-5]\d|19:00)$/);
  await screen.getByTestId('player.sleep.off').tap();
  // Cancel keeps the sheet open and removes the running-timer card.
  await expect(screen.getByTestId('player.sleep.off')).toBeHidden();
  await screen.getByTestId('sleep.done').tap();
  await expect(screen.getByTestId('player.sleep')).toContainText('Sleep Timer');
});

test('+5 min moves a running sleep timer\'s end later', async ({ device, screen }) => {
  // DEBUG-only: every timer choice, and every extend, lasts 600 seconds in this launch.
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture', '-e2e-sleep-timer-seconds', '600'] });
  await openListeningBookPaused(screen);
  await screen.getByTestId('player.sleep').tap();
  await screen.getByRole('button', '15 minutes').tap();
  await expect(screen.getByTestId('player.sleep')).toContainText(/9:[3-5]\d|10:00/);
  await screen.getByTestId('player.sleep').tap();
  const remaining = screen.getByTestId('player.sleep.remaining');
  await expect(remaining).toHaveText(/^(9:[3-5]\d|10:00)$/);
  await screen.getByTestId('player.sleep.extend5').tap();
  // The extend adds the compressed 600 s to the time left, and the sheet stays open.
  await expect(remaining).toHaveText(/^(19:[3-5]\d|20:00)$/);
  await expect(screen.getByTestId('player.sleep.extend5')).toBeVisible();
  await screen.getByTestId('sleep.done').tap();
  await expect(screen.getByTestId('player.sleep')).toContainText(/19:[3-5]\d|20:00/);
});

function scrubberSeconds(value: string) {
  const match = value.match(/^(\d+):(\d\d) of /);
  if (!match) throw new Error(`Unexpected scrubber value: ${value}`);
  return Number(match[1]) * 60 + Number(match[2]);
}

test('a minute timer that runs out steps back 30 seconds from where it stopped', async ({ device, screen }) => {
  // DEBUG-only: the timer lasts 4 seconds. The rewind is the shipping default (30 s, key unset).
  await device.openApp(bundle, {
    relaunch: true,
    launchArguments: [...fixture, '-e2e-reset-fixture', '-e2e-sleep-timer-seconds', '4', '-skipForwardSeconds', '60'],
  });
  await openListeningBookPaused(screen);
  const scrubber = screen.getByTestId('player.scrubber');
  const playPause = screen.getByTestId('player.playPause');
  await screen.getByLabel('Skip forward').first().tap();
  await screen.getByLabel('Skip forward').first().tap();
  await expect(scrubber).toHaveValue(/^02:0\d of 05:00$/);
  const before = scrubberSeconds(await scrubber.inputValue());

  const started = Date.now();
  await playPause.tap();
  await expect(playPause).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.sleep').tap();
  await screen.getByRole('button', '15 minutes').tap();
  await expect(playPause).toHaveAccessibleName('Play playback', { timeout: 15_000 });
  const elapsed = (Date.now() - started) / 1_000;
  await expect(screen.getByTestId('player.sleep')).toContainText('Sleep Timer');

  // At least the 4 s timer played, at most the wall-clock time since Play; then 30 s back.
  await expect.poll(async () => scrubberSeconds(await scrubber.inputValue()), { timeout: 5_000 }).toBeLessThan(before);
  const after = scrubberSeconds(await scrubber.inputValue());
  expect(after).toBeGreaterThanOrEqual(before + 4 - 30 - 1);
  expect(after).toBeLessThanOrEqual(before + Math.ceil(elapsed) - 30 + 1);
  await expect(screen.getByTestId('player.title')).toHaveText('E2E Chapter 1');
  // The rewound position is saved, not just shown: it survives a relaunch. A zero break keeps
  // Smart Rewind out of it, so an unsaved rewind can't hide behind the resume rewind.
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-smart-rewind-elapsed', '0'] });
  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await screen.getByTestId('book.play').tap();
  await expect(playPause).toHaveAccessibleName('Pause playback');
  await playPause.tap();
  const resumed = scrubberSeconds(await scrubber.inputValue());
  expect(resumed).toBeGreaterThanOrEqual(after - 1);
  expect(resumed).toBeLessThanOrEqual(after + 4);
});

test('the Last used chip re-arms the previous choice after relaunch', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture'] });
  await openListeningBookPaused(screen);
  await screen.getByTestId('player.sleep').tap();
  await screen.getByRole('button', '30 minutes').tap();
  await expect(screen.getByTestId('player.sleep')).toContainText(/29:[3-5]\d|30:00/);

  // The timer ends with the process; the remembered choice does not.
  await device.openApp(bundle, { relaunch: true, launchArguments: fixture });
  await openListeningBookPaused(screen);
  await expect(screen.getByTestId('player.sleep')).toContainText('Sleep Timer');
  await screen.getByTestId('player.sleep').tap();
  const chip = screen.getByTestId('player.sleep.lastUsed');
  await expect(chip).toHaveAccessibleName('Last used: 30 min');
  await chip.tap();
  await expect(chip).toBeHidden();
  await expect(screen.getByTestId('player.sleep')).toContainText(/29:[3-5]\d|30:00/);
});

test('a chosen playback speed is remembered for the book after relaunch', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture'] });
  await openListeningBookPaused(screen);
  await screen.getByTestId('player.speed').tap();
  await screen.getByRole('button', /^1[.,]5×$/).tap();
  await expect(screen.getByTestId('player.speed')).toContainText(/1[.,]5/);
  await device.openApp(bundle, { relaunch: true, launchArguments: fixture });
  await openListeningBookPaused(screen);
  await expect(screen.getByTestId('player.speed')).toContainText(/1[.,]5/);
});

test('the mini player shows the book, toggles playback and reopens the player', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture'] });
  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await screen.getByTestId('book.play').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByRole('button', 'Close player').tap();
  await expect(screen.getByTestId('miniPlayer.title')).toHaveText('E2E The Listening Book');
  await expect(screen.getByText('E2E Chapter 1').first()).toBeVisible();
  await expect(screen.getByTestId('miniPlayer.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('miniPlayer.playPause').tap();
  await expect(screen.getByTestId('miniPlayer.playPause')).toHaveAccessibleName('Play playback');
  await tapVisibleCenter(screen.getByTestId('miniPlayer.title'));
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Play playback');
});

test('renaming a single-track book renames what the player and mini player show', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture'] });
  await screen.getByTestId('libraryTab').tap();
  await screen.getByTestId('book.card.E2E-Another-Book').longPress();
  await screen.getByRole('button', 'Edit Details').tap();
  await screen.getByPlaceholder('Book title').fill('E2E Renamed Single');
  await screen.getByRole('button', 'Save').tap();
  await screen.getByTestId('book.card.E2E-Another-Book').tap();
  await screen.getByTestId('book.play').tap();
  // Single-track books show the renamable book title, not the file's chapter metadata.
  await expect(screen.getByTestId('player.title')).toHaveText('E2E Renamed Single');
  await expect(screen.getByText('E2E Another Chapter')).toBeHidden();
  await screen.getByRole('button', 'Close player').tap();
  await expect(screen.getByTestId('miniPlayer.title')).toHaveText('E2E Renamed Single');
  await expect(screen.getByText('E2E Another Chapter')).toBeHidden();
});

async function choose(screen: Screen, picker: string, option: string) {
  await screen.scrollUntilVisible(screen.getByTestId(`settings.picker.${picker}`));
  await tapVisibleCenter(screen.getByTestId(`settings.picker.${picker}`));
  await screen.scrollUntilVisible(screen.getByRole('button', option));
  await tapVisibleCenter(screen.getByRole('button', option));
  await expect(screen.getByTestId(`settings.picker.${picker}`)).toContainText(option);
}

test('skip buttons and the resume offset follow Settings, and the library menu resumes the book', {
  timeout: 300_000,
}, async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture'] });
  await screen.getByTestId('settingsButton').tap();
  await choose(screen, 'Skip Forward', '45 seconds');
  await choose(screen, 'Skip Backward', '15 seconds');
  await choose(screen, 'On Resume', 'Resume 15 seconds earlier');
  await tapVisibleCenter(screen.getByRole('button', 'Done'));

  await openListeningBookPaused(screen);
  const scrubber = screen.getByTestId('player.scrubber');
  await screen.getByLabel('Skip forward').first().tap();
  await screen.getByLabel('Skip forward').first().tap();
  await expect(scrubber).toHaveValue(/^01:3\d of 05:00$/);
  await screen.getByLabel('Skip backward').first().tap();
  await expect(scrubber).toHaveValue(/^01:[12]\d of 05:00$/);
  // Playing and pausing again saves the position.
  await screen.getByTestId('player.playPause').tap();
  await screen.getByTestId('player.playPause').tap();
  await expect(scrubber).toHaveValue(/^01:[12]\d of 05:00$/);

  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-smart-rewind-elapsed', '600'] });
  await screen.getByTestId('libraryTab').tap();
  await screen.getByTestId('book.card.E2E-Listening-Book').longPress();
  await screen.getByRole('button', 'Resume').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();
  // A long break (>= 5 min) rewinds the full 15 seconds from the saved position.
  await expect(scrubber).toHaveValue(/^01:0\d of 05:00$/);

  // A short break (< 30 s) resumes in place with no rewind.
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-smart-rewind-elapsed', '10'] });
  await screen.getByTestId('libraryTab').tap();
  await screen.getByTestId('book.card.E2E-Listening-Book').longPress();
  await screen.getByRole('button', 'Resume').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();
  await expect(scrubber).toHaveValue(/^01:0\d of 05:00$/);

  // A medium break (30 s ..< 5 min) rewinds min(15, 10) = 10 seconds.
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-smart-rewind-elapsed', '60'] });
  await screen.getByTestId('libraryTab').tap();
  await screen.getByTestId('book.card.E2E-Listening-Book').longPress();
  await screen.getByRole('button', 'Resume').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();
  await expect(scrubber).toHaveValue(/^00:(4\d|5\d) of 05:00$/);
});

test('the chapter list marks the current chapter and jumps to another', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture'] });
  await openListeningBookPaused(screen);
  await screen.getByTestId('player.chapters').tap();
  await expect(screen.getByTestId('chapters.row.0')).toBeSelected();
  await expect(screen.getByTestId('chapters.row.1')).toHaveAccessibleName('Chapter 2, E2E Chapter 2');
  await screen.getByTestId('chapters.row.1').tap();
  await expect(screen.getByTestId('player.title')).toHaveText('E2E Chapter 2');
  await screen.getByTestId('player.chapters').tap();
  await expect(screen.getByTestId('chapters.row.1')).toBeSelected();
  await screen.getByRole('button', 'Done').tap();
});

test('an imported M4B shows its embedded chapters and plays from the chosen one', {
  timeout: 300_000,
}, async ({ device, screen }) => {
  // A reset launch empties the fixture folder, so wait for launch to finish before copying the file.
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture'] });
  await expect(screen.getByTestId('importButton')).toBeVisible();
  const m4b = fileURLToPath(new URL('../../PagelessTests/Fixtures/chaptered.m4b', import.meta.url));
  copyFileSync(m4b, join(appDataPath(), 'Library', 'Application Support', 'E2EFixtures', 'chaptered.m4b'));
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-import', '-e2e-import-file', 'chaptered.m4b'] });
  await screen.getByTestId('importButton').tap();
  await screen.getByPlaceholder('Title').fill('E2E Chaptered Book');
  await screen.getByRole('button', 'Save').tap();
  await screen.getByTestId('libraryTab').tap();
  await tapVisibleCenter(screen.getByText('E2E Chaptered Book').first());
  await screen.getByTestId('book.play').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();

  // One file, three chapter markers: the list comes from the M4B itself.
  await screen.getByTestId('player.chapters').tap();
  await expect(screen.getByTestId('chapters.row.0')).toHaveAccessibleName('Chapter 1, Opening');
  await expect(screen.getByTestId('chapters.row.1')).toHaveAccessibleName('Chapter 2, The Middle');
  await expect(screen.getByTestId('chapters.row.2')).toHaveAccessibleName('Chapter 3, Ending');
  await screen.getByTestId('chapters.row.1').tap();
  await expect(screen.getByTestId('player.currentChapter')).toHaveAccessibleName('Chapter: The Middle');
  await expect(screen.getByTestId('player.title')).toHaveText('E2E Chaptered Book');
});

async function saveChapterSleepEvidence(name: string) {
  const directory = fileURLToPath(new URL('../.e2e/chapter-sleep/', import.meta.url));
  mkdirSync(directory, { recursive: true });
  const snapshot = await createAgentDeviceClient({ session: NATIVE_WORKER_SESSION }).capture.snapshot();
  writeFileSync(join(directory, `${name}.json`), JSON.stringify(snapshot, null, 2));
}

async function openChapteredSleepBook(device: { openApp: (bundle: string, options: { relaunch: boolean; launchArguments: string[] }) => Promise<unknown> }, screen: Screen) {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture'] });
  await expect(screen.getByTestId('importButton')).toBeVisible();
  copyFileSync(fileURLToPath(new URL('../../PagelessTests/Fixtures/chaptered.m4b', import.meta.url)),
    join(appDataPath(), 'Library', 'Application Support', 'E2EFixtures', 'chaptered.m4b'));
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-import', '-e2e-import-file', 'chaptered.m4b', '-skipForwardSeconds', '2'] });
  await screen.getByTestId('importButton').tap();
  await screen.getByPlaceholder('Title').fill('E2E Chapter Sleep');
  await screen.getByRole('button', 'Save').tap();
  await screen.getByTestId('libraryTab').tap();
  await tapVisibleCenter(screen.getByText('E2E Chapter Sleep').first());
  await screen.getByTestId('book.play').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();
  await screen.getByTestId('player.chapters').tap();
  await expect(screen.getByTestId('chapters.row.2')).toHaveAccessibleName('Chapter 3, Ending');
  await screen.getByTestId('chapters.row.0').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();
  await screen.getByLabel('Skip backward').first().tap();
  await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:00 of 00:12$/);
}

async function armChapterSleep(screen: Screen) {
  await screen.getByTestId('player.sleep').tap();
  await screen.getByTestId('player.sleep.endOfChapter').tap();
  await expect(screen.getByTestId('player.sleep')).toContainText('End of chapter');
}

test('chapter sleep stops at the embedded chapter boundary', async ({ device, screen }) => {
  await openChapteredSleepBook(device, screen);
  await screen.getByLabel('Skip forward').first().tap();
  await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:0[2-3] of 00:12$/);
  await armChapterSleep(screen);
  await screen.getByTestId('player.playPause').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Play playback', { timeout: 15_000 });
  await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:0[3-5] of 00:12$/);
  await expect(screen.getByTestId('player.sleep')).toContainText('Sleep Timer');
  await delay(1_500);
  await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:0[3-5] of 00:12$/);
  await saveChapterSleepEvidence('embedded-boundary');
});

test('chapter sleep retargets after a chapter jump', async ({ device, screen }) => {
  await openChapteredSleepBook(device, screen);
  await armChapterSleep(screen);
  await screen.getByTestId('player.chapters').tap();
  await screen.getByTestId('chapters.row.1').tap();
  await expect(screen.getByTestId('player.currentChapter')).toHaveAccessibleName('Chapter: The Middle');
  await screen.getByTestId('player.playPause').tap();
  await expect(screen.getByTestId('player.sleep')).toContainText('End of chapter');
  await screen.getByLabel('Skip forward').first().tap();
  await screen.getByTestId('player.playPause').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Play playback', { timeout: 15_000 });
  await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:(08|09|10) of 00:12$/);
  await saveChapterSleepEvidence('retargeted-boundary');
});

test('chapter sleep stops at a track end, and Play continues with the next file', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture', '-skipForwardSeconds', '15'] });
  await openListeningBookPaused(screen);
  for (let i = 0; i < 19; i++) await screen.getByLabel('Skip forward').first().tap();
  await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^04:4[5-9] of 05:00$/);
  await armChapterSleep(screen);
  await screen.getByTestId('player.playPause').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Play playback', { timeout: 25_000 });
  await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^(04:59|05:00) of 05:00$/);
  await expect(screen.getByTestId('player.title')).toHaveText('E2E Chapter 1');
  await screen.getByTestId('player.chapters').tap();
  await expect(screen.getByTestId('chapters.row.0')).toBeSelected();
  await saveChapterSleepEvidence('track-boundary');
  // Play after a track-end expiry continues with the next file, not the ended item.
  await screen.getByRole('button', 'Done').tap();
  await expect(screen.getByTestId('player.title')).toHaveText('E2E Chapter 1');
  await screen.getByTestId('player.playPause').tap();
  await expect(screen.getByTestId('player.title')).toHaveText('E2E Chapter 2', { timeout: 10_000 });
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:0[1-9] of /, { timeout: 10_000 });
});

/**
 * The speed sheet's controls sit in a plain stack under the sheet's full-height Toolbar node, so
 * the runner's hit test reports them covered. The sheet draws nothing over them; press at the
 * control's current bounds instead.
 */
async function pressSpeedControl(target: ReturnType<Screen['getByTestId']>) {
  await expect(target).toBeVisible();
  const box = await target.boundingBox();
  if (!box || box.width <= 0 || box.height <= 0) throw new Error('Speed control has no actionable bounds');
  await createAgentDeviceClient({ session: NATIVE_WORKER_SESSION })
    .interactions.press({ x: box.x + box.width / 2, y: box.y + box.height / 2 });
}

test('fine-tuned playback speed persists across relaunch and adjusts remaining time', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture'] });
  await openListeningBookPaused(screen);
  // Multi-file book has one chapter per file, so the chapter scrubber toggle stays hidden.
  await expect(screen.getByTestId('player.scrubberScope')).toBeHidden();

  await screen.getByTestId('player.speed').tap();
  await screen.getByTestId('player.speed.custom').tap();
  await delay(500);
  await expect(screen.getByTestId('speed.readout')).toHaveText(/^1×$/);
  await pressSpeedControl(screen.getByTestId('speed.preset.150'));
  await pressSpeedControl(screen.getByTestId('speed.increment'));
  await expect(screen.getByTestId('speed.readout')).toHaveText(/^1[.,]55×$/);
  await expect(screen.getByTestId('speed.remaining')).toContainText(/1[.,]55×/);
  await pressSpeedControl(screen.getByRole('button', 'Done'));

  await expect(screen.getByTestId('player.speed')).toContainText(/1[.,]55/);
  await screen.getByRole('button', 'Close player').tap();
  await expect(screen.getByTestId('book.progressSummary')).toContainText(/left at 1[.,]55×/);

  await device.openApp(bundle, { relaunch: true, launchArguments: fixture });
  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await expect(screen.getByTestId('book.progressSummary')).toContainText(/left at 1[.,]55×/);
  await screen.getByTestId('book.play').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();
  await expect(screen.getByTestId('player.speed')).toContainText(/1[.,]55/);
});

test('dragging the fine-tune speed slider thumb updates and persists the rate', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture'] });
  await openListeningBookPaused(screen);

  await screen.getByTestId('player.speed').tap();
  await screen.getByTestId('player.speed.custom').tap();
  await delay(500);
  await expect(screen.getByTestId('speed.readout')).toHaveText(/^1×$/);

  const slider = screen.getByTestId('speed.slider');
  const box = await slider.boundingBox();
  if (!box) throw new Error('Speed slider has no bounds');

  // At 1.0x within 0.5...3.0, progress = (1.0 - 0.5) / (3.0 - 0.5) = 0.2.
  const thumbSize = 24;
  const inset = thumbSize / 2;
  const span = box.width - thumbSize;
  const thumbX = box.x + inset + 0.2 * span;
  const thumbY = box.y + box.height / 2;

  const client = createAgentDeviceClient({ session: NATIVE_WORKER_SESSION });
  await client.interactions.pan({
    x: thumbX,
    y: thumbY,
    dx: Math.round(span * 0.35),
    dy: 0,
    durationMs: 400,
  });

  const readout = screen.getByTestId('speed.readout');
  await expect(readout).not.toHaveText(/^1×$/);
  const persistedRate = (await readout.textContent())?.trim();
  if (!persistedRate || /^1×$/.test(persistedRate)) {
    throw new Error(`Expected updated speed readout, got ${JSON.stringify(persistedRate)}`);
  }

  await pressSpeedControl(screen.getByRole('button', 'Done'));
  await device.openApp(bundle, { relaunch: true, launchArguments: fixture });
  await openListeningBookPaused(screen);
  await screen.getByTestId('player.speed').tap();
  await screen.getByTestId('player.speed.custom').tap();
  await delay(500);
  await expect(screen.getByTestId('speed.readout')).toHaveText(persistedRate);
});

test('single-file chaptered book toggles scrubber between full book and current chapter', {
  timeout: 300_000,
}, async ({ device, screen }) => {
  await openChapteredSleepBook(device, screen);
  // Default scope is the full file (12s); the toggle pill offers chapter-scoped scrubbing.
  await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:00 of 00:12$/);
  await expect(screen.getByTestId('player.scrubberScope')).toContainText('Full Book');

  await screen.getByTestId('player.scrubberScope').tap();
  await expect(screen.getByTestId('player.scrubberScope')).toContainText('Chapter');
  await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:00 of 00:04$/);

  // Jumping to Chapter 2 keeps chapter-relative bounds (00:00 of 00:05 instead of 00:04 of 00:12).
  await screen.getByTestId('player.chapters').tap();
  await screen.getByTestId('chapters.row.1').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();
  await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:0[0-2] of 00:05$/);

  // Toggling back returns to file-wide timestamps.
  await screen.getByTestId('player.scrubberScope').tap();
  await expect(screen.getByTestId('player.scrubberScope')).toContainText('Full Book');
  await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:0[4-6] of 00:12$/);
});

test('skip backward crosses from track 2 into the end of track 1', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture'] });
  await openListeningBookPaused(screen);
  await screen.getByTestId('player.chapters').tap();
  await screen.getByTestId('chapters.row.1').tap();
  await expect(screen.getByTestId('player.title')).toHaveText('E2E Chapter 2');
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();
  await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:0\d of 05:00$/);

  await screen.getByLabel('Skip backward').first().tap();
  await expect(screen.getByTestId('player.title')).toHaveText('E2E Chapter 1');
  await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^04:[23]\d of 05:00$/);
});

test('undo jump pill restores position after scrubbing and chapter jumps', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture'] });
  await openListeningBookPaused(screen);
  const scrubber = screen.getByTestId('player.scrubber');
  await expect(scrubber).toHaveValue(/^00:0\d of 05:00$/);

  const box = await scrubber.boundingBox();
  if (!box) throw new Error('Scrubber has no bounds');
  const y = box.y + box.height * 0.75;
  await screen.swipe({ from: { x: box.x + box.width * 0.1, y }, to: { x: box.x + box.width * 0.6, y } });
  await expect(scrubber).toHaveValue(/^(02:[1-5]\d|03:[01]\d) of 05:00$/);

  const undoPill = screen.getByTestId('player.undoJump');
  await expect(undoPill).toBeVisible();
  await expect(undoPill).toContainText(/Back to 00:0\d/);
  await undoPill.tap();
  await expect(scrubber).toHaveValue(/^00:0\d of 05:00$/);
  await expect(undoPill).toBeHidden();

  await screen.getByTestId('player.chapters').tap();
  await screen.getByTestId('chapters.row.1').tap();
  await expect(screen.getByTestId('player.title')).toHaveText('E2E Chapter 2');
  await expect(undoPill).toBeVisible();
  await expect(undoPill).toContainText(/Back to E2E Chapter 1/);
  await undoPill.tap();
  await expect(screen.getByTestId('player.title')).toHaveText('E2E Chapter 1');
  await expect(undoPill).toBeHidden();
});

test('whole-book remaining line and chapter list duration halve at 2x speed', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture'] });
  await openListeningBookPaused(screen);

  const remaining = screen.getByTestId('player.bookRemaining');
  await expect(remaining).toHaveText(/^0% · (9|10)m left$/);

  await screen.getByTestId('player.chapters').tap();
  await expect(screen.getByText('05:00').first()).toBeVisible();
  await screen.getByRole('button', 'Done').tap();

  await screen.getByTestId('player.speed').tap();
  await screen.getByRole('button', /^2([.,]0)?×$/).tap();
  await expect(remaining).toHaveText(/^0% · [45]m left$/);

  await screen.getByTestId('player.chapters').tap();
  await expect(screen.getByText('02:30').first()).toBeVisible();
  await screen.getByRole('button', 'Done').tap();
});
