// Tests the Safari extension end to end in Chromium: the button on the page, Face ID, filling, undo, the list under
// a field, frames and the popup. The Swift side is the real one, built for Linux with stand-ins for Apple's frameworks.
//   sh Tools/safari/build.sh /tmp/dossier-safari
//   node Tools/safari/check.mjs /tmp/dossier-safari/native [--shots <folder>] [part of a test's name]
import { mkdir, readFile } from 'node:fs/promises';
import path from 'node:path';
import { drawn, openBrowser, prepareExtension, root, startNative, startSite } from './harness.mjs';

const args = process.argv.slice(2);
const take = (flag) => { const i = args.indexOf(flag); return i < 0 ? null : args.splice(i, 2)[1]; };
const shots = take('--shots');
const [command, only = ''] = args;
if (!command) { console.log('Usage: node check.mjs <native program> [--shots <folder>] [part of a test’s name]'); process.exit(1); }

const native = startNative(command);
const site = await startSite(native);
const folder = await prepareExtension(site.port);
const { context, worker, id: extension } = await openBrowser(folder);
if (shots) await mkdir(shots, { recursive: true });

// MARK: What tests are written with

let failures = [];
const same = (found, wanted, what) => { if (JSON.stringify(found) !== JSON.stringify(wanted)) failures.push(`${what}: ${JSON.stringify(found)}, not ${JSON.stringify(wanted)}`); };
const ok = (isTrue, what) => { if (!isTrue) failures.push(what); };
const pause = (ms) => new Promise((done) => { setTimeout(done, ms); });
// The answer once it's there, or the last one after a while.
const until = async (look, ms = 5000) => {
    for (const end = Date.now() + ms; ; await pause(50)) {
        const found = await look();
        if (found || Date.now() > end) return found;
    }
};
const layer = async (page, kind, frame) => (await drawn(page, frame)).find((d) => d.kind === kind);
const drawnIn = async (page, frame) => (await drawn(page, frame)).map((d) => d.kind);
const textOf = (shown, name) => shown?.nodes.find((n) => n.class.split(' ').includes(name))?.text;
const barText = async (page, frame) => textOf(await layer(page, 'bar', frame), 'bar') ?? '';
const waitForBar = (page, pattern, frame, ms) => until(async () => { const text = await barText(page, frame); return pattern.test(text) && text; }, ms);
const tap = async (page, kind, name, frame) => {
    const look = async () => (await layer(page, kind, frame))?.nodes.find((n) => n.class.split(' ').includes(name) || n.text === name);
    // The button rises into its place: two looks find it there once it's still.
    let last;
    const node = await until(async () => { const before = last; last = await look(); return last && JSON.stringify(last.box) === JSON.stringify(before?.box) && last; });
    if (!node) { failures.push(`Nothing to tap: ${name}`); return; }
    await page.touchscreen.tap(node.box.x + node.box.width / 2, node.box.y + node.box.height / 2);
};
const valuesOf = (frame) => frame.evaluate(() => Array.from(document.querySelectorAll('input, select, textarea')).map((el) => [el.id || el.name, /checkbox|radio/.test(el.type) ? el.checked : el.value]));
// Fields that hold something else than their `data-want`.
const wrong = (frame) => frame.evaluate(() => Array.from(document.querySelectorAll('input:not([type=hidden], [type=file], [type=checkbox]), select, textarea')).flatMap((el) => {
    const want = el.dataset.want ?? '', got = el.type === 'radio' ? (el.checked ? 'yes' : '') : el.tagName === 'SELECT' ? (el.selectedIndex > 0 ? el.options[el.selectedIndex].text : '') : el.value;
    return got === want || (want && el.value === want && el.type !== 'radio') ? [] : [`${el.id || el.name}: ${got}, not ${want}`];
}));
const shoot = async (page, name) => { if (shots) { await pause(350); await page.screenshot({ path: path.join(shots, name + '.png') }); } };
const SECRETS = /ERIKSSON|ANNA|MARIA|1990|Pine Ave|97205|555-0134|C01234567|12-3456|LINDQVIST|anna@|gated:|sealed:/;

const tests = [];
const test = (name, run) => tests.push({ name, run });
const forms = ['Visa application', 'Rental application', 'Job application', 'Delivery address', 'Clinic registration'];

// MARK: The button

for (const form of forms) test(`${form}: one tap fills it, and Undo takes it back`, async ({ page, open }) => {
    await open(form + '.html');
    const before = await valuesOf(page);
    ok(await waitForBar(page, /^Fill \d+ fields/), 'The button shows');
    await shoot(page, `${form} 1 button`);
    same(native.sent('match').length, 1, 'Questions to Dossier');
    ok(!SECRETS.test(JSON.stringify(native.log)), 'No values before Face ID');
    same([native.sent('reveal').length, await valuesOf(page)], [0, before], 'Nothing is asked for or written before the tap');
    await tap(page, 'bar', 'main');
    const done = await waitForBar(page, /^Filled \d+ fields/, undefined, 8000);
    ok(done && /Undo$/.test(done), `Says what it did: ${await barText(page)}`);
    same((await native.prompts()).length, 1, 'Face ID prompts');
    same(await wrong(page), [], 'Every field');
    await shoot(page, `${form} 2 filled`);
    await tap(page, 'bar', 'undo');
    ok(await waitForBar(page, /^Undone/), 'Says so');
    same(await valuesOf(page), before, 'Undo puts everything back');
    ok(await waitForBar(page, /^Fill \d+ fields/), 'Offers it again');
});

test('Leaves alone what you typed, before and after', async ({ page, open }) => {
    await open('Clinic registration.html');
    await page.fill('#input_1_3', 'Ann');
    await page.locator('#input_1_3').blur();
    await waitForBar(page, /^Fill/);
    await tap(page, 'bar', 'main');
    await waitForBar(page, /^Filled/);
    same(await page.inputValue('#input_1_3'), 'Ann', 'Your own text');
    await page.evaluate(() => { document.getElementById('input_1_6').value = 'Berg'; });
    await tap(page, 'bar', 'undo');
    await waitForBar(page, /^Undone/);
    same([await page.inputValue('#input_1_3'), await page.inputValue('#input_1_6'), await page.inputValue('#p1')], ['Ann', 'Berg', ''], 'Undo keeps what you changed since');
});

