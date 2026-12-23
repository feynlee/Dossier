import Foundation

/// The scripts Dossier runs on a web page, in their own content world, so the site's scripts can neither
/// see nor change them. They read the page's fields and write values into them; nothing else. Safari's
/// extension runs the same code (`DossierSafari/content.js`), and a test keeps the two alike.
nonisolated enum WebFillScript {
    /// Shared helpers, defined before each script runs.
    private static let helpers = #"""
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

        """#

    /// Reads every visible field: what it's called, the titles above it (nearest first), and its choices. Each
    /// gets a token to fill it by, which stays the same while the page is open.
    static let scan = helpers + #"""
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
        """#

    /// Writes values. `items` is `[{token, candidates}]`: a dropdown or radio group takes the choice that says
    /// one of the candidates, a text field the first candidate. Values are set the way typing does, so sites
    /// built with React, Angular or Vue notice them. `more` adds to the last fill, so one undo takes back both.
    /// Returns which fields kept their value.
    static let fill = helpers + #"""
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
        """#

    /// Puts back what the fields held before the last fill, except where you changed something since. Returns how
    /// many it put back.
    static let undo = helpers + #"""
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
        """#

    /// The same for every fill on the page.
    static let undoAll = #"""
        window.__dossierUndo = (window.__dossierPast || []).concat(window.__dossierUndo || []);
        window.__dossierPast = [];
        """# + "\n" + undo

    /// Runs on every page from the start: remembers the upload field you tapped last, so Dossier's file
    /// picker can say what the site asks for and suggest the right document.
    static let watchUploads = #"""
        document.addEventListener('click', (event) => {
            const el = event.target && event.target.closest ? event.target.closest('input[type=file]') : null;
            if (!el) return;
            const textOf = (node) => ((node && (node.innerText || node.textContent)) || '').replace(/\s+/g, ' ').trim();
            let label = el.labels && el.labels.length ? Array.from(el.labels).map(textOf).join(' ') : '';
            if (!label) label = el.getAttribute('aria-label') || el.getAttribute('title') || '';
            let node = el.parentElement, depth = 0;
            while (!label && node && depth < 4) { label = textOf(node); node = node.parentElement; depth += 1; }
            if (!label) label = el.name || el.id || '';
            window.__dossierUpload = { label: label.slice(0, 200), accept: el.accept || '' };
        }, true);
        """#

    /// The upload field tapped last in this frame: `{label, accept}`, or null.
    static let lastUpload = "return window.__dossierUpload || null;"

    /// Runs on every page and in its frames: tells the app when other fields show, such as at the next step of a form
    /// on one page, and when you've changed one.
    static let watchFields = #"""
        (() => {
            // A frame from another site has a name of its own. The page's own script reads the others.
            const isApart = (() => { try { return !window.parent.document; } catch (e) { return true; } })();
            const id = window.__dossierFrame = isApart ? Math.random().toString(36).slice(2) : '';
            let seen = [], timer = 0;
            const look = () => {
                timer = 0;
                // Ads and counters come in frames of a few points.
                if (isApart && (innerWidth < 200 || innerHeight < 100)) return;
                const now = Array.from(document.querySelectorAll('input:not([type=hidden]), select, textarea')).filter((el) => el.offsetWidth > 0);
                if (now.length === seen.length && now.every((el, i) => el === seen[i])) return;
                seen = now;
                webkit.messageHandlers.fields.postMessage(id);
            };
            const later = () => { timer = timer || setTimeout(look, 400); };
            const again = () => { seen = []; later(); };
            new MutationObserver(later).observe(document, { childList: true, subtree: true, attributes: true, attributeFilter: ['class', 'style', 'hidden', 'open'] });
            document.addEventListener('change', (event) => { if (event.isTrusted) again(); }, true);
            window.addEventListener('pageshow', (event) => { if (event.persisted) again(); });
            window.addEventListener('resize', later);
        })();
        """#

    /// The places of the frames you can see on the page, and the place of the frame this runs in: "2" or "2/0".
    static let shownFrames = helpers + "return shownFrames();"
    static let framePlace = helpers + "return framePlace();"

    /// Attaches a file to an upload field: `{token, name, type, base64}`.
    static let attach = helpers + #"""
        const els = find(token);
        if (!els.length) return false;
        const bytes = Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));
        const file = new File([bytes], name, { type });
        const transfer = new DataTransfer();
        transfer.items.add(file);
        els[0].files = transfer.files;
        els[0].dispatchEvent(new Event('input', { bubbles: true }));
        els[0].dispatchEvent(new Event('change', { bubbles: true }));
        return true;
        """#

    /// Takes the file out of an upload field again. A site that has uploaded it already keeps its copy.
    static let detach = helpers + #"""
        const els = find(token);
        if (!els.length) return false;
        els[0].value = '';
        els[0].dispatchEvent(new Event('input', { bubbles: true }));
        els[0].dispatchEvent(new Event('change', { bubbles: true }));
        return true;
        """#
}
