import { expect, type Locator, type Screen } from 'e2e';
import { test, tapVisibleCenter, revealInGrid, typeInto, fillSearchWhenSettled, openLibrarySearch, scopeSegment, chooseFilter as choose } from './native-actions.js';
import { setTimeout as delay } from 'node:timers/promises';
import { bundle, openURL } from '../support/simulator.js';

// Slice 07: book search beside Moment search, the Library filter bar, sort direction, series and
// lists. `-e2e-library-mix` adds eight books to the two standard ones (see E2EFixtures.swift):
//
//   book                     source     files   status        series / list
//   E2E The Listening Book   own        here    not started   (favorite, 600 s)
//   E2E Another Book         own        here    not started   (300 s)
//   E2E Finished Book        own        here    finished      author "Zoë Müller"
//   E2E In Progress Book     own        here    in progress   Road Trip (30 s left)
//   E2E Listened Only Book   own        here    in progress   Up Next (20 s in, no progress marker)
//   E2E Harbour One/Two/Ten  own        here    not started   series Harbour Chronicles 1 / 2 / 10,
//                                                              list Harbour Reads (One: and Road Trip)
//   E2E Free Stream Book     LibriVox   stream  not started
//   E2E Shelf Server Book    ABS        stream  not started
const launch = ['-e2e-fixture', '-e2e-library-mix', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO'];
const reset = [...launch, '-e2e-reset-fixture'];

const folder = {
  listening: 'E2E-Listening-Book',
  another: 'E2E-Another-Book',
  finished: 'E2E-Finished-Book',
  inProgress: 'E2E-In-Progress-Book',
  listenedOnly: 'E2E-Listened-Only-Book',
  harbourOne: 'E2E-Harbour-One',
  harbourTwo: 'E2E-Harbour-Two',
  harbourTen: 'E2E-Harbour-Ten',
  freeStream: 'E2E-Free-Stream-Book',
  shelfServer: 'E2E-Shelf-Server-Book',
} as const;
const everyFolder = Object.values(folder);

const card = (screen: Screen, name: string): Locator => screen.getByTestId(`book.card.${name}`);
const searchRow = (screen: Screen, title: string): Locator => screen.getByTestId(`librarySearch.row.${title}`);
const searchField = 'Search books';

/** Asserts exactly `shown` of the ten books are in the grid. The grid is lazy, so scroll to each. */
async function expectGrid(screen: Screen, shown: string[]): Promise<void> {
  for (const name of everyFolder.filter((name) => !shown.includes(name))) {
    await expect(card(screen, name)).toBeHidden();
  }
  for (const name of shown) {
    await revealInGrid(screen, card(screen, name));
    await expect(card(screen, name)).toBeVisible();
  }
}

/** Long-presses a card for its context menu, scrolling it into view first: the grid is lazy. */
async function longPressCard(screen: Screen, name: string): Promise<void> {
  await revealInGrid(screen, card(screen, name));
  await card(screen, name).longPress();
}

/** Taps a card for its detail page, scrolling it into view first: the grid is lazy. */
async function openCard(screen: Screen, name: string): Promise<void> {
  await revealInGrid(screen, card(screen, name));
  await card(screen, name).tap();
}

async function openLibrary(screen: Screen): Promise<void> {
  await screen.getByTestId('libraryTab').tap();
  await expect(screen.getByTestId('libraryFilters.status')).toBeVisible();
}

test('book search finds a book by title, author, folded accents, series and list, and ranks nothing it should hide', async ({ device, screen, app }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openLibrarySearch(screen, 'books');

  // The empty query lists recent books, not an empty sheet.
  await expect(screen.getByTestId('librarySearch.recent')).toBeVisible();

  // Title.
  await fillSearchWhenSettled(screen, searchField, 'listening');
  await expect(searchRow(screen, 'E2E The Listening Book')).toBeVisible();
  await expect(searchRow(screen, 'E2E Another Book')).toBeHidden();
  await expect(searchRow(screen, 'E2E Listened Only Book')).toBeHidden();
  await app.screenshot('library-search-title');

  // Author.
  await fillSearchWhenSettled(screen, searchField, 'marcus');
  await expect(searchRow(screen, 'E2E In Progress Book')).toBeVisible();
  await expect(searchRow(screen, 'E2E The Listening Book')).toBeHidden();

  // Accents fold both ways: the author is "Zoë Müller".
  for (const query of ['zoe muller', 'ZOË MÜLLER', 'muller']) {
    await fillSearchWhenSettled(screen, searchField, query);
    await expect(searchRow(screen, 'E2E Finished Book')).toBeVisible();
    await expect(searchRow(screen, 'E2E In Progress Book')).toBeHidden();
  }

  // Series name, which no title or author contains.
  await fillSearchWhenSettled(screen, searchField, 'chronicles');
  for (const title of ['E2E Harbour One', 'E2E Harbour Two', 'E2E Harbour Ten']) {
    await expect(searchRow(screen, title)).toBeVisible();
  }
  await expect(searchRow(screen, 'E2E Finished Book')).toBeHidden();
  await app.screenshot('library-search-series');

  // List name.
  await fillSearchWhenSettled(screen, searchField, 'road trip');
  await expect(searchRow(screen, 'E2E In Progress Book')).toBeVisible();
  await expect(searchRow(screen, 'E2E Harbour One')).toBeVisible();
  await expect(searchRow(screen, 'E2E Harbour Two')).toBeHidden();

  // Every word must match, in any field: one title word plus one series word.
  await fillSearchWhenSettled(screen, searchField, 'harbour chronicles ten');
  await expect(searchRow(screen, 'E2E Harbour Ten')).toBeVisible();
  await expect(searchRow(screen, 'E2E Harbour One')).toBeHidden();

  await fillSearchWhenSettled(screen, searchField, 'zzzzmissing');
  await expect(screen.getByTestId('librarySearch.noResults')).toBeVisible();
});

test('book search lists the same books the Library tab shows, streams included', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openLibrarySearch(screen, 'books');
  await fillSearchWhenSettled(screen, searchField, 'e2e');
  // Streaming books are in the Library tab, so search finds them too.
  for (const title of ['E2E Free Stream Book', 'E2E Shelf Server Book']) {
    await screen.scrollUntilVisible(searchRow(screen, title));
    await expect(searchRow(screen, title)).toBeVisible();
    // Offline, so Play is disabled rather than starting a stream that can't load.
    await expect(screen.getByTestId(`librarySearch.play.${title}`)).toBeDisabled();
  }
});