test('Goes away after a few seconds, and by the cross until the next visit', async ({ page, open }) => {
    await open('Job application.html');
    await waitForBar(page, /^Fill/);
    await tap(page, 'bar', 'main');
    await waitForBar(page, /^Filled/);
    ok(await until(async () => !(await layer(page, 'bar')), 9500), 'The result goes by itself');
    await page.reload();
    await waitForBar(page, /^Fill/);
    await tap(page, 'bar', 'close');
    ok(await until(async () => !(await layer(page, 'bar'))), 'The cross hides the button');
    await page.reload();
    await pause(900);
    ok(!(await layer(page, 'bar')), 'Also after a reload');
    const other = await context.newPage();
    await other.goto(page.url());
    ok(await waitForBar(other, /^Fill/), 'It’s back at the next visit');
    await other.close();
});

test('Hides while you’re in a field, where the list is', async ({ page, open }) => {
    await open('Clinic registration.html');
    await waitForBar(page, /^Fill/);
    await page.tap('#input_1_3');
    const list = await until(() => layer(page, 'panel'));
    ok(await until(async () => !(await layer(page, 'bar'))), 'The button hides');
    same([textOf(list, 'row')], ['First nameYou'], 'What the list offers first');
    await shoot(page, 'List 1');
    await page.locator('#input_1_3').blur();
    ok(await waitForBar(page, /^Fill/), 'The button comes back');
    ok(!(await layer(page, 'panel')), 'The list goes');
});

for (const name of ['login', 'search', 'article']) test(`Stays away from pages without a form about you: ${name}`, async ({ page, open }) => {
    await open(name + '.html');
    await pause(1200);
    same([await drawn(page), native.log.length], [[], 0], 'Nothing on the page, and Dossier isn’t asked');
});

test('Fills nothing on a page without encryption, and the popup says why', async ({ page }) => {
    const body = await readFile(path.join(root, 'Tools/safari/pages/focus.html'), 'utf8');
    // Pages on localhost count as encrypted, so this one comes from elsewhere.
    await page.route('http://plain.example/**', (route) => route.fulfill({ contentType: 'text/html; charset=utf-8', body }));
    await page.goto('http://plain.example/');
    ok(!(await page.evaluate(() => window.isSecureContext)), 'The page has no encryption');
    const empty = await valuesOf(page);
    await page.tap('#a');
    await pause(1200);
    same(await drawn(page), [], 'No button and no list');
    const popup = await openPopup(page);
    ok(await until(() => popup.evaluate(() => /isn’t encrypted/.test(document.getElementById('message').textContent))), 'The popup says why');
    same(await popup.evaluate(() => [document.querySelectorAll('li').length, document.getElementById('actions').hidden]), [0, true], 'And offers nothing');
    await popup.close();
    // A fill that comes all the same, for a field that the script knows.
    await worker.evaluate(async (url) => {
        const { id } = (await chrome.tabs.query({})).find((t) => t.url === url), send = (message) => chrome.tabs.sendMessage(id, { to: 'page', ...message }, { frameId: 0 });
        await send({ type: 'person' });
        await send({ type: 'write', items: [{ token: 'd1', candidates: ['ANNA'] }] });
    }, page.url());
    same([await valuesOf(page), native.sent('reveal').length], [empty, 0], 'Nothing is written or asked for');
});

test('Picks the choice that says the same, and not the opposite', async ({ page, open }) => {
    await open('focus.html');
    await page.evaluate(() => document.querySelector('form').insertAdjacentHTML('beforeend', '<p><label>Marital status <select id="m"><option></option><option>Never married</option><option>Currently married</option></select></label></p>'));
    await waitForBar(page, /^Fill 5 fields/);
    await tap(page, 'bar', 'main');
    await waitForBar(page, /^Filled 5 fields/);
    same(await page.inputValue('#m'), 'Currently married', 'The list');
});

test('Offers the next step of a form on one page, with the same Face ID', async ({ page, open }) => {
    await open('steps.html');
    await waitForBar(page, /^Fill 4 fields/);
    await shoot(page, 'Steps 1');
    // The button slides in, so this waits for it to arrive.
    const footer = await page.locator('footer').boundingBox();
    const isAbove = async () => { const { box } = (await layer(page, 'bar')).nodes.find((n) => n.class.startsWith('bar')); return box.y + box.height <= footer.y; };
    ok(await until(isAbove), 'The button is above the site’s own bar');
    await tap(page, 'bar', 'main');
    await waitForBar(page, /^Filled 4 fields/);
    same(await valuesOf(page), [['a', 'ANNA'], ['b', 'ERIKSSON'], ['c', '08/12/1990'], ['d', 'anna@example.com']], 'The first step');
    await page.tap('#next');
    ok(await waitForBar(page, /^Fill 4 fieldsIncludes your Social Security number/, undefined, 12000), 'The second step is offered');
    await shoot(page, 'Steps 2');
    await tap(page, 'bar', 'main');
    await waitForBar(page, /^Filled 4 fields/);
    same(await valuesOf(page), [['e', '88 Pine Ave Apt 12'], ['f', 'Portland'], ['g', '97205'], ['h', '000-12-3456']], 'The second step');
    same((await native.prompts()).length, 1, 'Face ID prompts');
    await page.tap('#next');
    ok(await until(async () => !(await layer(page, 'bar')), 10000), 'No button without a form');
});

test('Offers the next step of a form once it has slid in', async ({ page, open }) => {
    await open('slider.html');
    ok(await waitForBar(page, /^Fill 2 fields/), `Only the step you see: ${await barText(page)}`);
    await page.tap('#next');
    ok(await waitForBar(page, /^Fill 3 fields/), `Then the next one: ${await barText(page)}`);
});

