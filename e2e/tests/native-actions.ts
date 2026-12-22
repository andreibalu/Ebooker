import { expect, type Locator, type Screen } from 'e2e';
import { test as base } from '@e2e-dev/mobile';
import { createAgentDeviceClient } from 'agent-device';
import { NATIVE_WORKER_SESSION } from '../session.js';
import { setTimeout as delay } from 'node:timers/promises';

// Secure fields mask their value, and locator typing refocuses an invalid AX
// reference on this simulator. Type into the already focused native field using
// the same pinned backend/client path as the engine's keyboard.type operation.
export const test = base.extend<{ nativeKeyboard: {
  typeFocusedDummyCredential: () => Promise<void>;
  typeFocusedText: (text: string) => Promise<void>;
  submitFocused: () => Promise<void>;
} }>({
  nativeKeyboard: async (_fixtures, use) => {
    const client = createAgentDeviceClient({ session: NATIVE_WORKER_SESSION });
    await use({
      typeFocusedDummyCredential: async () => {
        await client.interactions.type({ text: 'not-a-real-credential' });
      },
      typeFocusedText: async (text) => {
        await client.interactions.type({ text });
      },
      submitFocused: async () => {
        await client.command.keyboard({ action: 'enter' });
      },
    });
  },
});

/** Expanding the native sheet avoids the slow clipped EQ accessibility tree. */
export async function expandEqualizerSheet(options: { allowVisibleControls?: boolean } = {}): Promise<void> {
  const client = createAgentDeviceClient({ session: NATIVE_WORKER_SESSION });
  const snapshot = await client.capture.snapshot();
  const grabber = snapshot.nodes.find((node) => node.label === 'Sheet Grabber' && node.type === 'Button');
  const box = grabber?.rect;
  if (!box || !grabber.enabled || box.width <= 0 || box.height <= 0) {
    throw new Error('Equalizer sheet has no visible native grabber bounds');
  }
  if (grabber.value == null && options.allowVisibleControls) {
    const root = (snapshot.nodes.find((node) => node.type === 'Application') ?? snapshot.nodes[0])?.rect;
    const required = [
      // The sheet opens with Volume Boost and the Clarity switches; the switch and presets sit below.
      snapshot.nodes.find((node) => node.identifier === 'equalizer.boost'),
      snapshot.nodes.find((node) => node.identifier === 'equalizer.mono'),
    ];
    if (root && required.every((node) => node?.rect && node.rect.width > 0 && node.rect.height > 0 &&
      node.rect.x >= root.x && node.rect.y >= root.y &&
      node.rect.x + node.rect.width <= root.x + root.width &&
      node.rect.y + node.rect.height <= root.y + root.height)) return;
  }
  const isExpanded = (nodes: typeof snapshot.nodes): boolean => {
    const handle = nodes.find((node) => node.label === 'Sheet Grabber' && node.type === 'Button');
    if (handle?.value === 'Expanded') return true;
    // iOS 18 omits the detent value. Its expanded sheet is identifiable from
    // the native grabber at the top quarter of the current application bounds.
    // The private-AX backend exposes the application root as Other on iOS 18.
    const app = (nodes.find((node) => node.type === 'Application') ?? nodes[0])?.rect;
    return handle?.value == null && !!handle?.rect && !!app &&
      handle.rect.y < app.y + app.height / 4;
  };
  if (isExpanded(snapshot.nodes)) return;
  // The semantic wrapper falsely reports covered; this is the observed native
  // grabber center, whose actual native action was independently verified.
  const point = { x: box.x + box.width / 2, y: box.y + box.height / 2 };
  if (grabber.value == null) {
    // iOS 18's grabber has no detent value and a tap does not expand it.
    // Drag that observed native handle into the top eighth of the root bounds.
    const root = (snapshot.nodes.find((node) => node.type === 'Application') ?? snapshot.nodes[0])?.rect;
    if (!root) throw new Error('Equalizer native sheet has no application bounds for expansion');
    await client.interactions.pan({
      x: point.x, y: point.y, dx: 0,
      dy: root.y + root.height / 8 - point.y, durationMs: 600,
    });
  } else {
    await client.interactions.press(point);
  }
  // Native sheet spring settling can finish after the gesture command returns.
  const deadline = Date.now() + 3_000;
  let expanded = await client.capture.snapshot();
  while (!isExpanded(expanded.nodes) && Date.now() < deadline) {
    await delay(100);
    expanded = await client.capture.snapshot();
  }
  if (!isExpanded(expanded.nodes)) {
    const after = expanded.nodes.find((node) => node.label === 'Sheet Grabber')?.rect;
    throw new Error(`Equalizer native sheet did not expand: before=${JSON.stringify(box)} after=${JSON.stringify(after)}`);
  }
}

/** A rising keyboard can push a row out of its list, and out of the tree, for a moment. */
function isMissing(error: unknown): boolean {
  return (error as { code?: string }).code === 'LOCATOR_NOT_FOUND';
}

