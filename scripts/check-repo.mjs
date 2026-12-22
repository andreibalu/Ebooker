#!/usr/bin/env node
// Repo rules from AGENTS.md that a script can check. CI runs this on every pull request.
// Run it from anywhere: node scripts/check-repo.mjs
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = file => fs.readFileSync(path.join(repo, file), 'utf8');
// Tracked files plus new ones not yet committed, so a local run sees what a PR would contain.
const files = execFileSync('git', ['ls-files', '-z', '--cached', '--others', '--exclude-standard'], { cwd: repo, encoding: 'utf8' })
  .split('\0')
  .filter(file => file && fs.existsSync(path.join(repo, file)));
const unique = values => [...new Set(values)].sort();
const matches = (text, regex) => [...text.matchAll(regex)].map(match => match[1]);

const pbxproj = read('Pageless.xcodeproj/project.pbxproj');
const infoPlist = read('Info.plist');
const failures = [];
const fail = (rule, message) => failures.push(`${rule}: ${message}`);

// The marketing version is the same everywhere.
{
  const version = read('VERSION').trim();
  const inProject = unique(matches(pbxproj, /MARKETING_VERSION = "?([^;"]+)"?;/g));
  if (inProject.length !== 1 || inProject[0] !== version) {
    fail('version', `VERSION is ${version}, but project.pbxproj has MARKETING_VERSION ${inProject.join(', ') || 'missing'}. Set both to the same value.`);
  }
}

// Apple frameworks only.
{
  if (/XC(Remote|Local)SwiftPackageReference|XCSwiftPackageProductDependency/.test(pbxproj)) {
    fail('packages', 'project.pbxproj links a Swift package. The iOS app uses Apple frameworks only.');
  }
  for (const file of files.filter(file => /(^|\/)(Package\.swift|Package\.resolved|Podfile|Cartfile)$/.test(file))) {
    fail('packages', `${file} adds a package manager. The iOS app uses Apple frameworks only.`);
  }
}

// Any second ATS key makes iOS ignore NSAllowsArbitraryLoads and breaks plain-http Audiobookshelf servers.
{
  const keys = unique(matches(infoPlist + pbxproj, /\b(NSAllows\w+|NSExceptionDomains|NSPinnedDomains)\b/g));
  if (keys.join() !== 'NSAllowsArbitraryLoads') {
    fail('ats', `NSAllowsArbitraryLoads must be the only ATS key, found: ${keys.join(', ') || 'none'}. See docs/ios/audiobookshelf.md.`);
  }
}

// Xcode synchronized folders ship whatever is in them.
{
  const allowed = {
    Pageless: /\.(swift|entitlements|storekit|xcprivacy)$|\.xcassets\//,
    PagelessDownloadActivity: /\.(swift|entitlements|plist)$|\.xcassets\//,
    PagelessStoreKitSetup: /\.swift$/,
    PagelessTests: /\.swift$|^PagelessTests\/Fixtures\//,
    PagelessUITests: /\.swift$/,
  };
  for (const file of files) {
    const rule = allowed[file.split('/')[0]];
    if (rule && !rule.test(file)) {
      fail('synced-folder', `${file} would ship in a build target. Move it out, or allow its type in scripts/check-repo.mjs.`);
    }
  }
}

// E2E launch hooks: the code, the table in e2e/README.md and the tests agree.
{
  const hook = /(-e2e-[a-z0-9-]*[a-z0-9])/g;
  const readAll = regex => files.filter(file => regex.test(file)).map(read).join('\n');
  const inCode = new Set(matches(readAll(/^Pageless\/.*\.swift$/), /"(-e2e-[a-z0-9-]+)"/g));
  const hookColumn = read('e2e/README.md').split('\n').filter(line => line.startsWith('| `-')).map(line => line.split(' | ')[0]).join('\n');
  const inDocs = new Set(matches(hookColumn, hook));
  const inTests = new Set(matches(readAll(/^e2e\/(tests|support)\/.*\.ts$/), /['"`](-e2e-[a-z0-9-]+)/g));
  if (!inCode.size || !inDocs.size || !inTests.size) fail('e2e-hooks', 'found no hooks to compare. Fix the patterns in scripts/check-repo.mjs.');
  for (const name of inCode) if (!inDocs.has(name)) fail('e2e-hooks', `${name} is in the app but not in the e2e/README.md table.`);
  for (const name of inDocs) if (!inCode.has(name)) fail('e2e-hooks', `${name} is in the e2e/README.md table but not in the app.`);
  for (const name of inTests) if (!inCode.has(name)) fail('e2e-hooks', `${name} is used by an E2E test but not in the app.`);
}

if (failures.length) {
  for (const failure of failures) console.error(process.env.GITHUB_ACTIONS ? `::error::${failure}` : `✗ ${failure}`);
  process.exit(1);
}
console.log('Repo checks passed.');