test('A form in a popover of the site stays open while it’s filled', async ({ page, open }) => {
    await open('focus.html');
    await page.evaluate(() => { const form = document.querySelector('form'); form.popover = 'auto'; form.showPopover(); });
    await waitForBar(page, /^Fill 4 fields/);
    await tap(page, 'bar', 'main');
    ok(await waitForBar(page, /^Filled 4 fields/), `Says what it did: ${await barText(page)}`);
    ok(await page.evaluate(() => document.querySelector('form').matches(':popover-open')), 'It’s still there');
});

test('Fields you can’t see get nothing', async ({ page, open }) => {
    await open('hidden.html');
    ok(await waitForBar(page, /^Fill 3 fields$/), `Only what you see: ${await barText(page)}`);
    native.delay = 700;
    await tap(page, 'bar', 'main');
    await waitForBar(page, /^Face ID/);
    await page.evaluate(() => { document.getElementById('b').style.opacity = 0; });
    ok(await waitForBar(page, /^Filled 2 fields/), `Says what it did: ${await barText(page)}`);
    const held = (await valuesOf(page)).concat(await valuesOf(page.frame({ url: /frame-own/ }))).filter(([, value]) => value);
    same(held, [['a', 'ANNA'], ['c', 'anna@example.com']], 'Not one that the site hid while Face ID showed either');
});

test('Fills a page and its frames together', async ({ page, open }) => {
    await open('frames.html');
    ok(await waitForBar(page, /^Fill 7 fields/), `One button for all: ${await barText(page)}`);
    const own = page.frame({ url: /frame-own/ }), far = page.frame({ url: /frame-far/ });
    same([native.sent('match').length, (await drawn(page, far)).length], [2, 0], 'The page asks once, the frame from elsewhere once, and only the page shows a button');
    await shoot(page, 'Frames 1');
    await tap(page, 'bar', 'main');
    ok(await waitForBar(page, /^Filled 7 fields/, undefined, 8000), `Says what it did: ${await barText(page)}`);
    same(await valuesOf(own), [['street', '88 Pine Ave Apt 12'], ['city', 'Portland'], ['zip', '97205']], 'The frame of the same site');
    same(await valuesOf(far), [['first', 'ANNA'], ['last', 'ERIKSSON'], ['email', 'anna@example.com'], ['phone', '(503) 555-0134'], ['why', '']], 'The frame from elsewhere');
    same((await native.prompts()).length, 1, 'Face ID prompts');
    await shoot(page, 'Frames 2');
    await tap(page, 'bar', 'undo');
    await waitForBar(page, /^Undone/);
    same((await valuesOf(own)).concat(await valuesOf(far)).filter(([, value]) => value), [], 'Undo in both');
});

test('Undo takes back only the last fill', async ({ page, open }) => {
    await open('frames.html');
    await waitForBar(page, /^Fill 7 fields/);
    await tap(page, 'bar', 'main');
    await waitForBar(page, /^Filled 7 fields/, undefined, 8000);
    const own = page.frame({ url: /frame-own/ }), far = page.frame({ url: /frame-far/ });
    await own.fill('#street', '');
    await own.fill('#city', '');
    await own.evaluate(() => document.activeElement.blur());
    ok(await waitForBar(page, /^Fill 2 fields/), `Offers what you emptied: ${await barText(page)}`);
    await tap(page, 'bar', 'main');
    ok(await waitForBar(page, /^Filled 2 fields/), 'Fills those');
    await tap(page, 'bar', 'undo');
    await waitForBar(page, /^Undone/);
    same(await valuesOf(own), [['street', ''], ['city', ''], ['zip', '97205']], 'The last fill is taken back');
    same((await valuesOf(far)).filter(([, value]) => value).length, 4, 'The frame from elsewhere keeps the first one');
});

test('A frame you can’t see gets nothing', async ({ page, open }) => {
    await open('trap.html');
    ok(await waitForBar(page, /^Fill 3 fields/), `Only what you see: ${await barText(page)}`);
    await pause(800);
    ok(/^Fill 3 fields/.test(await barText(page)), 'Also a moment later');
    await tap(page, 'bar', 'main');
    await waitForBar(page, /^Filled 3 fields/);
    const hidden = page.frame({ url: /frame-far/ });
    same([(await valuesOf(hidden)).filter(([, value]) => value), await drawnIn(page, hidden)], [[], []], 'The hidden frame is empty, and has no button of its own');
});

test('A frame counts only while you see it', async ({ page, open }) => {
    await open('tall.html');
    const far = page.frame({ url: /frame-far/ }), show = (opacity) => page.evaluate((opacity) => { document.querySelector('iframe').style.opacity = opacity; }, opacity);
    ok(await waitForBar(page, /^Fill 4 fields/), `While you see it: ${await barText(page)}`);
    await show(0);
    ok(await until(async () => !(await layer(page, 'bar'))), 'The button goes with it');
    const { x, y } = await far.locator('#first').boundingBox();
    await page.touchscreen.tap(x + 20, y + 10);
    await pause(800);
    same([await far.evaluate(() => document.activeElement.id), await drawnIn(page, far)], ['first', []], 'A tap there brings up no list, and it has no button of its own');
    await far.locator('#first').blur();
    await show(1);
    ok(await waitForBar(page, /^Fill 4 fields/), 'Back when it’s back');
    native.delay = 700;
    await tap(page, 'bar', 'main');
    await waitForBar(page, /^Face ID/);
    await show(0);
    await pause(1500);
    same((await valuesOf(far)).filter(([, value]) => value), [], 'Hidden while Face ID shows, it gets nothing');
});

test('A frame that’s there before its page has no button of its own', async ({ page, open }) => {
    await page.route('**/slow.js', async (route) => { await pause(2000); await route.fulfill({ contentType: 'text/javascript', body: '' }); });
    await open('slow.html');
    ok(await waitForBar(page, /^Fill 7 fields/), `One button for both: ${await barText(page)}`);
    same(await drawnIn(page, page.frame({ url: /frame-far/ })), [], 'None in the frame');
});

