import { expect } from 'e2e';
import type { Screen } from 'e2e';
import { test } from './native-actions.js';
import { bundle, openURL } from '../support/simulator.js';
import { fixtureIDs } from '../support/fixture-ids.js';

// Book and moment links (`unpaged://book/<uuid>`, `unpaged://moment/<uuid>`), the routes a
// Spotlight result also takes. `-e2e-moment-search` adds the hidden "E2E Missing Audio" book.
const launch = ['-e2e-fixture', '-e2e-reset-fixture', '-e2e-moment-search', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO'];

async function openLink(screen: Screen, url: string): Promise<void> {
  openURL(url);
  // iOS may ask before a link from outside opens the app.
  const open = screen.getByRole('button', 'Open');
  await expect.poll(() => open.isVisible(), { timeout: 3_000 }).toBe(true).catch(() => undefined);
  if (await open.isVisible()) await open.tap();
}

test('a book link opens that book\'s detail without starting playback', async ({ device, screen, app }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: launch });
  await expect(screen.getByTestId('librarySearchButton')).toBeVisible();
  await openLink(screen, `unpaged://book/${fixtureIDs.listeningBook}`);
  await expect(screen.getByTestId('book.play')).toBeVisible();
  await expect(screen.getByText('E2E The Listening Book').first()).toBeVisible();
  await expect(screen.getByTestId('audiobookDetail.highlightedMoment')).toBeHidden();
  await expect(screen.getByTestId('miniPlayer.title')).toBeHidden();
  await expect(screen.getByTestId('player.title')).toBeHidden();
  await app.screenshot('deep-link-book');
});

test('a moment link opens its book with the moment highlighted', async ({ device, screen, app }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: launch });
  await expect(screen.getByTestId('librarySearchButton')).toBeVisible();
  await openLink(screen, `unpaged://moment/${fixtureIDs.firstMoment}`);
  // The outline fades after about four seconds, so check it first.
  await expect(screen.getByTestId('audiobookDetail.highlightedMoment')).toBeVisible();
  await app.screenshot('deep-link-moment-highlight');
  await expect(screen.getByTestId('book.play')).toBeVisible();
  await expect(screen.getByTestId('moment.meta.E2E First Moment')).toBeVisible();
  await expect(screen.getByTestId('miniPlayer.title')).toBeHidden();
});

test('a moment of a book the Library hides opens moment search focused on it', async ({ device, screen, app }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: launch });
  await expect(screen.getByTestId('librarySearchButton')).toBeVisible();
  await openLink(screen, `unpaged://moment/${fixtureIDs.orphanMoment}`);
  // The header's id also reaches its Show All button, so take the header itself.
  await expect(screen.getByTestId('momentSearch.focused').first()).toBeVisible();
  await expect(screen.getByTestId('momentSearch.row.E2E Orphan')).toBeVisible();
  await expect(screen.getByTestId('momentSearch.row.E2E Harbor')).toBeHidden();
  await expect(screen.getByTestId('book.play')).toBeHidden();
  await app.screenshot('deep-link-hidden-moment-search');
  // The hidden book itself has no detail to open: its book link lands on the Library.
  await screen.getByTestId('momentSearch.done').tap();
  await openLink(screen, `unpaged://book/${fixtureIDs.missingAudioBook}`);
  await expect(screen.getByTestId('book.card.E2E-Listening-Book')).toBeVisible();
  await expect(screen.getByTestId('book.play')).toBeHidden();
});

test('an unknown book or moment id lands on the Library', async ({ device, screen, app }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: launch });
  await expect(screen.getByTestId('librarySearchButton')).toBeVisible();
  // Start on a book's detail, so landing on the Library is a visible change.
  await openLink(screen, `unpaged://book/${fixtureIDs.listeningBook}`);
  await expect(screen.getByTestId('book.play')).toBeVisible();
  await openLink(screen, 'unpaged://book/00000000-0000-0000-0000-000000000000');
  await expect(screen.getByTestId('book.card.E2E-Listening-Book')).toBeVisible();
  await expect(screen.getByTestId('book.play')).toBeHidden();
  await openLink(screen, `unpaged://moment/${fixtureIDs.firstMoment}`);
  await expect(screen.getByTestId('book.play')).toBeVisible();
  await openLink(screen, 'unpaged://moment/00000000-0000-0000-0000-000000000000');
  await expect(screen.getByTestId('book.card.E2E-Listening-Book')).toBeVisible();
  await expect(screen.getByTestId('book.play')).toBeHidden();
  await expect(screen.getByTestId('miniPlayer.title')).toBeHidden();
  await app.screenshot('deep-link-unknown-library');
});
