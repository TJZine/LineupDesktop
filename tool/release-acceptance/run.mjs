// The checks and the copied text for the phone checklist.
//
// docs/release-acceptance.md owns the rows and the results template. The steps
// here are shortened for a phone. run_test.mjs fails when the row IDs, classes
// or template fields stop matching the document.

export const RESULTS = ['pass', 'fail', 'blocked'];
export const NOT_RUN = 'not run';

// Order and labels follow the results template.
export const DETAILS = [
  ['commit', 'Source commit'],
  ['asset', 'Asset name and SHA-256'],
  ['version', 'Version / versionCode'],
  ['signer', 'Signer or unsigned status'],
  ['device', 'Device or host identity'],
  ['os', 'OS and relevant runtime state'],
];

export const LISTS = {
  tv: {
    name: 'Android TV and Fire TV',
    checks: [
      {
        id: 'A-01',
        kind: 'blocker',
        where: 'At the computer',
        title: 'The APK is the right one',
        steps: [
          'Run the verify command from the release security doc on the exact APK.',
          'Package, version, alignment and signer are all correct.',
        ],
      },
      {
        id: 'A-02',
        kind: 'blocker',
        where: 'At the computer',
        title: 'The installed version is on record',
        steps: [
          'Do this before upgrading.',
          'Run `adb shell dumpsys package com.tjzine.lineup | grep -E "versionCode|signatures"`.',
          'Record the production `versionCode` and signer.',
        ],
      },
      {
        id: 'A-03',
        kind: 'blocker',
        where: 'Fire TV Stick 4K Max, Fire OS 8 (32-bit)',
        title: 'Upgrading keeps the lineup and sign-in',
        steps: [
          'Install over the existing app with `adb install -r`, without `-d`.',
          'Open Lineup. The lineup and sign-in are still there.',
        ],
      },
      {
        id: 'A-04',
        kind: 'blocker',
        where: 'Google TV or Android TV',
        title: 'A fresh install works from sign-in to playback',
        steps: [
          'Install the APK on a device without Lineup.',
          'Sign in with the code and enter a protected profile’s PIN.',
          'Choose a server, set up channels and open the Guide.',
          'Direct Play something typical, then change channel up and down.',
          'Use Back and Home, then resume.',
          'Reinstall the same APK with Downloader, without uninstalling. The lineup and sign-in remain.',
        ],
      },
      {
        id: 'A-05',
        kind: 'blocker',
        where: 'Fire TV and computer',
        title: 'The largest library scan finishes with room to spare',
        steps: [
          'Turn on diagnostics, then time a scan of the largest real library.',
          'No app-not-responding dialog appears.',
          'Record Library scan budget usage: `bytes`, `entries`, `requests` and `elapsedMs`.',
          'Record `adb shell dumpsys meminfo com.tjzine.lineup`.',
          'Usage is at most a third of each default: 1 GiB, 1,500,000 entries, 20,000 requests, 30 minutes.',
          'Report a shortfall before changing a limit.',
        ],
      },
      {
        id: 'A-06',
        kind: 'blocker',
        where: 'On the TV',
        title: 'Playback stops when you switch profile or sign out',
        steps: [
          'Play something, then switch profile.',
          'Play something again, then sign out.',
          'Both times, picture and sound stop before the next screen appears.',
        ],
      },
      {
        id: 'A-07',
        kind: 'blocker',
        where: 'On the TV',
        title: 'Relaunching restores everything',
        steps: [
          'Start signed in, with a saved lineup.',
          'Force-stop Lineup, then open it again.',
          'The profile, server and lineup return without signing in again.',
        ],
      },
      {
        id: 'A-08',
        kind: 'polish',
        where: 'On the TV',
        title: 'Media that can’t play fails clearly',
        steps: [
          'Try media this device shouldn’t play, such as DTS-only audio without that decoder.',
          'The error is clear, and you can recover from it.',
        ],
      },
    ],
  },
  windows: {
    name: 'Windows',
    checks: [
      {
        id: 'W-01',
        kind: 'blocker',
        where: 'On the PC',
        title: 'The PC’s starting state is on record',
        steps: [
          'Use a new local standard user on the laptop, or the assigned media PC.',
          'Record the Smart App Control state and the Windows version.',
          'If Smart App Control is on, record the block and leave it on. Run W-02 to W-08 on a PC where it’s off.',
        ],
      },
      {
        id: 'W-02',
        kind: 'blocker',
        where: 'On the PC',
        title: 'The downloaded ZIP is the right one',
        steps: [
          'Download the exact draft ZIP in Edge while signed in to GitHub.',
          'Run `Get-FileHash -Algorithm SHA256 .\\FILE.zip`. It matches the `.sha256` file and the release notes.',
          'Inspect the ZIP’s `Zone.Identifier`.',
          'Keep this exact ZIP and its digest.',
        ],
      },
      {
        id: 'W-03',
        kind: 'blocker',
        where: 'On the PC',
        title: 'It extracts and opens past SmartScreen',
        steps: [
          'Use Extract All in Explorer.',
          'The extracted EXE has `Zone.Identifier`.',
          'Record the SmartScreen dialog and the Run anyway path.',
          'Defender doesn’t quarantine a file.',
        ],
      },
      {
        id: 'W-04',
        kind: 'blocker',
        where: 'On the PC',
        title: 'First run works from sign-in to the Guide',
        steps: [
          'Sign in through the browser at `plex.tv/link`.',
          'Enter a protected profile’s PIN and choose a server.',
          'Scan the libraries, set up channels and open the Guide.',
        ],
      },
      {
        id: 'W-05',
        kind: 'blocker',
        where: 'Assigned media PC',
        title: 'SDR, HDR and fullscreen play, and playback stops on exit',
        steps: [
          'Play typical SDR media, then HDR media. Use fullscreen.',
          'Sign out while something is playing.',
          'Play something again, then switch profile.',
          'Both times, playback stops before the next screen appears.',
        ],
      },
      {
        id: 'W-06',
        kind: 'blocker',
        where: 'On the PC',
        title: 'Relaunching and updating keep your data',
        steps: [
          'Relaunch. Your data and sign-in are still there.',
          'Extract the update into a new folder and delete the old application folder.',
          'Open the new copy. Your data is still there.',
        ],
      },
      {
        id: 'W-07',
        kind: 'polish',
        where: 'On the PC',
        title: 'It runs after extracting with 7-Zip',
        steps: [
          'Extract the ZIP once with 7-Zip and record the result.',
          'The app runs, even if Mark of the Web isn’t carried over.',
        ],
      },
      {
        id: 'W-08',
        kind: 'polish',
        where: 'Windows Pro, optional',
        title: 'Missing Vulkan guidance appears',
        steps: [
          'Open Lineup in Windows Sandbox.',
          'Read the guidance about the missing `vulkan-1.dll`.',
          'Don’t copy a DLL from another machine into the package.',
        ],
      },
    ],
  },
};