test('A tall frame has a button of its own where Dossier may see only that', async ({ page }) => {
    await page.goto(site.url('tall.html', 'closed'));
    const far = page.frame({ url: /frame-far/ });
    ok(await waitForBar(page, /^Fill 4 fields/, far), 'The button is in the frame');
    const place = async () => { const { box } = (await layer(page, 'bar', far)).nodes.find((n) => n.class.startsWith('bar')); return Math.round((await page.locator('iframe').boundingBox()).y + box.y + box.height); };
    ok(await until(async () => Math.abs(await place() - 746) < 20), `At the bottom of the screen: ${await place()}`);
    await shoot(page, 'Tall frame');
    await page.evaluate(() => scrollTo(0, 500));
    ok(await until(async () => Math.abs(await place() - 746) < 20), `Also after scrolling: ${await place()}`);
});

test('Says when it can’t', async ({ page, open }) => {
    await open('Job application.html');
    await waitForBar(page, /^Fill/);
    await native.test({ faceID: 'cancel' });
    await tap(page, 'bar', 'main');
    ok(await until(async () => (await native.prompts()).length === 1) && await waitForBar(page, /^Fill \d/), 'Cancelled: the button is back');
    await native.test({ faceID: 'fail' });
    await tap(page, 'bar', 'main');
    ok(await waitForBar(page, /^Face ID didn’t work/), 'Face ID failed');
    await shoot(page, 'Problem');
    native.down = true;
    await tap(page, 'bar', 'main');
    ok(await waitForBar(page, /^Dossier didn’t answer/), 'No answer');
    same((await valuesOf(page)).filter(([, value]) => value && value !== 'on').length, (await (async () => { await page.reload(); return valuesOf(page); })()).filter(([, value]) => value && value !== 'on').length, 'Nothing was written');
});

test('A fill ends on a site that draws its form again and puts a list back', async ({ page, open }) => {
    await open('redraw.html');
    await waitForBar(page, /^Fill 4 fields/);
    await tap(page, 'bar', 'main');
    ok(await waitForBar(page, /^Filled 3 fields/, undefined, 8000), `Says what it did: ${await barText(page)}`);
    same(await valuesOf(page), [['a', 'ANNA'], ['b', 'ERIKSSON'], ['c', '88 Pine Ave Apt 12'], ['d', '']], 'What the site took');
    same(await page.evaluate(() => changes), 4, 'Tries for the list');
});

test('A fill that breaks says so', async ({ page, open }) => {
    for (const how of ['the button', 'the popup']) {
        await open('focus.html');
        // A field's name hides what its form can do under that name, here what lights up a field that got a value.
        await page.evaluate(() => document.querySelector('form').insertAdjacentHTML('beforeend', '<input type="hidden" name="animate"><label for="s">Country</label><select id="s" style="opacity: 0"><option></option><option>United States</option></select>'));
        await waitForBar(page, /^Fill 5 fields/);
        if (how === 'the button') await tap(page, 'bar', 'main');
        else {
            const popup = await openPopup(page);
            await until(() => popup.evaluate(() => document.body.innerText.includes('ERIKSSON')));
            await popup.click('#fill').catch(() => {});
            await page.bringToFront();
        }
        ok(await waitForBar(page, /^Dossier couldn’t fill this form/), `With ${how}: ${await barText(page)}`);
    }
});

test('A tap from the page itself, or on a button you can’t see, does nothing', async ({ page, open }) => {
    await open('Job application.html');
    await waitForBar(page, /^Fill/);
    const { box } = (await layer(page, 'bar')).nodes.find((n) => n.class === 'main');
    const opacity = await page.evaluate(({ x, y }) => {
        const host = document.elementFromPoint(x, y);
        for (const type of ['pointerdown', 'mousedown', 'click']) host.dispatchEvent(new MouseEvent(type, { bubbles: true, composed: true, clientX: x, clientY: y }));
        host.click();
        host.style.setProperty('opacity', '0', 'important');
        return [host.shadowRoot, getComputedStyle(host).opacity];
    }, { x: box.x + 40, y: box.y + 20 });
    same(opacity, [null, '1'], 'The page can’t look inside or fade it');
    await page.evaluate(() => { const cover = document.createElement('dialog'); cover.style.cssText = 'position:fixed;inset:0;width:100%;height:100%;max-width:none;max-height:none;opacity:.01;pointer-events:none'; document.body.append(cover); cover.showModal(); });
    await page.touchscreen.tap(box.x + 40, box.y + 20);
    await pause(400);
    same(native.sent('reveal').length, 0, 'Values asked for');
});

// The button, then the list under a field.
const LAYERS = [['bar', 'main'], ['panel', 'all']];
const bringUp = async (page, kind) => {
    if (kind === 'panel') await page.tap('#b');
    await until(() => layer(page, kind));
};

test('A tap through something over the button or the list does nothing', async ({ page, open }) => {
    await open('focus.html');
    // A picture over the whole page that lets taps through, and comes back on top each time.
    const cover = () => page.evaluate(() => {
        const picture = document.getElementById('cover') ?? document.body.appendChild(Object.assign(document.createElement('div'), { id: 'cover', popover: 'manual', textContent: 'Play' }));
        picture.style.cssText = 'width: 100%; height: 100%; background: #0a0; pointer-events: none';
        picture.hidePopover();
        picture.showPopover();
    });
    for (const [kind, name] of LAYERS) {
        await bringUp(page, kind);
        for (const time of ['first', 'second']) {
            await cover();
            await tap(page, kind, name);
            await pause(300);
            same(native.sent('reveal').length, 0, `The ${time} tap on the ${kind}`);
        }
    }
    // Nothing goes on top of a view transition.
    await page.evaluate(() => {
        document.head.append(Object.assign(document.createElement('style'), { textContent: ':root { view-transition-name: none } h1 { view-transition-name: title } ::view-transition { background: #0a0; pointer-events: none } ::view-transition-group(title) { animation-duration: 9s }' }));
        window.transition = document.startViewTransition(() => {});
        return window.transition.ready;
    });
    await tap(page, 'panel', 'all');
    await pause(300);
    same(native.sent('reveal').length, 0, 'A tap during a view transition');
    await page.evaluate(() => { window.transition.skipTransition(); return window.transition.finished; });
    await tap(page, 'panel', 'all');
    ok(await waitForBar(page, /^Filled/), 'A tap on a list you see counts');
});