test('a book search result opens its detail, and its Play button opens the player', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openLibrarySearch(screen, 'books');
  await fillSearchWhenSettled(screen, searchField, 'another');

  // The row opens the book's page inside the sheet.
  await searchRow(screen, 'E2E Another Book').tap();
  await expect(screen.getByTestId('book.play')).toBeVisible();
  await expect(screen.getByText('E2E Another Book').first()).toBeVisible();
  // Its Play dismisses the sheet, then opens the player on that book.
  await screen.getByTestId('book.play').tap();
  await expect(screen.getByTestId('player.title')).toHaveText('E2E Another Book');
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  // The player cover is still rising: a tap now can land on the button below Play.
  await tapVisibleCenter(screen.getByTestId('player.playPause'));
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Play playback');
  await screen.getByRole('button', 'Close player').tap();
  await expect(screen.getByTestId('librarySearchButton')).toBeVisible();
  await expect(screen.getByTestId('librarySearchButton')).toBeVisible();
  await expect(screen.getByPlaceholder(searchField)).toBeHidden();

  // The row's own Play does the same without opening the page.
  await openLibrarySearch(screen, 'books');
  await fillSearchWhenSettled(screen, searchField, 'another');
  await tapVisibleCenter(screen.getByTestId('librarySearch.play.E2E Another Book'));
  await expect(screen.getByTestId('player.title')).toHaveText('E2E Another Book');
  await screen.getByTestId('player.playPause').tap();
});

