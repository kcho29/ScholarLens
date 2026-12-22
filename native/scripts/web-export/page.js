import { DATABASE, STORE, KEYS, Sha256, blobName, convert, jsonBlob } from './library.js';

const $ = id => document.getElementById(id);
const token = document.querySelector('meta[name=export-token]').content;
let exportID = null;

/** All values, read in one read-only transaction so they belong together. Null when there is no library here. */
async function readLibrary() {
    // Opening a database that does not exist creates it, so ask first, and undo it if the browser cannot say.
    const databases = await indexedDB.databases?.();
    if (databases && !databases.some(({ name }) => name === DATABASE)) return null;
    const db = await new Promise((resolve, reject) => {
        const request = indexedDB.open(DATABASE);
        let isNew = false;
        request.onupgradeneeded = () => { isNew = true; request.transaction.abort(); };
        request.onsuccess = () => resolve(request.result);
        request.onerror = () => (isNew ? resolve(null) : reject(request.error));
    });
    if (!db) return null;
    db.onversionchange = () => db.close();
    try {
        if (!db.objectStoreNames.contains(STORE)) return null;
        return await new Promise((resolve, reject) => {
            const transaction = db.transaction(STORE, 'readonly');
            const store = transaction.objectStore(STORE);
            const requests = KEYS.map(key => [key, store.get(key)]);
            transaction.oncomplete = () => resolve(Object.fromEntries(requests.map(([key, request]) => [key, request.result])));
            transaction.onabort = () => reject(transaction.error ?? new Error('The browser stopped the read.'));
        });
    } finally {
        db.close();
    }
}

const options = () => ({ includeKey: $('key').checked, includeOlder: $('older').checked });
const plural = (number, noun) => `${number.toLocaleString()} ${noun}${number === 1 ? '' : 's'}`;
const size = bytes => (bytes < 1e6 ? `${Math.ceil(bytes / 1e3)} KB` : bytes < 1e9 ? `${(bytes / 1e6).toFixed(1)} MB` : `${(bytes / 1e9).toFixed(2)} GB`);

function status(message, isProblem = false) {
    $('status').textContent = message;
    $('status').classList.toggle('problem', isProblem);
}

function paragraph(message, items = []) {
    const element = document.createElement('div');
    element.append(Object.assign(document.createElement('p'), { textContent: message }));
    if (items.length) {
        const ul = document.createElement('ul');
        ul.append(...items.map(item => Object.assign(document.createElement('li'), { textContent: item })));
        element.append(ul);
    }
    return element;
}

function show(library) {
    const { counts, files, empty, missing, recovered, renamed, olderRemoved, repairedText, hasKey, state } = library;
    const rows = [
        ['Projects', counts.projects],
        ['Documents', counts.documents],
        ['Documents with their contents', counts.documentsWithFile],
        ['Documents without contents', counts.documents - counts.documentsWithFile],
        ['Notes and highlights', counts.annotations],
        ['Chats', counts.chats],
        ['Chat messages', counts.chatMessages],
        ['Tutor sessions', counts.tutorSessions],
        ['Reading positions', counts.readingPositions],
        ['Settings', state.settings ? 'Yes' : 'None saved'],
        ['Size of all documents', size(files.reduce((sum, file) => sum + file.blob.size, 0))],
    ];
    $('counts').replaceChildren(...rows.map(([label, value]) => {
        const row = document.createElement('tr');
        row.append(
            Object.assign(document.createElement('th'), { scope: 'row', textContent: label }),
            Object.assign(document.createElement('td'), { textContent: value.toLocaleString() }),
        );
        return row;
    }));

    const notes = [];
    if (missing.length) notes.push(paragraph('The browser no longer has the contents of these documents. Their details are exported, but the Mac app cannot import them without a file:', missing.map(item => `${item.name}: ${item.reason}`)));
    if (empty.length) notes.push(paragraph('These documents are stored as empty files, and are exported that way:', empty.map(item => item.name)));
    if (recovered.length) notes.push(paragraph('The contents of these documents were missing, but an older copy in this browser still has them. That copy is used:', recovered.map(item => item.name)));
    if (renamed.length) notes.push(paragraph(`${plural(renamed.length, 'document')} had an id that cannot be a file name, and will get a new one. Names, notes and chats are kept.`));
    if (repairedText) notes.push(paragraph(`${plural(repairedText, 'text')} contained half a character. It will be saved as “\uFFFD”.`));
    $('notes').replaceChildren(...notes);

    $('older-row').hidden = olderRemoved === 0;
    $('older-text').textContent = `Include ${plural(olderRemoved, 'paper')} found only in this browser’s older storage. The web app does not show ${olderRemoved === 1 ? 'it' : 'them'}, perhaps because you deleted ${olderRemoved === 1 ? 'it' : 'them'}.`;
    $('key-row').hidden = !hasKey;
}

const isEmpty = ({ counts }) => Object.values(counts).every(value => value === 0);

