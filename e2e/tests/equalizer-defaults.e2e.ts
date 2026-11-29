import { expect, type Screen } from 'e2e';
import { createAgentDeviceClient } from 'agent-device';
import { setTimeout as delay } from 'node:timers/promises';
import { NATIVE_WORKER_SESSION } from '../session.js';
import { test, tapVisibleCenter, expandEqualizerSheet } from './native-actions.js';
import { bundle } from '../support/simulator.js';

// Slice 06: Volume Boost, Mono Audio and Loudness Leveling work with the EQ switch off, and the
// global speed/EQ defaults seed new books or rewrite every book. The DSP itself is covered by the
// unit tests; these flows prove what a person can reach and what survives a relaunch.
const fixture = ['-e2e-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO', '-shelvesSource', 'librivox'];
const reset = [...fixture, '-e2e-reset-fixture'];
// `-e2e-import` hands the import button the generated WAV, so a book is created through the real
// import pipeline (a production creation site that seeds the defaults).
const withImport = (args: string[]) => [...args, '-e2e-import'];

type TestId = ReturnType<Screen['getByTestId']>;

/** The sheet's controls sit under a full-height navigation node, so press at their own bounds. */
async function press(target: TestId): Promise<void> {
  await expect(target).toBeVisible();
  const box = await target.boundingBox();
  if (!box || box.width <= 0 || box.height <= 0) throw new Error('Control has no actionable bounds');
  await createAgentDeviceClient({ session: NATIVE_WORKER_SESSION })
    .interactions.press({ x: box.x + box.width / 2, y: box.y + box.height / 2 });
}

async function openBookPaused(screen: Screen, card = 'book.card.E2E-Listening-Book') {
  await screen.getByTestId(card).tap();
  await screen.getByTestId('book.play').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Play playback');
}

async function openEqualizer(screen: Screen) {
  await screen.getByTestId('player.equalizer').tap();
  await expandEqualizerSheet();
}

/** Imports the generated WAV through the Import button (`-e2e-import`) and saves it under `title`. */
async function importBook(screen: Screen, title: string): Promise<void> {
  await tapVisibleCenter(screen.getByTestId('importButton'));
  await expect(screen.getByText('Import Audiobook').first()).toBeVisible();
  // The sheet autofocuses a field while it animates in; a fill during that settle can miss.
  await delay(1_000);
  // The runner sometimes can't confirm the first fill's text; the field then holds it, so check
  // the value and fill again only when it differs.
  for (const [placeholder, text] of [['Title', title], ['Author', 'E2E Seeded Author']] as const) {
    try {
      await screen.getByPlaceholder(placeholder).fill(text);
    } catch (error) {
      if ((await screen.getByPlaceholder(placeholder).inputValue()) !== text) {
        await delay(1_000);
        await screen.getByPlaceholder(placeholder).fill(text);
      } else if (!(error instanceof Error)) throw error;
    }
  }
  await screen.getByRole('button', 'Save').tap();
}

/** `scrollUntilVisible` only scrolls down; drag the sheet's content down until `target` shows. */
async function scrollToTop(screen: Screen, target: TestId): Promise<void> {
  for (let drag = 0; drag < 6 && !(await target.isVisible()); drag += 1) {
    await screen.swipe({ from: { x: 8, y: 300 }, to: { x: 8, y: 760 } });
  }
}

const toggle = (screen: Screen, id: string) => screen.getByTestId(id).getByRole('switch').last();

/** Drags the Volume Boost thumb right from 0 dB, then returns the value it landed on. */
async function dragBoostUp(screen: Screen): Promise<string> {
  const slider = screen.getByTestId('equalizer.boost');
  await screen.scrollUntilVisible(slider);
  const box = await slider.boundingBox();
  if (!box) throw new Error('Volume Boost slider has no bounds');
  const thumbSize = 24;
  const span = box.width - thumbSize;
  await createAgentDeviceClient({ session: NATIVE_WORKER_SESSION }).interactions.pan({
    x: box.x + thumbSize / 2,
    y: box.y + box.height / 2,
    dx: Math.round(span * 0.5),
    dy: 0,
    durationMs: 400,
  });
  await expect(slider).toHaveValue(/^\+[1-9]\d? dB$/);
  return slider.inputValue();
}