test('the search sheet keeps Moment search working, carries the query across scopes and remembers the scope', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: [...reset, '-e2e-moment-search'] });
  // Books is the default scope after a reset.
  await screen.getByTestId('librarySearchButton').tap();
  await expect(screen.getByPlaceholder(searchField)).toBeVisible();

  await tapVisibleCenter(await scopeSegment(screen, 'moments'));
  await expect(screen.getByPlaceholder('Search saved moments')).toBeVisible();
  await fillSearchWhenSettled(screen, 'Search saved moments', 'lantern');
  await expect(screen.getByTestId('momentSearch.row.E2E Harbor')).toBeVisible();

  // The same words, as a book search: nothing is titled "lantern".
  await tapVisibleCenter(await scopeSegment(screen, 'books'));
  await expect(screen.getByPlaceholder(searchField)).toBeVisible();
  await expect(screen.getByTestId('librarySearch.noResults')).toBeVisible();
  await expect(screen.getByTestId('momentSearch.row.E2E Harbor')).toBeHidden();

  // Leave on Moments: the next open, and the next launch, start there.
  await tapVisibleCenter(await scopeSegment(screen, 'moments'));
  await expect(screen.getByTestId('momentSearch.row.E2E Harbor')).toBeVisible();
  // An active search bar replaces Done with its Close button: end the search, then close the sheet.
  await tapVisibleCenter(screen.getByRole('button', 'Close'));
  await tapVisibleCenter(screen.getByTestId('momentSearch.done'));
  await device.openApp(bundle, { relaunch: true, launchArguments: [...launch, '-e2e-moment-search'] });
  await screen.getByTestId('librarySearchButton').tap();
  await expect(screen.getByPlaceholder('Search saved moments')).toBeVisible();
  await expect(screen.getByTestId('momentSearch.recent')).toBeVisible();
});

test('Status and Hide Finished filter the Library, and Hide Finished yields to an explicit Status', async ({ device, screen, app }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openLibrary(screen);
  await app.screenshot('library-filters-bar');

  // In progress by either signal: a progress marker, or listening time with none.
  await choose(screen, 'status', 'In Progress');
  await expectGrid(screen, [folder.inProgress, folder.listenedOnly]);

  await choose(screen, 'status', 'Not Started');
  await expectGrid(screen, [folder.listening, folder.another, folder.harbourOne, folder.harbourTwo,
    folder.harbourTen, folder.freeStream, folder.shelfServer]);

  await choose(screen, 'status', 'Finished');
  await expectGrid(screen, [folder.finished]);

  await choose(screen, 'status', 'All');
  await screen.getByTestId('libraryFilters.status').tap();
  await screen.getByRole('button', 'Hide Finished').last().tap();
  await expect(card(screen, folder.finished)).toBeHidden();
  await revealInGrid(screen, card(screen, folder.inProgress));
  await expect(card(screen, folder.inProgress)).toBeVisible();

  // The switch is a saved preference; the Status choice is not.
  await device.openApp(bundle, { relaunch: true, launchArguments: launch });
  await openLibrary(screen);
  await expect(card(screen, folder.finished)).toBeHidden();

  // Asking for Finished books outranks hiding them.
  await choose(screen, 'status', 'Finished');
  await expectGrid(screen, [folder.finished]);

  // Reset launches turn the switch off again.
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openLibrary(screen);
  await revealInGrid(screen, card(screen, folder.finished));
  await expect(card(screen, folder.finished)).toBeVisible();
});

