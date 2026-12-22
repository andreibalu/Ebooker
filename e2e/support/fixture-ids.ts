// The fixed ids `E2EFixtures.FixtureID` gives seeded rows, so a test can build
// `unpaged://book/<id>` and `unpaged://moment/<id>` links. Keep both files in step.
export const fixtureIDs = {
  /** "E2E The Listening Book", in every fixture launch. */
  listeningBook: 'E2E00000-0000-4000-8000-000000000001',
  /** "E2E First Moment" on the listening book, in every fixture launch. */
  firstMoment: 'E2E00000-0000-4000-8000-000000000101',
  /** `-e2e-moment-search` only: "E2E Missing Audio", an orphan the Library hides. */
  missingAudioBook: 'E2E00000-0000-4000-8000-000000000003',
  /** `-e2e-moment-search` only: "E2E Orphan", the missing-audio book's moment. */
  orphanMoment: 'E2E00000-0000-4000-8000-000000000103',
} as const;
export const planted: number = "not a number";