/**
 * Waits until `target`'s box reads the same three times running, and `ready` (if given) holds. A node
 * is visible as soon as its sheet, cover or kinetic scroll starts moving, and a tap or drag sent then
 * lands on nothing or only stops the scroll. iOS can report the final frame as soon as a transition
 * starts, so the three reads also stand in for a short settle. Gives up after four seconds, so a box
 * that never holds still is left to the action that follows to report.
 */
export async function waitUntilStill(target: Locator, ready?: () => Promise<boolean>): Promise<void> {
  const deadline = Date.now() + 4_000;
  let previous = '';
  let still = 0;
  while (still < 2 && Date.now() < deadline) {
    const box = await target.boundingBox().catch((error: unknown) => {
      if (isMissing(error)) return null;
      throw error;
    });
    const current = box ? `${box.x},${box.y},${box.width},${box.height}` : '';
    still = current && current === previous ? still + 1 : 0;
    previous = current;
    if (still >= 2 && ready && !(await ready())) still = 0;
    await delay(150);
  }
}

/**
 * The simulator AX ref hit test falsely reports uncovered Settings controls as
 * covered; direct XCTest presses at their current bounds were verified. Use the
 * documented locator position action, deriving the point from a fresh box.
 * A target that goes missing before the tap was never tapped, so it waits for it again.
 */
export async function tapVisibleCenter(target: Locator): Promise<void> {
  for (let attempt = 1; ; attempt += 1) {
    await expect(target).toBeVisible();
    await waitUntilStill(target);
    try {
      const box = await target.boundingBox();
      if (!box || box.width <= 0 || box.height <= 0) throw new Error('Visible native control has no actionable bounds');
      await target.tap({ position: { x: box.width / 2, y: box.height / 2 } });
      return;
    } catch (error) {
      if (attempt >= 3 || !isMissing(error)) throw error;
    }
  }
}

/**
 * Long-presses near the top edge of `target`. The mini player overlays the bottom of the last
 * library row, and the locator long-press refuses a target whose center it covers.
 */
export async function longPressVisibleTop(target: Locator): Promise<void> {
  await expect(target).toBeVisible();
  const box = await target.boundingBox();
  if (!box || box.width <= 0 || box.height <= 0) throw new Error('Visible native control has no actionable bounds');
  const client = createAgentDeviceClient({ session: NATIVE_WORKER_SESSION });
  await client.interactions.longPress({ x: box.x + box.width / 2, y: box.y + Math.min(40, box.height / 4), durationMs: 1_000 });
}

/** Asserts the iOS share sheet is up, then dismisses it by tapping above the sheet. */
export async function expectShareSheetThenDismiss(screen: Screen): Promise<void> {
  const shareSheet = screen.getByTestId('ActivityListView');
  await expect(shareSheet).toBeVisible();
  // iOS can list one region per presentation level; the last is the topmost.
  const dismissRegion = screen.getByTestId('PopoverDismissRegion').last();
  const dismissBox = await dismissRegion.boundingBox();
  if (dismissBox) {
    await dismissRegion.tap({ position: { x: dismissBox.width / 2, y: 80 } });
  }
  await expect(shareSheet).toBeHidden();
}

/** Edit and filter sheets open at their half-height detent, where the edit form does not scroll. */
export async function expandSheet(screen: Screen) {
  const grabber = await screen.getByRole('button', 'Sheet Grabber').boundingBox();
  if (!grabber) throw new Error('Sheet grabber has no bounds');
  const x = grabber.x + grabber.width / 2;
  await screen.swipe({ from: { x, y: grabber.y + grabber.height / 2 }, to: { x, y: 80 } });
}

/**
 * Fills the moment search field, which moves right after its sheet opens. The sheet focuses the field
 * on appear, and iOS then morphs the search bar from the drawer (below the title) into the active bar:
 * higher, narrower, with a Close button, about a second later. `fill` taps the point of the box the
 * locator read first, so a read taken before the morph finds no text input there ("no text input found
 * at the provided coordinates to clear"). Wait for the active bar (Close button) to hold still. Under
 * load the autofocus can lag or never land, so after `waitUntilStill`'s deadline fill anyway: its own
 * tap focuses the field.
 */
export async function fillSearchWhenSettled(screen: Screen, placeholder: string, text: string): Promise<void> {
  const field = screen.getByPlaceholder(placeholder);
  await waitUntilStill(field, () => screen.getByRole('button', 'Close').isVisible());
  try {
    await field.fill(text);
  } catch (error) {
    // The accessibility hit test sometimes reports the search field covered by the navigation bar
    // that holds it ("Ref is covered by another visible element"), though nothing is over it, and
    // fill's own typing is not always confirmed. Focus it by position and type through the keyboard.
    await typeInto(field, text, { clear: (await field.inputValue()) !== '' });
  }
}