test('Availability and Source filter the Library, and an empty result offers Clear Filters', async ({ device, screen, app }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openLibrary(screen);

  await choose(screen, 'availability', 'Streaming');
  await expectGrid(screen, [folder.freeStream, folder.shelfServer]);
  await choose(screen, 'availability', 'Downloaded');
  await expect(card(screen, folder.freeStream)).toBeHidden();
  await expect(card(screen, folder.shelfServer)).toBeHidden();
  await revealInGrid(screen, card(screen, folder.listening));
  await expect(card(screen, folder.listening)).toBeVisible();
  await choose(screen, 'availability', 'All');

  // Three sources are present, so the Source chip shows.
  await choose(screen, 'source', 'LibriVox');
  await expectGrid(screen, [folder.freeStream]);
  await choose(screen, 'source', 'Audiobookshelf');
  await expectGrid(screen, [folder.shelfServer]);
  await choose(screen, 'source', 'My Files');
  await expect(card(screen, folder.freeStream)).toBeHidden();
  await expect(card(screen, folder.shelfServer)).toBeHidden();
  await choose(screen, 'source', 'All');

  // Filters combine: no finished book is streaming.
  await choose(screen, 'status', 'Finished');
  await choose(screen, 'availability', 'Streaming');
  await expect(screen.getByText('No Matching Books').first()).toBeVisible();
  await app.screenshot('library-filters-empty');
  for (const name of everyFolder) await expect(card(screen, name)).toBeHidden();

  await screen.getByTestId('libraryFilters.clear').tap();
  await expect(screen.getByText('No Matching Books')).toBeHidden();
  await revealInGrid(screen, card(screen, folder.listening));
  await expect(card(screen, folder.listening)).toBeVisible();
});

test('the Source chip is hidden while the library holds books from one source', async ({ device, screen }) => {
  // The two standard books only: both are own files.
  await device.openApp(bundle, { relaunch: true, launchArguments: ['-e2e-fixture', '-e2e-reset-fixture', '-onboardingComplete', 'YES', '-startOnFreeBooks', 'NO'] });
  await openLibrary(screen);
  await expect(screen.getByTestId('libraryFilters.availability')).toBeVisible();
  await expect(screen.getByTestId('libraryFilters.source')).toBeHidden();
});

test('Remaining Time sorts least first, Reverse Order flips it and survives relaunch, Author keeps a series in book order', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openLibrary(screen);

  // First card only: the grid is lazy, and the comparator's edge cases (finished and unknown
  // durations always last, ties by id) belong to the unit tests.
  const cards = screen.getByTestId(/^book\.card\./);
  await choose(screen, 'sort', 'Remaining Time');
  await expect(cards.first()).toHaveAccessibleName(/E2E In Progress Book/);

  await screen.getByTestId('libraryFilters.sort').tap();
  await screen.getByRole('button', 'Reverse Order').last().tap();
  await expect(cards.first()).toHaveAccessibleName(/E2E The Listening Book/);

  await device.openApp(bundle, { relaunch: true, launchArguments: launch });
  await openLibrary(screen);
  await expect(cards.first()).toHaveAccessibleName(/E2E The Listening Book/);

  // The sort menu behind the tab title is the same control.
  await screen.getByTestId('libraryTab').tap();
  await screen.getByRole('button', 'Reverse Order').last().tap();
  await expect(cards.first()).toHaveAccessibleName(/E2E In Progress Book/);

  // Series order (1, 2, 10), not title order (One, Ten, Two): One and Two share the first row.
  await choose(screen, 'sort', 'Author');
  await choose(screen, 'list', 'Harbour Reads');
  await expectGrid(screen, [folder.harbourOne, folder.harbourTwo, folder.harbourTen]);
  const one = await card(screen, folder.harbourOne).boundingBox();
  const two = await card(screen, folder.harbourTwo).boundingBox();
  if (!one || !two) throw new Error('Series cards have no bounds');
  expect(Math.abs(one.y - two.y)).toBeLessThan(2);
  expect(two.x).toBeGreaterThan(one.x);
});

