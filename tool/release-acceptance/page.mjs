import { DETAILS, LISTS, NOT_RUN, RESULTS, copiedText, countText, newRun, resultOf } from './run.mjs';

const STORAGE_KEY = 'lineup-release-acceptance-v1';
const STATUS = {
  pass: 'Pass',
  fail: 'Fail',
  blocked: 'Blocked',
  [NOT_RUN]: 'Not run yet',
};
// Together these identify one build.
const BUILD_DETAILS = ['version', 'commit', 'asset', 'signer'];

const $ = (id) => document.getElementById(id);

let stored = null;
let state = load();

function load() {
  try {
    stored = localStorage.getItem(STORAGE_KEY);
    if (stored) return JSON.parse(stored);
  } catch {
    // Storage is off or unreadable. Start empty; save() warns if it stays off.
  }
  return { list: 'tv', runs: { tv: newRun(LISTS.tv), windows: newRun(LISTS.windows) } };
}

function save() {
  try {
    stored = JSON.stringify(state);
    localStorage.setItem(STORAGE_KEY, stored);
    $('unsaved').hidden = true;
  } catch {
    $('unsaved').hidden = false;
  }
}

const list = () => LISTS[state.list];
const run = () => state.runs[state.list];
const checkIndex = () => Math.max(0, list().checks.findIndex((check) => check.id === run().at));
const currentCheck = () => list().checks[checkIndex()];
const attempted = () => list().checks.filter((check) => run().results[check.id]).length;
const hasAnswers = () => attempted() > 0 || Object.values(run().notes).some(Boolean);

function icon(result) {
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  const use = document.createElementNS('http://www.w3.org/2000/svg', 'use');
  svg.setAttribute('class', 'icon');
  svg.setAttribute('aria-hidden', 'true');
  use.setAttribute('href', `#icon-${className(result)}`);
  svg.append(use);
  return svg;
}

function className(result) {
  return result.replace(' ', '-');
}

/** Makes an element, turning `backticked` text into <code>. */
function element(tag, text) {
  const node = document.createElement(tag);
  text.split('`').forEach((part, index) => {
    if (index % 2 === 0) return node.append(part);
    const code = document.createElement('code');
    code.textContent = part;
    node.append(code);
  });
  return node;
}

function render() {
  const { screen, details } = run();
  for (const id of ['setup', 'check', 'summary']) $(id).hidden = id !== screen;
  for (const button of document.querySelectorAll('.build')) {
    button.textContent = `Build ${details.version}`;
    button.setAttribute('aria-label', `Build ${details.version}. Edit build and device`);
  }
  ({ setup: renderSetup, check: renderCheck, summary: renderSummary })[screen]();
}

function renderSetup() {
  for (const radio of $('lists').querySelectorAll('input')) radio.checked = radio.value === state.list;
  const values = run().draft ?? run().details;
  for (const [key] of DETAILS) $(key).value = values[key] ?? '';
  $('new-run').hidden = !hasAnswers();
  $('start').textContent = hasAnswers() ? 'Resume checks' : 'Start checks';
}

function renderCheck() {
  const { checks } = list();
  const index = checkIndex();
  const check = checks[index];
  const result = resultOf(run(), check);
  const isLast = index === checks.length - 1;

  $('position').textContent = `Check ${index + 1} of ${checks.length}`;
  $('position').setAttribute('aria-label', `Check ${index + 1} of ${checks.length}. Show all checks`);
  $('strip').setAttribute('aria-label', countText(list(), run()));
  $('strip').replaceChildren(
    ...checks.map((each, eachIndex) => {
      const segment = document.createElement('i');
      segment.className = className(resultOf(run(), each));
      segment.classList.toggle('here', eachIndex === index);
      return segment;
    }),
  );
  $('about').textContent = `${check.id} · ${check.where} · ${check.kind === 'blocker' ? 'Required' : 'Polish'}`;
  $('title').textContent = check.title;
  $('steps').replaceChildren(...check.steps.map((step) => element('li', step)));
  $('note').value = run().notes[check.id] ?? '';
  $('status').textContent = STATUS[result];
  $('blocked-meaning').hidden = result !== 'blocked';
  $('clear').style.visibility = result === NOT_RUN ? 'hidden' : 'visible';
  for (const button of $('results').children) {
    button.setAttribute('aria-pressed', String(button.value === result));
  }
  if (result === NOT_RUN) $('next').textContent = isLast ? 'Skip to summary' : 'Skip for now';
  else $('next').textContent = isLast ? 'See summary' : 'Next check';
  $('next').classList.toggle('primary', result !== NOT_RUN);
}

function renderSummary() {
  const { checks } = list();
  $('attempted').textContent = `${attempted()} of ${checks.length} attempted`;
  $('counts').textContent = countText(list(), run());
  $('rows').replaceChildren(
    ...checks.map((check) => {
      const result = resultOf(run(), check);
      const label = element('span', `${check.id} ${check.title}`);
      const detail = document.createElement('small');
      detail.append(element('b', result[0].toUpperCase() + result.slice(1)), ` ${run().notes[check.id] ?? ''}`);
      label.append(detail);
      const button = document.createElement('button');
      button.type = 'button';
      button.className = className(result);
      button.append(icon(result), label);
      button.onclick = () => openCheck(check.id);
      const row = document.createElement('li');
      row.append(button);
      return row;
    }),
  );
  $('text').value = copiedText(list(), run());
  $('copied').textContent = 'Includes every check, even those not run.';
}

