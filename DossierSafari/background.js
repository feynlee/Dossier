// Passes messages on: from the page script and the popup to Dossier's native side, which page scripts can't reach
// themselves, and between a page and the frames in it.

let hasSpoken = false;

async function askDossier(body) {
    hasSpoken = true;
    // Whether Safari lets Dossier work on every website, for the setup guide in the app.
    const allSites = await browser.permissions.contains({ origins: ['*://*/*'] }).catch(() => undefined);
    // A page asks what fits its fields without saying for whom: that's your choice for the site. When it asks for the
    // values, it says whose it asked about, so a new choice can't mix two people in one fill.
    const person = body.type === 'match' ? (await choices())[body.page] : body.person;
    return browser.runtime.sendNativeMessage('application.id', { ...body, person: person || undefined, allSites });
}

// Whom you fill forms for, on each site where it isn't yourself: site → first name. It lasts until Safari closes.
// It's only in memory, and pages can't read it.
const memory = browser.storage && browser.storage.session;
let chosen = null;
const choices = () => chosen = chosen || (memory ? memory.get('people').catch(() => ({})) : Promise.resolve({})).then(({ people }) => people || {});
async function choose({ site, person, tab }) {
    const all = await choices();
    if (person) all[site] = person; else delete all[site];
    if (memory) await memory.set({ people: all }).catch(() => {});
    // The page and the frames in it take back what they wrote for the last person, and ask again.
    await browser.tabs.sendMessage(tab, { to: 'page', type: 'person' });
}

browser.runtime.onMessage.addListener((message, sender, sendResponse) => {
    let reply;
    if (message && message.to === 'dossier') reply = askDossier(message.body);
    else if (message && message.to === 'choose') reply = choose(message);
    // A frame asks this about the page around it.
    else if (message && message.to === 'allowed') reply = browser.permissions.contains({ origins: [message.origin + '/*'] }).then((isAllowed) => ({ isAllowed }));
    else if (message && message.to === 'frame' && sender.tab) reply = browser.tabs.sendMessage(sender.tab.id, { ...message.body, to: 'page', from: sender.frameId }, { frameId: message.frame });
    else return false;
    reply.then((answer) => sendResponse(answer || {}), (error) => sendResponse({ error: 'native', detail: String(error) }));
    return true;
});

// Tells the app that the extension is on: when Safari starts it, unless a page has just done so, and when you change
// what it may see.
const report = () => askDossier({ type: 'status' }).catch(() => {});
[browser.runtime.onInstalled, browser.runtime.onStartup, browser.permissions.onAdded, browser.permissions.onRemoved].forEach((event) => event?.addListener(report));
setTimeout(() => { if (!hasSpoken) report(); }, 500);