test('Add to Up Next and a new list put books on lists the List chip filters by, and a list can be renamed and deleted', async ({ device, screen, app }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openLibrary(screen);

  // Up Next already holds one fixture book.
  await choose(screen, 'list', 'Up Next');
  await expectGrid(screen, [folder.listenedOnly]);
  await choose(screen, 'list', 'All');

  await longPressCard(screen, folder.another);
  await screen.getByRole('button', 'Add to Up Next').tap();
  await choose(screen, 'list', 'Up Next');
  await expectGrid(screen, [folder.listenedOnly, folder.another]);
  await choose(screen, 'list', 'All');

  // A new list from the Lists sheet holds the book it was made for.
  await longPressCard(screen, folder.listening);
  await screen.getByRole('button', 'Lists…').tap();
  await expect(screen.getByTestId('listPicker.row.Up Next')).toBeVisible();
  await expect(screen.getByTestId('listPicker.row.Road Trip')).toBeVisible();
  await typeInto(screen.getByTestId('listPicker.newField'), 'Weekend');
  // By position: the accessibility tree puts the Add button behind the keyboard, which stops above it.
  await tapVisibleCenter(screen.getByTestId('listPicker.add'));
  await expect(screen.getByTestId('listPicker.row.Weekend')).toBeVisible();
  await app.screenshot('library-lists-picker');
  await tapVisibleCenter(screen.getByTestId('listPicker.done'));

  await choose(screen, 'list', 'Weekend');
  await expectGrid(screen, [folder.listening]);
  await choose(screen, 'list', 'All');

  // The same sheet renames a list for every book on it, and deletes it.
  await longPressCard(screen, folder.inProgress);
  await screen.getByRole('button', 'Lists…').tap();
  await screen.getByTestId('listPicker.menu.Road Trip').tap();
  await screen.getByRole('button', 'Rename…').tap();
  // An alert's field carries no identifier, only its placeholder. It opens holding the list's name.
  const renameField = screen.getByPlaceholder('List name');
  await expect(renameField).toHaveValue('Road Trip');
  await typeInto(renameField, 'Holiday', { clear: true });
  await tapVisibleCenter(screen.getByTestId('listPicker.renameSave').last());
  await expect(screen.getByTestId('listPicker.row.Holiday')).toBeVisible();
  await expect(screen.getByTestId('listPicker.row.Road Trip')).toBeHidden();
  await tapVisibleCenter(screen.getByTestId('listPicker.done'));
  await choose(screen, 'list', 'Holiday');
  // Both books that were on Road Trip moved with it.
  await expectGrid(screen, [folder.inProgress, folder.harbourOne]);
  await choose(screen, 'list', 'All');

  await longPressCard(screen, folder.inProgress);
  await screen.getByRole('button', 'Lists…').tap();
  await screen.getByTestId('listPicker.menu.Holiday').tap();
  await screen.getByRole('button', 'Delete List…').tap();
  await expect(screen.getByText(/Removes the list from 2 books\. The books stay in your library\./).first()).toBeVisible();
  await screen.getByTestId('listPicker.deleteConfirm').last().tap();
  await expect(screen.getByTestId('listPicker.row.Holiday')).toBeHidden();
  await tapVisibleCenter(screen.getByTestId('listPicker.done'));
  // Up Next can't be deleted, and the books stay.
  await screen.getByTestId('libraryFilters.list').tap();
  await expect(screen.getByRole('button', 'Holiday')).toBeHidden();
  await expect(screen.getByRole('button', 'Up Next').last()).toBeVisible();
  await screen.getByRole('button', 'All').last().tap();
  await revealInGrid(screen, card(screen, folder.inProgress));
  await expect(card(screen, folder.inProgress)).toBeVisible();

  // Lists are saved with the library.
  await device.openApp(bundle, { relaunch: true, launchArguments: launch });
  await openLibrary(screen);
  await choose(screen, 'list', 'Up Next');
  await expectGrid(screen, [folder.listenedOnly, folder.another]);
});

