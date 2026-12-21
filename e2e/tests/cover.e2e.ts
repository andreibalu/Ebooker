import { expect, type Screen } from 'e2e';
import { test, tapVisibleCenter } from './native-actions.js';
import { addMedia, bundle } from '../support/simulator.js';
import { fileURLToPath } from 'node:url';
import { setTimeout as delay } from 'node:timers/promises';

const fixture = ['-e2e-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO', '-shelvesSource', 'librivox'];
/** A 600x400 red|blue split: wider than the square crop, so cropping has something to cut. */
const photo = fileURLToPath(new URL('../fixtures/cover.png', import.meta.url));
const generatedCover = 'Cover for E2E The Listening Book';

/**
 * Picks the newest photo from the PhotosPicker grid. The "Private Access to Photos" banner can
 * shift the grid down, so locate the first grid cell rather than pressing a fixed coordinate.
 */
async function pickNewestPhoto(screen: Screen): Promise<void> {
  // Let the out-of-process PhotosPicker sheet finish launching before polling its AX tree.
  await delay(2_000);
  const firstPhoto = screen.getByTestId('PXGGridLayout-Info').first();
  await expect(firstPhoto).toBeVisible({ timeout: 20_000 });
  await delay(500);
  await tapVisibleCenter(firstPhoto);
}

test('a picked and cropped cover photo replaces the generated cover, survives relaunch, and can be removed', async ({ device, screen }) => {
  addMedia(photo);
  await device.openApp(bundle, { relaunch: true, launchArguments: [...fixture, '-e2e-reset-fixture'] });
  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await expect(screen.getByText(generatedCover).first()).toBeVisible();

  // Cancelling the crop keeps the generated cover.
  await screen.getByRole('button', 'Change cover').tap();
  await pickNewestPhoto(screen);
  await expect(screen.getByText('Pinch to zoom  ·  Drag to reposition').first()).toBeVisible({ timeout: 15_000 });
  await tapVisibleCenter(screen.getByRole('button', 'Cancel'));
  await expect(screen.getByText(generatedCover).first()).toBeVisible();

  await screen.getByRole('button', 'Change cover').tap();
  await pickNewestPhoto(screen);
  await tapVisibleCenter(screen.getByRole('button', 'Use Photo'));
  await expect(screen.getByRole('button', 'Use Photo')).toBeHidden();
  await expect(screen.getByText(generatedCover).first()).toBeHidden();

  await device.openApp(bundle, { relaunch: true, launchArguments: fixture });
  await screen.getByTestId('book.card.E2E-Listening-Book').tap();
  await expect(screen.getByRole('button', 'Change cover')).toBeVisible();
  await expect(screen.getByText(generatedCover).first()).toBeHidden();

  await screen.getByRole('button', 'Change cover').longPress();
  await screen.getByRole('button', 'Remove cover').tap();
  await expect(screen.getByText(generatedCover).first()).toBeVisible();
});