test('The page can’t restyle the button or the list, or draw on them', async ({ page, open }) => {
    await open('focus.html');
    for (const [kind, name] of LAYERS) {
        await bringUp(page, kind);
        await pause(400);
        const { x, y, width, height } = (await layer(page, kind)).nodes.find((n) => n.class.split(' ').includes(name)).box;
        const look = () => page.screenshot({ clip: { x: x + 25, y: y + 5, width: width - 50, height: height - 10 } }), before = await look();
        const style = await page.addStyleTag({ content: `html > div { opacity: 0 !important; --tint: transparent; --card: transparent; --text: transparent; --sub: transparent; --link: transparent; }
            html > div::before, html > div::after, html::after { content: "Play" !important; display: block !important; position: fixed !important; inset: 0 !important; z-index: 2147483647 !important; background: #0a0 !important; pointer-events: none !important; }` });
        ok(before.equals(await look()), `The ${kind} looks the same`);
        await style.evaluate((el) => el.remove());
    }
});

// MARK: The list under a field

test('A field the site puts you in at the start doesn’t hide the button', async ({ page, open }) => {
    await open('focus.html');
    same(await page.evaluate(() => document.activeElement.id), 'a', 'The site’s field');
    ok(await waitForBar(page, /^Fill 4 fields/), 'The button shows');
});

test('A site that goes to the next box by itself doesn’t bring up the keyboard', async ({ page, open }) => {
    await open('advance.html');
    await waitForBar(page, /^Fill 5 fields/);
    await tap(page, 'bar', 'main');
    ok(await waitForBar(page, /^Filled 5 fields/), `Says what it did: ${await barText(page)}`);
    same(await valuesOf(page), [['first', 'ANNA'], ['last', 'ERIKSSON'], ['a', '503'], ['b', '555'], ['c', '0134'], ['notes', '']], 'Every box');
    same([await page.evaluate(() => document.activeElement.tagName), await layer(page, 'panel')], ['BODY', undefined], 'You’re in no field, and no list shows');
});

test('The list fills one value, all three boxes of a date, or the whole form', async ({ page, open }) => {
    await open('Clinic registration.html');
    await waitForBar(page, /^Fill/);
    await page.tap('#dob-month');
    await until(() => layer(page, 'panel'));
    await tap(page, 'panel', 'row');
    ok(await until(async () => await page.inputValue('#dob-year') === '1990'), 'The date goes in');
    same([await page.inputValue('#dob-day'), await page.inputValue('#dob-month'), await page.inputValue('#input_1_3')], ['12', '08', ''], 'All of it, and nothing else');
    await page.tap('#p1');
    const list = await until(async () => { const shown = await layer(page, 'panel'); return shown?.nodes.some((n) => /^••••/.test(n.text)) && shown; });
    ok(/^•••• 4567Passport number · Passport/.test(textOf(list, 'row')), `A number shows its last digits: ${textOf(list, 'row')}`);
    await pause(1700);
    same([await page.evaluate(() => document.activeElement.id), Boolean(await layer(page, 'panel'))], ['p1', true], 'Tapped while the date still settled, it keeps the keyboard and its list');
    await shoot(page, 'List 2');
    await tap(page, 'panel', 'all');
    ok(await waitForBar(page, /^Filled/, undefined, 8000), 'The rest of the form');
    same(await wrong(page), [], 'Every field');
    same((await native.prompts()).length, 1, 'Face ID prompts');
});

test('The list offers other values', async ({ page, open }) => {
    await open('Clinic registration.html');
    await waitForBar(page, /^Fill/);
    await page.tap('#input_1_3');
    await until(() => layer(page, 'panel'));
    await tap(page, 'panel', 'more');
    const rows = (await layer(page, 'panel')).nodes.filter((n) => n.class === 'row').map((n) => n.text);
    ok(rows.some((text) => /^Spouse’s given names/.test(text)), `Your spouse is one of them: ${rows}`);
    await shoot(page, 'List 3');
    await tap(page, 'panel', rows.find((text) => /^Spouse’s given names/.test(text)));
    ok(await until(async () => await page.inputValue('#input_1_3') === 'JON'), 'The other value goes in');
});

// MARK: The popup

const openPopup = async (page) => {
    const tab = await worker.evaluate(async (url) => (await chrome.tabs.query({})).find((t) => t.url === url)?.id, page.url());
    const popup = await context.newPage();
    await popup.setViewportSize({ width: 393, height: 620 });
    await popup.goto(`chrome-extension://${extension}/popup.html?tab=${tab}`);
    return popup;
};

test('The popup shows every value first, and fills what you leave on', async ({ page, open }) => {
    await open('frames.html');
    await waitForBar(page, /^Fill 7/);
    const popup = await openPopup(page);
    ok(await until(() => popup.evaluate(() => document.body.innerText.includes('ERIKSSON'))), 'Values after Face ID');
    const rows = await popup.evaluate(() => Array.from(document.querySelectorAll('li .value'), (v) => v.textContent));
    same(rows, ['88 Pine Ave Apt 12', 'Portland', '97205', 'ANNA', 'ERIKSSON', 'anna@example.com', '(503) 555-0134'], 'Its rows');
    await shoot(popup, 'Popup 1');
    await popup.locator('li', { hasText: 'Portland' }).locator('label').click();
    same(await popup.textContent('#fill'), 'Fill 6 fields', 'The button counts');
    await popup.click('#fill').catch(() => {});
    ok(await until(() => popup.isClosed()), 'It closes');
    await page.bringToFront();
    ok(await waitForBar(page, /^Filled 6 fields/), `The page says so: ${await barText(page)}`);
    same(await valuesOf(page.frame({ url: /frame-own/ })), [['street', '88 Pine Ave Apt 12'], ['city', ''], ['zip', '97205']], 'What you left out stays empty');
    same((await native.prompts()).length, 1, 'Face ID prompts');
    await tap(page, 'bar', 'undo');
    await waitForBar(page, /^Undone/);
    same((await valuesOf(page.frame({ url: /frame-far/ }))).filter(([, value]) => value), [], 'Undo works for it too');
});

