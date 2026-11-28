import { expect, type Screen } from 'e2e';
import { ABS_PASSWORD, ABS_USERNAME } from './fake-audiobookshelf.js';

export type Keyboard = { typeFocusedText: (text: string) => Promise<void>; submitFocused: () => Promise<void> };

export async function openConnectSheet(screen: Screen) {
  // The first tap selects Shelves; tapping the selected tab opens its source menu. Right after a
  // reset launch a tap can be dropped, so tap one at a time until the menu shows.
  const source = screen.getByRole('button', /Audiobookshelf/);
  for (let attempt = 0; attempt < 4; attempt++) {
    await screen.getByTestId('shelvesTab').tap();
    await expect.poll(() => source.isVisible(), { timeout: 3_000 }).toBe(true).catch(() => undefined);
    if (await source.isVisible()) break;
  }
  await source.tap();
  await expect(screen.getByTestId('abs.connect.server')).toBeVisible();
}

export async function signIn(screen: Screen, keyboard: Keyboard, server: string, password = ABS_PASSWORD) {
  await screen.getByTestId('abs.connect.server').fill(server);
  await screen.getByTestId('abs.connect.username').fill(ABS_USERNAME);
  await screen.getByTestId('abs.connect.username').press('Enter');
  await keyboard.typeFocusedText(password);
  await keyboard.submitFocused();
}
