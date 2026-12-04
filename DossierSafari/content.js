// Dossier's page script. It reads the page's fields, shows Dossier's suggestions under a field you tap,
// and writes values after Face ID. Values come from Dossier's native side only when you pick one; nothing
// is ever submitted. The scan and fill code is the same as Fill in the Dossier app (WebFillScript.swift).
(() => {
    if (window.__dossierLoaded) return;
    window.__dossierLoaded = true;

    // MARK: Reading and writing fields (from WebFillScript.swift)

    const textOf = (el) => ((el && (el.innerText || el.textContent)) || '').replace(/\s+/g, ' ').trim();
    const norm = (s) => (s || '').toString().toLowerCase().replace(/[^a-z0-9]/g, '');
    const frames = () => {
        const docs = [document];
        document.querySelectorAll('iframe, frame').forEach((f) => { try { if (f.contentDocument) docs.push(f.contentDocument); } catch (e) {} });
        return docs;
    };
    const find = (token) => {
        for (const doc of frames()) {
            const found = doc.querySelectorAll('[data-dossier-id="' + token + '"]');
            if (found.length) return Array.from(found);
        }
        return [];
    };

    const scanFields = () => {
        let counter = window.__dossierCounter || 0;
        const labelFor = (el) => {
            let t = '';
            if (el.labels && el.labels.length) t = Array.from(el.labels).map(textOf).join(' ');
            const by = el.getAttribute('aria-labelledby');
            if (!t && by) t = by.split(/\s+/).map((id) => textOf(el.ownerDocument.getElementById(id))).join(' ');
            if (!t) t = el.getAttribute('aria-label') || el.getAttribute('title') || '';
            if (!t) {
                const cell = el.closest('td');
                if (cell && cell.previousElementSibling) t = textOf(cell.previousElementSibling);
            }
            let sibling = el.previousElementSibling;
            while (!t && sibling) { if (!sibling.matches('input,select,textarea')) t = textOf(sibling); sibling = sibling.previousElementSibling; }
            if (!t && el.parentElement) t = textOf(el.parentElement).slice(0, 120);
            return t.slice(0, 200);
        };
        const sectionFor = (el) => {
            const parts = [];
            const fieldset = el.closest('fieldset');
            if (fieldset) { const legend = fieldset.querySelector('legend'); if (legend) parts.push(textOf(legend)); }
            let node = el, depth = 0;
            while (node && depth < 10 && parts.length < 2) {
                let sibling = node.previousElementSibling, heading = '';
                while (sibling && !heading) {
                    if (/^H[1-5]$/.test(sibling.tagName) || sibling.matches('legend,[role=heading]')) heading = textOf(sibling);
                    else if (sibling.querySelector) { const h = sibling.querySelector('h1,h2,h3,h4,h5,[role=heading]'); if (h) heading = textOf(h); }
                    sibling = sibling.previousElementSibling;
                }
                if (heading && !parts.includes(heading)) parts.push(heading);
                if (heading) break;
                node = node.parentElement; depth += 1;
            }
            return parts.join(' — ').slice(0, 200);
        };
        const visible = (el) => {
            const r = el.getBoundingClientRect(), s = el.ownerDocument.defaultView.getComputedStyle(el);
            return r.width > 0 && r.height > 0 && s.visibility !== 'hidden' && s.display !== 'none';
        };
        const fields = [], groups = {};
        for (const doc of frames()) {
            doc.querySelectorAll('input, select, textarea').forEach((el) => {
                const type = el.tagName === 'SELECT' ? 'select' : el.tagName === 'TEXTAREA' ? 'textarea' : (el.type || 'text').toLowerCase();
                if (['hidden', 'submit', 'button', 'reset', 'image', 'password', 'checkbox', 'search', 'color', 'range'].includes(type)) return;
                if (el.disabled || el.readOnly) return;
                if (type === 'radio') {
                    const key = (el.form ? el.form.id || 'f' : 'd') + ':' + (el.name || el.id);
                    let group = groups[key];
                    if (!group) {
                        if (!el.dataset.dossierId) el.dataset.dossierId = 'r' + (++counter);
                        // The question: the group's own text ("Sex"), its legend, or what's before it.
                        const parent = el.parentElement;
                        const own = parent ? Array.from(parent.childNodes).filter((n) => n.nodeType === 3).map((n) => n.textContent).join(' ').replace(/\s+/g, ' ').trim() : '';
                        const group_ = el.closest('[role=radiogroup]');
                        const fieldset = el.closest('fieldset');
                        const legend = fieldset && fieldset.querySelectorAll('input[type=radio]').length <= 8 ? fieldset.querySelector('legend') : null;
                        const container = group_ || parent;
                        group = groups[key] = {
                            token: el.dataset.dossierId, type: 'radio', name: el.name || '', idAttr: el.id || '', autocomplete: '',
                            label: (group_ && group_.getAttribute('aria-label')) || own || (legend ? textOf(legend) : '') || labelFor(parent || el),
                            section: sectionFor(container || el), placeholder: '', maxLength: 0, options: [], value: '',
                        };
                        fields.push(group);
                    }
                    el.dataset.dossierId = group.token;
                    const optionLabel = (el.labels && el.labels.length) ? textOf(el.labels[0]) : el.value;
                    group.options.push(optionLabel);
                    if (el.checked) group.value = optionLabel;
                    return;
                }
                if (!visible(el)) return;
                if (!el.dataset.dossierId) el.dataset.dossierId = 'd' + (++counter);
                fields.push({
                    token: el.dataset.dossierId, type, name: el.name || '', idAttr: el.id || '',
                    autocomplete: el.getAttribute('autocomplete') || '', label: labelFor(el), section: sectionFor(el),
                    placeholder: el.placeholder || '', maxLength: el.maxLength > 0 ? el.maxLength : 0,
                    accept: type === 'file' ? (el.accept || '') : '',
                    options: type === 'select' ? Array.from(el.options).map((o) => o.text.trim()).slice(0, 300) : [],
                    value: type === 'select' ? (el.selectedIndex > 0 ? el.options[el.selectedIndex].text.trim() : '') : type === 'file' ? (el.files.length ? el.files[0].name : '') : (el.value || ''),
                });
            });
        }
        window.__dossierCounter = counter;
        return fields;
    };

    const fillFields = (items) => {
        const setValue = (el, value) => {
            const proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
            const setter = Object.getOwnPropertyDescriptor(proto, 'value').set;
            el.focus();
            setter.call(el, value);
            el.dispatchEvent(new Event('input', { bubbles: true }));
            el.dispatchEvent(new Event('change', { bubbles: true }));
            el.blur();
        };
        const flash = (el) => {
            const before = el.style.outline;
            el.style.outline = '2px solid #4B45C6';
            setTimeout(() => { el.style.outline = before; }, 1600);
        };
        const results = {};
        for (const item of items) {
            const els = find(item.token);
            if (!els.length) { results[item.token] = false; continue; }
            const el = els[0];
            if (el.tagName === 'SELECT') {
                const options = Array.from(el.options);
                let index = -1;
                for (const c of item.candidates) {
                    const n = norm(c);
                    index = options.findIndex((o) => norm(o.text) === n || norm(o.value) === n);
                    if (index >= 0) break;
                }
                if (index < 0) {
                    for (const c of item.candidates) {
                        const n = norm(c);
                        if (n.length < 3) continue;
                        index = options.findIndex((o) => { const t = norm(o.text); return t.length >= 3 && (t.startsWith(n) || n.startsWith(t)); });
                        if (index >= 0) break;
                    }
                }
                if (index >= 0) {
                    el.selectedIndex = index;
                    el.dispatchEvent(new Event('input', { bubbles: true }));
                    el.dispatchEvent(new Event('change', { bubbles: true }));
                    flash(el);
                }
                results[item.token] = index >= 0;
            } else if (el.type === 'radio') {
                let done = false;
                for (const c of item.candidates) {
                    const n = norm(c);
                    const match = els.find((r) => norm(r.value) === n || (r.labels && r.labels.length && norm(textOf(r.labels[0])) === n));
                    if (match) { match.click(); flash(match.parentElement || match); done = true; break; }
                }
                results[item.token] = done;
            } else {
                setValue(el, item.candidates[0] || '');
                flash(el);
                results[item.token] = true;
            }
        }
        return results;
    };

    // MARK: Talking to Dossier

    const site = () => location.hostname.toLowerCase();
    const ask = (body) => browser.runtime.sendMessage({ to: 'dossier', body }).catch((error) => ({ error: 'native', detail: String(error) }));

    // The last scan and what Dossier matched: field token → { entry, label, group, sensitive, masked, alternatives }.
    let lastFields = [];
    let matches = {};
    let showSuggestions = true;
    let pending = null;

    const refresh = () => {
        if (pending) return pending;
        pending = (async () => {
            lastFields = scanFields();
            const reply = await ask({ type: 'match', site: site(), fields: lastFields });
            matches = {};
            if (reply && Array.isArray(reply.fields)) reply.fields.forEach((item) => { matches[item.token] = item; });
            if (reply && typeof reply.showSuggestions === 'boolean') showSuggestions = reply.showSuggestions;
            return matches;
        })().finally(() => { setTimeout(() => { pending = null; }, 0); });
        return pending;
    };

    // Face ID on the native side, then the values; nothing is written before that.
    const revealAndFill = async (picks, reason) => {
        const reply = await ask({ type: 'reveal', site: site(), fields: lastFields, picks, reason });
        if (!reply || reply.error) return reply || { error: 'native' };
        const items = (reply.values || []).map((v) => ({ token: v.token, candidates: v.candidates }));
        const results = fillFields(items);
        return { filled: Object.values(results).filter(Boolean).length };
    };

    // MARK: Suggestions under a field

    const DOSSIER_ICON = '<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><rect x="4" y="3" width="16" height="18" rx="3"/><path d="M8 8h8M8 12h8M8 16h5"/></svg>';
    const STYLE = `
        :host { all: initial; }
        .panel { position: absolute; z-index: 2147483647; min-width: 240px; max-width: 340px; background: #fff; color: #1c1c1e;
            border-radius: 12px; box-shadow: 0 8px 28px rgba(0,0,0,.22); overflow: hidden;
            font: 14px -apple-system, system-ui, sans-serif; -webkit-text-size-adjust: 100%; }
        .head { display: flex; align-items: center; gap: 6px; padding: 7px 12px; font-size: 11px; font-weight: 600;
            letter-spacing: .04em; color: #4b45c6; background: #f4f3fd; }
        .head span { flex: 1; }
        .close { all: unset; cursor: pointer; padding: 2px 4px; color: #636366; font-size: 15px; line-height: 1; }
        button.row { all: unset; box-sizing: border-box; display: flex; flex-direction: column; gap: 1px; width: 100%;
            padding: 9px 12px; border-top: 1px solid #e5e5ea; cursor: pointer; }
        button.row:active { background: #eeedfb; }
        .main { font-size: 14px; }
        .mono { font-family: ui-monospace, Menlo, monospace; }
        .sub { font-size: 11px; color: #636366; }
        button.all { color: #4b45c6; font-weight: 600; }
        .note { padding: 9px 12px; border-top: 1px solid #e5e5ea; font-size: 12px; color: #636366; }
        @media (prefers-color-scheme: dark) {
            .panel { background: #2c2c2e; color: #f2f2f7; }
            .head { background: #3a3a5c; color: #c9c6ff; }
            button.row, .note { border-color: #3a3a3c; }
            button.row:active { background: #3a3a5c; }
            .sub, .note, .close { color: #aeaeb2; }
            button.all { color: #b7b3ff; }
        }`;

    let host = null, root = null, current = null;

    const hide = () => {
        if (host) host.remove();
        host = null; root = null; current = null;
    };

    const place = () => {
        if (!host || !current) return;
        const r = current.getBoundingClientRect();
        const panel = root.querySelector('.panel');
        panel.style.left = Math.max(8, Math.min(r.left + window.scrollX, window.scrollX + document.documentElement.clientWidth - panel.offsetWidth - 8)) + 'px';
        panel.style.top = (r.bottom + window.scrollY + 4) + 'px';
    };

    const escape = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

    // One line per value: what it is and where it's from. Numbers show only their masked form; other
    // values aren't shown at all until you pick one, so the site never sees them.
    const rowHTML = (item, index) => {
        const main = item.sensitive && item.masked ? `<span class="main mono">${escape(item.masked)}</span>` : `<span class="main">${escape(item.label)}</span>`;
        const sub = item.sensitive && item.masked ? `${escape(item.label)} · ${escape(item.group)}` : escape(item.group);
        return `<button class="row" data-index="${index}">${main}<span class="sub">${sub}</span></button>`;
    };

    const show = (el, match) => {
        hide();
        current = el;
        host = document.createElement('div');
        host.setAttribute('data-dossier-panel', '');
        root = host.attachShadow({ mode: 'closed' });
        const choices = [match].concat(match.alternatives || []);
        const others = Object.values(matches).filter((m) => !m.filled).length;
        root.innerHTML = `<style>${STYLE}</style><div class="panel" role="listbox" aria-label="Dossier">
            <div class="head">${DOSSIER_ICON}<span>DOSSIER</span><button class="close" aria-label="Close">×</button></div>
            ${choices.map(rowHTML).join('')}
            ${others > 1 ? `<button class="row all" data-all="1"><span class="main">Fill the whole form (${others} fields)</span></button>` : ''}
            <div class="note" hidden></div></div>`;
        document.documentElement.appendChild(host);
        place();

        const note = root.querySelector('.note');
        const say = (text) => { note.textContent = text; note.hidden = !text; };
        const run = async (picks, reason) => {
            say('Waiting for Face ID…');
            const result = await revealAndFill(picks, reason);
            if (result.error === 'cancelled') { say(''); return; }
            if (result.error === 'faceID') { say('Face ID didn’t work here: ' + (result.detail || 'unknown error')); return; }
            if (result.error === 'noValues') { say('Open Dossier once, so it can share your values with Safari.'); return; }
            if (result.error) { say('Dossier couldn’t fill this field. ' + (result.detail || '')); return; }
            hide();
            refresh();
        };
        // Keep the field focused while you tap the list.
        root.addEventListener('pointerdown', (e) => e.preventDefault());
        root.addEventListener('mousedown', (e) => e.preventDefault());
        root.addEventListener('click', (e) => {
            const target = e.target.closest('button');
            if (!target) return;
            if (target.classList.contains('close')) { hide(); return; }
            const token = el.dataset.dossierId;
            if (target.dataset.all) {
                const picks = Object.values(matches).filter((m) => !m.filled || m.token === token).map((m) => ({ token: m.token, entry: m.entry }));
                run(picks, 'Fill this form with your values');
            } else {
                const choice = choices[Number(target.dataset.index)];
                run([{ token, entry: choice.entry }], 'Fill ' + String(choice.label).toLowerCase());
            }
        });
    };

    const isField = (el) => el && el.matches && el.matches('input, select, textarea') && !el.closest('[data-dossier-panel]');

    document.addEventListener('focusin', async (event) => {
        const el = event.target;
        if (!isField(el)) return;
        if (el.type === 'password' || el.type === 'hidden') { hide(); return; }
        let token = el.dataset.dossierId;
        if (!token || !(token in matches)) {
            await refresh();
            token = el.dataset.dossierId;
        }
        if (!showSuggestions || document.activeElement !== el) return;
        const match = token && matches[token];
        if (match) show(el, match); else hide();
    }, true);

    document.addEventListener('focusout', () => {
        setTimeout(() => { if (current && document.activeElement !== current) hide(); }, 150);
    }, true);
    document.addEventListener('keydown', (e) => { if (e.key === 'Escape') hide(); }, true);
    window.addEventListener('scroll', place, { passive: true });
    window.addEventListener('resize', place);

    // MARK: The popup's requests

    browser.runtime.onMessage.addListener((message, sender, sendResponse) => {
        if (!message || message.to !== 'page') return false;
        if (message.type === 'scan') {
            lastFields = scanFields();
            sendResponse({ site: site(), fields: lastFields });
        } else if (message.type === 'fill') {
            hide();
            sendResponse({ results: fillFields(message.items || []) });
            refresh();
        } else {
            return false;
        }
        return false;
    });
})();
