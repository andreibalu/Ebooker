#!/usr/bin/env node
// Checks the App Store listing drafts in store-listing/ and sends them to App Store Connect.
//
//   node scripts/store-listing.mjs check            offline: limits and the listing's own rules
//   node scripts/store-listing.mjs diff [version]   reads only: drafts against App Store Connect
//   node scripts/store-listing.mjs push <version>   writes the differences to that version
//
// It sets name, subtitle, keywords, promotional text, What's New, description, and the support,
// marketing and privacy URLs (from siteUrl in site/site.config.json). It never touches
// screenshots, prices, purchases or review details, and never submits the version.
// Requests go through scripts/asc-api.sh, which finds the key outside the repo.
import { execFileSync } from 'node:child_process';
import { readFileSync, readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const root = path.join(path.dirname(fileURLToPath(import.meta.url)), '..');
const APP = '6761081641';
const site = JSON.parse(readFileSync(path.join(root, 'site/site.config.json'), 'utf8')).siteUrl;
const EDITABLE = ['PREPARE_FOR_SUBMISSION', 'DEVELOPER_REJECTED', 'REJECTED', 'METADATA_REJECTED'];
// Draft heading: [App Store Connect attribute, character limit]
const FIELDS = {
  Name: ['name', 30],
  Subtitle: ['subtitle', 30],
  Keywords: ['keywords', 100],
  'Promotional text': ['promotionalText', 170],
  "What's New": ['whatsNew', 4000],
  Description: ['description', 4000],
};

const [mode, versionArg, ...rest] = process.argv.slice(2);
if (!['check', 'diff', 'push'].includes(mode) || rest.length || (mode === 'push' && !versionArg)) {
  console.error('Usage: node scripts/store-listing.mjs check | diff [version] | push <version>');
  process.exit(2);
}
const stop = message => { console.error(message); process.exit(1); };
const chars = text => [...text].length;
const words = text => text.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter(Boolean);

const problems = [];
const drafts = {};
for (const file of readdirSync(path.join(root, 'store-listing')).filter(f => /^[a-z]{2}(-[A-Z]{2})?\.md$/.test(f)).sort()) {
  const locale = file.slice(0, -3);
  const sections = Object.fromEntries(readFileSync(path.join(root, 'store-listing', file), 'utf8')
    .split(/^## /m).slice(1).map(s => [s.slice(0, s.indexOf('\n')).trim(), s.slice(s.indexOf('\n')).trim()]));
  const draft = { supportUrl: `${site}/support/`, marketingUrl: `${site}/`, privacyPolicyUrl: `${site}/privacy/` };
  for (const [heading, [field, limit]] of Object.entries(FIELDS)) {
    const text = sections[heading];
    if (!text) { problems.push(`${locale}: "${heading}" is missing or empty`); continue; }
    if (chars(text) > limit) problems.push(`${locale}: "${heading}" is ${chars(text)} characters, limit ${limit}`);
    if (/\b(android|google play|play store)\b/i.test(text)) problems.push(`${locale}: "${heading}" names another platform`);
    draft[field] = text;
  }
  if (draft.keywords) {
    if (Buffer.byteLength(draft.keywords) > 100) problems.push(`${locale}: keywords are ${Buffer.byteLength(draft.keywords)} bytes, limit 100`);
    if (/,\s|\s,/.test(draft.keywords)) problems.push(`${locale}: keywords have a space beside a comma`);
    const keywords = draft.keywords.split(',').map(k => k.trim().toLowerCase());
    const indexed = new Set(words(`${draft.name} ${draft.subtitle}`));
    for (const k of new Set(keywords)) {
      if (indexed.has(k)) problems.push(`${locale}: keyword "${k}" repeats the name or subtitle`);
      if (keywords.filter(other => other === k).length > 1) problems.push(`${locale}: keyword "${k}" appears twice`);
    }
  }
  if (draft.description && !draft.description.includes(`${site}/terms/`)) problems.push(`${locale}: the description has no link to ${site}/terms/`);
  drafts[locale] = draft;
}
if (problems.length) stop(problems.map(p => `✗ ${p}`).join('\n'));
console.log(`Drafts pass: ${Object.keys(drafts).join(', ')}`);
if (mode === 'check') process.exit(0);

function api(method, resource, body) {
  if (mode !== 'push' && method !== 'GET') throw new Error(`${mode} only reads`);
  const args = [path.join(root, 'scripts/asc-api.sh'), method, resource];
  if (body) args.push(JSON.stringify(body));
  try {
    return JSON.parse(execFileSync('bash', args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }));
  } catch (error) {
    return stop(`${method} ${resource} failed: ${error.stdout || error.stderr || error.message}`);
  }
}
const stateOf = item => item.attributes.appVersionState ?? item.attributes.state ?? item.attributes.appStoreState;
const localizations = (parent, id) => api('GET', `/v1/${parent}s/${id}/${parent}Localizations?limit=50`).data;

const versions = api('GET', `/v1/apps/${APP}/appStoreVersions?limit=50`).data.filter(v => v.attributes.platform === 'IOS');
const version = versionArg ? versions.find(v => v.attributes.versionString === versionArg) : versions[0];
if (!version) stop(`App Store Connect has no iOS version ${versionArg ?? ''}.`);
const infos = api('GET', `/v1/apps/${APP}/appInfos`).data;
const info = infos.find(i => EDITABLE.includes(stateOf(i))) ?? infos[0];
console.log(`Version ${version.attributes.versionString}: ${stateOf(version)}`);

if (mode === 'push') {
  if (!EDITABLE.includes(stateOf(version)) || !EDITABLE.includes(stateOf(info))) {
    stop('That version cannot be edited. Create the next version first (docs/ios/release.md).');
  }
  // A What's New that already shipped means nobody refreshed the drafts for this version.
  for (const old of versions.filter(v => v !== version).slice(0, 5)) {
    const stale = localizations('appStoreVersion', old.id).map(l => l.attributes)
      .filter(a => a.whatsNew && a.whatsNew.trim() === drafts[a.locale]?.whatsNew).map(a => a.locale);
    if (stale.length) stop(`The What's New draft already shipped with ${old.attributes.versionString} (${stale.join(', ')}). Refresh the drafts first.`);
  }
}

const show = text => (text == null ? '(none)' : JSON.stringify(chars(text) > 90 ? `${[...text].slice(0, 87).join('')}...` : text));
const targets = [
  { parent: 'appInfo', id: info.id, fields: ['name', 'subtitle', 'privacyPolicyUrl'] },
  { parent: 'appStoreVersion', id: version.id, fields: ['keywords', 'promotionalText', 'whatsNew', 'description', 'supportUrl', 'marketingUrl'] },
];
let changes = 0;
for (const { parent, id, fields } of targets) {
  const type = `${parent}Localizations`;
  const live = localizations(parent, id);
  for (const [locale, draft] of Object.entries(drafts)) {
    const current = live.find(l => l.attributes.locale === locale);
    const changed = fields.filter(f => (current?.attributes[f] ?? '').trim() !== draft[f]);
    for (const f of changed) console.log(`${locale} ${f}\n  - ${show(current?.attributes[f])}\n  + ${show(draft[f])}`);
    changes += changed.length;
    if (mode !== 'push' || !changed.length) continue;
    const attributes = Object.fromEntries(changed.map(f => [f, draft[f]]));
    if (current) api('PATCH', `/v1/${type}/${current.id}`, { data: { type, id: current.id, attributes } });
    else api('POST', `/v1/${type}`, { data: { type, attributes: { locale, ...attributes }, relationships: { [parent]: { data: { type: `${parent}s`, id } } } } });
  }
}
console.log(changes ? `${changes} field(s) ${mode === 'push' ? 'updated' : 'differ'}.` : 'App Store Connect matches the drafts.');
