// Passes messages on: from the page script and the popup to Dossier's native side, which page scripts can't reach
// themselves, and between a page and the frames in it.

let hasSpoken = false;

async function askDossier(body) {
    hasSpoken = true;
    // Whether Safari lets Dossier work on every website, for the setup guide in the app.
    const allSites = await browser.permissions.contains({ origins: ['*://*/*'] }).catch(() => undefined);
    return browser.runtime.sendNativeMessage('application.id', { ...body, allSites });
}

browser.runtime.onMessage.addListener((message, sender, sendResponse) => {
    let reply;
    if (message && message.to === 'dossier') reply = askDossier(message.body);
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
