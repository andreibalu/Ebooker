import { existsSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { appDataPath } from './simulator.js';

// The ids and folder names `E2EDownloadedAudioFixtures` (`-e2e-downloaded-audio`) writes. Keep both
// files in step. Every entry is a real file or folder in the app's Application Support.
export const downloadedAudioIDs = {
  leftover: 'E2E0DA01-0000-4000-8000-000000000001',
  oldBackup: 'E2E0DA02-0000-4000-8000-000000000002',
  restoreBackup: 'E2E0DA03-0000-4000-8000-000000000003',
  freshBackup: 'E2E0DA04-0000-4000-8000-000000000004',
  labelledBackup: 'E2E0DA05-0000-4000-8000-000000000005',
  claimedDestination: 'E2E0DA06-0000-4000-8000-000000000006',
  abandonedABS: 'E2E0DA07-0000-4000-8000-000000000007',
  finalizingAttempt: 'E2E0DA08-0000-4000-8000-000000000008',
} as const;

/** The app's `Application Support` on the host, for checking what really is on disk. */
export function appSupportPath(...parts: string[]): string {
  return join(appDataPath(), 'Library', 'Application Support', ...parts);
}

export function onDisk(...parts: string[]): boolean {
  return existsSync(appSupportPath(...parts));
}

/** File names directly inside a folder, or an empty list when it is missing. */
export function filesIn(...parts: string[]): string[] {
  try {
    return readdirSync(appSupportPath(...parts));
  } catch {
    return [];
  }
}

export const transactionPath = (id: string): string[] => ['Audiobooks', '.transactions', id];