test('Edit Details sets the series and book number, and the detail page shows them across relaunch', async ({ device, screen, app }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openLibrary(screen);
  await openCard(screen, folder.another);
  await expect(screen.getByTestId('bookDetail.series')).toBeHidden();

  await screen.getByTestId('book.actions').tap();
  await screen.getByRole('button', 'Edit Details').tap();
  await typeInto(screen.getByTestId('editDetails.series'), 'Lantern Saga');
  await typeInto(screen.getByTestId('editDetails.number'), '2.5');
  await tapVisibleCenter(screen.getByTestId('editDetails.save'));
  await expect(screen.getByTestId('bookDetail.series')).toHaveText('Lantern Saga · Book 2.5');
  await app.screenshot('book-detail-series');

  await device.openApp(bundle, { relaunch: true, launchArguments: launch });
  await openLibrary(screen);
  await openCard(screen, folder.another);
  await expect(screen.getByTestId('bookDetail.series')).toHaveText('Lantern Saga · Book 2.5');

  // The series is searchable and survives clearing the number.
  await screen.getByTestId('book.actions').tap();
  await screen.getByRole('button', 'Edit Details').tap();
  await tapVisibleCenter(screen.getByTestId('editDetails.number'));
  await screen.getByTestId('editDetails.number').clear();
  await tapVisibleCenter(screen.getByTestId('editDetails.save'));
  await expect(screen.getByTestId('bookDetail.series')).toHaveText('Lantern Saga');
  await screen.getByTestId('BackButton').tap();
  await openLibrarySearch(screen, 'books');
  await fillSearchWhenSettled(screen, searchField, 'lantern saga');
  await expect(searchRow(screen, 'E2E Another Book')).toBeVisible();
  await expect(searchRow(screen, 'E2E The Listening Book')).toBeHidden();
});

test('the detail page shows a book\'s lists and opens the same list sheet', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openLibrary(screen);
  await openCard(screen, folder.inProgress);
  await expect(screen.getByTestId('bookDetail.lists')).toContainText('Road Trip');
  await screen.getByTestId('bookDetail.lists').tap();
  await expect(screen.getByTestId('listPicker.row.Road Trip')).toBeVisible();
  await screen.getByTestId('listPicker.row.Up Next').tap();
  await tapVisibleCenter(screen.getByTestId('listPicker.done'));
  await expect(screen.getByTestId('bookDetail.lists')).toContainText('Up Next');
});

test('a detail page opened under a Status filter stays open after Play moves the book out of the filter', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openLibrary(screen);
  await choose(screen, 'status', 'Not Started');
  await expect(card(screen, folder.finished)).toBeHidden();
  await openCard(screen, folder.another);
  await expect(screen.getByTestId('book.play')).toBeVisible();

  await screen.getByTestId('book.play').tap();
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  // Let it listen, so the book is no longer "not started".
  await expect(screen.getByTestId('player.scrubber')).toHaveValue(/^00:(0[1-9]|[1-5]\d) of 05:00$/, { timeout: 15_000 });
  await screen.getByTestId('player.playPause').tap();
  await screen.getByRole('button', 'Close player').tap();

  // Still the book's page, not the grid it was pushed from.
  await expect(screen.getByTestId('book.play')).toBeVisible();
  await expect(screen.getByTestId('book.progressSummary')).toBeVisible();
  // Back in the grid, the filter now leaves the book out.
  await screen.getByTestId('BackButton').tap();
  await expect(screen.getByTestId('libraryFilters.status')).toBeVisible();
  await expect(card(screen, folder.another)).toBeHidden();
  await choose(screen, 'status', 'In Progress');
  await revealInGrid(screen, card(screen, folder.another));
  await expect(card(screen, folder.another)).toBeVisible();
});