test('The popup keeps numbers closed without Face ID, and shows a split date as one', async ({ page, open }) => {
    await open('Clinic registration.html');
    await waitForBar(page, /^Fill/);
    await native.test({ faceID: 'cancel' });
    const popup = await openPopup(page);
    await popup.waitForSelector('li');
    await until(async () => (await native.prompts()).length === 1);
    same(await popup.evaluate(() => [document.body.innerText.match(/ERIKSSON|1990|C0123/), document.getElementById('unlock').hidden]), [null, false], 'Nothing to see, and a button for Face ID');
    await shoot(popup, 'Popup 2');
    await native.test({ faceID: 'pass' });
    await popup.click('#unlock');
    ok(await until(() => popup.evaluate(() => document.body.innerText.includes('12 08 1990'))), 'The date in one row');
    await popup.close();
});

test('The popup fills only the page it read', async ({ page, open }) => {
    await open('Job application.html');
    await waitForBar(page, /^Fill/);
    const popup = await openPopup(page);
    await until(() => popup.evaluate(() => document.body.innerText.includes('ERIKSSON')));
    // The site goes on to another page by itself.
    await page.goto(site.url('Clinic registration.html', 'elsewhere'));
    await waitForBar(page, /^Fill/);
    const empty = await valuesOf(page);
    await popup.click('#fill').catch(() => {});
    await pause(1500);
    same(await valuesOf(page), empty, 'The new page gets nothing');
    same(popup.isClosed() || await popup.textContent('#message'), 'The page has changed. Open Dossier again to fill it.', 'The popup says why');
    await popup.close();
});

// MARK: Filling for someone else

// Anna's own values. Her address is Jon's too, and her name is right where a form asks for his spouse.
const ANNAS = /ERIKSSON|ANNA|MARIA|1990|STOCKHOLM|SWEDEN|Sweden|555|0134|C01234567|4567$|12-3456|A000000000|Northwind|Married|5'7|anna@/;
const chooseIn = async (popup, name) => {
    await popup.waitForSelector('#who:not([hidden])');
    await popup.selectOption('#person', name);
    await until(() => popup.evaluate(() => !document.getElementById('person').disabled));
};
const chooseFor = async (page, name) => {
    const popup = await openPopup(page);
    await chooseIn(popup, name);
    await popup.close();
    await page.bringToFront();
};
// The entries that Dossier revealed, with whose they were: [person, entry, value].
const revealed = () => native.sent('reveal').flatMap(({ message, reply }) => (reply.values ?? []).map((v) => [message.person ?? 'you', v.entry, v.display]));

test('There’s nobody to choose until you share their details', async ({ page, open }) => {
    await open('Clinic registration.html');
    await waitForBar(page, /^Fill/);
    const popup = await openPopup(page);
    await popup.waitForSelector('li');
    same([await popup.isVisible('#who'), native.log.some(({ message, reply }) => message.person || reply.people || reply.person)], [false, false], 'No menu, and no names');
    await popup.close();
});

for (const form of forms) test(`${form}: for Jon it gets only Jon’s values`, async ({ page, open }) => {
    await native.test({ family: true });
    await open(form + '.html');
    ok(await waitForBar(page, /^Fill \d+ fields(Includes|$)/), `At first it’s you: ${await barText(page)}`);
    await chooseFor(page, 'Jon');
    // The popup showed your values before you chose. What counts is what happens from here.
    native.log.length = 0;
    await native.test({ clearPrompts: true });
    ok(await waitForBar(page, /^Fill \d+ fields for Jon/), `The button says who: ${await barText(page)}`);
    ok(!/your /.test(await barText(page)), 'And whose number');
    await shoot(page, `Jon ${form} 1 button`);
    await tap(page, 'bar', 'main');
    ok(await waitForBar(page, /^Filled \d+ fields for Jon/, undefined, 8000), `Says what it did: ${await barText(page)}`);
    ok(revealed().every(([person]) => person === 'Jon'), 'Only his values are opened');
    const values = revealed().filter(([, entry]) => !/^(address|family\.spouse)\./.test(entry));
    ok(values.length > 1, 'There are some');
    same(values.filter(([, , value]) => ANNAS.test(value)), [], 'None of them is Anna’s');
    // The page: a field that would hold a value of Anna's has another one now, or none.
    const kept = await page.evaluate(() => Array.from(document.querySelectorAll('[data-want]')).filter((el) => el.dataset.want && (el.type === 'radio' ? el.checked && el.dataset.want === 'yes' : el.value === el.dataset.want)).map((el) => el.value));
    same(kept.filter((value) => ANNAS.test(value)), [], 'None of Anna’s values is on the page');
    const reasons = native.sent('reveal').map(({ message }) => message.reason);
    ok(reasons.every((reason) => / for Jon /.test(reason)), `Face ID would say who: ${reasons}`);
    await shoot(page, `Jon ${form} 2 filled`);
});

test('Your choice lasts for the site, in the page and its frames', async ({ page, open }) => {
    await native.test({ family: true });
    await open('frames.html');
    ok(await waitForBar(page, /^Fill 7 fields$/), 'You, with your email and phone');
    await chooseFor(page, 'Jon');
    ok(await waitForBar(page, /^Fill 5 fields for Jon$/), `One button for both: ${await barText(page)}`);
    await tap(page, 'bar', 'main');
    ok(await waitForBar(page, /^Filled 5 fields for Jon/, undefined, 8000), `Says what it did: ${await barText(page)}`);
    const far = () => page.frame({ url: /frame-far/ });
    same(await valuesOf(far()), [['first', 'JON'], ['last', 'LINDQVIST'], ['email', ''], ['phone', ''], ['why', '']], 'The frame from elsewhere');
    await page.reload();
    ok(await waitForBar(page, /^Fill 5 fields for Jon$/), 'Also after a reload');
    const other = await context.newPage();
    await other.goto(site.url('frames.html', 'elsewhere'));
    ok(await waitForBar(other, /^Fill 7 fields$/), `Another site is for you: ${await barText(other)}`);
    await other.close();
    await chooseFor(page, 'Anna');
    ok(await waitForBar(page, /^Fill 7 fields$/), 'And back to you');
});

