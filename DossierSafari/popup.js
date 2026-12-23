// The fill panel, for checking values before they go in. It lists what Dossier would put in each field of the page,
// asks for Face ID to show the values, and fills the ones you leave ticked. Nothing is written before you tap Fill.

const $ = (id) => document.getElementById(id);
const say = (text) => {
    $('message').textContent = text;
    $('message').hidden = !text;
};
const failed = (error) => ({ error: 'native', detail: String(error) });

// By way of the background script, which adds what the app wants to know with each message.
const askDossier = (body) => browser.runtime.sendMessage({ to: 'dossier', body }).then((reply) => reply || failed('no answer'), failed);

let tab = null;
let page = { page: '', parts: [] };
let rows = []; // { part, tokens, field, filled, choices: [entry…], chosen: index, on: bool }
let values = new Map(); // "part|token|entry" → { candidates, display }. Forgotten as soon as they're written.

const askPage = (message) => browser.tabs.sendMessage(tab.id, { to: 'page', ...message }, { frameId: 0 });

// The page script may not be there yet, the first time you allow Dossier on a site: add it, then ask again.
async function scanPage() {
    try {
        const reply = await askPage({ type: 'scan' });
        if (reply) return reply;
    } catch (error) {}
    await browser.scripting.executeScript({ target: { tabId: tab.id }, files: ['content.js'] });
    return askPage({ type: 'scan' });
}

// A row for each value. A date or phone number in three boxes is one row.
function rowsOf(part, index) {
    const sections = new Map(part.fields.map((field) => [field.token, field.section]));
    const found = [];
    for (const match of part.matches) {
        const last = found[found.length - 1];
        if (match.part && last && last.piece && last.choices[0].entry === match.entry && last.section === sections.get(match.token)) {
            last.tokens.push(match.token);
            continue;
        }
        found.push({
            part: index, tokens: [match.token], section: sections.get(match.token), piece: match.part, field: match.field, filled: match.filled,
            choices: [match, ...(match.alternatives || [])], chosen: 0, on: !match.filled,
        });
    }
    return found;
}

const element = (tag, className, text) => {
    const el = document.createElement(tag);
    if (className) el.className = className;
    if (text) el.textContent = text;
    return el;
};
const valuesOf = (row) => row.tokens.map((token) => values.get([row.part, token, row.choices[row.chosen].entry].join('|'))).filter(Boolean);

function render() {
    $('list').replaceChildren(...rows.map((row) => {
        const entry = row.choices[row.chosen], shown = valuesOf(row).map((value) => value.display).join(' ');
        const li = element('li', row.on ? '' : 'off'), label = element('label', 'row');

        const box = element('input');
        box.type = 'checkbox';
        box.checked = row.on;
        box.addEventListener('change', () => { row.on = box.checked; render(); });

        const text = element('span', 'text');
        text.append(
            // A date in three boxes goes by its own name, not "Day".
            element('span', 'field', (row.tokens.length > 1 ? entry.label : row.field) + (row.filled ? ' · has text' : '')),
            element('span', `value${shown ? '' : ' hidden'}${entry.sensitive ? ' mono' : ''}`, shown || entry.masked || '•••••'),
        );
        if (row.choices.length === 1) text.append(element('span', 'field', `${entry.label} · ${entry.group}`));
        label.append(box, text);
        li.append(label);

        if (row.choices.length > 1) {
            const pick = element('select');
            pick.setAttribute('aria-label', 'Value for ' + row.field);
            pick.append(...row.choices.map((choice) => element('option', '', `${choice.label} · ${choice.group}`)));
            pick.selectedIndex = row.chosen;
            pick.addEventListener('change', () => { row.chosen = pick.selectedIndex; row.on = true; render(); });
            const choice = element('span', 'choice');
            choice.append(pick);
            li.append(choice);
        }
        return li;
    }));
    $('list').hidden = rows.length === 0;

    const count = rows.filter((row) => row.on).length;
    $('actions').hidden = rows.length === 0;
    $('fill').disabled = count === 0;
    $('fill').textContent = (count === 1 ? 'Fill 1 field' : `Fill ${count} fields`) + (page.person ? ` for ${page.person}` : '');
    $('unlock').hidden = values.size > 0;
}