test('Volume Boost works with the equalizer off, persists, and lights the player EQ button', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openBookPaused(screen);
  await expect(screen.getByTestId('player.equalizer')).toHaveValue('Off');

  await openEqualizer(screen);
  await expect(toggle(screen, 'equalizer.enabled')).not.toBeChecked();
  const boost = await dragBoostUp(screen);
  // The switch governs bands and presets only: moving the boost doesn't turn it on.
  await expect(toggle(screen, 'equalizer.enabled')).not.toBeChecked();
  await tapVisibleCenter(screen.getByRole('button', 'Done'));
  await expect(screen.getByTestId('player.equalizer')).toHaveValue('On');

  await device.openApp(bundle, { relaunch: true, launchArguments: fixture });
  await openBookPaused(screen);
  await expect(screen.getByTestId('player.equalizer')).toHaveValue('On');
  await openEqualizer(screen);
  await expect(toggle(screen, 'equalizer.enabled')).not.toBeChecked();
  await expect(screen.getByTestId('equalizer.boost')).toHaveValue(boost);
});

test('Mono Audio and Loudness Leveling persist across relaunch with the equalizer off', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openBookPaused(screen);
  await openEqualizer(screen);
  await expect(toggle(screen, 'equalizer.mono')).not.toBeChecked();
  await expect(toggle(screen, 'equalizer.leveling')).not.toBeChecked();
  await tapVisibleCenter(toggle(screen, 'equalizer.mono'));
  await expect(toggle(screen, 'equalizer.mono')).toBeChecked();
  await tapVisibleCenter(toggle(screen, 'equalizer.leveling'));
  await expect(toggle(screen, 'equalizer.leveling')).toBeChecked();
  await expect(toggle(screen, 'equalizer.enabled')).not.toBeChecked();

  await device.openApp(bundle, { relaunch: true, launchArguments: fixture });
  await openBookPaused(screen);
  await expect(screen.getByTestId('player.equalizer')).toHaveValue('On');
  await openEqualizer(screen);
  await expect(toggle(screen, 'equalizer.mono')).toBeChecked();
  await expect(toggle(screen, 'equalizer.leveling')).toBeChecked();
  await expect(toggle(screen, 'equalizer.enabled')).not.toBeChecked();

  // Turning one off leaves the other on, and the EQ button follows the remaining one.
  await tapVisibleCenter(toggle(screen, 'equalizer.mono'));
  await expect(toggle(screen, 'equalizer.mono')).not.toBeChecked();
  await tapVisibleCenter(toggle(screen, 'equalizer.leveling'));
  await expect(toggle(screen, 'equalizer.leveling')).not.toBeChecked();
  await tapVisibleCenter(screen.getByRole('button', 'Done'));
  await expect(screen.getByTestId('player.equalizer')).toHaveValue('Off');
});

test('Reset to Flat works with the equalizer off and leaves the Mono, Leveling and EQ switches alone', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openBookPaused(screen);
  await openEqualizer(screen);
  await dragBoostUp(screen);
  await tapVisibleCenter(toggle(screen, 'equalizer.mono'));
  await expect(toggle(screen, 'equalizer.mono')).toBeChecked();

  const resetButton = screen.getByRole('button', 'Reset to Flat');
  await screen.scrollUntilVisible(resetButton);
  await expect(resetButton).toBeEnabled();
  await resetButton.tap();
  await scrollToTop(screen, screen.getByTestId('equalizer.boost'));
  await expect(screen.getByTestId('equalizer.boost')).toHaveValue('+0 dB');
  await expect(toggle(screen, 'equalizer.enabled')).not.toBeChecked();
  await expect(toggle(screen, 'equalizer.mono')).toBeChecked();
  await tapVisibleCenter(screen.getByRole('button', 'Done'));
  // Mono is still on, so the button still reads On after the boost is gone.
  await expect(screen.getByTestId('player.equalizer')).toHaveValue('On');
});