test('Two people’s values never meet in one form', async ({ page, open }) => {
    await native.test({ family: true });
    await open('Clinic registration.html');
    await waitForBar(page, /^Fill/);
    const empty = await valuesOf(page);
    // Three fills for Anna: one from the list, one of the rest, and one of a field that was emptied.
    await page.tap('#input_1_3');
    await until(() => layer(page, 'panel'));
    await tap(page, 'panel', 'row');
    ok(await until(async () => await page.inputValue('#input_1_3') === 'ANNA'), 'The first one');
    await page.locator('#input_1_3').blur();
    await waitForBar(page, /^Fill/);
    await tap(page, 'bar', 'main');
    await waitForBar(page, /^Filled/, undefined, 8000);
    await page.fill('#input_1_6', '');
    await page.evaluate(() => document.activeElement.blur());
    await page.tap('#input_1_6');
    await until(() => layer(page, 'panel'));
    await tap(page, 'panel', 'row');
    ok(await until(async () => await page.inputValue('#input_1_6') === 'ERIKSSON'), 'The last one');
    await page.evaluate(() => document.activeElement.blur());
    await chooseFor(page, 'Jon');
    same(await valuesOf(page), empty, 'All of Anna’s values go out first');
    ok(await waitForBar(page, /^Fill \d+ fields for Jon/), 'Then it’s Jon’s turn');
    await page.tap('#input_1_3');
    const list = await until(() => layer(page, 'panel'));
    same([textOf(list, 'head'), textOf(list, 'row')], ['DOSSIER · FOR JON', 'First nameJon'], 'The list says who');
    await shoot(page, 'Jon list');
    await tap(page, 'panel', 'all');
    ok(await waitForBar(page, /^Filled \d+ fields for Jon/, undefined, 8000), 'The rest of the form');
    // Jon's spouse is Anna, so those boxes take her name and birth date.
    const [spouse, own] = [true, false].map((isSpouse) => async () => (await valuesOf(page)).filter(([name]) => /^s[123]$/.test(name) === isSpouse));
    same(await spouse(), [['s1', 'ANNA MARIA'], ['s2', 'ERIKSSON'], ['s3', '08/12/1990']], 'His spouse');
    same((await own()).filter(([, value]) => typeof value === 'string' && ANNAS.test(value)), [], 'Nothing else of Anna’s');
});

test('A choice in another tab takes your values out before it fills for someone else', async ({ page, open }) => {
    await native.test({ family: true });
    await open('focus.html');
    await waitForBar(page, /^Fill 4 fields/);
    await tap(page, 'bar', 'main');
    await waitForBar(page, /^Filled 4 fields/);
    await page.fill('#d', '555 1234');
    await page.evaluate(() => document.activeElement.blur());
    const other = await context.newPage();
    await other.goto(page.url() + '?other');
    await waitForBar(other, /^Fill/);
    await chooseFor(other, 'Jon');
    await other.close();
    await page.bringToFront();
    // The next part of the form comes up.
    await page.evaluate(() => document.querySelector('form').insertAdjacentHTML('beforeend', '<p><label>Date of birth <input id="f"></label></p><p><label>Street address <input id="g"></label></p>'));
    ok(await waitForBar(page, /^Fill 2 fields for Jon/, undefined, 12000), `It’s for him now: ${await barText(page)}`);
    same((await valuesOf(page)).slice(0, 3), [['a', 'ANNA'], ['b', 'ERIKSSON'], ['c', 'anna@example.com']], 'Yours stay until you fill it');
    await tap(page, 'bar', 'main');
    ok(await waitForBar(page, /^Filled 4 fields for Jon/, undefined, 8000), `Says what it did: ${await barText(page)}`);
    same(await valuesOf(page), [['a', 'JON'], ['b', 'LINDQVIST'], ['c', ''], ['d', '555 1234'], ['e', ''], ['f', '11/23/1988'], ['g', '88 Pine Ave Apt 12']], 'Only his, and what you typed');
});

test('A new choice while Face ID shows writes nothing', async ({ page, open }) => {
    await native.test({ family: true });
    await open('Job application.html');
    await waitForBar(page, /^Fill/);
    const empty = await valuesOf(page), popup = await openPopup(page);
    await popup.waitForSelector('#who:not([hidden])');
    await page.bringToFront();
    native.delay = 700;
    await tap(page, 'bar', 'main');
    await until(() => waitForBar(page, /^Face ID/));
    await chooseIn(popup, 'Jon');
    native.delay = 0;
    await popup.close();
    await page.bringToFront();
    await pause(1200);
    same(await valuesOf(page), empty, 'The form is empty');
    ok(await waitForBar(page, /^Fill \d+ fields for Jon/), `And offered for Jon: ${await barText(page)}`);
});

test('What you stopped sharing goes nowhere', async ({ page, open }) => {
    await native.test({ family: true });
    await open('Job application.html');
    const empty = await valuesOf(page);
    await chooseFor(page, 'Jon');
    await waitForBar(page, /^Fill \d+ fields for Jon/);
    await native.test({ family: false });
    const before = revealed().length;
    await tap(page, 'bar', 'main');
    ok(await waitForBar(page, /^Fill \d+ fields(Includes|$)/), `It’s you again: ${await barText(page)}`);
    same([await valuesOf(page), revealed().length - before], [empty, 0], 'Not Jon’s values, and not yours in their place');
});