export function newRun(list, details = {}) {
  return { screen: 'setup', at: list.checks[0].id, details, results: {}, notes: {} };
}

export function resultOf(run, check) {
  return run.results[check.id] ?? NOT_RUN;
}

/** "3 pass, 1 fail, 4 not run", leaving out results that no check has. */
export function countText(list, run) {
  return [...RESULTS, NOT_RUN]
    .map((result) => [list.checks.filter((check) => resultOf(run, check) === result).length, result])
    .filter(([count]) => count > 0)
    .map(([count, result]) => `${count} ${result}`)
    .join(', ');
}

/** The filled-in results template. Every row is listed, including unrun ones. */
export function copiedText(list, run) {
  const oneLine = (text) => (text ?? '').trim().replace(/\s+/g, ' ');
  const rows = list.checks.map((check) =>
    [`- ${check.id}: ${resultOf(run, check)}`, check.kind, oneLine(run.notes[check.id])]
      .filter(Boolean)
      .join(' — '),
  );
  const notPassed = list.checks
    .filter((check) => resultOf(run, check) !== 'pass')
    .map((check) => `- ${check.id} ${resultOf(run, check)} (${check.kind})`);
  return [
    ...DETAILS.map(([key, label]) => `${label}: ${oneLine(run.details[key])}`.trimEnd()),
    '',
    'Rows:',
    ...rows,
    '',
    'Failures and limitations:',
    ...notPassed,
    'Maintainer disposition:',
  ].join('\n');
}