test('a Play that finishes loading after the search sheet closed opens the player once, and leaves nothing behind for the next dismissal', async ({ device, screen }) => {
  // The hook holds playback start for twelve seconds, so the sheet can close before it finishes.
  await device.openApp(bundle, { relaunch: true, launchArguments: [...reset, '-e2e-search-play-delay', '12'] });
  await openLibrarySearch(screen, 'books');
  await fillSearchWhenSettled(screen, searchField, 'another');
  await tapVisibleCenter(screen.getByTestId('librarySearch.play.E2E Another Book'));
  // An active search bar replaces Done with its Close button: end the search, then close the sheet.
  await tapVisibleCenter(screen.getByRole('button', 'Close'));
  await tapVisibleCenter(screen.getByTestId('momentSearch.done'));
  await expect(screen.getByPlaceholder(searchField)).toBeHidden();
  await expect(screen.getByTestId('player.title')).toBeHidden();

  // The user asked to play, so the late request opens the player directly.
  await expect(screen.getByTestId('player.title')).toHaveText('E2E Another Book', { timeout: 30_000 });
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Pause playback');
  // The player cover is still rising: a tap now can land on the button below Play.
  await tapVisibleCenter(screen.getByTestId('player.playPause'));
  await expect(screen.getByTestId('player.playPause')).toHaveAccessibleName('Play playback');
  await screen.getByRole('button', 'Close player').tap();
  await expect(screen.getByTestId('librarySearchButton')).toBeVisible();

  // Opening and closing search again must not raise the player: no request is waiting.
  await openLibrarySearch(screen, 'books');
  // An active search bar replaces Done with its Close button: end the search, then close the sheet.
  await tapVisibleCenter(screen.getByRole('button', 'Close'));
  await tapVisibleCenter(screen.getByTestId('momentSearch.done'));
  await expect(screen.getByPlaceholder(searchField)).toBeHidden();
  await expect(screen.getByTestId('librarySearchButton')).toBeVisible();
  await expect(screen.getByTestId('player.title')).toBeHidden();
});

test('a Play that finishes loading after a download link reset the app does not raise the player', async ({ device, screen }) => {
  // Same setup as above, but the download Live Activity's link arrives while the Play is loading:
  // it closes the sheets and the player, and the late request must not undo that.
  await device.openApp(bundle, { relaunch: true, launchArguments: [...reset, '-e2e-search-play-delay', '12'] });
  await openLibrarySearch(screen, 'books');
  await fillSearchWhenSettled(screen, searchField, 'another');
  await tapVisibleCenter(screen.getByTestId('librarySearch.play.E2E Another Book'));
  await tapVisibleCenter(screen.getByRole('button', 'Close'));
  await tapVisibleCenter(screen.getByTestId('momentSearch.done'));
  await expect(screen.getByPlaceholder(searchField)).toBeHidden();

  openURL('unpaged://library/downloads');
  // iOS may ask before a link from outside opens the app.
  const open = screen.getByRole('button', 'Open');
  await expect.poll(() => open.isVisible(), { timeout: 3_000 }).toBe(true).catch(() => undefined);
  if (await open.isVisible()) await open.tap();
  await expect(screen.getByTestId('librarySearchButton')).toBeVisible();

  // The hold is twelve seconds from the tap, and the earlier steps took part of it. Wait it out
  // with margin: the earlier test shows this request opens the player when nothing reset the app.
  await delay(16_000);
  await expect(screen.getByTestId('player.title')).toBeHidden();
  await expect(screen.getByTestId('librarySearchButton')).toBeVisible();
});

test('a List filter follows its list through a rename, and a blank name can\'t be saved', async ({ device, screen }) => {
  await device.openApp(bundle, { relaunch: true, launchArguments: reset });
  await openLibrary(screen);
  await choose(screen, 'list', 'Road Trip');
  await expectGrid(screen, [folder.inProgress, folder.harbourOne]);

  await longPressCard(screen, folder.inProgress);
  await screen.getByRole('button', 'Lists…').tap();
  await screen.getByTestId('listPicker.menu.Road Trip').tap();
  await screen.getByRole('button', 'Rename…').tap();
  // Clearing the field leaves nothing to save.
  const alertField = screen.getByPlaceholder('List name');
  await expect(alertField).toHaveValue('Road Trip');
  await tapVisibleCenter(alertField);
  await alertField.clear();
  await expect(screen.getByTestId('listPicker.renameSave').last()).toBeDisabled();
  await typeInto(alertField, 'Holiday');
  await tapVisibleCenter(screen.getByTestId('listPicker.renameSave').last());
  await expect(screen.getByTestId('listPicker.row.Holiday')).toBeVisible();
  await tapVisibleCenter(screen.getByTestId('listPicker.done'));

  // No new choice: the chip and the grid moved to the new name.
  await expect(screen.getByTestId('libraryFilters.list')).toHaveValue('Holiday');
  await expectGrid(screen, [folder.inProgress, folder.harbourOne]);
});
