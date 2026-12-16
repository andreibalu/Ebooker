import { execFileSync } from 'node:child_process';
import { expect, type Locator, type Screen } from 'e2e';
import { test, tapVisibleCenter, expandEqualizerSheet, dragUntilVisible, chooseFilter, fillSearchWhenSettled, scopeSegment } from './native-actions.js';
import { bundle, terminate, udid } from '../support/simulator.js';

// Reported configuration: accessibility-XXXL text + Button Shapes + Bold Text. Before the fix the
// header icon buttons gained an outer pill, "My Library" was squeezed to a sliver that wrapped a
// letter per line, and the header stretched a third of the way down the screen.
const fixture = ['-e2e-fixture', '-e2e-reset-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO', '-e2e-import'];
const shelvesFixture = ['-e2e-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'YES', '-shelvesSource', 'librivox'];
const screenWidth = 402;
const screenHeight = 874;

// iOS 27 labels a sheet's dismiss button "Close" even when the app titles it "Done".
const dismissButton = (screen: Screen) => screen.getByRole('button', /^(Close|Done)$/).first();
// The simulator's hit test reports sheet toolbar buttons as covered; tap their current center.
const dismiss = (screen: Screen) => tapVisibleCenter(dismissButton(screen));

const simctl = (...args: string[]): void => {
  execFileSync('xcrun', ['simctl', ...args], { stdio: 'ignore' });
};
const accessibilityCommands = (on: boolean): string[][] => [
  ['ui', udid(), 'content_size', on ? 'accessibility-extra-extra-extra-large' : 'large'],
  ...['ButtonShapesEnabled', 'EnhancedTextLegibilityEnabled'].map((key) => [
    'spawn', udid(), 'defaults', 'write', 'com.apple.Accessibility', key, '-bool', on ? 'YES' : 'NO',
  ]),
];
const setAccessibility = (on: boolean): void => {
  for (const args of accessibilityCommands(on)) simctl(...args);
};

test.afterEach(() => {
  // Restore even on failure so later suites see the default text size and no Button Shapes. Each
  // command runs on its own, so one failing still lets the others restore their setting.
  const errors: unknown[] = [];
  for (const restore of [() => terminate(bundle), ...accessibilityCommands(false).map((args) => () => simctl(...args))]) {
    try {
      restore();
    } catch (error) {
      errors.push(error);
    }
  }
  if (errors.length > 0) throw errors[0];
});

test('large text with Button Shapes and Bold Text keeps the header, tabs and Shelves headings compact', async ({ device, screen, app }) => {
  setAccessibility(true);
  await device.openApp(bundle, { relaunch: true, launchArguments: fixture });

  const title = screen.getByText('My Library', { exact: true }).first();
  await expect(title).toBeVisible();
  const titleBox = await title.boundingBox();
  if (!titleBox) throw new Error('My Library title has no bounds');
  // The bug squeezed the title to a sliver (no usable width) that wrapped a letter per line.
  expect(titleBox.width).toBeGreaterThan(80);
  expect(titleBox.height).toBeLessThan(60);
  expect(titleBox.y).toBeLessThan(screenHeight * 0.2);
  await app.screenshot('a11y-layout-library-header');

  for (const id of ['favoritesTab', 'libraryTab', 'shelvesTab']) {
    const tab = screen.getByTestId(id);
    await expect(tab).toBeVisible();
    const box = await tab.boundingBox();
    if (!box) throw new Error(`${id} has no bounds`);
    expect(box.height).toBeGreaterThan(20);
    expect(box.height).toBeLessThan(90);
    expect(box.y).toBeLessThan(screenHeight * 0.3);
  }

  // Each header button is tappable and opens its screen.
  await screen.getByTestId('librarySearchButton').tap();
  // The Books | Moments picker stays one row inside the screen, then Moments opens its own list.
  const scope = await scopeSegment(screen, 'moments');
  await expect(scope).toBeVisible();
  const scopeBox = await scope.boundingBox();
  if (!scopeBox) throw new Error('Search scope picker has no bounds');
  expect(scopeBox.x).toBeGreaterThanOrEqual(0);
  expect(scopeBox.x + scopeBox.width).toBeLessThanOrEqual(screenWidth);
  expect(scopeBox.height).toBeLessThan(120);
  await app.screenshot('a11y-layout-library-search');
  await tapVisibleCenter(scope);
  await expect(screen.getByTestId('momentSearch.recent')).toBeVisible();
  await app.screenshot('a11y-layout-moment-search');
  // The search field takes focus on appear, so the first tap can land while the keyboard animates.
  for (let attempt = 0; attempt < 3 && !(await screen.getByTestId('plusButton').isVisible()); attempt += 1) {
    await dismiss(screen);
  }
  await expect(screen.getByTestId('plusButton')).toBeVisible();

  await screen.getByTestId('plusButton').tap();
  await expect(screen.getByText('Unpaged Plus').first()).toBeVisible();
  await app.screenshot('a11y-layout-plus');
  await dismiss(screen);

  await screen.getByTestId('settingsButton').tap();
  await expect(dismissButton(screen)).toBeVisible();
  await app.screenshot('a11y-layout-settings');
  await dismiss(screen);

  await screen.getByTestId('importButton').tap();
  await expect(screen.getByText('Import Audiobook').first()).toBeVisible();
  await app.screenshot('a11y-layout-import');
  await screen.getByRole('button', 'Cancel').tap();
  await expect(title).toBeVisible();

  // Shelves: the "Collections" heading stays on one line.
  await device.openApp(bundle, { relaunch: true, launchArguments: shelvesFixture });
  const heading = screen.getByText('Collections', { exact: true }).first();
  await expect(heading).toBeVisible();
  const headingBox = await heading.boundingBox();
  if (!headingBox) throw new Error('Collections heading has no bounds');
  expect(headingBox.height).toBeLessThan(45);
  expect(headingBox.width).toBeGreaterThan(headingBox.height * 2);
  await app.screenshot('a11y-layout-shelves');
});

// The iCloud chrome added with free sync and audio in iCloud: the Settings section and page, the
// book's audio card, Cloud Library's Download row and the onboarding toggle.
const iCloudFixture = ['-e2e-fixture', '-e2e-reset-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO',
  '-e2e-icloud-account', '-iCloudSyncEnabled', 'YES', '-e2e-icloud-drive', '-e2e-cloud-audio'];

/** A label squeezed by fixed-size neighbours wraps a letter per line: narrow and very tall. */
async function expectReadable(screen: Screen, text: string | RegExp): Promise<void> {
  const label = screen.getByText(text).first();
  await expect(label).toBeVisible();
  const box = await label.boundingBox();
  if (!box) throw new Error(`${text} has no bounds`);
  expect(box.width).toBeGreaterThan(80);
  expect(box.width).toBeGreaterThan(box.height);
}

test('large text with Button Shapes and Bold Text keeps the iCloud screens readable', async ({ device, screen, app }) => {
  setAccessibility(true);
  await device.openApp(bundle, { relaunch: true, launchArguments: iCloudFixture });

  await screen.getByTestId('settingsButton').tap();
  // Settings follows Dynamic Type, so at this size the page runs past scrollUntilVisible's budget.
  await dragUntilVisible(screen, screen.getByTestId('settings.icloud'));
  await expectReadable(screen, 'iCloud Sync');
  await app.screenshot('a11y-layout-settings-icloud-section');
  await tapVisibleCenter(screen.getByTestId('settings.icloud'));
  // The page follows Dynamic Type, so the switch can sit below its label: scroll to the switch.
  const audioSwitch = screen.getByTestId('icloud.audioToggle').getByRole('switch').last();
  await dragUntilVisible(screen, audioSwitch);
  await expectReadable(screen, 'Store audio in iCloud');
  await expect(audioSwitch).toBeEnabled();
  await app.screenshot('a11y-layout-icloud-settings');
  await tapVisibleCenter(screen.getByRole('button', 'Settings'));

  await screen.scrollUntilVisible(screen.getByTestId('settings.cloudLibrary'));
  await tapVisibleCenter(screen.getByTestId('settings.cloudLibrary'));
  const download = screen.getByTestId('cloudLibrary.download.E2E-Cloud-Book');
  await screen.scrollUntilVisible(download);
  await expectReadable(screen, 'E2E Cloud Book');
  await expect(screen.getByRole('button', 'Locate…').first()).toBeVisible();
  await app.screenshot('a11y-layout-cloud-library');
  // Back to the Settings root first: iOS 18 exposes no sheet dismiss button on a pushed page.
  await tapVisibleCenter(screen.getByRole('button', 'Back').first());
  await dismiss(screen);

  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await screen.scrollUntilVisible(screen.getByTestId('book.cloudAudio.store'));
  await expectReadable(screen, 'Audio in iCloud');
  await app.screenshot('a11y-layout-book-cloud-audio');

  await device.openApp(bundle, {
    relaunch: true,
    launchArguments: ['-e2e-fixture', '-e2e-reset-fixture', '-onboardingComplete', 'NO', '-startOnFreeBooks', 'NO', '-e2e-icloud-account'],
  });
  await screen.getByTestId('onboarding.choice.own').tap();
  // Picking animates to Permissions; let it settle so the rail tap lands on the iCloud scene.
  await expect(screen.getByText('Two quick permissions.').first()).toBeVisible();
  await screen.getByTestId('onboarding.page.5').tap();
  const toggle = screen.getByTestId('onboarding.icloud.toggle').getByRole('switch').last();
  // The flow clamps text to Large, so the toggle fits on its scene. Wait out its reveal instead of
  // swiping: a swipe on the paged flow jumps to the next scene.
  await expect(screen.getByText('Everything in sync.').first()).toBeVisible();
  await expect(toggle).toBeVisible();
  await expect(toggle).toBeEnabled();
  await expectReadable(screen, /Sync with iCloud · Free/);
  await app.screenshot('a11y-layout-onboarding-icloud');
});

test('large text with Button Shapes and Bold Text keeps the Plus notice and leftover iCloud audio readable', async ({ device, screen, app }) => {
  setAccessibility(true);
  // Sync off, with audio another device stored still in iCloud.
  await device.openApp(bundle, {
    relaunch: true,
    launchArguments: ['-e2e-fixture', '-e2e-reset-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO',
      '-e2e-icloud-account', '-e2e-icloud-drive', '-e2e-cloud-audio', '-e2e-ai-unsupported-device'],
  });
  await screen.getByTestId('settingsButton').tap();
  // Settings follows Dynamic Type, so at this size the page runs past scrollUntilVisible's budget.
  await dragUntilVisible(screen, screen.getByTestId('settings.icloud'));
  await tapVisibleCenter(screen.getByTestId('settings.icloud'));
  const remove = screen.getByTestId('icloud.removeLeftoverAudio');
  await screen.scrollUntilVisible(remove);
  await expectReadable(screen, /still in iCloud/);
  await expectReadable(screen, 'Remove Audio from iCloud');
  await app.screenshot('a11y-layout-icloud-leftover');
  await tapVisibleCenter(screen.getByRole('button', 'Settings'));
  await dismiss(screen);

  await screen.getByTestId('plusButton').tap();
  const note = screen.getByTestId('plus.unsupportedDeviceNote');
  await screen.scrollUntilVisible(note);
  await expectReadable(screen, 'Requires an iPhone with Apple Intelligence');
  await app.screenshot('a11y-layout-plus-unsupported');
});

// The book page's moments section carries a disclosure row (the count), a Filter and an Export
// capsule above the rows, and rows with a quote line and a one-line metadata strip. At the largest
// text size none may squeeze to a sliver.
test('large text with Button Shapes and Bold Text keeps the moments count and the Filter and Export capsules readable', async ({ device, screen, app }) => {
  setAccessibility(true);
  await device.openApp(bundle, { relaunch: true, launchArguments: fixture.filter((arg) => arg !== '-e2e-import') });
  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await screen.scrollUntilVisible(screen.getByText(/^\d+ moments?$/).first());
  // A squeezed label ends as "2…", and a squeezed capsule wraps a letter per line.
  await expectReadable(screen, /^\d+ moments?$/);
  await screen.getByText(/^\d+ moments?$/).first().tap();
  await screen.scrollUntilVisible(screen.getByTestId('audiobookDetail.exportMoments'));
  // Whole capsules, not their icons: a squeezed capsule wraps a letter per line.
  for (const control of [screen.getByRole('button', 'Filter moments'), screen.getByTestId('audiobookDetail.exportMoments')]) {
    const box = await control.boundingBox();
    if (!box) throw new Error('A moments action has no bounds');
    expect(box.width).toBeGreaterThan(80);
    expect(box.height).toBeLessThan(60);
  }
  await app.screenshot('a11y-layout-moments-header');
});

test('large text with Button Shapes and Bold Text keeps a moment row, its quote and its strip readable', async ({ device, screen, app }) => {
  setAccessibility(true);
  await device.openApp(bundle, { relaunch: true, launchArguments: fixture.filter((arg) => arg !== '-e2e-import') });
  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await screen.scrollUntilVisible(screen.getByText(/^\d+ moments?$/).first());
  await screen.getByText(/^\d+ moments?$/).first().tap();
  await screen.scrollUntilVisible(screen.getByText('E2E Second Moment').first());
  await expectReadable(screen, 'E2E Second Moment');
  // The quote is wrapped in typographic quotes, so find it by id. A row at this size outgrows the
  // screen, so the quote may sit below the fold, where it is not in the tree yet. The synthesized
  // scroll can't grab this page, so drag it.
  const quote = screen.getByTestId('moment.quote.E2E Second Moment');
  for (let drag = 0; drag < 6 && !(await quote.isVisible()); drag += 1) {
    await screen.swipe({ from: { x: 8, y: 780 }, to: { x: 8, y: 400 } });
  }
  await expect(quote).toContainText('Every harbour keeps a light for strangers.');
  const quoteBox = await quote.boundingBox();
  if (!quoteBox) throw new Error('Quote line has no bounds');
  expect(quoteBox.width).toBeGreaterThan(120);
  // A row at this size outgrows the first screen, so the strip may sit below the fold. The
  // synthesized scroll can't grab this page, so drag it.
  const meta = screen.getByTestId('moment.meta.E2E Second Moment');
  for (let drag = 0; drag < 6 && !(await meta.isVisible()); drag += 1) {
    await screen.swipe({ from: { x: 8, y: 780 }, to: { x: 8, y: 200 } });
  }
  await expect(meta).toBeVisible();
  const box = await meta.boundingBox();
  if (!box) throw new Error('Metadata strip has no bounds');
  // The strip stays inside the screen and keeps a bounded height at accessibility sizes.
  expect(box.x).toBeGreaterThanOrEqual(0);
  expect(box.x + box.width).toBeLessThanOrEqual(402);
  expect(box.height).toBeLessThan(200);
  await app.screenshot('a11y-layout-moment-rows');
});

type Frame = { x: number; y: number; width: number; height: number };
const intersects = (a: Frame, b: Frame): boolean =>
  a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.height && b.y < a.y + a.height;

// The "Back to 03:01" pill after a scrub used to be an unclipped overlay on a spacer that shrank
// to 20 pt at accessibility sizes, so the 40-46 pt pill sat on the Play button and the quick
// actions and taps meant for Play hit undo. The slot now reserves the pill's height.
test('large text with Button Shapes and Bold Text keeps the Undo jump pill off Play and the quick actions', async ({ device, screen, app }) => {
  setAccessibility(true);
  await device.openApp(bundle, {
    relaunch: true,
    launchArguments: ['-e2e-fixture', '-e2e-reset-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO', '-shelvesSource', 'librivox'],
  });
  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await screen.getByTestId('book.play').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Play playback');

  const playBefore = await screen.getByTestId('player.playPause').boundingBox();
  if (!playBefore) throw new Error('Play has no bounds');

  const scrubber = screen.getByTestId('player.scrubber');
  const box = await scrubber.boundingBox();
  if (!box) throw new Error('Scrubber has no bounds');
  const y = box.y + box.height * 0.75;
  await screen.swipe({ from: { x: box.x + box.width * 0.1, y }, to: { x: box.x + box.width * 0.6, y } });

  const pill = screen.getByTestId('player.undoJump');
  await expect(pill).toBeVisible();
  const pillBox = await pill.boundingBox();
  if (!pillBox) throw new Error('Undo pill has no bounds');
  await app.screenshot('a11y-layout-undo-pill');

  // Showing the pill moves nothing: Play stays where it was.
  const playAfter = await screen.getByTestId('player.playPause').boundingBox();
  if (!playAfter) throw new Error('Play has no bounds after the scrub');
  expect(Math.abs(playAfter.y - playBefore.y)).toBeLessThan(1);
  expect(intersects(pillBox, playAfter)).toBe(false);

  // The speed/EQ/sleep row and Mark Progress must stay visible, inside the screen bounds, and
  // clear of the undo pill — otherwise the reserved pill slot pushed them off screen.
  for (const id of ['player.speed', 'player.equalizer', 'player.sleep', 'player.markProgress']) {
    const control = screen.getByTestId(id);
    await expect(control).toBeVisible();
    const controlBox = await control.boundingBox();
    if (!controlBox) throw new Error(`${id} has no bounds`);
    expect(controlBox.x, `${id} starts off screen left`).toBeGreaterThanOrEqual(0);
    expect(controlBox.x + controlBox.width, `${id} extends off screen right`).toBeLessThanOrEqual(screenWidth);
    expect(controlBox.y, `${id} starts off screen top`).toBeGreaterThanOrEqual(0);
    expect(controlBox.y + controlBox.height, `${id} pushed off screen bottom`).toBeLessThanOrEqual(screenHeight);
    expect(intersects(pillBox, controlBox), `${id} overlaps the undo pill`).toBe(false);
  }

  // Save Moment sits at the bottom of the non-scrolling player stack, which can already overflow
  // 874 pt at accessibility-XXXL text; when it is visible, verify it still clears the pill.
  const saveMoment = screen.getByTestId('player.saveMoment');
  if (await saveMoment.isVisible()) {
    const saveBox = await saveMoment.boundingBox();
    if (saveBox) {
      expect(intersects(pillBox, saveBox), 'player.saveMoment overlaps the undo pill').toBe(false);
    }
  }
});

// Slice 06 added Volume Boost's always-on card, the Clarity switches, and Set as Default / Apply to
// All Books actions to the equalizer and speed sheets, plus Default Speed in Settings. At the
// largest text size every new control must stay inside the screen and keep a readable label.
/**
 * Titles of the new cards may wrap to two or three lines at accessibility-XXXL, so the iCloud
 * check's "wider than tall" rule is too strict. A squeezed label is a sliver (a letter per line).
 */
async function expectWrapsSanely(screen: Screen, text: string | RegExp): Promise<void> {
  const label = screen.getByText(text).first();
  await screen.scrollUntilVisible(label);
  await expect(label).toBeVisible();
  const box = await label.boundingBox();
  if (!box) throw new Error(`${text} has no bounds`);
  expect(box.width, `${text} squeezed to a sliver`).toBeGreaterThan(100);
  expect(box.height, `${text} wraps a letter per line`).toBeLessThan(320);
}

async function expectInsideScreen(screen: Screen, id: string): Promise<void> {
  const control = screen.getByTestId(id);
  await screen.scrollUntilVisible(control);
  const box = await control.boundingBox();
  if (!box) throw new Error(`${id} has no bounds`);
  expect(box.x, `${id} starts off screen left`).toBeGreaterThanOrEqual(0);
  expect(box.x + box.width, `${id} extends off screen right`).toBeLessThanOrEqual(screenWidth);
  expect(box.width, `${id} squeezed to a sliver`).toBeGreaterThan(60);
}

test('large text with Button Shapes and Bold Text keeps the equalizer sheet Clarity switches and default actions readable', async ({ device, screen, app }) => {
  setAccessibility(true);
  await device.openApp(bundle, {
    relaunch: true,
    launchArguments: ['-e2e-fixture', '-e2e-reset-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO', '-shelvesSource', 'librivox'],
  });
  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await screen.getByTestId('book.play').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();
  await screen.getByTestId('player.equalizer').tap();
  await expandEqualizerSheet();
  await expectWrapsSanely(screen, 'Volume Boost');
  await app.screenshot('a11y-layout-equalizer-top');
  await expectWrapsSanely(screen, 'Mono Audio');
  await expectWrapsSanely(screen, 'Loudness Leveling');
  for (const id of ['equalizer.mono', 'equalizer.leveling', 'equalizer.enabled', 'equalizer.setDefault', 'equalizer.applyAll']) {
    await expectInsideScreen(screen, id);
  }
  await app.screenshot('a11y-layout-equalizer-defaults');
});

test('large text with Button Shapes and Bold Text keeps the speed sheet default actions readable', async ({ device, screen, app }) => {
  setAccessibility(true);
  await device.openApp(bundle, {
    relaunch: true,
    launchArguments: ['-e2e-fixture', '-e2e-reset-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO', '-shelvesSource', 'librivox'],
  });
  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await screen.getByTestId('book.play').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  await screen.getByTestId('player.playPause').tap();
  await screen.getByTestId('player.speed').tap();
  await screen.getByTestId('player.speed.custom').tap();
  for (const id of ['speed.setDefault', 'speed.applyAll']) {
    // The sheet opens at half height, which ignores a synthesized scroll. Drag it up as a user would.
    await dragUntilVisible(screen, screen.getByTestId(id));
    await expectInsideScreen(screen, id);
  }
  await app.screenshot('a11y-layout-speed-defaults');

});

// Settings is a long page at this size, so reaching the Playback section takes many scrolls.
test('large text with Button Shapes and Bold Text keeps Settings Default Speed readable', { timeout: 420_000 }, async ({ device, screen, app }) => {
  setAccessibility(true);
  await device.openApp(bundle, {
    relaunch: true,
    launchArguments: ['-e2e-fixture', '-e2e-reset-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO', '-shelvesSource', 'librivox'],
  });
  await screen.getByTestId('settingsButton').tap();
  await dragUntilVisible(screen, screen.getByTestId('settings.defaultSpeed'));
  await expectWrapsSanely(screen, 'Default Speed');
  await expectInsideScreen(screen, 'settings.defaultSpeed');
  await app.screenshot('a11y-layout-settings-default-speed');
});

// Slice 07: the Library tab gains a filter bar under the tab picker, and the search sheet a
// Books | Moments picker and book rows. The suite otherwise runs at 402 pt, so the same checks
// also run at the 320 pt of an iPhone SE or Display Zoom (`-e2e-root-width`, DEBUG), where the
// header drops its title and every control must still fit.
const libraryMix = ['-e2e-fixture', '-e2e-reset-fixture', '-e2e-library-mix', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO'];

async function box(screen: Screen, id: string): Promise<Frame> {
  const control = screen.getByTestId(id);
  await expect(control).toBeVisible();
  const frame = await control.boundingBox();
  if (!frame) throw new Error(`${id} has no bounds`);
  return frame;
}

/**
 * Walks the filter chips left to right. The bar scrolls horizontally, so each chip may need a drag
 * to come into view, and none may be squeezed to a sliver, taller than a chip should be, or wider
 * than the window it lives in.
 */
async function expectFilterBarUsable(screen: Screen, window: Frame): Promise<void> {
  const status = await box(screen, 'libraryFilters.status');
  const barY = status.y + status.height / 2;
  const right = window.x + window.width;
  // A chip scrolled half in is reported at its visible part, which is not its width: drag until it
  // sits whole inside the window (the bar runs to the window's edges, where it clips).
  const fits = async (target: Locator): Promise<boolean> => {
    if (!(await target.isVisible())) return false;
    const frame = await target.boundingBox();
    return !!frame && frame.x >= window.x - 1 && frame.x + frame.width <= right + 1 && frame.width > 40;
  };
  for (const chip of ['status', 'availability', 'source', 'list', 'sort']) {
    const target = screen.getByTestId(`libraryFilters.${chip}`);
    for (let drag = 0; drag < 8 && !(await fits(target)); drag += 1) {
      await screen.swipe({ from: { x: right - 20, y: barY }, to: { x: window.x + 40, y: barY } });
    }
    const frame = await box(screen, `libraryFilters.${chip}`);
    expect(frame.width, `${chip} chip squeezed to a sliver or cut by the window edge`).toBeGreaterThan(40);
    expect(frame.height, `${chip} chip taller than a chip`).toBeLessThan(110);
    expect(frame.x, `${chip} chip starts outside the window`).toBeGreaterThanOrEqual(window.x - 1);
    expect(frame.x + frame.width, `${chip} chip ends outside the window`).toBeLessThanOrEqual(right + 1);
  }
  // Back to the first chip, for the steps that follow.
  const first = screen.getByTestId('libraryFilters.status');
  for (let drag = 0; drag < 8 && !(await fits(first)); drag += 1) {
    await screen.swipe({ from: { x: window.x + 40, y: barY }, to: { x: right - 20, y: barY } });
  }
  await expect(first).toBeVisible();
}

for (const [label, rootWidth, large] of [
  ['402 pt, accessibility-XXXL text, Button Shapes and Bold Text', screenWidth, true],
  ['320 pt, default text', 320, false],
  ['320 pt, accessibility-XXXL text, Button Shapes and Bold Text', 320, true],
] as const) {
  test(`the library filter bar, empty state and search sheet fit at ${label}`, { timeout: 300_000 }, async ({ device, screen, app }) => {
    setAccessibility(large);
    const narrow = rootWidth < screenWidth ? ['-e2e-root-width', String(rootWidth)] : [];
    await device.openApp(bundle, { relaunch: true, launchArguments: [...libraryMix, ...narrow] });
    const inset = (screenWidth - rootWidth) / 2;
    const window: Frame = { x: inset, y: 0, width: rootWidth, height: screenHeight };
    const slug = `${rootWidth}-${large ? 'large' : 'default'}`;

    // The header: every button inside the window and clear of its neighbours. The title may give
    // way (ViewThatFits), but never wrap a letter per line.
    const buttons: Frame[] = [];
    for (const id of ['librarySearchButton', 'plusButton', 'settingsButton', 'importButton']) {
      const frame = await box(screen, id);
      expect(frame.x, `${id} starts outside the window`).toBeGreaterThanOrEqual(window.x - 1);
      expect(frame.x + frame.width, `${id} ends outside the window`).toBeLessThanOrEqual(window.x + window.width + 1);
      expect(frame.width, `${id} squeezed`).toBeGreaterThan(24);
      for (const other of buttons) expect(intersects(frame, other), `${id} overlaps another header button`).toBe(false);
      buttons.push(frame);
    }
    const title = screen.getByText('My Library', { exact: true }).first();
    if (await title.isVisible()) {
      const titleBox = await title.boundingBox();
      if (!titleBox) throw new Error('My Library title has no bounds');
      expect(titleBox.width).toBeGreaterThan(titleBox.height);
      expect(titleBox.height).toBeLessThan(60);
    }
    await app.screenshot(`library-filter-header-${slug}`);

    // The filter bar, on the Library tab only.
    await screen.getByTestId('libraryTab').tap();
    await expectFilterBarUsable(screen, window);
    await app.screenshot(`library-filter-bar-${slug}`);

    // The empty state's one-tap way out stays inside the window.
    await chooseFilter(screen, 'status', 'Finished');
    await chooseFilter(screen, 'availability', 'Streaming');
    await expect(screen.getByText('No Matching Books').first()).toBeVisible();
    const clear = await box(screen, 'libraryFilters.clear');
    expect(clear.x).toBeGreaterThanOrEqual(window.x - 1);
    expect(clear.x + clear.width).toBeLessThanOrEqual(window.x + window.width + 1);
    expect(clear.width).toBeGreaterThan(80);
    await app.screenshot(`library-filter-empty-${slug}`);
    await screen.getByTestId('libraryFilters.clear').tap();
    await expect(screen.getByText('No Matching Books')).toBeHidden();

    // Search: the sheet is a system sheet and keeps the real width, so only its rows are measured.
    await tapVisibleCenter(screen.getByTestId('librarySearchButton'));
    await expect(await scopeSegment(screen, 'books')).toBeVisible();
    // One result: at accessibility sizes a row is tall, and the keyboard hides all but the first.
    await fillSearchWhenSettled(screen, 'Search books', 'harbour one');
    const row = await box(screen, 'librarySearch.row.E2E Harbour One');
    expect(row.x).toBeGreaterThanOrEqual(0);
    expect(row.x + row.width).toBeLessThanOrEqual(screenWidth);
    expect(row.width).toBeGreaterThan(200);
    // The title is not squeezed to a letter per line beside the cover and the Play button.
    await expectReadable(screen, 'E2E Harbour One');
    const play = await box(screen, 'librarySearch.play.E2E Harbour One');
    expect(play.x + play.width).toBeLessThanOrEqual(screenWidth);
    expect(play.width).toBeGreaterThan(24);
    if (large) {
      // At accessibility sizes the title takes nearly the whole row, and Play sits below it.
      const titleBox = await screen.getByText('E2E Harbour One').first().boundingBox();
      if (!titleBox) throw new Error('The search row title has no bounds');
      expect(titleBox.width, 'the title is cut to a stub').toBeGreaterThan(row.width * 0.8);
      expect(play.y, 'Play should sit below the text').toBeGreaterThanOrEqual(titleBox.y + titleBox.height - 2);
    }
    await app.screenshot(`library-search-rows-${slug}`);
  });
}

// Slice 10: the Settings System section (Shortcuts, Permissions, Downloaded audio) and the About
// footer stack their labels above values and buttons instead of squeezing them.
test('large text with Button Shapes and Bold Text keeps the Settings System section and version readable', async ({ device, screen, app }) => {
  setAccessibility(true);
  await device.openApp(bundle, { relaunch: true, launchArguments: fixture.filter((arg) => arg !== '-e2e-import') });
  await screen.getByTestId('settingsButton').tap();
  await expect(dismissButton(screen)).toBeVisible();

  // At this size the title and its button may not share a screen; find each in turn.
  await dragUntilVisible(screen, screen.getByText('Shortcuts & Action Button').first());
  await expectReadable(screen, 'Shortcuts & Action Button');
  // Slice 11: the explainer lines stay full-width and readable; nothing links out.
  for (const id of ['settings.shortcuts.saveMoment', 'settings.shortcuts.playBook', 'settings.shortcuts.actionButton']) {
    await dragUntilVisible(screen, screen.getByTestId(id));
    const line = await screen.getByTestId(id).boundingBox();
    if (!line) throw new Error(`${id} has no bounds`);
    expect(line.x + line.width).toBeLessThanOrEqual(screenWidth);
    expect(line.width).toBeGreaterThan(screenWidth * 0.5);
  }
  await app.screenshot('a11y-layout-settings-shortcuts');

  for (const id of ['settings.permissions.openSettings', 'settings.permissions.microphone', 'settings.permissions.speech']) {
    // At this size the rows outgrow a screen, so bring each one into view before measuring.
    await dragUntilVisible(screen, screen.getByTestId(id));
    const box = await screen.getByTestId(id).boundingBox();
    if (!box) throw new Error(`${id} has no bounds`);
    expect(box.x).toBeGreaterThanOrEqual(0);
    expect(box.x + box.width).toBeLessThanOrEqual(screenWidth);
    expect(box.width).toBeGreaterThan(80);
  }
  await expectReadable(screen, 'Speech Recognition');
  await app.screenshot('a11y-layout-settings-permissions');

  await dragUntilVisible(screen, screen.getByTestId('settings.storage'));
  await expectReadable(screen, 'Downloaded audio');
  await app.screenshot('a11y-layout-settings-storage');

  // Slice 11: the per-book page keeps each row on screen with its title readable.
  await screen.getByTestId('settings.storage').tap();
  const bookRow = screen.getByTestId('downloadedAudio.row.E2E The Listening Book');
  await expect(bookRow).toBeVisible();
  const bookBox = await bookRow.boundingBox();
  if (!bookBox) throw new Error('The downloaded audio row has no bounds');
  expect(bookBox.x).toBeGreaterThanOrEqual(0);
  expect(bookBox.x + bookBox.width).toBeLessThanOrEqual(screenWidth);
  await app.screenshot('a11y-layout-settings-downloaded-audio');
  await screen.getByTestId('settings.back').tap();
  await expect(screen.getByTestId('settings.storage')).toBeVisible();

  // Support is a link (a button), not text: check its own bounds.
  await dragUntilVisible(screen, screen.getByTestId('settings.support'));
  const support = await screen.getByTestId('settings.support').boundingBox();
  if (!support) throw new Error('Support link has no bounds');
  expect(support.width).toBeGreaterThan(support.height);
  await dragUntilVisible(screen, screen.getByTestId('settings.version'));
  const version = await screen.getByTestId('settings.version').boundingBox();
  if (!version) throw new Error('Version line has no bounds');
  expect(version.x + version.width).toBeLessThanOrEqual(screenWidth);
  await app.screenshot('a11y-layout-settings-about');
});