/**
 * Types `text` into a field without the locator `fill`, which on this simulator can refuse a field
 * as covered, tap where a shifting form no longer has it ("no text input found at the provided
 * coordinates"), or fail to confirm the text. It focuses the field by position (`tapVisibleCenter`),
 * clears an existing value when asked, types into the focused field through the pinned native
 * client and checks the value. Never use it on a secure field, whose value is masked.
 */
export async function typeInto(field: Locator, text: string, options: { clear?: boolean } = {}): Promise<void> {
  const client = createAgentDeviceClient({ session: NATIVE_WORKER_SESSION });
  // The previous field's keyboard shifts the form, which can leave the node read a moment ago stale.
  for (let attempt = 1; ; attempt += 1) {
    try {
      await tapVisibleCenter(field);
      break;
    } catch (error) {
      if (attempt >= 3) throw error;
      await delay(500);
    }
  }
  if (options.clear) await field.clear();
  await client.interactions.type({ text });
  await expect(field).toHaveValue(text);
}

/**
 * Drags a scroll view up until `target` is visible. `scrollUntilVisible` synthesizes a scroll that
 * some sheets ignore (the Settings sheet at its first position, for one); a raw drag from the
 * left edge moves them and never lands on a slider thumb.
 */
export async function dragUntilVisible(screen: Screen, target: Locator, attempts = 40, distance = 260): Promise<void> {
  // A short drag: a long fling moves a tall accessibility-size row past the screen between two checks.
  for (let drag = 0; drag < attempts && !(await target.isVisible()); drag += 1) {
    await screen.swipe({ from: { x: 8, y: 640 }, to: { x: 8, y: 640 - distance } });
  }
  await expect(target).toBeVisible();
}

/**
 * Opens the library search sheet from the header and picks a scope. The sheet remembers its last
 * scope (`librarySearchScope`), so a launch without a reset can open on either: always tap the one
 * wanted. Fill the field with `fillSearchWhenSettled` afterwards, which waits for the search bar to
 * stop moving. The segment is tapped by position (`tapVisibleCenter`): with the search field active
 * the accessibility hit test reports it covered by the navigation bar, and the header button the
 * same after a player has closed, though nothing is over either.
 * The Moments scope's field prompt is "Search saved moments", the Books scope's
 * "Search books".
 */
export async function openLibrarySearch(screen: Screen, scope: 'books' | 'moments' = 'books'): Promise<void> {
  await tapVisibleCenter(screen.getByTestId('librarySearchButton'));
  const segment = await scopeSegment(screen, scope);
  // The segments ride the search bar's morph into its focused place, so a tap sent before it misses.
  await waitUntilStill(segment, () => screen.getByRole('button', 'Close').isVisible());
  await tapVisibleCenter(segment);
  await expect(screen.getByPlaceholder(scope === 'books' ? 'Search books' : 'Search saved moments')).toBeVisible();
}

/**
 * The Books | Moments segment of the search sheet. A segmented control may not carry the
 * `librarySearch.scope.<scope>` identifier set on its label (the simulator then reports only the
 * segment's title as a button), so fall back to the button named by that title.
 */
export async function scopeSegment(screen: Screen, scope: 'books' | 'moments'): Promise<Locator> {
  const byId = screen.getByTestId(`librarySearch.scope.${scope}`);
  if (await byId.isVisible()) return byId;
  return screen.getByRole('button', scope === 'books' ? 'Books' : 'Moments');
}
export type LibraryFilterChip = 'status' | 'availability' | 'source' | 'list' | 'sort';

/**
 * Taps a Library filter chip, then one entry of the menu it opens. A chip that holds a value carries
 * the same words as an entry, so the open menu's entry is the last match.
 */
export async function chooseFilter(screen: Screen, chip: LibraryFilterChip, item: string): Promise<void> {
  await screen.getByTestId(`libraryFilters.${chip}`).tap();
  await screen.getByRole('button', item).last().tap();
}

/**
 * Brings a card of the lazy Library grid on screen from wherever the grid stopped. Neither
 * `scrollUntilVisible` nor a `direction` swipe is reliable here: with the filter bar's horizontal
 * scroller above the grid they sometimes report "scroll moved nothing", and always do scrolling up.
 * A raw drag along the screen's middle moves the grid (one from the left edge is a dead zone, and a
 * long one flings the whole grid past the card). The 140-point drag moves it about 200 points, less
 * than a card's height, so no card is skipped. Drags down the grid first, then back up past where it
 * started: a card above the viewport is never reached by scrolling down.
 */
export async function revealInGrid(screen: Screen, target: Locator, steps = 8): Promise<void> {
  const drag = async (fromY: number, toY: number): Promise<void> => {
    await screen.swipe({ from: { x: 200, y: fromY }, to: { x: 200, y: toY } });
  };
  for (let step = 0; step < steps && !(await target.isVisible()); step += 1) await drag(600, 460);
  for (let step = 0; step < steps * 2 && !(await target.isVisible()); step += 1) await drag(460, 600);
  await expect(target).toBeVisible();
}
