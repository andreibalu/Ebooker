import { expect, type Screen } from 'e2e';
import { test, tapVisibleCenter, revealInGrid } from './native-actions.js';
import { bundle, setSystemAppearance, terminate } from '../support/simulator.js';

// `-e2e-download-cards` (E2EFixtures.DownloadCards) scripts every Library download state without a
// network: Treasure Island at 42 %, a failed Frankenstein, War of the Worlds as a fresh download at
// 18 % (a placeholder), Dracula still preparing (a placeholder) and an Audiobookshelf book at 63 %.
const fixture = [
  '-e2e-fixture', '-e2e-reset-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO',
  '-e2e-download-cards',
  // Follow the simulator's appearance, whatever an earlier test stored in Settings → Appearance.
  '-appAppearance', 'system',
];

const ring = (screen: Screen, key: string) => screen.getByTestId(`library.download.ring.${key}`);
// The ring and the dialog's destructive button share a name; the dialog's comes last in the tree.
const dialogButton = (screen: Screen, name: string) => screen.getByRole('button', name).last();

async function openLibrary(screen: Screen): Promise<void> {
  await tapVisibleCenter(screen.getByTestId('libraryTab'));
  await expect(screen.getByTestId('library.download.placeholder.436')).toBeVisible({ timeout: 15_000 });
}

test.afterEach(() => {
  setSystemAppearance('light');
  terminate(bundle);
});

test('Library cards show each download on the cover, and the ring cancels and retries through a dialog', {
  timeout: 300_000,
}, async ({ device, screen, app }) => {
  setSystemAppearance('light');
  await device.openApp(bundle, { relaunch: true, launchArguments: fixture });
  await openLibrary(screen);

  // Fresh downloads lead the grid as placeholders, outside filters and sort.
  const war = screen.getByTestId('library.download.placeholder.436');
  await expect(war).toHaveAccessibleName(/^War of the Worlds, H\. G\. Wells, .*18%$/);
  const dracula = screen.getByTestId('library.download.placeholder.271');
  await expect(dracula).toHaveAccessibleName(/^Dracula, Bram Stoker, .*Waiting…$/);
  await expect(ring(screen, '436')).toBeVisible();
  // The header counts books only; placeholders are not books yet.
  await expect(screen.getByText('5', { exact: true }).first()).toBeVisible();
  await app.screenshot('download-cards-light-top');

  const server = screen.getByTestId('book.card.E2E-Download-Server-Book');
  await revealInGrid(screen, server);
  await expect(server).toHaveAccessibleName(/63%$/);
  await expect(ring(screen, 'E2E-Download-Server-Book')).toBeVisible();

  const frankenstein = screen.getByTestId('book.card.E2E-Download-Frankenstein');
  await revealInGrid(screen, frankenstein);
  await expect(frankenstein).toHaveAccessibleName(/Failed, Couldn't reach LibriVox\. Check your connection and try again\.$/);
  await expect(ring(screen, 'E2E-Download-Frankenstein')).toHaveAccessibleName('Retry Download');

  const treasure = screen.getByTestId('book.card.E2E-Download-Treasure-Island');
  await revealInGrid(screen, treasure);
  await expect(treasure).toHaveAccessibleName(/42%$/);
  await app.screenshot('download-cards-light-books');

  // Cancel asks first, then the overlay leaves and the book is a stream again.
  await tapVisibleCenter(ring(screen, 'E2E-Download-Treasure-Island'));
  await expect(screen.getByText('Cancel Download?').first()).toBeVisible();
  await app.screenshot('download-cards-cancel-dialog');
  await tapVisibleCenter(dialogButton(screen, 'Cancel Download'));
  await expect(ring(screen, 'E2E-Download-Treasure-Island')).toBeHidden({ timeout: 15_000 });
  await expect(treasure).toHaveAccessibleName(/Stream$/);

  // A failed download offers Retry and Remove; Retry runs it to completion and the overlay fades.
  await revealInGrid(screen, ring(screen, 'E2E-Download-Frankenstein'));
  await tapVisibleCenter(ring(screen, 'E2E-Download-Frankenstein'));
  await expect(screen.getByText('Download Failed').first()).toBeVisible();
  await app.screenshot('download-cards-failed-dialog');
  await tapVisibleCenter(dialogButton(screen, 'Retry Download'));
  await expect(ring(screen, 'E2E-Download-Frankenstein')).toBeHidden({ timeout: 20_000 });
  await expect(frankenstein).toHaveAccessibleName(/Stream$/);

  // Audiobookshelf downloads cancel through the same ring.
  await revealInGrid(screen, ring(screen, 'E2E-Download-Server-Book'));
  await tapVisibleCenter(ring(screen, 'E2E-Download-Server-Book'));
  await tapVisibleCenter(dialogButton(screen, 'Cancel Download'));
  await expect(ring(screen, 'E2E-Download-Server-Book')).toBeHidden({ timeout: 15_000 });

  // A cancelled fresh download takes its placeholder with it. Reveal the ring, not the card: a card
  // half under the filter bar is visible while its cover is not.
  await revealInGrid(screen, ring(screen, '436'));
  await tapVisibleCenter(ring(screen, '436'));
  await tapVisibleCenter(dialogButton(screen, 'Cancel Download'));
  await expect(war).toBeHidden({ timeout: 15_000 });
  await expect(dracula).toBeVisible();
});

test('download cards in dark mode, and a finished placeholder turns into its book card', {
  timeout: 300_000,
}, async ({ device, screen, app }) => {
  setSystemAppearance('dark');
  await device.openApp(bundle, {
    relaunch: true,
    launchArguments: [...fixture, '-e2e-download-cards-finish', '8'],
  });
  await openLibrary(screen);
  await app.screenshot('download-cards-dark-top');

  // Eight seconds in, War of the Worlds climbs to 100 %, becomes a book, and its placeholder leaves.
  await expect(screen.getByTestId('library.download.placeholder.436')).toBeHidden({ timeout: 30_000 });
  const book = screen.getByTestId('book.card.E2E-Download-436');
  await revealInGrid(screen, book);
  await expect(ring(screen, 'E2E-Download-436')).toBeHidden({ timeout: 10_000 });
  await expect(book).toHaveAccessibleName(/^War of the Worlds, H\. G\. Wells, /);
  await app.screenshot('download-cards-dark-finished');
});
