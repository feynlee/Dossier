// Runs Dossier's Safari extension in Chromium, for check.mjs: the shipped scripts in their own world, the
// shipped native handler (native.swift) behind them, and pages with made-up forms on two sites.
import { createRequire } from 'node:module';
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { cp, mkdtemp, readFile, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { createInterface } from 'node:readline';

const { chromium } = createRequire(import.meta.url)('playwright');
export const root = path.resolve(import.meta.dirname, '../..');

// The program built by build.sh, answering one message at a time as iOS does. Every message is kept.
export function startNative(command) {
    const child = spawn('sh', ['-c', command], { stdio: ['pipe', 'pipe', 'inherit'] });
    const waiting = [];
    createInterface({ input: child.stdout }).on('line', (line) => waiting.shift()?.(JSON.parse(line)));
    const native = {
        log: [], delay: 0, down: false,
        async send(message) {
            if (native.delay && !message.test) await new Promise((r) => setTimeout(r, native.delay));
            const reply = await new Promise((resolve) => { waiting.push(resolve); child.stdin.write(JSON.stringify(message) + '\n'); });
            if (!message.test) native.log.push({ message, reply });
            return reply;
        },
        // Sets the stand-ins: `faceID` pass, cancel or fail; `shared` kinds; `family` shares Jon's details too. Returns
        // the Face ID prompts since `reset`.
        test: (settings = {}) => native.send({ test: settings }),
        prompts: async () => (await native.test()).prompts,
        sent: (type) => native.log.filter(({ message }) => message.type === type),
        async reset() { [native.log.length, native.delay, native.down] = [0, 0, false]; await native.test({ faceID: 'pass', family: false, clearPrompts: true }); },
        stop: () => child.stdin.end(),
    };
    return native;
}

// Serves the fixtures. Every name under localhost is a site of its own, and 127.0.0.1 one for frames from elsewhere.
export async function startSite(native) {
    const server = createServer(async (request, response) => {
        const name = decodeURIComponent(new URL(request.url, 'http://x').pathname);
        if (name === '/native') {
            const chunks = [];
            for await (const chunk of request) chunks.push(chunk);
            const reply = native.down ? { error: 'native', detail: 'down' } : await native.send(JSON.parse(Buffer.concat(chunks)));
            response.setHeader('content-type', 'application/json');
            response.end(JSON.stringify(reply));
            return;
        }
        for (const folder of ['Tools/safari/pages', 'SampleDocuments/Web forms', 'SampleDocuments']) {
            try {
                const body = await readFile(path.join(root, folder, path.basename(name)));
                response.setHeader('content-type', 'text/html; charset=utf-8');
                response.end(body.toString().replaceAll('{{other}}', `http://127.0.0.1:${server.address().port}`));
                return;
            } catch {}
        }
        response.statusCode = 404;
        response.end();
    });
    await new Promise((resolve) => server.listen(0, resolve));
    const port = server.address().port;
    return { port, url: (name, host = 'www') => `http://${host}.localhost:${port}/${encodeURIComponent(name)}`, stop: () => server.close() };
}

// A copy of the extension that Chromium accepts: Safari's background page becomes a service worker, and
// messages for the native side go to native.swift. It isn't allowed on closed.localhost.
export async function prepareExtension(port, source = path.join(root, 'DossierSafari')) {
    const folder = await mkdtemp(path.join(tmpdir(), 'dossier-extension-'));
    await cp(source, folder, { recursive: true, filter: (file) => !/\.(swift|plist|entitlements)$/.test(file) });
    const manifest = JSON.parse(await readFile(path.join(folder, 'manifest.json'), 'utf8'));
    manifest.background = { service_worker: 'background.js', type: 'module' };
    manifest.permissions = manifest.permissions.filter((p) => p !== 'nativeMessaging');
    manifest.host_permissions = ['*://*/*'];
    manifest.content_scripts[0].exclude_matches = ['*://closed.localhost/*'];
    await writeFile(path.join(folder, 'manifest.json'), JSON.stringify(manifest));
    const bridge = `const contains = browser.permissions.contains.bind(browser.permissions);
browser.permissions.contains = async (what) => !what.origins.some((origin) => origin.includes('closed.localhost')) && contains(what);
browser.runtime.sendNativeMessage = (id, body) => fetch('http://127.0.0.1:${port}/native', { method: 'POST', body: JSON.stringify(body) }).then((r) => r.json());\n`;
    for (const file of ['background.js', 'popup.js']) {
        const text = await readFile(path.join(folder, file), 'utf8');
        const aim = file === 'popup.js' ? "const aimed = Number(new URLSearchParams(location.search).get('tab')); browser.tabs.query = async () => [await browser.tabs.get(aimed)];\n" : '';
        await writeFile(path.join(folder, file), bridge + aim + text);
    }
    return folder;
}

export async function openBrowser(folder, options = {}) {
    const profile = await mkdtemp(path.join(tmpdir(), 'dossier-profile-'));
    const context = await chromium.launchPersistentContext(profile, {
        channel: 'chromium', headless: true, viewport: { width: 393, height: 760 }, isMobile: true, hasTouch: true,
        args: [`--disable-extensions-except=${folder}`, `--load-extension=${folder}`], ...options,
    });
    const worker = context.serviceWorkers()[0] ?? await context.waitForEvent('serviceworker');
    return { context, worker, id: new URL(worker.url()).host };
}

// What Dossier draws on the page. Its shadow roots are closed, so this asks the browser and not the page.
export async function drawn(page, frame) {
    const session = await page.context().newCDPSession(frame ?? page);
    try {
        const { root: document } = await session.send('DOM.getDocument', { depth: -1, pierce: true });
        const attribute = (node, name) => { const i = (node.attributes ?? []).indexOf(name); return i >= 0 && i % 2 === 0 ? node.attributes[i + 1] : undefined; };
        // Dossier's layers are the closed shadow roots with its button or its list in them.
        const hosts = [];
        const holds = (node, name) => (attribute(node, 'class') ?? '').split(' ').includes(name) || (node.children ?? []).some((child) => holds(child, name));
        const find = (node) => {
            for (const root of node.shadowRoots ?? []) for (const kind of ['bar', 'panel']) if (root.shadowRootType === 'closed' && holds(root, kind)) hosts.push({ node, kind });
            for (const child of [...(node.children ?? []), ...(node.contentDocument ? [node.contentDocument] : [])]) find(child);
        };
        find(document);
        const result = [];
        for (const { node: host, kind } of hosts) {
            const nodes = [];
            const walk = (node) => {
                if (node.nodeName === 'STYLE') return '';
                if (node.nodeType === 3) return node.nodeValue;
                const text = (node.children ?? []).map(walk).join('');
                if (node.nodeType === 1) nodes.push({ tag: node.localName, class: attribute(node, 'class') ?? '', label: attribute(node, 'aria-label') ?? '', text: text.replace(/\s+/g, ' ').trim(), id: node.nodeId });
                return text;
            };
            (host.shadowRoots ?? []).forEach(walk);
            for (const node of nodes) {
                try {
                    const { quads } = await session.send('DOM.getContentQuads', { nodeId: node.id });
                    if (quads[0]) { const [x1, y1, , , x3, y3] = quads[0]; node.box = { x: x1, y: y1, width: x3 - x1, height: y3 - y1 }; }
                } catch {}
            }
            result.push({ kind, nodes: nodes.filter((n) => n.box?.width > 0) });
        }
        return result;
    } finally {
        await session.detach();
    }
}