test('The popup fills for the person you choose', async ({ page, open }) => {
    await native.test({ family: true });
    await open('frames.html');
    await waitForBar(page, /^Fill 7/);
    const popup = await openPopup(page);
    const rows = () => popup.evaluate(() => Array.from(document.querySelectorAll('li .value'), (v) => v.textContent));
    ok(await until(async () => (await rows()).includes('ERIKSSON')), 'Yours first');
    same(await popup.evaluate(() => Array.from(document.querySelectorAll('#person option'), (o) => o.textContent)), ['Anna', 'Jon'], 'The menu, you first');
    await shoot(popup, 'Popup for 1');
    await chooseIn(popup, 'Jon');
    ok(await until(async () => (await rows()).includes('LINDQVIST')), 'Then Jon’s');
    same([await rows(), await popup.textContent('#fill')], [['88 Pine Ave Apt 12', 'Portland', '97205', 'JON', 'LINDQVIST'], 'Fill 5 fields for Jon'], 'Only his, and the button says so');
    same((await native.prompts()).length, 1, 'With the same Face ID');
    await shoot(popup, 'Popup for 2');
    await popup.click('#fill').catch(() => {});
    await until(() => popup.isClosed());
    await page.bringToFront();
    ok(await waitForBar(page, /^Filled 5 fields for Jon/), `The page says so: ${await barText(page)}`);
});

test('Your values that come late don’t get into the popup’s list for someone else', async ({ page, open }) => {
    await native.test({ family: true });
    await open('Job application.html');
    await waitForBar(page, /^Fill/);
    native.delay = 1500;
    const popup = await openPopup(page);
    await popup.waitForSelector('#who:not([hidden])');
    // Yours are on the way now. Jon's come first.
    await pause(300);
    native.delay = 0;
    await chooseIn(popup, 'Jon');
    const rows = () => popup.evaluate(() => Array.from(document.querySelectorAll('li .value'), (v) => v.textContent));
    ok(await until(async () => (await rows()).includes('LINDQVIST')), 'Jon’s are there');
    await pause(1800);
    same((await rows()).filter((value) => ANNAS.test(value)), [], 'And yours don’t take their place');
    await popup.close();
});

// MARK: How it looks elsewhere

test('Dark, still, and on a page made for a wide screen', async ({ page, open }) => {
    await page.emulateMedia({ colorScheme: 'dark', reducedMotion: 'reduce' });
    await open('Rental application.html');
    await waitForBar(page, /^Fill/);
    await shoot(page, 'Dark 1 button');
    const start = Date.now();
    await tap(page, 'bar', 'main');
    await waitForBar(page, /^Filled/);
    ok(Date.now() - start < 3000, 'Without waiting between fields');
    same(await wrong(page), [], 'Every field');
    await shoot(page, 'Dark 2 filled');
    await page.locator('input[type=email]').first().tap();
    await until(() => layer(page, 'panel'));
    await shoot(page, 'Dark 3 list');
    await page.emulateMedia({ colorScheme: 'light', reducedMotion: 'no-preference' });
    await open('wide.html');
    await waitForBar(page, /^Fill 6 fields/);
    await shoot(page, 'Wide 1');
    await tap(page, 'bar', 'main');
    ok(await waitForBar(page, /^Filled 6 fields/), 'It works there too');
    await shoot(page, 'Wide 2');
});

// MARK: Reading fields

// Small pages with the markup of form builders and common sites. `data-slot` says which value a field should get.
test('Reads the markup of real sites', async ({ page }) => {
    const snippets = (await readFile(path.join(root, 'Tools/safari/snippets.html'), 'utf8')).split('<!-- @ ').slice(1).map((part) => ({ name: part.slice(0, part.indexOf('-->')).trim(), html: part.slice(part.indexOf('-->') + 3) }));
    let html = '', count = 0;
    await page.route('**/snippet*', (route) => route.fulfill({ contentType: 'text/html; charset=utf-8', body: html }));
    for (const [i, { name, html: body }] of snippets.entries()) {
        html = `<!doctype html><html lang="en"><head><meta name="viewport" content="width=device-width"><title>x</title></head><body>${body}</body></html>`;
        await page.goto(site.url('snippet' + i));
        const url = page.url(), scan = () => worker.evaluate(async (url) => chrome.tabs.sendMessage((await chrome.tabs.query({})).find((t) => t.url === url).id, { to: 'page', type: 'scan' }, { frameId: 0 }).catch(() => null), url);
        const { fields, matches } = (await until(scan)).parts[0];
        const wanted = await page.evaluate(() => { const seen = new Set(); return Array.from(document.querySelectorAll('input:not([type=checkbox]), select, textarea')).filter((el) => el.type !== 'radio' || (!seen.has(el.name) && seen.add(el.name))).map((el) => el.dataset.slot ?? ''); });
        same(fields.map((f) => `${f.label}: ${matches.find((m) => m.token === f.token)?.entry.replace(/#.*/, '') ?? ''}`), fields.map((f, k) => `${f.label}: ${wanted[k]}`), name);
        count += fields.length;
        // The button shows when Dossier has two values or more, and not for a place alone, or the name and email of a comment.
        const isForm = fields.length > 2 && wanted.filter(Boolean).length > 1 && wanted.some((slot) => slot && !/^address\.(city|state|postalCode|country)$|fullName$|email$/.test(slot));
        same(Boolean(await waitForBar(page, /^Fill/, undefined, isForm ? 2500 : 700)), isForm, `${name}: has the button`);
    }
    return `${count} fields on ${snippets.length} pages`;
});

// MARK: Running them

let failed = 0;
const chosen = tests.filter((t) => t.name.toLowerCase().includes(only.toLowerCase()));
for (const [i, { name, run }] of chosen.entries()) {
    failures = [];
    await native.reset();
    const page = await context.newPage();
    page.on('pageerror', (error) => failures.push('Error on the page: ' + error.message));
    let note = '';
    try {
        note = await run({ page, open: async (file) => { await page.goto(site.url(file, `t${i}`)); } }) ?? '';
    } catch (error) {
        failures.push(String(error.stack ?? error));
    }
    await page.close();
    failed += failures.length ? 1 : 0;
    console.log(`${failures.length ? '✗' : '✓'} ${name}${note && ` (${note})`}${failures.map((f) => '\n    ' + f).join('')}`);
}
console.log(`${chosen.length - failed} of ${chosen.length} tests passed`);
await context.close();
native.stop();
site.stop();
process.exitCode = failed ? 1 : 0;