test('Set as Default seeds a newly imported book with the speed and the audio settings', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: withImport(reset) });
  await openBookPaused(screen);

  // Speed: 1.5× on this book, then make it the default.
  await screen.getByTestId('player.speed').tap();
  await screen.getByRole('button', /^1[.,]5×$/).tap();
  await expect(screen.getByTestId('player.speed')).toContainText(/1[.,]5/);
  await screen.getByTestId('player.speed').tap();
  await screen.getByTestId('player.speed.custom').tap();
  await delay(500);
  await press(screen.getByTestId('speed.setDefault'));
  // The row confirms inline: it turns into "Default for New Books" and disables itself.
  await expect(screen.getByTestId('speed.setDefault')).toHaveValue('Default');
  await press(screen.getByRole('button', 'Done'));

  // Audio: Volume Boost and Mono, set as the default (EQ switch stays off).
  await openEqualizer(screen);
  await dragBoostUp(screen);
  await tapVisibleCenter(toggle(screen, 'equalizer.mono'));
  await expect(toggle(screen, 'equalizer.mono')).toBeChecked();
  const setDefault = screen.getByTestId('equalizer.setDefault');
  await screen.scrollUntilVisible(setDefault);
  await tapVisibleCenter(setDefault);
  await expect(setDefault).toHaveValue('Default');
  await tapVisibleCenter(screen.getByRole('button', 'Done'));
  await screen.getByRole('button', 'Close player').tap();
  await tapVisibleCenter(screen.getByTestId('BackButton').first());

  // A new book through the import pipeline starts with the default.
  await importBook(screen, 'E2E Seeded Book');
  await tapVisibleCenter(screen.getByTestId('libraryTab'));
  await screen.scrollUntilVisible(screen.getByText('E2E Seeded Book').first());
  await tapVisibleCenter(screen.getByText('E2E Seeded Book').first());
  await screen.getByTestId('book.play').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();
  await expect(screen.getByTestId('player.speed')).toContainText(/1[.,]5/);
  await expect(screen.getByTestId('player.equalizer')).toHaveValue('On');
  await openEqualizer(screen);
  await expect(toggle(screen, 'equalizer.mono')).toBeChecked();
  await expect(toggle(screen, 'equalizer.enabled')).not.toBeChecked();
  await expect(screen.getByTestId('equalizer.boost')).toHaveValue(/^\+[1-9]\d? dB$/);
  await tapVisibleCenter(screen.getByRole('button', 'Done'));

  // Fixture books are never seeded: the one the owner didn't touch keeps its own settings.
  await screen.getByRole('button', 'Close player').tap();
  await tapVisibleCenter(screen.getByTestId('BackButton').first());
  await screen.scrollUntilVisible(screen.getByText('E2E Another Book').first());
  await tapVisibleCenter(screen.getByText('E2E Another Book').first());
  await screen.getByTestId('book.play').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();
  await expect(screen.getByTestId('player.speed')).not.toContainText(/1[.,]5/);
  await expect(screen.getByTestId('player.equalizer')).toHaveValue('Off');
});

test('Apply to All Books changes another book\'s speed and audio settings', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openBookPaused(screen);

  await screen.getByTestId('player.speed').tap();
  await screen.getByTestId('player.speed.custom').tap();
  await delay(500);
  await press(screen.getByTestId('speed.preset.150'));
  await press(screen.getByTestId('speed.applyAll'));
  // The alert names the value and the count of books in the library.
  await expect(screen.getByText(/^Play All Books at 1[.,]5×\?$/).first()).toBeVisible();
  await screen.getByRole('button', 'Apply').last().tap();
  await expect(screen.getByText(/Applied to \d+ books?/).first()).toBeVisible();
  await press(screen.getByRole('button', 'Done'));

  await openEqualizer(screen);
  await tapVisibleCenter(toggle(screen, 'equalizer.leveling'));
  await expect(toggle(screen, 'equalizer.leveling')).toBeChecked();
  const applyAll = screen.getByTestId('equalizer.applyAll');
  await screen.scrollUntilVisible(applyAll);
  await tapVisibleCenter(applyAll);
  await expect(screen.getByText(/^Apply to All Books\?$/).first()).toBeVisible();
  await screen.getByRole('button', 'Apply').last().tap();
  await expect(screen.getByText(/Applied to \d+ books?|Every book already matches/).first()).toBeVisible();
  await tapVisibleCenter(screen.getByRole('button', 'Done'));
  await screen.getByRole('button', 'Close player').tap();
  await tapVisibleCenter(screen.getByTestId('BackButton').first());

  // The other fixture book now holds both values, and they survive a relaunch.
  await device.openApp(bundle, { relaunch: true, launchArguments: fixture });
  await tapVisibleCenter(screen.getByTestId('libraryTab'));
  await screen.scrollUntilVisible(screen.getByText('E2E Another Book').first());
  await tapVisibleCenter(screen.getByText('E2E Another Book').first());
  await screen.getByTestId('book.play').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();
  await expect(screen.getByTestId('player.speed')).toContainText(/1[.,]5/);
  await expect(screen.getByTestId('player.equalizer')).toHaveValue('On');
  await openEqualizer(screen);
  await expect(toggle(screen, 'equalizer.leveling')).toBeChecked();
  await expect(toggle(screen, 'equalizer.enabled')).not.toBeChecked();
});

