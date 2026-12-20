// Option A: the fill panel. Lists what Dossier would put in each field of the page, asks for Face ID to show
// the values, and fills the ones you leave ticked. Nothing is written before you tap Fill.

const $ = (id) => document.getElementById(id);
const native = (body) => browser.runtime.sendNativeMessage('application.id', body).catch((error) => ({ error: 'native', detail: String(error) }));

let tab = null;
let page = { site: '', fields: [] };
let rows = []; // { token, field, choices: [entry…], chosen: index, on: bool }
let values = {}; // "token|entry" → { candidates, display }

const say = (text) => {
    $('message').textContent = text;
    $('message').hidden = !text;
};

const pageMessage = (message) => browser.tabs.sendMessage(tab.id, Object.assign({ to: 'page' }, message));

// The page script may not be there yet, the first time you allow Dossier on a site: add it, then ask again.
async function scanPage() {
    try {
        return await pageMessage({ type: 'scan' });
    } catch (error) {
        await browser.scripting.executeScript({ target: { tabId: tab.id }, files: ['content.js'] });
        return await pageMessage({ type: 'scan' });
    }
}

function render() {
    const list = $('list');
    list.replaceChildren();
    for (const row of rows) {
        const entry = row.choices[row.chosen];
        const key = row.token + '|' + entry.entry;
        const li = document.createElement('li');
        if (!row.on) li.className = 'off';

        const box = document.createElement('input');
        box.type = 'checkbox';
        box.checked = row.on;
        box.setAttribute('aria-label', 'Fill ' + row.field);
        box.addEventListener('change', () => { row.on = box.checked; render(); });

        const text = document.createElement('div');
        text.className = 'text';
        const field = document.createElement('span');
        field.className = 'field';
        field.textContent = row.field + (row.filled ? ' · has text' : '');
        const value = document.createElement('span');
        const revealed = values[key];
        if (revealed) {
            value.className = 'value' + (entry.sensitive ? ' mono' : '');
            value.textContent = revealed.display;
        } else {
            value.className = 'value hidden' + (entry.sensitive && entry.masked ? ' mono' : '');
            value.textContent = entry.sensitive && entry.masked ? entry.masked : '•••••';
        }
        text.append(field, value);

        if (row.choices.length > 1) {
            const pick = document.createElement('select');
            pick.setAttribute('aria-label', 'Value for ' + row.field);
            row.choices.forEach((choice, index) => {
                const option = document.createElement('option');
                option.value = String(index);
                option.textContent = choice.label + ' · ' + choice.group;
                option.selected = index === row.chosen;
                pick.append(option);
            });
            pick.addEventListener('change', () => { row.chosen = Number(pick.value); render(); });
            text.append(pick);
        } else {
            const source = document.createElement('span');
            source.className = 'field';
            source.textContent = entry.label + ' · ' + entry.group;
            text.append(source);
        }
        li.append(box, text);
        list.append(li);
    }
    list.hidden = rows.length === 0;

    const count = rows.filter((r) => r.on).length;
    const unlocked = Object.keys(values).length > 0;
    $('fill').hidden = rows.length === 0 || !unlocked;
    $('fill').disabled = count === 0;
    $('fill').textContent = count === 1 ? 'Fill 1 field' : `Fill ${count} fields`;
    $('unlock').hidden = rows.length === 0 || unlocked;
}

// One Face ID for every value in the list, alternatives included, so switching is instant.
async function unlock() {
    say('Waiting for Face ID…');
    const picks = [];
    for (const row of rows) for (const choice of row.choices) picks.push({ token: row.token, entry: choice.entry });
    const reply = await native({ type: 'reveal', site: page.site, fields: page.fields, picks, reason: 'Show your values for ' + page.site });
    if (reply.error === 'cancelled') { say(''); render(); return; }
    if (reply.error === 'faceID') { say('Face ID didn’t work in Safari (' + (reply.code ?? '') + '): ' + (reply.detail || 'unknown error')); render(); return; }
    if (reply.error) { say('Dossier couldn’t open your values. ' + (reply.detail || reply.error)); render(); return; }
    values = {};
    for (const v of reply.values || []) values[v.token + '|' + v.entry] = v;
    say('');
    render();
}

async function fill() {
    const items = [];
    for (const row of rows) {
        if (!row.on) continue;
        const v = values[row.token + '|' + row.choices[row.chosen].entry];
        if (v) items.push({ token: row.token, candidates: v.candidates });
    }
    $('fill').disabled = true;
    const reply = await pageMessage({ type: 'fill', items });
    const done = Object.values((reply && reply.results) || {}).filter(Boolean).length;
    values = {}; // Forget the values as soon as they're written.
    rows = [];
    render();
    say(done === 1 ? 'Filled 1 field. Check it, then submit on the page.' : `Filled ${done} fields. Check them, then submit on the page.`);
    setTimeout(() => window.close(), 1400);
}

async function start() {
    $('fill').addEventListener('click', fill);
    $('unlock').addEventListener('click', unlock);
    [tab] = await browser.tabs.query({ active: true, currentWindow: true });
    if (!tab) { say('Open a web page with a form first.'); return; }
    try {
        page = await scanPage();
    } catch (error) {
        say('Dossier can’t read this page. Allow Dossier on this website: tap the extensions button in the address bar, then Dossier.');
        return;
    }
    $('site').textContent = page.site;
    const reply = await native({ type: 'match', site: page.site, fields: page.fields });
    if (reply.error === 'noValues') { say('Open Dossier once, so it can share your values with Safari.'); return; }
    if (reply.error) { say('Dossier didn’t answer. ' + (reply.detail || reply.error)); return; }
    rows = (reply.fields || []).map((m) => ({
        token: m.token,
        field: m.field,
        filled: m.filled,
        choices: [m].concat(m.alternatives || []),
        chosen: 0,
        on: !m.filled,
    }));
    if (!rows.length) { say('No fields here that Dossier can fill with what you share with Safari.'); return; }
    $('title').textContent = rows.length === 1 ? 'Fill 1 field' : `Fill ${rows.length} fields`;
    render();
    await unlock();
}

start();
