// Dossier's page script. It reads the page's fields, offers to fill a form with one tap, and shows Dossier's
// suggestions under a field you tap. Values come from Dossier's native side only after your tap and Face ID, and
// nothing is ever submitted. The code that reads, fills and undoes is the same as in the Dossier app
// (WebFillScript.swift).
(() => {
    if (window.__dossierLoaded) return;
    window.__dossierLoaded = true;
    // A frame from the same site is part of its page: the script of the page around it reads it.
    try { if (window !== window.parent && window.parent.document) return; } catch (e) {}

    // MARK: Reading and writing fields (from WebFillScript.swift)
    // Boxes you write or choose in, and every other kind of field with them.
    const BOXES = 'input:not([type=hidden], [type=submit], [type=button], [type=reset], [type=image], [type=checkbox], [type=radio]), select, textarea';
    const FIELDS = 'input:not([type=hidden]), select, textarea';
    // What an element says on the screen, without the choices of the lists in it.
    const textOf = (el) => {
        if (!el) return '';
        const inner = 'select, textarea, datalist, script, style, noscript';
        const text = el.nodeType === 3 ? el.nodeValue
            : el.nodeType !== 1 || el.matches(inner) ? ''
            : el.querySelector(inner) ? Array.from(el.childNodes).map(textOf).join(' ') : el.innerText || el.textContent;
        return (text || '').replace(/\s+/g, ' ').trim();
    };
    const norm = (s) => (s || '').toString().normalize('NFD').toLowerCase().replace(/[^\p{L}\p{N}]/gu, '');
    // This document, and the frames in it from the same site.
    const frames = (doc = document) => {
        const docs = [doc];
        doc.querySelectorAll('iframe, frame').forEach((f) => { try { if (f.contentDocument) docs.push(...frames(f.contentDocument)); } catch (e) {} });
        return docs;
    };
    const styleOf = (el) => el.ownerDocument.defaultView.getComputedStyle(el);
    // Whether a box takes along what's placed on the page ("absolute") or on the screen ("fixed") in it.
    const carries = (box, position) => {
        const style = styleOf(box), moves = ['transform', 'translate', 'rotate', 'scale', 'perspective', 'filter', 'backdropFilter', 'contain'];
        return (position === 'absolute' && style.position !== 'static') || moves.some((name) => (style[name] || 'none') !== 'none') || /transform|filter|perspective/.test(style.willChange);
    };
    const isPlaced = (style) => /absolute|fixed/.test(style.position);
    // A dialog or a popover, over everything else on the page.
    const isOnTop = (box) => box.matches(':modal, :popover-open');
    // Where a box can show, across and down the window: in the box around it, or in the one it's placed in.
    const roomFor = (box, style) => {
        const root = box.ownerDocument.documentElement;
        let holder = box.parentElement;
        while (isPlaced(style) && holder !== root && (isOnTop(box) || !carries(holder, style.position))) holder = holder.parentElement;
        return style.position === 'fixed' && holder === root ? [[0, root.clientWidth], [0, root.clientHeight]] : lookAt(holder).inside;
    };
    // A shape for a box that leaves nothing of it, or less than half.
    const SHUT = /^inset\((\S+ )*([5-9]\d|100)(\.\d+)?%|^(circle|ellipse)\(0(px|%)?\b|^polygon\((?:\w+, )?([^,]+)(, \6)*\)$/;
    // How much of a box shines through, from 0 to 1.
    const lightOf = (box, style) => {
        if (SHUT.test(style.clipPath) || (isPlaced(style) && style.clip !== 'auto')) return 0;
        const [, filter = 1] = /opacity\((.+?)\)/.exec(style.filter) || [];
        // A list the site draws itself often has the real one on top, see-through.
        return (box.tagName === 'SELECT' ? 1 : style.opacity * filter) * (isOnTop(box) ? 1 : lookAt(box.parentElement).light);
    };
    const cuts = (overflow) => /hidden|clip/.test(overflow);
    const overlap = ([from, to], [start, end]) => [Math.max(from, start), Math.min(to, end)];
    // Half of a field is enough to know it by.
    const isEnough = ([from, to], [start, end]) => to - from >= Math.max(4, Math.min(40, (end - start) / 2));
    // What you see of a box, and where the things in it show. Those that you can scroll to count.
    const lookAtBox = (box) => {
        const { documentElement: root, body } = box.ownerDocument, style = styleOf(box), r = box.getBoundingClientRect();
        const size = [[r.left, r.right], [r.top, r.bottom]], scrolled = [box.scrollLeft, box.scrollTop];
        const room = roomFor(box, style), part = room.map((range, i) => overlap(range, size[i]));
        // A body gives its overflow to the page.
        const isLoose = /^(inline|contents)$/.test(style.display) || (box === body && styleOf(root).overflow === 'visible');
        const inside = [style.overflowX, style.overflowY].map((overflow, i) => isLoose || overflow === 'visible' ? room[i]
            : cuts(overflow) || !isEnough(part[i], size[i]) ? part[i] : [size[i][0] - scrolled[i], Infinity]);
        return { light: lightOf(box, style), isLeft: part.every((range, i) => isEnough(range, size[i])), inside };
    };
    const lookAtPage = (root) => {
        const { body, defaultView: view } = root.ownerDocument, style = styleOf(root), { overflowX, overflowY } = style.overflow === 'visible' && body ? styleOf(body) : style;
        return { light: Number(style.opacity), inside: [cuts(overflowX) ? [0, root.clientWidth] : [-view.scrollX, Infinity], cuts(overflowY) ? [0, root.clientHeight] : [-view.scrollY, Infinity]] };
    };
    // Many fields are in the same boxes, so each box is looked at once. That's forgotten right after.
    const looks = new Map();
    const lookAt = (box) => {
        if (!looks.size) queueMicrotask(() => looks.clear());
        if (!looks.has(box)) looks.set(box, box === box.ownerDocument.documentElement ? lookAtPage(box) : lookAtBox(box));
        return looks.get(box);
    };
    // On the screen, for you to see. Sites hide fields to catch robots, and some to get more than you'd give.
    const visible = (el) => {
        const r = el.getBoundingClientRect(), view = el.ownerDocument.defaultView;
        if (r.width < 8 || r.height < 8 || !el.checkVisibility({ visibilityProperty: true }) || el.closest('[inert], [aria-hidden=true]')) return false;
        const { light, isLeft } = lookAt(el);
        return isLeft && light >= .1 && (view === window || visible(view.frameElement));
    };
    // Radio buttons and uploads are often drawn by their label.
    const drawn = (el) => visible(el) || (/^(radio|file)$/.test(el.type) && [...el.labels, el.parentElement].some((box) => box && visible(box)));
    // The frames you can see, by their place: "2" is the third one in the page, and "2/0" the first one in that. A frame
    // from another site knows its place, but not whether you see it.
    const placeIn = (view, frame) => { let i = 0; while (i < view.length && view[i] !== frame) i += 1; return i; };
    const shownFrames = (doc = document, above = '') => Array.from(doc.querySelectorAll('iframe, frame')).filter((f) => f.contentWindow && visible(f)).flatMap((f) => {
        const place = above + placeIn(doc.defaultView, f.contentWindow);
        let inner = null;
        try { inner = f.contentDocument; } catch (e) {}
        return [place, ...(inner ? shownFrames(inner, place + '/') : [])];
    });
    const framePlace = (view = window) => view === view.parent ? '' : [framePlace(view.parent), placeIn(view.parent, view)].filter((part) => part !== '').join('/');
    // The fields read so far. They're kept here and not marked on the page, so the site sees nothing, and a row
    // it copies for "Add another" counts as new.
    const known = window.__dossierFields = window.__dossierFields || { tokens: new WeakMap(), fields: new Map(), count: 0 };
    const keep = (token, els) => {
        const { id, name, type } = els[0];
        known.fields.set(token, { id, name, type, els: els.map((el) => new WeakRef(el)) });
        els.forEach((el) => { if (!known.tokens.has(el)) known.tokens.set(el, token); });
        return els;
    };
    // A field's element, or all the choices of a radio group. Some sites draw a field again while you fill the
    // form: then it's the one with the same id or name.
    const find = (token) => {
        const field = known.fields.get(token);
        if (!field) return [];
        const here = field.els.map((ref) => ref.deref()).filter((el) => el && el.isConnected);
        if (here.length || !(field.id || field.name)) return here;
        for (const doc of frames()) {
            const again = Array.from(field.type !== 'radio' && field.id ? doc.querySelectorAll('#' + CSS.escape(field.id)) : doc.getElementsByName(field.name)).filter((el) => el.type === field.type);
            if (again.length && (again.length === 1 || field.type === 'radio')) return keep(token, again);
        }
        return [];
    };
    // Writes the way typing does, so sites built with React, Angular or Vue notice. The field isn't focused: that
    // would open the site's calendars and lists.
    const tell = (el, ...names) => names.forEach((name) => el.dispatchEvent(/blur|focus/.test(name) ? new FocusEvent(name, { bubbles: name !== 'blur' }) : new Event(name, { bubbles: true })));
    const write = (el, value) => {
        const proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
        Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, value);
        tell(el, 'input', 'change', 'blur', 'focusout');
    };
    const choose = (el, index) => { el.selectedIndex = index; tell(el, 'input', 'change', 'blur', 'focusout'); };
    // What a field holds: its text, or the number of the choice in a list or radio group (-1 for none).
    const held = (els) => els[0].type === 'radio' ? els.findIndex((r) => r.checked) : els[0].tagName === 'SELECT' ? els[0].selectedIndex : els[0].value;

    // Every visible field: what it's called, the titles above it, and its choices.
    const scanFields = () => {
        const says = (text) => /[\p{L}\p{N}]/u.test(text || '');

        // One of several boxes for one value: 503 555 0134, or a day, a month and a year.
        const isPiece = (el) => el.tagName === 'SELECT' ? Array.from(el.options).some((o) => /^(\d{1,4}|dec\w*)$/i.test(o.text.trim()))
            : el.maxLength > 0 && el.maxLength < 5 && /^[dmy0-9\s]{0,4}$/i.test(el.placeholder);
        const holds = (box) => box.querySelectorAll(BOXES).length;
        // Fields with a question of their own. A checkbox beside a box belongs to that: "I have none".
        const ASKED = BOXES + ', input[type=radio]';
        const named = (el, by = el.getAttribute('aria-labelledby') || '') => by.split(/\s+/).map((id) => id && textOf(el.ownerDocument.getElementById(id))).filter(Boolean).join(' ');
        const nameOf = (el) => [named(el), el.getAttribute('aria-label')].find(says) || '';
        // The words just before a field: beside it, or before a box around it that holds only this field and the
        // other pieces of its value. The words before another field are that field's.
        const wordsBefore = (el) => {
            const piece = el.matches(BOXES) && isPiece(el);
            for (let node = el, depth = 0; depth < 5 && node.parentElement && !/^(FORM|BODY)$/.test(node.tagName); node = node.parentElement, depth += 1) {
                if (node !== el && holds(node) > (piece ? 3 : 1)) return '';
                const found = [];
                let line = '', passed = false;
                const add = (text, isLabel) => { if (says(text) && text.length < 160) found.push({ text, isLabel }); };
                for (let before = node.previousSibling; before; before = before.previousSibling) {
                    const isElement = before.nodeType === 1;
                    if (isElement && before.matches('button, [role=button]')) continue;
                    if (isElement && (before.matches(FIELDS) || before.querySelector(FIELDS))) {
                        passed = passed || before.matches(ASKED) || before.querySelector(ASKED) !== null;
                        if (says(line) || found.length || (passed && !piece)) break;
                        line = '';
                    } else if (!isElement || (before.tagName !== 'BR' && styleOf(before).display.startsWith('inline'))) {
                        // "<b>First</b> name:" is one label.
                        line = textOf(before) + ' ' + line;
                    } else {
                        add(line.trim(), false);
                        line = '';
                        if (before.checkVisibility()) add(textOf(before), before.tagName === 'LABEL' || /label|question/i.test(before.className));
                    }
                }
                add(line.trim(), false);
                const best = found.find((f) => f.isLabel) || found[0];
                if (best) return best.text;
                if (passed && !piece) return '';
            }
            return '';
        };
        // The nearest row above without fields. A long table has one for all its rows, so it's looked for once.
        const titleRows = new Map();
        const titleRowOf = (row) => {
            if (!titleRows.has(row)) {
                let above = row.previousElementSibling;
                while (above && holds(above) && !titleRows.has(above)) above = above.previousElementSibling;
                titleRows.set(row, titleRows.has(above) ? titleRows.get(above) : above);
            }
            return titleRows.get(row);
        };
        // In a table: the top cell of the field's column.
        const columnTitle = (el) => {
            const cell = el.closest('td'), row = cell && cell.parentElement, head = cell && cell.closest('table').tHead;
            const titles = row && titleRowOf(row);
            if (titles) return textOf(titles.children[cell.cellIndex]);
            return head && head.rows.length && !head.contains(cell) ? textOf(head.rows[head.rows.length - 1].cells[cell.cellIndex]) : '';
        };
        const wordsAround = (el) => {
            for (let box = el.parentElement, depth = 0; box && depth < 3 && holds(box) < 2; box = box.parentElement, depth += 1) {
                if (says(textOf(box))) return textOf(box).slice(0, 120);
            }
            return '';
        };
        const labelFor = (el) => {
            // Form builders tie the question for several boxes to the first one too, beside that box's own label:
            // "Full name" and "First name". It's a title then.
            const labels = Array.from(el.labels || []).filter((label) => says(textOf(label))).map((label) => {
                let box = el, steps = 0;
                while (!box.contains(label)) { box = box.parentElement; steps += 1; }
                return { label, steps, isShared: holds(box) > 1 };
            });
            const nearest = Math.min(...labels.map((l) => l.steps));
            const own = labels.filter((l) => l.steps === nearest || !l.isShared).map((l) => textOf(l.label)).join(' ');
            return ([own, nameOf(el)].find(says) || wordsBefore(el) || [columnTitle(el), el.title].find(says) || wordsAround(el)).slice(0, 200);
        };

        // The titles above a field, nearest first: "Name — Spouse — Rental application".
        const TITLES = 'h1, h2, h3, h4, h5, h6, legend, caption, summary, [role=heading]';
        const TITLED = '[class*=title i], [class*=heading i], [class*=header i], b, strong';
        const titlesIn = (el) => {
            // A box with fields has its title for those.
            if (el.matches(FIELDS + ', nav, aside') || holds(el)) return [];
            return [el, ...el.querySelectorAll(TITLES + ',' + TITLED)].map((title) => {
                const isTitle = title.matches(TITLES), above = title.parentElement;
                // A legend is only about its own box: radio buttons, or a table.
                if (title !== el && title.matches('legend, caption, summary')) return null;
                if ((!isTitle && (!title.matches(TITLED) || title.closest('label'))) || (above && above.closest(TITLES)) || !title.checkVisibility()) return null;
                // The top of the whole site, not of a part of it.
                const top = title.closest('header, nav, aside, [role=banner]');
                if (top && !top.closest('main, article, section, form')) return null;
                const text = textOf(title);
                if (!says(text) || text.length > (isTitle ? 160 : 80)) return null;
                // A few words in bold are a title only when they're all there is.
                if (/^(B|STRONG)$/.test(title.tagName) && title !== el && textOf(above) !== text) return null;
                return { text, level: Number(title.getAttribute('aria-level')) || (/^H\d$/.test(title.tagName) ? Number(title.tagName[1]) : isTitle ? 1 : 7) };
            }).filter(Boolean);
        };
        // Words alone, just before several boxes, are their title too, however they're marked up: "Name" before "First"
        // and "Last".
        const leadOf = (el) => {
            if (el.matches('button, a, nav, ol, ul, tr, script, style, template') || el.textContent.length > 200 || !el.checkVisibility()) return null;
            // Three words apart are the steps of a form: "Personal", "Employment", "Review".
            if (Array.from(el.querySelectorAll('*')).filter((part) => !part.children.length && says(part.textContent)).length > 2) return null;
            const text = textOf(el);
            return says(text) && text.split(' ').length < 7 && !/[.!?]$/.test(text) ? { text } : null;
        };
        const titles = new Map();
        const titlesBefore = (node) => {
            if (!titles.has(node)) {
                let stack = [], lead = null;
                for (const child of node.parentElement.children) {
                    const isBox = child.matches(BOXES), count = isBox ? 1 : holds(child);
                    titles.set(child, lead && (isBox ? !(child.labels || []).length : count > 1) ? stack.concat(lead) : stack);
                    const found = titlesIn(child);
                    for (const title of found) stack = stack.filter((t) => t.level < title.level).concat(title);
                    if (found.length || (count && !isBox) || child.querySelector('input[type=radio]')) lead = null;
                    else if (!count && !child.matches(FIELDS) && !child.querySelector(FIELDS)) lead = leadOf(child) || (child.matches('label') ? null : lead);
                }
            }
            return titles.get(node);
        };
        const sectionFor = (el, label) => {
            const parts = [];
            const add = (text) => { if (says(text) && !parts.includes(text) && !norm(label).startsWith(norm(text))) parts.push(text); };
            for (let node = el; node.parentElement && parts.length < 5; node = node.parentElement) {
                titlesBefore(node).slice().reverse().forEach((title) => add(title.text));
                if (node.parentElement.matches('section, [role=group], [role=radiogroup], [role=region]')) add(nameOf(node.parentElement));
            }
            return parts.slice(0, 5).join(' — ').slice(0, 400);
        };

        // How the site wants a date, when it says so beside the field: "DD-MMM-YYYY".
        const formatFor = (el) => {
            const after = el.nextElementSibling, piece = '(d{1,2}|m{1,4}|y{4}|yy)', gap = '\\s?[\\/.\\-\\s]\\s?';
            const beside = after && !after.matches('label') && !after.matches(FIELDS) && !after.querySelector(FIELDS) ? textOf(after).slice(0, 80) : '';
            const near = [named(el, el.getAttribute('aria-describedby') || ''), el.title, el.dataset.dateFormat, el.dataset.format, beside].join(' ');
            const found = near.match(new RegExp('\\b' + piece + gap + piece + '(' + gap + piece + ')?\\b', 'i'));
            return found && /y/i.test(found[0]) ? found[0] : '';
        };

        const read = [];
        for (const doc of frames()) {
            const groups = new Map();
            doc.querySelectorAll(FIELDS).forEach((el) => {
                const type = el.tagName === 'SELECT' ? 'select' : el.tagName === 'TEXTAREA' ? 'textarea' : (el.type || 'text').toLowerCase();
                if (['submit', 'button', 'reset', 'image', 'password', 'checkbox', 'search', 'color', 'range'].includes(type) || el.disabled || el.readOnly) return;
                if (type === 'radio' && el.name) {
                    const form = el.form || doc, group = groups.get(form) || {};
                    groups.set(form, group);
                    if (group[el.name]) { group[el.name].push(el); return; }
                    group[el.name] = [el];
                    read.push({ type, els: group[el.name] });
                } else if (drawn(el)) {
                    read.push({ type, els: [el] });
                }
            });
        }
        const fields = read.filter(({ type, els }) => type !== 'radio' || els.some(drawn)).map(({ type, els }) => {
            const el = els[0], token = known.tokens.get(els.find((e) => known.tokens.has(e))) || (type === 'radio' ? 'r' : 'd') + (known.count += 1);
            keep(token, els);
            const field = {
                token, type, name: el.name || '', idAttr: el.id || '', autocomplete: el.getAttribute('autocomplete') || '',
                placeholder: el.placeholder || (/^(text|tel)$/.test(type) ? formatFor(el) : ''), maxLength: el.maxLength > 0 ? el.maxLength : 0,
                accept: type === 'file' ? el.accept || '' : '', options: [],
            };
            if (type === 'radio') {
                // The question: the name of the group, its own words ("Sex"), or the words before it.
                let box = el.parentElement;
                while (box.parentElement && !els.every((r) => box.contains(r))) box = box.parentElement;
                const group = el.closest('[role=radiogroup]'), set = el.closest('fieldset');
                const own = box.tagName === 'LABEL' ? '' : Array.from(box.childNodes).filter((n) => n.nodeType === 3).map(textOf).join(' ');
                const legend = set && !holds(set) && set.querySelectorAll('input[type=radio]').length === els.length ? textOf(set.querySelector('legend')) : '';
                field.label = ([group ? nameOf(group) : '', own, legend].find(says) || wordsBefore(box)).trim().slice(0, 200);
                field.section = sectionFor(box, field.label);
                field.options = els.map((r) => [r.labels.length ? textOf(r.labels[0]) : '', nameOf(r), textOf(r.nextSibling)].find(says) || r.value);
                field.value = field.options[held(els)] || '';
            } else {
                field.label = labelFor(el);
                field.section = sectionFor(el, field.label);
                if (type === 'select') field.options = Array.from(el.options).map((o) => o.text.trim()).slice(0, 300);
                field.value = type === 'select' ? (el.selectedIndex > 0 ? el.options[el.selectedIndex].text.trim() : '') : type === 'file' ? (el.files.length ? el.files[0].name : '') : el.value || '';
            }
            return field;
        });
        return fields;
    };

    // Writes `items`, [{ token, candidates }], and says which fields kept their value. `more` adds to the last fill,
    // so one undo takes back both.
    const fillFields = async (items, more) => {
        const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
        const pause = (ms) => new Promise((done) => { setTimeout(done, ms); });
        if (!more) window.__dossierPast = (window.__dossierPast || []).concat(window.__dossierUndo || []);
        const undo = window.__dossierUndo = more ? window.__dossierUndo || [] : [];
        const glow = (el) => {
            const seen = el.type === 'radio' ? el.labels[0] || el.parentElement : el.checkVisibility({ opacityProperty: true }) ? el : el.parentElement;
            const light = { outline: '2px solid #6660E0', outlineOffset: '1px', boxShadow: '0 0 0 5px rgba(102, 96, 224, .22)' };
            // The site can take the field away as soon as it changes.
            if (seen) seen.animate([light, { ...light, offset: .55 }, still ? light : { ...light, outlineColor: 'transparent', boxShadow: '0 0 0 5px transparent' }], 1500);
        };
        // "A-" → "A negative". "A+" and "A-" differ only in their sign.
        const signed = (s) => s.replace(/\b(ab|a|b|o|rh)\s?\+(ve)?$/i, '$1 positive').replace(/\b(ab|a|b|o|rh)\s?[-−–](ve)?$/i, '$1 negative');
        // The choice that says one of the values: the same words, else the shortest that starts with them, has them
        // as the site's own code, or holds them as whole words. `FormMatcher.shown` chooses the same way.
        const words = (s) => ' ' + signed((s || '').toString().trim()).normalize('NFD').replace(/[\p{M}'’.]/gu, '').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim() + ' ';
        const match = (texts, codes, candidates) => {
            const wanted = candidates.map(words).filter((w) => w.trim()), long = wanted.filter((w) => w.length > 5 || /^ \d+ $/.test(w));
            const said = texts.map(words), tight = (w) => w.replace(/ /g, '');
            const same = (list) => { const all = list.map(tight); return wanted.map((w) => all.indexOf(tight(w))).find((i) => i >= 0); };
            const part = (test) => long.map((w) => said.reduce((best, t, i) => test(t, w) && (best < 0 || t.length < said[best].length) ? i : best, -1)).find((i) => i >= 0);
            // "Never married" isn't "Married".
            const denies = (w) => / (never|not?|non|un|formerly|previously) /.test(w);
            return same(said) ?? part((t, w) => t.startsWith(w)) ?? same(codes.map(words)) ?? part((t, w) => t.includes(w) && (denies(w) || !denies(t))) ?? -1;
        };
        // Writes one field, and remembers what it held.
        const put = ({ token, candidates }) => {
            const els = find(token), el = els[0], before = el && held(els);
            if (!el || el.disabled || !candidates.length) return false;
            let shown = el;
            if (el.type === 'radio' || el.tagName === 'SELECT') {
                const choices = el.type === 'radio' ? els : Array.from(el.options);
                const label = (c) => c.disabled ? '' : el.type !== 'radio' ? c.text : (c.labels.length ? textOf(c.labels[0]) : '') || c.getAttribute('aria-label') || textOf(c.nextSibling);
                const index = match(choices.map(label), choices.map((c) => c.disabled ? '' : c.value), candidates);
                if (index < 0) return false;
                if (el.type === 'radio') shown = els[index];
                if (index !== before) { if (el.type === 'radio') shown.click(); else choose(el, index); }
            } else {
                write(el, candidates[0]);
            }
            if (!undo.some((u) => u.token === token)) undo.push({ token, before });
            glow(shown);
            return true;
        };
        const isKept = (job) => {
            const els = find(job.token);
            return Boolean(job.done && els.length) && (els[0].tagName === 'SELECT' ? held(els) === job.held : ![-1, ''].includes(held(els)));
        };
        const place = (job) => {
            job.done = put(job);
            if (!job.done) return;
            job.tries += 1;
            if (find(job.token).length) job.held = held(find(job.token));
        };

        // From the top of the page. A country goes first, because sites load the states for it. A choice that makes
        // the site load the page again goes last, so it takes the other values along. One that submits the form is
        // yours to make.
        const order = new Map();
        frames().forEach((doc) => doc.querySelectorAll(FIELDS).forEach((el) => order.set(el, order.size)));
        // The site can hide fields while Face ID shows. Those get nothing.
        const jobs = items.filter(({ token }) => find(token).some(drawn)).map(({ token, candidates }) => {
            const el = find(token)[0], change = (el && el.getAttribute('onchange')) || '';
            const isList = Boolean(el) && (el.tagName === 'SELECT' || el.type === 'radio'), isCountry = isList && /country|nation/i.test([el.name, el.id, el.autocomplete].join(' '));
            const reloads = /__doPostBack/.test(change);
            return { token, candidates: /submit\s*\(/.test(change) ? [] : candidates, isList, reloads, tries: 0, rank: (order.get(el) || 0) + (reloads ? 1e6 : isCountry ? -1e6 : 0) };
        }).sort((a, b) => a.rank - b.rank);
        const gap = still || document.hidden ? 0 : Math.min(35, 1600 / jobs.length);
        for (const job of jobs) {
            if (gap && !job.reloads && job !== jobs[0]) await pause(gap);
            place(job);
        }
        // Sites answer a moment later: they load the states, draw fields again, or empty a box they don't accept.
        await pause(60);
        for (let waited = 0; waited < 1500 && jobs.some((job) => job.done && job.isList); waited += 150) {
            // Some sites put a list back each time, so it gets four tries.
            const isOpen = (job) => !isKept(job) && (job.isList ? job.tries < 4 : !job.again);
            if (waited > 300 && !jobs.some(isOpen)) break;
            await pause(150);
            for (const job of jobs.filter(isOpen)) {
                job.again = true;
                place(job);
                if (job.isList && job.done) waited = 0;
            }
        }
        const results = {};
        jobs.forEach((job) => { results[job.token] = isKept(job); });
        undo.forEach((u) => { const els = find(u.token); u.after = els.length ? held(els) : null; });
        return results;
    };

    // Puts back what the fields held before the last fill.
    const undoFill = () => {
        let count = 0;
        for (const { token, before, after } of (window.__dossierUndo || []).reverse()) {
            const els = find(token), el = els[0], now = el && held(els);
            // What you changed since stays as you left it.
            if (!el || (typeof after === 'string' ? norm(now) !== norm(after) : now !== after)) continue;
            if (el.type === 'radio' && before >= 0) els[before].click();
            else if (el.type === 'radio') els.filter((r) => r.checked).forEach((r) => { r.checked = false; tell(r, 'input', 'change'); });
            else if (el.tagName === 'SELECT') choose(el, before);
            else write(el, before);
            count += 1;
        }
        window.__dossierUndo = [];
        return count;
    };
    // The same for every fill on this page.
    const undoAll = () => {
        window.__dossierUndo = (window.__dossierPast || []).concat(window.__dossierUndo || []);
        window.__dossierPast = [];
        return undoFill();
    };

    // MARK: Talking to Dossier

    // This frame, so that a message meant for another one is left alone.
    const me = Math.random().toString(36).slice(2);
    // Values go only where nobody can read them on the way: never into a page that came without encryption.
    const isSafe = window.isSecureContext;
    const isFrame = window !== window.top;
    const site = location.hostname.toLowerCase();
    // The page in the address bar, and its site. It's another one when this page is in a frame.
    const around = (() => {
        const above = location.ancestorOrigins;
        try { return above && above.length ? new URL(above[above.length - 1]) : location; } catch (e) { return location; }
    })();
    const page = around.hostname.toLowerCase();
    const post = (message) => browser.runtime.sendMessage(message).then((reply) => reply || { error: 'native' }, (error) => ({ error: 'native', detail: String(error) }));
    const ask = (body) => post({ to: 'dossier', body: { ...body, site, page } });
    // Another frame of this page, by way of the background script. 0 is the page itself.
    const askFrame = (frame, body, wait = 1500) => Promise.race([post({ to: 'frame', frame, body: { ...body, page } }), new Promise((done) => { setTimeout(done, wait, { error: 'timeout' }); })]);

    // The last look at the page: its fields, and what Dossier has for them (token → match). Never values.
    let fields = [];
    let matches = new Map();
    let settings = { showSuggestions: true, showFillButton: true };
    let problem = null;
    let asked = '';
    // Whose values the matches are: null for yours, or the first name of someone else you chose in the popup. One fill
    // is for one person. `people` are those you can choose from.
    let person = null;
    let people = [];
    // Grows with each new choice, so that a fill that was under way for someone else writes nothing more.
    let switches = 0;
    const forWhom = (name) => name ? ` for ${name}` : '';

    const readPage = async () => {
        fields = scanFields();
        frames().forEach(follow);
        const now = fields.map((f) => [f.token, f.label, f.section, f.options.length].join()).join('|');
        // Dossier has seen these fields. What's in them doesn't change what goes in them.
        if (now === asked) return;
        const reply = fields.length ? await ask({ type: 'match', fields }) : {};
        problem = reply.error || null;
        asked = problem ? '' : now;
        matches = new Map((reply.fields || []).map((match) => [match.token, match]));
        const whose = reply.person || null;
        // You can choose someone else for this site in another tab too.
        if (whose !== person) { switches += 1; refused.clear(); }
        person = whose;
        people = reply.people || [];
        for (const name of Object.keys(settings)) if (typeof reply[name] === 'boolean') settings[name] = reply[name];
    };
    let reading = null, next = null;
    const refresh = () => {
        if (!reading) return reading = readPage().finally(() => { reading = null; });
        return next = next || reading.then(() => { next = null; return refresh(); });
    };

    // Fields that didn't take their value, with the number of choices they had then. They aren't offered again.
    const refused = new Map();
    const choicesOf = (els) => els[0].tagName === 'SELECT' ? els[0].options.length : 0;
    const isBlank = (els) => els[0].tagName === 'SELECT' ? els[0].selectedIndex < 1 : [-1, ''].includes(held(els));
    // The empty fields Dossier has a value for.
    const openMatches = () => Array.from(matches.values()).filter(({ token }) => {
        const els = find(token);
        return els.length > 0 && isBlank(els) && refused.get(token) !== choicesOf(els);
    });
    // The fields that are still empty, and yours to fill.
    const openFields = () => fields.filter((f) => f.type !== 'file').map((f) => find(f.token)).filter((els) => {
        if (!els.length || !isBlank(els)) return false;
        const el = els[0], first = el.tagName === 'SELECT' && el.options[0];
        return !first || !first.value || /^\W*(select|choose|please|pick)\b/i.test(first.text);
    });

    // MARK: Filling

    let isWriting = false;
    // When you last tapped or typed on the page, and the field that put you in. Some sites go to the next box by
    // themselves when one gets a value.
    let touched = 0, entered = null;
    const isBox = (el) => Boolean(el && el.matches && el.matches(BOXES) && el.type !== 'password' && el.type !== 'file');

    // Whose values Dossier wrote here last. Undefined before the first fill.
    let filledFor;
    // Writes values of one person into the page. Returns how many fields kept theirs.
    const put = async (items, whose, more = false) => {
        const focused = document.activeElement;
        isWriting = true;
        try {
            // The site can hide this frame while Face ID shows.
            if (!isSafe || !(await isShown())) return 0;
            // What it wrote for the last person goes out first. What you typed stays.
            if (filledFor !== undefined && filledFor !== whose) undoAll();
            filledFor = whose;
            const results = await fillFields(items, more);
            for (const [token, isFilled] of Object.entries(results)) {
                const els = find(token);
                if (!isFilled && els.length) refused.set(token, choicesOf(els));
            }
            return Object.values(results).filter(Boolean).length;
        } finally {
            // When the site went to the next box, that would bring up the keyboard.
            if (![focused, entered].includes(document.activeElement) && isBox(document.activeElement)) document.activeElement.blur();
            isWriting = false;
        }
    };

    // Face ID on the native side, then the values go into the page. Nothing is written before that. `quiet` never
    // shows Face ID: it's for fields that come up while the ones you asked for are filled.
    const reveal = async (picks, { quiet = false, onValues } = {}) => {
        if (!isSafe) return { filled: 0, error: 'insecure' };
        const since = switches, whose = person, reason = `Fill ${picks.length === 1 ? lower(picks[0].label) : picks.length + ' fields'}${forWhom(whose)} on ${page}`;
        const reply = await ask({ type: 'reveal', fields, picks: picks.map(({ token, entry }) => ({ token, entry })), person: whose || undefined, reason, quiet });
        if (reply.error) return { filled: 0, error: reply.error, detail: reply.detail || '' };
        // You chose someone else in the meantime.
        if (since !== switches) return { filled: 0, error: 'cancelled' };
        if (onValues) onValues();
        return { filled: await put((reply.values || []).map(({ token, candidates }) => ({ token, candidates })), whose, quiet) };
    };

    // Every empty field Dossier has a value for, then the ones that came up because of it, such as the state after
    // the country.
    const fillForm = async (onValues) => {
        const picks = openMatches(), since = switches;
        const result = picks.length ? await reveal(picks, { onValues }) : { filled: 0 };
        if (!result.error) {
            await refresh();
            const late = since === switches ? openMatches().filter((m) => !picks.some((p) => p.token === m.token)) : [];
            if (late.length && result.filled) {
                result.filled += (await reveal(late, { quiet: true })).filled;
                await refresh();
            }
        }
        return { ...result, left: openFields().length };
    };

    // MARK: Drawing on the page

    // "Passport number" in a sentence, but not "Social Security number".
    const lower = (label) => /^[A-Z][a-z’]+( [a-z]|$)/.test(label || '') ? label[0].toLowerCase() + label.slice(1) : label || '';
    const make = (tag, attributes = {}, ...children) => {
        const isDrawing = ['svg', 'path'].includes(tag);
        const el = isDrawing ? document.createElementNS('http://www.w3.org/2000/svg', tag) : document.createElement(tag);
        for (const [name, value] of Object.entries(attributes)) if (value !== false && value != null) el.setAttribute(name, value === true ? '' : value);
        el.append(...children.flat().filter((child) => child));
        return el;
    };
    const icon = (...lines) => make('svg', { viewBox: '0 0 24 24', fill: 'none', stroke: 'currentColor', 'stroke-width': 2.2, 'stroke-linecap': 'round', 'stroke-linejoin': 'round', 'aria-hidden': 'true' }, lines.map((d) => make('path', { d })));
    const mark = () => icon('M8 2.8h8a3 3 0 0 1 3 3v12.4a3 3 0 0 1-3 3H8a3 3 0 0 1-3-3V5.8a3 3 0 0 1 3-3z', 'M9 8.3h6', 'M9 12h6', 'M9 15.7h3');
    const cross = () => icon('M7 7l10 10', 'M17 7L7 17');

    const layers = new WeakSet();
    // A layer over the page that only Dossier can read. The site can't restyle it, or make it see-through to get a
    // tap that wasn't meant for it.
    const layer = (css, ...content) => {
        const host = document.createElement('div'), root = host.attachShadow({ mode: 'closed' });
        layers.add(host);
        try {
            const sheet = new CSSStyleSheet();
            sheet.replaceSync(css);
            root.adoptedStyleSheets = [sheet];
        } catch (e) {
            root.append(make('style', {}, css));
        }
        root.append(...content);
        // The page doesn't hear about taps here: some sites close a form when you tap beside it.
        ['pointerdown', 'pointerup', 'mousedown', 'mouseup', 'touchstart', 'touchend', 'click', 'keydown'].forEach((type) => host.addEventListener(type, (event) => event.stopPropagation()));
        return host;
    };
    // Nothing outside a site's open dialog can be tapped, and a tap outside a popover closes it. So a layer goes inside
    // the dialog, or the popover with the form.
    const stage = () => Array.from(document.querySelectorAll('dialog, [popover]')).filter((el) => el.matches(':modal') || (el.matches(':popover-open') && el.popover !== 'manual' && el.querySelector(BOXES))).pop() || document.documentElement;
    // What the site shows on top of its page. A later one covers those before it.
    const tops = () => Array.from(document.querySelectorAll(':popover-open, :modal, :fullscreen')).filter((el) => !layers.has(el));
    // For each layer: what was there when it went on top. One that opens again covers the layer.
    const under = new Map();
    ['beforetoggle', 'close', 'fullscreenchange'].forEach((type) => window.addEventListener(type, (event) => under.forEach((els) => els.delete(event.target)), true));
    const bringToTop = (host) => {
        try {
            host.popover = 'manual';
            if (host.matches(':popover-open')) host.hidePopover();
            host.showPopover();
        } catch (e) {}
        under.set(host, new Set(tops()));
    };
    // Your tap counts only on something you can see. A site can cover a layer and let taps through to it: the layer goes on
    // top again then, for your next tap. Nothing goes on top of a view transition.
    const isTap = (event, host) => {
        if (!event.isTrusted || document.documentElement.matches(':active-view-transition')) return false;
        if (!host.matches(':popover-open') || tops().some((el) => !under.get(host).has(el))) { bringToTop(host); return false; }
        const button = event.target.closest('button'), r = button.getBoundingClientRect();
        return button.checkVisibility({ opacityProperty: true, visibilityProperty: true }) && document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2) === host;
    };

    const FONT = '-apple-system, BlinkMacSystemFont, system-ui, "Helvetica Neue", sans-serif';
    const BASE = `
        :host { all: initial !important; inset: 0 auto auto 0 !important; width: 0 !important; height: 0 !important; overflow: visible !important; z-index: 2147483647 !important; }
        :host::before, :host::after { display: none !important; }
        .bar, .panel { --tint: #4b45c6; --card: #fff; --text: #1c1c1e; --sub: #636366; --line: #e5e5ea; --soft: #eeedfb; --link: #4b45c6; --good: #248a3d; }
        @media (prefers-color-scheme: dark) { .bar, .panel { --tint: #5e5ce6; --card: #2c2c2e; --text: #f2f2f7; --sub: #aeaeb2; --line: #48484a; --soft: #3a3a5c; --link: #c9c6ff; --good: #32d74b; } }
        * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
        button { all: unset; box-sizing: border-box; cursor: pointer; touch-action: manipulation; }
        button:focus-visible { outline: 3px solid #8e89ff; outline-offset: -3px; }
        svg { display: block; flex: none; }`;

    // MARK: The Fill button

    // At the bottom of the page: it says how much it can fill, and becomes "Filled 12 · Undo".
    const bar = (() => {
        const css = `${BASE}
            :host { position: fixed !important; }
            .bar { position: fixed; left: 50%; bottom: calc(14px + env(safe-area-inset-bottom, 0px) + var(--raise, 0px)); translate: -50% 0; scale: var(--scale, 1); transform-origin: 50% 100%;
                display: flex; align-items: center; height: 50px; max-width: var(--room, calc(100vw - 24px)); overflow: hidden; border-radius: 25px; background: var(--tint); color: #fff;
                box-shadow: 0 0 0 .5px rgba(0, 0, 0, .1), 0 2px 6px rgba(0, 0, 0, .16), 0 10px 28px rgba(0, 0, 0, .26); font: 600 16px/1.2 ${FONT}; letter-spacing: -.01em;
                -webkit-text-size-adjust: 100%; -webkit-user-select: none; user-select: none; white-space: nowrap; }
            .main { display: flex; align-items: center; gap: 10px; height: 50px; padding: 0 4px 0 17px; min-width: 0; flex: 1 1 auto; }
            .main:last-child { padding-right: 21px; }
            .main svg { width: 23px; height: 23px; }
            .text { display: flex; flex-direction: column; gap: 1px; min-width: 0; }
            .text > * { overflow: hidden; text-overflow: ellipsis; }
            .small { font-size: 12px; font-weight: 500; letter-spacing: 0; opacity: .86; }
            .close { display: grid; place-items: center; width: 44px; height: 50px; margin-right: 2px; flex: none; opacity: .75; }
            .close svg { width: 17px; height: 17px; }
            .undo { display: grid; place-items: center; height: 36px; margin-left: 12px; padding: 0 15px; border-radius: 18px; background: var(--soft); color: var(--link); font-size: 15px; flex: none; }
            .card { background: var(--card); color: var(--text); }
            .card .close { color: var(--sub); }
            .done svg.sign { color: var(--good); }
            button.small { color: var(--link); opacity: 1; font-weight: 600; }
            .busy .main svg { animation: breathe .8s ease-in-out infinite alternate; }
            .view { position: fixed; inset: 0; visibility: hidden; pointer-events: none; }
            .status { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); }
            @keyframes breathe { to { opacity: .4; } }
            @media (prefers-reduced-motion: no-preference) { .bar { transition: bottom .2s; } .bar.changed { transition: background-color .25s, color .25s, bottom .2s; } }
            @media (prefers-reduced-motion: reduce) { .busy .main svg { animation: none; } }`;
        const box = make('div', { class: 'bar', role: 'region', 'aria-label': 'Dossier' }), status = make('div', { class: 'status', role: 'status' });
        const isStill = () => matchMedia('(prefers-reduced-motion: reduce)').matches;
        const move = (frames, options) => box.animate(frames, { duration: 260, easing: 'cubic-bezier(.2, .9, .3, 1)', ...options });
        let host = null, shown = '';

        // A frame can be much taller than the screen. This finds the part of it that you see.
        const all = isFrame && make('div', { class: 'view' });
        let part = null;
        if (all) new IntersectionObserver((changes) => {
            box.style.transition = part ? '' : 'none';
            part = changes[changes.length - 1].intersectionRect;
            place();
        }, { threshold: Array.from({ length: 101 }, (_, i) => i / 100) }).observe(all);

        // Above a bar the site keeps at the bottom. At its real size on a page made for a wide screen, which Safari
        // shows small, and on one you've zoomed.
        const place = () => {
            if (!shown) return;
            const view = window.visualViewport, scale = view ? view.scale : 1, isZoomed = Math.abs(scale - 1) > .02;
            const below = part && part.height ? innerHeight - part.bottom : 0;
            box.style.left = isZoomed ? view.offsetLeft + view.width / 2 + 'px' : '';
            box.style.bottom = isZoomed ? document.documentElement.clientHeight - view.offsetTop - view.height + 14 / scale + 'px' : below > 1 ? below + 14 + 'px' : '';
            box.style.setProperty('--scale', 1 / scale);
            box.style.setProperty('--room', Math.round((view ? view.width * scale : innerWidth) - 24) + 'px');
            let raise = 0;
            for (let el = document.elementFromPoint(innerWidth / 2, innerHeight - 6); el && el !== document.documentElement; el = el.parentElement) {
                if (el !== host && /fixed|sticky/.test(getComputedStyle(el).position)) raise = Math.max(raise, innerHeight - el.getBoundingClientRect().top);
            }
            box.style.setProperty('--raise', (raise < innerHeight / 2 ? Math.round(raise) : 0) + 'px');
        };

        const show = (name, spoken, ...content) => {
            host = host || layer(css, ...[box, status, all].filter(Boolean));
            const isNew = !shown, before = box.offsetWidth;
            box.getAnimations().forEach((animation) => { if (['leave', 'size'].includes(animation.id)) animation.cancel(); });
            if (!host.isConnected || host.parentNode !== stage()) stage().append(host);
            // On top of everything the site shows.
            bringToTop(host);
            // A new button has its colors from the start. Safari would fade them in from black on nothing.
            box.className = 'bar ' + name + (isNew ? '' : ' changed');
            box.replaceChildren(...content);
            status.textContent = spoken || '';
            shown = name;
            place();
            if (isNew) move(isStill() ? [{ opacity: 0 }, { opacity: 1 }] : [{ opacity: 0, translate: '-50% 18px' }, { opacity: 1, translate: '-50% 0' }]);
            else if (!isStill() && before !== box.offsetWidth) {
                // The words have their final width while the button grows to it. Else they end in "…" on the way.
                const words = box.firstElementChild, room = Math.ceil(words.getBoundingClientRect().width) + 'px';
                move([{ width: before + 'px' }, { width: box.offsetWidth + 'px' }], { id: 'size' });
                words.animate([{ minWidth: room }, { minWidth: room }], 260);
            }
        };
        const hide = () => {
            if (!shown) return;
            shown = '';
            const end = isStill() ? { opacity: 0 } : { opacity: 0, translate: '-50% 12px' };
            const leaving = move([{ opacity: 1, translate: '-50% 0' }, end], { id: 'leave', duration: 160, easing: 'ease-in', fill: 'forwards' });
            leaving.finished.then(() => { if (!shown) { host.remove(); leaving.cancel(); } }, () => {});
        };
        const on = (el, action) => { el.addEventListener('click', (event) => { if (isTap(event, host)) action(); }); return el; };
        const line = (text, ...more) => make('span', { class: 'text' }, make('span', {}, text), ...more);
        const closing = (action) => on(make('button', { class: 'close', 'aria-label': 'Hide Dossier on this site' }, cross()), action);
        return { place, show, hide, on, line, closing, get shown() { return shown; }, get stage() { return host && host.parentNode; } };
    })();

    const isDismissed = () => { try { return sessionStorage.getItem('dossier.hidden') === '1'; } catch (e) { return false; } };
    const dismiss = () => {
        try { sessionStorage.setItem('dossier.hidden', '1'); } catch (e) {}
        isGone = true;
        bar.hide();
    };
    let isGone = isDismissed();

    // What this page offers: its own fields, and those of frames from other sites (frame → report).
    let offered = [];
    const others = new Map();
    // The ones you can see now. A site could ask for more in the others than it shows. Each is known by its window here,
    // because its place changes when the site takes away a frame before it.
    const windowAt = (place) => place.split('/').reduce((view, i) => view && view[i], window);
    const inSight = () => { const shown = shownFrames().map(windowAt); return Array.from(others).filter(([, other]) => shown.includes(other.view)); };
    // Where the last fill wrote: this page (0) or its frames.
    let written = new Set();
    let state = 'ready';
    let ending = 0;

    // The field you're in. One that a site puts you in while the page loads doesn't count: no keyboard comes up then.
    let focused = null;
    const isTyping = () => (isBox(focused) && focused.isConnected) || Array.from(others.values()).some((other) => other.isTyping);
    const numbersIn = (found) => Array.from(new Set(found.filter((m) => m.sensitive).map((m) => lower(m.label))));
    // Who the button fills for: the person this page's values are of, or a frame's when only that has a form.
    const whoseForm = () => offered.length ? person : (inSight().map(([, other]) => other).find((other) => other.count) || { person }).person;
    // The frames with values of that person.
    const sameFrames = (whose) => inSight().filter(([, other]) => other.count && other.person === whose);

    // Shows the button when there's a form to fill, and hides it while you type: the list under the field is there then.
    const offer = () => {
        if (state !== 'ready') return;
        const whose = whoseForm(), parts = sameFrames(whose).map(([, other]) => other);
        const count = offered.length + parts.reduce((sum, other) => sum + other.count, 0);
        if (count < 2 || isGone || !settings.showFillButton || isTyping() || (isFrame && !isAlone)) { bar.hide(); return; }
        const numbers = Array.from(new Set(numbersIn(offered).concat(...parts.map((other) => other.numbers))));
        const text = `Fill ${count} fields` + forWhom(whose);
        const about = numbers.length > 1 ? `Includes ${numbers.length} private numbers` : !numbers.length ? '' : whose ? `Includes ${whose}’s ${numbers[0]}` : `Includes your ${numbers[0]}`;
        if (bar.shown === 'offer' && bar.text === text + about && bar.stage === stage()) { bar.place(); return; }
        bar.text = text + about;
        const main = bar.on(make('button', { class: 'main', 'aria-label': `${text} with Dossier. ${about}` }, mark(), bar.line(text, about && make('span', { class: 'small' }, about))), run);
        bar.show('offer', '', main, bar.closing(dismiss));
    };

    const say = (text, name = 'busy') => bar.show(name, text, make('div', { class: 'main' }, mark(), bar.line(text)));
    const finish = (ms) => {
        clearTimeout(ending);
        ending = setTimeout(() => { state = 'ready'; bar.hide(); check(); }, ms);
    };
    // "Filled 12 · Undo", for a few seconds.
    const showDone = ({ filled, left, whose }) => {
        state = 'done';
        const text = `Filled ${filled}${filled === 1 ? ' field' : ' fields'}` + forWhom(whose), rest = left ? `${left} left for you` : '';
        const content = [
            make('div', { class: 'main' }, make('svg', { class: 'sign', viewBox: '0 0 24 24', fill: 'none', stroke: 'currentColor', 'stroke-width': 2.8, 'stroke-linecap': 'round', 'stroke-linejoin': 'round', 'aria-hidden': 'true' }, make('path', { d: 'M4.500 12.500l5 5L19.500 7' })),
                bar.line(text, rest && bar.on(make('button', { class: 'small', 'aria-label': rest + '. Go to the next one' }, rest + ' ›'), jump))),
            bar.on(make('button', { class: 'undo' }, 'Undo'), undo),
            bar.on(make('button', { class: 'close', 'aria-label': 'Close' }, cross()), () => finish(0)),
        ];
        bar.show('card done', `${text}. ${rest}`, ...content);
        finish(8000);
    };
    const showProblem = (text) => {
        state = 'done';
        bar.show('card failed', text, bar.on(make('button', { class: 'main' }, mark(), bar.line(text, make('span', { class: 'small' }, 'Tap to try again'))), () => { clearTimeout(ending); state = 'ready'; run(); }), bar.on(make('button', { class: 'close', 'aria-label': 'Close' }, cross()), () => finish(0)));
        finish(8000);
    };

    // One tap: Face ID, then every empty field here and in the frames.
    const run = async () => {
        if (state !== 'ready') return;
        state = 'busy';
        say('Face ID…');
        try {
            const whose = whoseForm();
            const total = offered.length || !others.size ? await fillForm(() => say('Filling…')) : { filled: 0, left: 0 };
            written = new Set(total.filled ? [0] : []);
            for (const [frame, other] of sameFrames(whose)) {
                if (total.error) continue;
                const reply = await askFrame(frame, { type: 'run', target: other.id, person: whose }, 90000);
                if (reply.filled) written.add(frame);
                if (reply.error && !total.filled) total.error = reply.error;
                if (reply.error === 'timeout') others.delete(frame);
                total.filled += reply.filled || 0;
                total.left += reply.left || 0;
            }
            end({ ...total, whose });
        } catch (e) {
            end({ error: 'page' });
        }
    };
    const end = ({ filled, left, whose, error }) => {
        if (error === 'cancelled') { state = 'ready'; offer(); return; }
        // Dossier shares nothing of this person any more: look again whose values there are.
        if (error === 'noPerson') { state = 'ready'; asked = ''; seen = []; later(0); return; }
        if (error === 'faceID') showProblem('Face ID didn’t work');
        // Something on the page got in the way.
        else if (error === 'page') showProblem('Dossier couldn’t fill this form');
        else if (error) showProblem('Dossier didn’t answer');
        else if (!filled) showProblem('This site didn’t take the values');
        else showDone({ filled, left, whose });
    };

    const undo = async () => {
        clearTimeout(ending);
        state = 'busy';
        if (written.has(0)) answers.undo();
        for (const [frame, other] of others) if (written.has(frame)) await askFrame(frame, { type: 'undo', target: other.id });
        bar.show('card', 'Undone', make('div', { class: 'main' }, mark(), bar.line('Undone')));
        finish(900);
    };
    // The first field that's still empty, here or in a frame.
    const jump = () => {
        const [els] = openFields();
        if (els) {
            clearTimeout(ending);
            state = 'ready';
            bar.hide();
            els[0].scrollIntoView({ block: 'center', behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
            els[0].focus({ preventScroll: true });
        } else {
            for (const [frame, other] of others) askFrame(frame, { type: 'jump', target: other.id });
        }
    };

    // MARK: Forms in frames

    // A frame from another site tells the page about its form, so there's one button for both. When the page can't
    // answer, because Safari lets Dossier work only on the frame's site, the frame shows a button of its own.
    let isAlone = false;
    const tellPage = async (body) => {
        let reply = await askFrame(0, body);
        if (!reply.isHeard) reply = await askFrame(0, body);
        isAlone = !reply.isHeard && (await post({ to: 'allowed', origin: `${around.protocol}//${around.hostname}` })).isAllowed === false;
        return reply;
    };
    // Whether you see this frame. Only the page around it can tell.
    const isShown = async () => !isFrame || isAlone || (await tellPage({ type: 'shown', place: framePlace() })).isShown === true || isAlone;
    let told = '', waits = 0;
    const report = async () => {
        const body = { type: 'report', id: me, place: framePlace(), count: offered.length, numbers: numbersIn(offered), person, isTyping: isTyping() };
        const now = JSON.stringify(body);
        if (now === told || (!told && !body.count)) return;
        told = now;
        const { isHeard } = await tellPage(body);
        // The page is still loading. It answers later.
        if (!isHeard && !isAlone) { told = ''; later((waits += 1) * 1000); }
    };

    // MARK: Suggestions under a field

    // One line per value: what it is and where it's from. Numbers show only their last digits, and other values
    // nothing, because they're still closed.
    const list = (() => {
        const css = `${BASE}
            :host { position: absolute !important; }
            .panel { position: absolute; min-width: 250px; max-width: min(340px, calc(100vw - 16px)); overflow: hidden; border-radius: 14px; background: var(--card); color: var(--text);
                box-shadow: 0 0 0 .5px rgba(0, 0, 0, .12), 0 8px 28px rgba(0, 0, 0, .24); font: 15px/1.25 ${FONT}; -webkit-text-size-adjust: 100%; }
            .head { display: flex; align-items: center; gap: 6px; height: 30px; padding-left: 12px; font-size: 11px; font-weight: 600; letter-spacing: .04em; color: var(--link); background: var(--soft); }
            .head svg { width: 14px; height: 14px; }
            .head span { flex: 1; }
            .close { display: grid; place-items: center; width: 44px; height: 30px; color: var(--sub); }
            button.row { display: flex; flex-direction: column; justify-content: center; gap: 1px; width: 100%; min-height: 48px; padding: 7px 14px; border-top: 1px solid var(--line); }
            .head + button.row { border-top: 0; }
            button.row:active { background: var(--soft); }
            .mono { font-family: ui-monospace, Menlo, monospace; }
            .small { font-size: 12px; color: var(--sub); }
            button.all { color: var(--link); font-weight: 600; }
            button.more { min-height: 40px; }
            .note { padding: 10px 14px; border-top: 1px solid var(--line); font-size: 13px; color: var(--sub); }`;
        const panel = make('div', { class: 'panel', role: 'group', 'aria-label': 'Dossier' });
        let host = null, field = null;

        const hide = () => {
            if (host) host.remove();
            field = null;
        };
        // Under the field, or above it when only there is room, as with the keyboard up. The field can be in a frame.
        const place = () => {
            if (!field) return;
            let { left, top, bottom } = field.getBoundingClientRect();
            for (let view = field.ownerDocument.defaultView; view && view !== window; view = view.parent) {
                const frame = view.frameElement, box = frame.getBoundingClientRect();
                left += box.left + frame.clientLeft;
                top += box.top + frame.clientTop;
                bottom += box.top + frame.clientTop;
            }
            const view = window.visualViewport, start = view ? view.offsetTop : 0, end = view ? start + view.height : innerHeight, height = panel.offsetHeight + 12;
            const isAbove = bottom + height > end && top - height > start;
            panel.style.left = Math.max(8, Math.min(left, document.documentElement.clientWidth - panel.offsetWidth - 8)) + scrollX + 'px';
            panel.style.top = (isAbove ? top - panel.offsetHeight - 4 : bottom + 4) + scrollY + 'px';
        };
        const on = (el, action) => { el.addEventListener('click', (event) => { if (isTap(event, host)) action(); }); return el; };
        const row = (choice, action) => {
            const isNumber = choice.sensitive && choice.masked;
            return on(make('button', { class: 'row' }, make('span', { class: isNumber && 'mono' }, isNumber ? choice.masked : choice.label), make('span', { class: 'small' }, isNumber ? `${choice.label} · ${choice.group}` : choice.group)), action);
        };

        const show = (el, match) => {
            hide();
            const note = make('div', { class: 'note', role: 'status', hidden: true });
            const say = (text) => { note.textContent = text; note.hidden = !text; };
            // A date in three boxes is one value: all three are filled.
            const sectionOf = (token) => (fields.find((f) => f.token === token) || {}).section;
            const pieces = match.part ? Array.from(matches.values()).filter((m) => m.part && m.entry === match.entry && sectionOf(m.token) === sectionOf(match.token)) : [match];
            const pick = async (choice) => {
                say('Face ID…');
                const { error, detail } = await reveal(pieces.map(({ token }) => ({ token, entry: choice.entry, label: choice.label })), { onValues: () => { if (field === el) hide(); } });
                if (error === 'cancelled') say('');
                else if (error === 'faceID') say('Face ID didn’t work here: ' + (detail || 'unknown error'));
                else if (error === 'noValues') say('Open Dossier once, so it can share your values with Safari.');
                else if (error) say('Dossier couldn’t fill this field. ' + detail);
            };
            const all = new Set(openMatches().map((m) => m.token)).add(match.token).size;
            const others = (match.alternatives || []).map((choice) => row(choice, () => pick(choice)));
            const more = others.length > 0 && on(make('button', { class: 'row more small' }, others.length === 1 ? '1 other value' : `${others.length} other values`), () => { more.replaceWith(...others); place(); });
            panel.replaceChildren(...[
                make('div', { class: 'head' }, mark(), make('span', {}, person ? `DOSSIER · FOR ${person.toUpperCase()}` : 'DOSSIER'), on(make('button', { class: 'close', 'aria-label': 'Close' }, cross()), hide)),
                row(match, () => pick(match)),
                all > pieces.length && on(make('button', { class: 'row all' }, `Fill all ${all} fields` + forWhom(person)), runFromList),
                more, note,
            ].filter(Boolean));
            if (!host) {
                host = layer(css, panel);
                // Keeps you in the field while you tap the list.
                ['pointerdown', 'mousedown'].forEach((type) => host.addEventListener(type, (event) => event.preventDefault()));
            }
            field = el;
            stage().append(host);
            bringToTop(host);
            place();
        };
        return { show, hide, place, get field() { return field; } };
    })();

    // The whole form, from the list. It leaves the field first, so you see the page and not the keyboard.
    const runFromList = async () => {
        const { field } = list;
        list.hide();
        if (field) field.blur();
        clearTimeout(ending);
        state = 'ready';
        if (!isFrame || isAlone) { await run(); return; }
        const whose = person, result = await fillForm();
        if (result.error !== 'cancelled') askFrame(0, { type: 'done', result: { ...result, whose } });
    };

    // MARK: Watching the page

    // Words of forms about a person, and words that many other pages have too.
    const PERSONAL = /(first|last|given|family|middle|full|sur|fore)[ _-]?names?|birth|\bdob\b|passport|national|citizen|street|address|\baddr|\bssn|social.?security|gender|\bsex\b|phone|mobile|\btel\b|licen[cs]e|apartment|employer|marital|spouse/i;
    const COMMON = /name|e-?mail|city|town|state|province|country|\bzip|postal|postcode/i;
    const wordsOf = (el) => {
        const labels = [...(el.labels || []), ...(el.getAttribute('aria-labelledby') || '').split(/\s+/).map((id) => id && el.ownerDocument.getElementById(id))].filter(Boolean);
        // Without a label they're before the box, or before the cell or line it's in.
        if (!labels.length) for (let node = el, depth = 0; node && depth < 3; node = node.parentElement, depth += 1) labels.push(node.previousSibling, node.previousElementSibling);
        const words = labels.map((label) => label ? label.textContent.trim().slice(0, 80) : '');
        return [el.name, el.id, el.autocomplete, el.placeholder, el.getAttribute('aria-label'), ...words].join(' ').replace(/([a-z])([A-Z])/g, '$1 $2');
    };

    const isSearch = (el) => el.type === 'search' || /^(q|query|search|keywords?)$/i.test(el.name) || el.closest('[role=search]') !== null;

    let seen = [];
    let isForm = false;
    // Whether the page has a form about a person: three boxes or more, with such words. On every other page this only
    // counts boxes. Returns whether anything is new since the last look.
    const lookForForm = () => {
        const boxes = frames().flatMap((doc) => Array.from(doc.querySelectorAll(BOXES)));
        const now = boxes.length < 3 ? [] : boxes.filter((el) => isBox(el) && !el.disabled && !isSearch(el) && el.offsetWidth > 8 && el.checkVisibility({ visibilityProperty: true })).map((el) => [el, choicesOf([el]), visible(el)]);
        if (now.length === seen.length && now.every((look, i) => look.every((part, k) => part === seen[i][k]))) return false;
        seen = now;
        const words = now.map(([el]) => wordsOf(el)), personal = words.filter((w) => PERSONAL.test(w)).length;
        isForm = now.length > 2 && (personal > 1 || (personal === 1 && words.filter((w) => COMMON.test(w) && !PERSONAL.test(w)).length > 1));
        // A form in steps often has all of them from the start, and shows one at a time.
        if (isForm) watchLooks();
        return true;
    };

    // Offers to fill the page, when it has a form. Dossier's native side is asked only about new fields.
    const check = async () => {
        if (document.hidden || state !== 'ready' || isWriting || !document.body) return;
        if (!isSafe || isGone) return;
        const isNew = lookForForm();
        if (isForm && isNew) await refresh();
        const found = isForm && !problem ? openMatches() : [];
        // A city and a state alone are a search, not a form about you.
        offered = found.some((m) => !/^(address|previousAddress)\.(city|state|postalCode|country)|^you\.(nationality|countryOfBirth)/.test(m.entry)) ? found : [];
        if (isFrame) await report();
        offer();
    };
    let timer = 0;
    const later = (ms = 600) => { timer = timer || setTimeout(() => { timer = 0; check(); }, ms); };
    const observer = new MutationObserver(() => later());
    const watchLooks = () => frames().forEach((doc) => observer.observe(doc.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['class', 'style', 'hidden', 'open', 'disabled', 'aria-hidden'] }));

    // Only what you do counts, not the events that go with a value Dossier or the site writes.
    const onFocus = async ({ target: el, isTrusted }) => {
        if (!isSafe || !isTrusted || !el.matches || !el.matches(FIELDS)) return;
        focused = el;
        const isYours = Date.now() - touched < 1000;
        if (isYours) entered = el;
        else if (isWriting) return;
        if (isBox(el) && bar.shown && state !== 'busy') {
            // The list under the field takes over, or you've gone on by yourself.
            clearTimeout(ending);
            state = 'ready';
            bar.hide();
        }
        if (isFrame) report();
        if (['password', 'file', 'submit', 'button', 'checkbox'].includes(el.type) || isSearch(el)) { list.hide(); return; }
        if (!matches.has(known.tokens.get(el))) await refresh();
        const match = matches.get(known.tokens.get(el)), isOffered = match && settings.showSuggestions && await isShown();
        if (focused !== el) return;
        if (isOffered) list.show(el, match); else list.hide();
    };
    const onBlur = ({ target: el, isTrusted }) => {
        if (!isTrusted) return;
        if (focused === el) focused = null;
        setTimeout(() => {
            if (list.field && list.field !== focused) list.hide();
            if (!isTyping()) check();
        }, 200);
    };

    const followed = new WeakSet();
    const follow = (doc) => {
        if (followed.has(doc)) return;
        followed.add(doc);
        ['pointerdown', 'keydown'].forEach((type) => doc.addEventListener(type, (event) => { if (event.isTrusted && !layers.has(event.target)) touched = Date.now(); }, true));
        doc.addEventListener('focusin', onFocus, true);
        doc.addEventListener('focusout', onBlur, true);
        doc.addEventListener('keydown', (event) => { if (event.key === 'Escape') list.hide(); }, true);
        doc.addEventListener('scroll', list.place, { capture: true, passive: true });
        doc.addEventListener('load', (event) => { if (/^I?FRAME$/.test(event.target.tagName)) later(); }, true);
        // The next part of a form has slid in, or a popover has opened. Nothing on the page changes at that moment.
        ['transitionend', 'animationend', 'toggle'].forEach((type) => doc.addEventListener(type, (event) => { if (!layers.has(event.target)) later(); }, true));
        observer.observe(doc.documentElement, { childList: true, subtree: true });
    };

    // MARK: Requests from the popup, and between the page and its frames

    const answers = {
        // What's on the page and what Dossier has for it, for the popup. It asks again, because you may have changed
        // what you share since.
        scan: async ({ isPart }) => {
            if (!isSafe) return { id: me, page, problem: 'insecure', people: [], parts: [] };
            asked = '';
            await refresh();
            const part = { frame: 0, id: me, site, person, fields, matches: Array.from(matches.values()).map((m) => ({ ...m, filled: !isBlank(find(m.token)) })) };
            const parts = [part], names = [people];
            for (const [frame, other] of isPart ? [] : inSight()) {
                const reply = await askFrame(frame, { type: 'scan', target: other.id, isPart: true }, 4000);
                if (reply.parts) { parts.push({ ...reply.parts[0], frame }); names.push(reply.people || []); }
            }
            // One list, and one fill, is for one person: whoever the first part with values is for.
            const whose = (parts.find((p) => p.matches.length) || part).person;
            return { id: me, page, problem, person: whose, people: names.find((list) => list.length) || [], parts: parts.filter((p) => p.person === whose) };
        },
        // You chose someone else in the popup. What Dossier wrote on this page goes out first, so that the values of two
        // people never meet in one form.
        person: async () => {
            // At once: `person` changes only when Dossier has answered, and Face ID may answer before that.
            switches += 1;
            matches = new Map();
            list.hide();
            while (isWriting) await new Promise((done) => { setTimeout(done, 100); });
            isWriting = true;
            undoAll();
            isWriting = false;
            refused.clear();
            clearTimeout(ending);
            [state, asked, seen, written] = ['ready', '', [], new Set()];
            await refresh();
            await check();
            return {};
        },
        // The values you chose in the popup. It closes first, so you see them go in.
        fill: ({ parts, person: whose }) => {
            clearTimeout(ending);
            state = 'busy';
            written = new Set(parts.map((part) => part.frame));
            setTimeout(async () => {
                const total = { filled: 0, left: 0 };
                try {
                    for (const { frame, id, items } of parts) {
                        const result = frame === 0 ? await answers.write({ items, person: whose }) : await askFrame(frame, { type: 'write', target: id, items, person: whose }, 20000);
                        total.filled += result.filled || 0;
                        total.left += result.left || 0;
                    }
                    end({ ...total, whose });
                } catch (e) {
                    end({ error: 'page' });
                }
            }, 250);
            return { isHeard: true };
        },
        write: async ({ items, person: whose = null }) => {
            const filled = await put(items, whose);
            await refresh();
            later(0);
            return { filled, left: openFields().length };
        },
        run: async ({ person: whose = null }) => {
            if (whose !== person) { asked = ''; await refresh(); }
            if (whose !== person) return { filled: 0, left: 0 };
            const result = await fillForm();
            later(0);
            return result;
        },
        undo: () => { isWriting = true; undoFill(); isWriting = false; later(0); return {}; },
        jump: () => { jump(); return {}; },
        // From a frame: how much of its form Dossier can fill.
        report: ({ from, id, place = '', count, numbers, person: whose = null, isTyping, page: around }) => {
            if (isFrame || around !== site) return {};
            others.set(from, { id, view: windowAt(place), count, numbers, person: whose, isTyping });
            // Sites load some frames hidden, and show them later.
            if (count) watchLooks();
            offer();
            return { isHeard: true };
        },
        shown: ({ place, page: around }) => isFrame || around !== site ? {} : { isHeard: true, isShown: shownFrames().includes(place) },
        done: ({ from, result, page: around }) => {
            if (isFrame || around !== site) return {};
            written = new Set([from]);
            end(result);
            return { isHeard: true };
        },
    };
    browser.runtime.onMessage.addListener((message, sender, sendResponse) => {
        if (!message || message.to !== 'page' || (message.target && message.target !== me) || !answers[message.type]) return false;
        Promise.resolve(answers[message.type](message)).then(sendResponse, (error) => sendResponse({ error: 'page', detail: String(error) }));
        return true;
    });

    const start = () => {
        // Ads and counters come in frames of a few points. One that grows is looked at then.
        if (isFrame && (innerWidth < 200 || innerHeight < 100)) { window.addEventListener('resize', start, { once: true }); return; }
        follow(document);
        window.addEventListener('resize', () => { list.place(); bar.place(); });
        window.addEventListener('scroll', () => bar.place(), { passive: true });
        if (window.visualViewport) ['resize', 'scroll'].forEach((type) => window.visualViewport.addEventListener(type, () => { list.place(); bar.place(); }));
        // Back from another app or page: you may have changed what Dossier shares, or its settings.
        document.addEventListener('visibilitychange', () => { if (!document.hidden) { seen = []; asked = ''; later(0); } });
        window.addEventListener('pageshow', (event) => { if (event.persisted) later(0); });
        if (isFrame) window.addEventListener('pagehide', () => { if (told) askFrame(0, { type: 'report', id: me, count: 0, numbers: [], isTyping: false }); });
        later(0);
    };
    start();
})();