test('Apply to All Books can be cancelled without changing another book', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openBookPaused(screen);
  await screen.getByTestId('player.speed').tap();
  await screen.getByTestId('player.speed.custom').tap();
  await delay(500);
  await press(screen.getByTestId('speed.preset.200'));
  await press(screen.getByTestId('speed.applyAll'));
  await screen.getByRole('button', 'Cancel').last().tap();
  await press(screen.getByRole('button', 'Done'));
  await device.openApp(bundle, { relaunch: true, launchArguments: fixture });
  await tapVisibleCenter(screen.getByTestId('libraryTab'));
  await tapVisibleCenter(screen.getByText('E2E Another Book').first());
  await screen.getByTestId('book.play').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();
  await expect(screen.getByTestId('player.speed')).not.toContainText(/2×/);
});

test('Settings Default Speed seeds a new book and Reset Audio Defaults returns to 1× and flat', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: withImport(reset) });
  await tapVisibleCenter(screen.getByTestId('settingsButton'));
  const row = screen.getByTestId('settings.defaultSpeed');
  // The row is the last of the picker rows; scrolling to the one above it brings it into view.
  await screen.scrollUntilVisible(screen.getByTestId('settings.picker.Skip Forward'));
  await expect(row).toBeVisible();
  await expect(row).toHaveValue(/^1[.,]?0*×$|^1×$/);
  // Nothing is customized yet, so there is nothing to reset.
  await expect(screen.getByTestId('settings.resetAudioDefaults')).toBeHidden();
  await tapVisibleCenter(row);
  await screen.scrollUntilVisible(screen.getByRole('button', /^1[.,]25×/).first());
  await tapVisibleCenter(screen.getByRole('button', /^1[.,]25×/).first());
  await expect(row).toHaveValue(/1[.,]25×/);
  const resetRow = screen.getByTestId('settings.resetAudioDefaults');
  await screen.scrollUntilVisible(resetRow);
  await expect(resetRow).toBeVisible();
  await tapVisibleCenter(screen.getByRole('button', /^(Close|Done)$/).first());
  await expect(screen.getByTestId('importButton')).toBeVisible();
  await delay(1_000);

  // The default reaches a new book.
  await importBook(screen, 'E2E Settings Seeded');
  await tapVisibleCenter(screen.getByTestId('libraryTab'));
  await screen.scrollUntilVisible(screen.getByText('E2E Settings Seeded').first());
  await tapVisibleCenter(screen.getByText('E2E Settings Seeded').first());
  await screen.getByTestId('book.play').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();
  await expect(screen.getByTestId('player.speed')).toContainText(/1[.,]25/);
  await screen.getByRole('button', 'Close player').tap();
  await tapVisibleCenter(screen.getByTestId('BackButton').first());

  // Reset puts the default back and hides the row; it survives a relaunch.
  await tapVisibleCenter(screen.getByTestId('settingsButton'));
  await screen.scrollUntilVisible(screen.getByTestId('settings.resetAudioDefaults'));
  await tapVisibleCenter(screen.getByTestId('settings.resetAudioDefaults'));
  await expect(screen.getByTestId('settings.resetAudioDefaults')).toBeHidden();
  await device.openApp(bundle, { relaunch: true, launchArguments: fixture });
  await tapVisibleCenter(screen.getByTestId('settingsButton'));
  await screen.scrollUntilVisible(screen.getByTestId('settings.picker.Skip Forward'));
  await expect(screen.getByTestId('settings.defaultSpeed')).toHaveValue(/^1[.,]?0*×$|^1×$/);
  await expect(screen.getByTestId('settings.resetAudioDefaults')).toBeHidden();
});