// One Face ID for every value in the list, other choices included, so switching is instant.
async function unlock() {
    // A list for someone else has a map of its own. An answer that comes after that is about the list before it.
    const mine = values;
    say('');
    for (const [index, part] of page.parts.entries()) {
        const picks = rows.filter((row) => row.part === index).flatMap((row) => row.tokens.flatMap((token) => row.choices.map((choice) => ({ token, entry: choice.entry }))));
        if (!picks.length) continue;
        const reason = `Show ${page.person ? page.person + '’s' : 'your'} values for ${page.page}`;
        const reply = await askDossier({ type: 'reveal', site: part.site, page: page.page, fields: part.fields, picks, person: page.person || undefined, reason });
        if (values !== mine) return false;
        if (reply.error) {
            if (reply.error === 'faceID') say(`Face ID didn’t work in Safari (${reply.code ?? ''}): ${reply.detail || 'unknown error'}`);
            else if (reply.error !== 'cancelled') say('Dossier couldn’t open your values. ' + (reply.detail || reply.error));
            break;
        }
        for (const value of reply.values || []) values.set([index, value.token, value.entry].join('|'), value);
    }
    render();
    return values.size > 0;
}

// The page shows how many it filled, and Undo, so this closes at once.
async function fill() {
    if (values.size === 0 && !(await unlock())) return;
    const parts = page.parts.map(({ frame, id }, index) => ({
        frame, id,
        items: rows.filter((row) => row.on && row.part === index).flatMap((row) => row.tokens.map((token) => ({ token, value: values.get([index, token, row.choices[row.chosen].entry].join('|')) })))
            .filter(({ value }) => value).map(({ token, value }) => ({ token, candidates: value.candidates })),
    })).filter((part) => part.items.length);
    values = new Map();
    $('fill').disabled = true;
    // Only the page that this list is about takes them. The tab can show another one by now.
    const reply = await askPage({ type: 'fill', target: page.id, parts, person: page.person }).catch(() => null);
    if (reply?.isHeard) window.close(); else say('The page has changed. Open Dossier again to fill it.');
}

// Whose values these are, when there are others to choose from. You're the first.
function showPeople() {
    const names = page.people || [];
    $('who').hidden = names.length < 2;
    $('person').replaceChildren(...names.map((name) => element('option', '', name)));
    $('person').value = page.person || names[0] || '';
}

// Someone else: this list starts again with their values only, and so does the page.
async function choose() {
    const picker = $('person'), person = picker.selectedIndex > 0 ? picker.value : null;
    picker.disabled = true;
    document.body.classList.add('loading');
    $('fill').disabled = true;
    values = new Map();
    await browser.runtime.sendMessage({ to: 'choose', site: page.page, person, tab: tab.id }).catch(() => {});
    await load();
    picker.disabled = false;
}

async function start() {
    $('fill').addEventListener('click', fill);
    $('unlock').addEventListener('click', unlock);
    $('person').addEventListener('change', choose);
    [tab] = await browser.tabs.query({ active: true, currentWindow: true });
    if (!tab) { say('Open a web page with a form first.'); return; }
    await load();
}

async function load() {
    try {
        page = await scanPage();
        values = new Map();
        if (!page || !page.parts) throw new Error('no answer');
        document.body.classList.remove('loading');
        say('');
    } catch (error) {
        say('Dossier can’t read this page. Allow Dossier on this website: tap the extensions button in the address bar, then Dossier.');
        return;
    }
    $('site').textContent = page.page;
    if (page.problem === 'noValues') { say('Open Dossier once, so it can share your values with Safari.'); return; }
    if (page.problem === 'insecure') { say('This page isn’t encrypted, so others could read what you enter. Dossier doesn’t fill it.'); return; }
    if (page.problem) { say('Dossier didn’t answer. Close this panel and try again.'); return; }
    showPeople();
    rows = page.parts.flatMap(rowsOf);
    render();
    if (!rows.length) { say(`No fields here that Dossier can fill${page.person ? ' for ' + page.person : ''} with what you share with Safari.`); return; }
    await unlock();
}

start();
