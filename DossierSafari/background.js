// Passes messages from the page script to Dossier's native side. Page scripts can't reach it directly.
browser.runtime.onMessage.addListener((message, sender, sendResponse) => {
    if (!message || message.to !== 'dossier') return false;
    browser.runtime.sendNativeMessage('application.id', message.body)
        .then((reply) => sendResponse(reply || {}))
        .catch((error) => sendResponse({ error: 'native', detail: String(error) }));
    return true;
});
