import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import { DETAILS, LISTS, NOT_RUN, RESULTS, copiedText, countText, newRun } from './run.mjs';

const acceptance = readFileSync(new URL('../../docs/release-acceptance.md', import.meta.url), 'utf8');
const template = acceptance.match(/```text\n([\s\S]*?)```/)[1];

test('every acceptance row is on the phone with the same class and order', () => {
  const rows = [...acceptance.matchAll(/^\| ([A-Z]+-\d+) \| (\w+) ·/gm)].map(([, id, kind]) => `${id} ${kind}`);
  const checks = Object.values(LISTS).flatMap((list) => list.checks.map(({ id, kind }) => `${id} ${kind}`));
  assert.ok(rows.length > 0);
  assert.deepEqual(checks, rows);
});

test('commands, file names and scan limits match the document', () => {
  const limits = '1 GiB, 1,500,000 entries, 20,000 requests, 30 minutes';
  for (const check of Object.values(LISTS).flatMap((list) => list.checks)) {
    const row = acceptance.split('\n').find((line) => line.startsWith(`| ${check.id} |`)).replaceAll('\\|', '|');
    const steps = check.steps.join('\n');
    for (const [code] of row.matchAll(/`[^`]+`/g)) assert.ok(steps.includes(code), `${check.id} is missing ${code}`);
    assert.equal(steps.includes(limits), row.includes(limits), `${check.id} scan limits differ`);
  }
});

test('the copied text has the headings of the results template, in order', () => {
  const headings = (text) => text.split('\n').filter((line) => /^[A-Z].*:/.test(line)).map((line) => line.split(':')[0]);
  assert.deepEqual(headings(copiedText(LISTS.tv, newRun(LISTS.tv))), headings(template));
  assert.ok(template.includes([...RESULTS, NOT_RUN].join(' | ')));
});

test('a mixed run copies every row, with blocked and not run kept apart', () => {
  const run = newRun(LISTS.tv, { version: '0.2.0 (12)', device: 'Fire TV Stick 4K Max' });
  Object.assign(run.results, { 'A-01': 'pass', 'A-02': 'pass', 'A-03': 'pass', 'A-04': 'fail', 'A-05': 'blocked' });
  Object.assign(run.notes, { 'A-04': '  PIN screen\nlost   focus ', 'A-07': 'Needs a second profile' });

  assert.equal(countText(LISTS.tv, run), '3 pass, 1 fail, 1 blocked, 3 not run');
  assert.equal(
    copiedText(LISTS.tv, run),
    `Source commit:
Asset name and SHA-256:
Version / versionCode: 0.2.0 (12)
Signer or unsigned status:
Device or host identity: Fire TV Stick 4K Max
OS and relevant runtime state:

Rows:
- A-01: pass — blocker
- A-02: pass — blocker
- A-03: pass — blocker
- A-04: fail — blocker — PIN screen lost focus
- A-05: blocked — blocker
- A-06: not run — blocker
- A-07: not run — blocker — Needs a second profile
- A-08: not run — polish

Failures and limitations:
- A-04 fail (blocker)
- A-05 blocked (blocker)
- A-06 not run (blocker)
- A-07 not run (blocker)
- A-08 not run (polish)
Maintainer disposition:`,
  );
});

test('an untouched Windows run claims nothing', () => {
  const run = newRun(LISTS.windows);
  assert.equal(countText(LISTS.windows, run), '8 not run');
  assert.doesNotMatch(copiedText(LISTS.windows, run), /: (pass|fail|blocked)/);
});