function show(screen) {
  run().screen = screen;
  save();
  render();
  scrollTo(0, 0);
  // Moves screen readers to the new screen.
  $(screen).querySelector('h1').focus({ preventScroll: true });
}

function openCheck(id) {
  run().at = id;
  show('check');
}

function setResult(result) {
  const { id } = currentCheck();
  if (result) run().results[id] = result;
  else delete run().results[id];
  save();
  renderCheck();
}

/** Resolves to "new" or "keep". Going back never resolves, so nothing changes. */
function ask({ title, body, startNew, keep }) {
  const dialog = $('ask');
  $('ask-title').textContent = title;
  $('ask-body').textContent = body;
  dialog.querySelector('[value=new]').textContent = startNew;
  dialog.querySelector('[value=keep]').textContent = keep ?? '';
  dialog.querySelector('[value=keep]').hidden = !keep;
  dialog.showModal();
  const openedAt = performance.now();
  return new Promise((resolve) => {
    dialog.onclick = ({ target }) => {
      // The dialog opens under the thumb, so a double tap must not answer it.
      if (!target.value || performance.now() - openedAt < 500) return;
      dialog.close();
      if (target.value === 'back') return;
      resolve(target.value);
    };
  });
}

const savedAnswers = () => `${attempted()} saved ${attempted() === 1 ? 'result' : 'results'} for build ${run().details.version}`;

async function startNewRun() {
  await ask({
    title: 'Start a new run?',
    body: `This clears ${savedAnswers()}, and every note.`,
    startNew: 'Clear and start new',
  });
  const old = run().details;
  const details = { ...old, ...run().draft };
  for (const key of BUILD_DETAILS) if (details[key] === old[key]) delete details[key];
  state.runs[state.list] = newRun(list(), details);
  show('setup');
}

async function submitSetup(event) {
  event.preventDefault();
  const previous = run().details;
  const details = Object.fromEntries(DETAILS.map(([key]) => [key, $(key).value.trim()]));
  if (!details.version) return $('version').focus();

  // Results must never move to another build without the tester saying so.
  // Filling in a detail that was blank isn't a change of build.
  const changed = BUILD_DETAILS.some((key) => previous[key] && details[key] !== previous[key]);
  if (hasAnswers() && changed) {
    const answer = await ask({
      title: 'Is this a different build?',
      body: `You have ${savedAnswers()}. A new run clears them, and every note.`,
      startNew: `New run for ${details.version}`,
      keep: 'Same build, fix the details',
    });
    if (answer === 'new') {
      for (const key of ['commit', 'asset', 'signer']) {
        if (details[key] === previous[key]) details[key] = ''; // Left over from the old build.
      }
      state.runs[state.list] = newRun(list());
    }
  }
  run().details = details;
  delete run().draft;
  show('check');
}

function copyResults() {
  // navigator.clipboard doesn't exist on a page served over plain HTTP.
  const text = $('text');
  text.focus({ preventScroll: true });
  text.setSelectionRange(0, text.value.length);
  if (document.execCommand('copy')) {
    $('copied').textContent = 'Copied. Paste it into the acceptance record.';
    $('copy').focus({ preventScroll: true });
  } else {
    $('copied').textContent = 'Couldn’t copy. Press and hold the selected text to copy it.';
    text.scrollIntoView({ block: 'center' });
  }
}

$('lists').append(
  ...Object.entries(LISTS).map(([key, { name }]) => {
    const radio = Object.assign(document.createElement('input'), { type: 'radio', name: 'list', value: key });
    const label = document.createElement('label');
    label.className = 'choice';
    label.append(radio, name);
    return label;
  }),
);
$('lists').onchange = (event) => {
  state.list = event.target.value;
  run().screen = 'setup';
  save();
  render();
};
$('setup').oninput = (event) => {
  if (event.target.type === 'radio') return;
  run().draft = Object.fromEntries(DETAILS.map(([key]) => [key, $(key).value]));
  save();
};
$('setup').onsubmit = submitSetup;
$('new-run').onclick = startNewRun;

for (const button of document.querySelectorAll('.build')) button.onclick = () => show('setup');
$('position').onclick = () => show('summary');
$('results').onclick = (event) => {
  const result = event.target.closest('button')?.value;
  if (RESULTS.includes(result)) setResult(result);
};
$('clear').onclick = () => {
  const pressed = $('results').querySelector('[aria-pressed=true]');
  setResult(null);
  pressed.focus({ preventScroll: true });
};
$('note').oninput = () => {
  run().notes[currentCheck().id] = $('note').value;
  save();
};
$('back').onclick = () => {
  const previous = list().checks[checkIndex() - 1];
  if (previous) openCheck(previous.id);
  else show('setup');
};
$('next').onclick = () => {
  const next = list().checks[checkIndex() + 1];
  if (next) openCheck(next.id);
  else show('summary');
};
$('copy').onclick = copyResults;
$('to-checks').onclick = () => show('check');

// Another tab may have saved newer results while this one was in the background.
function catchUp() {
  if (document.hidden || !$('unsaved').hidden) return;
  const latest = localStorage.getItem(STORAGE_KEY);
  // If Safari cleared the storage, the results on screen are the only copy.
  if (!latest) return save();
  if (latest === stored) return;
  $('ask').close();
  state = load();
  render();
}
document.addEventListener('visibilitychange', catchUp);
addEventListener('pageshow', catchUp);

save();
render();