async function post(path, body, headers = {}, keepalive = false) {
    const response = await fetch(`/scholarlens-export/${path}`, { method: 'POST', body, keepalive, headers: { 'x-export-token': token, ...headers } });
    const answer = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(answer.error ?? `The script answered with error ${response.status}.`);
    return answer;
}

async function hashOf(blob, progress) {
    const hash = new Sha256();
    let length = 0;
    const reader = blob.stream().getReader();
    for (let part = await reader.read(); !part.done; part = await reader.read()) {
        hash.update(part.value);
        length += part.value.length;
        progress(part.value.length);
    }
    if (length !== blob.size) throw new Error('the browser returned fewer bytes than it stored.');
    return hash.hex();
}

async function runExport() {
    const raw = await readLibrary();
    if (!raw) throw new Error('The library is no longer in this browser.');
    const library = convert(raw, options());
    show(library);

    const files = [
        ...library.files.map(file => ({ path: blobName(file.id), label: file.name, blob: file.blob, document: file })),
        { path: 'documents.json', label: 'document details', blob: jsonBlob(library.documents) },
        { path: 'state.json', label: 'projects, notes and chats', blob: jsonBlob(library.state) },
    ];
    const total = files.reduce((sum, { blob }) => sum + blob.size, 0);
    ({ id: exportID } = await post('start', JSON.stringify({ bytes: total })));

    let read = 0;
    for (const [index, { path, label, blob, document }] of files.entries()) {
        status(`Copying ${index + 1} of ${files.length}: ${label}`);
        let sha256;
        try {
            sha256 = await hashOf(blob, bytes => {
                read += bytes;
                $('progress').value = total ? read / total : 1;
            });
        } catch (error) {
            if (!document) throw error;
            // One paper the browser has lost must not keep the others from being saved.
            library.files = library.files.filter(file => file !== document);
            library.missing.push({ id: document.id, name: document.name, reason: `The browser could not read its contents (${error.message}).` });
            library.empty = library.empty.filter(item => item.id !== document.id);
            library.recovered = library.recovered.filter(item => item.id !== document.id);
            library.counts.documentsWithFile -= 1;
            continue;
        }
        try {
            await post(`file?${new URLSearchParams({ export: exportID, path })}`, blob, { 'x-size': blob.size, 'x-sha256': sha256 });
        } catch (error) {
            throw new Error(`“${label}” could not be copied: ${error.message}`);
        }
    }
    status('Checking the copy…');
    const result = await post(`finish?${new URLSearchParams({ export: exportID })}`, JSON.stringify({
        counts: library.counts,
        files: library.files.length + 2,
        includesGeminiKey: options().includeKey && library.hasKey,
        withoutContents: library.missing,
        emptyFiles: library.empty,
        recovered: library.recovered,
        renamed: library.renamed,
        repairedText: library.repairedText,
    }));
    exportID = null;
    show(library);
    return { ...result, missing: library.missing };
}

function abandon() {
    if (exportID) post(`abandon?${new URLSearchParams({ export: exportID })}`, '', {}, true).catch(() => {});
    exportID = null;
}

let isExporting = false;
$('export').addEventListener('click', async () => {
    if (isExporting) return;
    isExporting = true;
    const controls = [$('export'), $('key'), $('older')];
    controls.forEach(control => { control.disabled = true; });
    $('done').hidden = true;
    $('progress').value = 0;
    $('progress').hidden = false;
    try {
        const { folder, missing } = await runExport();
        $('path').textContent = folder;
        $('done').hidden = false;
        status(missing.length
            ? `Your library was exported, except for the contents of ${plural(missing.length, 'document')}. They are listed below.`
            : 'Your library was exported.', missing.length > 0);
    } catch (error) {
        abandon();
        status(`The export did not finish, and no folder was saved. Your library in this browser is unchanged. ${error.message}`, true);
    } finally {
        isExporting = false;
        $('progress').hidden = true;
        controls.forEach(control => { control.disabled = false; });
    }
});
addEventListener('beforeunload', event => { if (isExporting) event.preventDefault(); });
addEventListener('pagehide', abandon);

async function start() {
    document.querySelectorAll('.origin').forEach(element => { element.textContent = location.origin; });
    const other = new URL(location.href);
    other.hostname = location.hostname === 'localhost' ? '127.0.0.1' : 'localhost';
    $('other').href = $('other').textContent = other.href;

    if (navigator.serviceWorker?.controller) {
        status('Another web app’s service worker controls this address and could change what this page sees. Hold Shift while reloading this page to go around it.', true);
        return;
    }
    const raw = await readLibrary();
    const library = raw && convert(raw, options());
    if (!library || isEmpty(library)) {
        status(raw ? 'ScholarLens was used here, but its library is empty.' : 'No library was found here.');
        $('none').hidden = false;
        return;
    }
    show(library);
    $('older').addEventListener('change', () => show(convert(raw, options())));
    status('A library was found. Check that the numbers look right, then export it.');
    $('found').hidden = false;
}

start().catch(error => status(`The library could not be read. Nothing was changed. ${error.message}`, true));
