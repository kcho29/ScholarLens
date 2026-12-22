// End to end: the real web app fills a throwaway browser, the script exports it, and the Mac app's importer reads it.
//   NODE_MODULES=/path/to/node_modules node --test native/scripts/web-export/test/
import assert from 'node:assert/strict';
import { createHash, randomBytes } from 'node:crypto';
import { chmodSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { request } from 'node:http';
import { createServer } from 'node:net';
import path from 'node:path';
import { after, before, test } from 'node:test';
import { Sha256, convert, count } from '../library.js';
import { REPOSITORY, copyWebApp, fingerprint, freePort, run, startChrome, startExporter, startWebApp, temporaryFolder, until } from './harness.mjs';

const sha256 = bytes => createHash('sha256').update(bytes).digest('hex');
const scratch = temporaryFolder();
const appFolder = path.join(scratch, 'app'), out = path.join(scratch, 'exports');
const KEY = 'not-a-real-key-1234567890';
/** Records every way a page could change the browser's databases. */
const WATCH = `
    globalThis.modes = []; globalThis.writes = [];
    const { transaction } = IDBDatabase.prototype;
    IDBDatabase.prototype.transaction = function (stores, mode, ...rest) { modes.push(mode ?? 'readonly'); return transaction.call(this, stores, mode, ...rest); };
    for (const [type, names] of [[IDBObjectStore, ['put', 'add', 'delete', 'clear', 'createIndex', 'deleteIndex']], [IDBDatabase, ['createObjectStore', 'deleteObjectStore']], [IDBFactory, ['deleteDatabase']]]) {
        for (const name of names) { const original = type.prototype[name]; type.prototype[name] = function (...all) { writes.push(name); return original.apply(this, all); }; }
    }`;

const papers = {
    'Résumé — 注意力機制 «Ω» 👩‍🔬.pdf': Buffer.concat([Buffer.from('%PDF-1.4\n'), randomBytes(50_000)]),
    'notes.md': Buffer.from('# Überschrift\r\n\r\n본문 text\n'),
    'big.pdf': Buffer.concat([Buffer.from('%PDF-1.7\n'), randomBytes(100 * 1024 * 1024)]),
};
let port, base, chrome, webApp;

const openExport = async (context, address = base) => {
    const page = await chrome.openPage({ script: WATCH, context });
    await page.go(address);
    await until(() => page.evaluate(() => !document.querySelector('#status').textContent.startsWith('Looking')), 'the page to look');
    return page;
};
const status = page => page.evaluate(() => document.querySelector('#status').textContent);
const table = page => page.evaluate(() => Object.fromEntries([...document.querySelectorAll('#counts tr')].map(row => [...row.children].map(cell => cell.textContent))));
const exportNow = async page => {
    await page.evaluate(() => document.querySelector('#export').click());
    await until(() => page.evaluate(() => !document.querySelector('#export').disabled), 'the export', 180_000);
    return page.evaluate(() => (document.querySelector('#done').hidden ? null : document.querySelector('#path').textContent));
};
const json = file => JSON.parse(readFileSync(file, 'utf8'));
const onlyReads = async page => {
    assert.deepEqual(await page.evaluate(() => [[...new Set(modes)], writes]), [['readonly'], []]);
    assert.deepEqual(page.problems, []);
    assert.ok(page.requests.every(url => url.startsWith(base) || url.startsWith('data:')), page.requests.join('\n'));
};
/** Plain storage calls, for libraries the current web app no longer writes. */
const put = (page, values) => page.evaluate(async values => {
    const { set } = await import('/node_modules/.vite/deps/idb-keyval.js');
    for (const [key, value] of Object.entries(values)) {
        for (const record of Object.values(value)) if (typeof record?.blob === 'string') record.blob = new Blob([record.blob], { type: 'application/pdf' });
        await set(key, value);
    }
}, values);

before(async () => {
    mkdirSync(appFolder);
    copyWebApp(appFolder);
    for (const [name, bytes] of Object.entries(papers)) writeFileSync(path.join(scratch, name), bytes);
    port = await freePort();
    base = `http://localhost:${port}/scholarlens-export`;
    [chrome, webApp] = await Promise.all([startChrome(), startWebApp(appFolder, port)]);
}, { timeout: 120_000 });

after(async () => {
    await webApp?.stop();
    await chrome?.stop();
    rmSync(scratch, { recursive: true, force: true });
});

test('checksums in pieces match', () => {
    for (let length = 0; length < 200; length++) {
        const bytes = randomBytes(length), cut = Math.floor(Math.random() * length);
        assert.equal(new Sha256().update(bytes.subarray(0, cut)).update(bytes.subarray(cut)).hex(), sha256(bytes));
    }
});

test('odd records are converted, not lost', () => {
    const blob = new Blob(['x']);
    const raw = {
        documents: {
            '../../evil': { id: '../../evil', name: 'evil', blob, type: 'pdf' },
            'doc-A': { id: 'doc-A', name: 'upper', blob }, 'doc-a': { id: 'doc-a', name: 'lower', blob: new Uint8Array([1, 2]) },
            'doc-lost': { name: 'lost', blob: null }, 'doc-odd': { name: 'odd', blob: 'text' }, 'doc-broken': 5,
            ['__proto__']: { name: 'proto', blob },
        },
        pdfs: { 'doc-lost': { name: 'lost', blob: new Blob(['old copy']) }, 'doc-deleted': { name: 'deleted', blob } },
        marginalia: { '../../evil': [{ id: 1, text: 'cut \ud83d', when: new Date(5) }] },
        readingPositions: { '../../evil': 3 }, chats: { '../../evil': [{ id: 1 }], empty: [] },
        settings: { geminiApiKey: KEY, theme: 'dark' },
    };
    const library = convert(raw);
    const evil = library.files.find(file => file.name === 'evil').id;
    assert.match(evil, /^doc-[0-9a-f]{32}$/);
    assert.equal(library.documents[evil].id, evil);
    assert.deepEqual({ ...library.state.marginalia[evil][0] }, { id: 1, text: 'cut \ufffd', when: 5 });
    assert.equal(library.state.readingPositions[evil], 3);
    assert.equal(new Set(library.files.map(file => file.id.toLowerCase())).size, library.files.length);
    assert.deepEqual(library.recovered.map(item => item.name), ['lost']);
    assert.deepEqual(library.missing.map(item => item.id), ['doc-odd', 'doc-broken']);
    assert.ok(Object.hasOwn(library.documents, '__proto__'));
    assert.equal(library.olderRemoved, 1);
    assert.equal(library.counts.documents, 8);
    assert.equal(convert(raw, { includeOlder: false }).counts.documents, 7);
    assert.equal(library.counts.chats, 1);
    assert.equal(library.repairedText, 1);
    assert.ok(!JSON.stringify(library.state).includes(KEY));
    assert.equal(convert(raw, { includeKey: true }).state.settings.geminiApiKey, KEY);
    assert.throws(() => convert({ documents: new Map([['a', {}]]) }), /do not know|does not know/);
    assert.equal(count({}, {}, new Set()).documents, 0);
});

test('a full library reaches the Mac app unchanged, and the browser keeps it', { timeout: 900_000 }, async () => {
    const page = await chrome.openPage();
    // Through the web app's own screen.
    await page.go(`http://localhost:${port}/library`);
    await until(() => page.evaluate(() => !!document.querySelector('input[type=file]')), 'the library page');
    await new Promise(resolve => setTimeout(resolve, 1000));
    await page.attach('input[type=file]', Object.keys(papers).map(name => path.join(scratch, name)));
    await until(() => page.evaluate(async () => Object.keys(await (await import('/src/services/storage.js')).getDocuments()).length === 3), 'three papers', 120_000);
    // The rest through its storage code.
    const seeded = await page.evaluate(async key => {
        const storage = await import('/src/services/storage.js');
        const pdf = Object.values(await storage.getDocuments()).find(item => item.name.startsWith('Résumé')).id;
        const dirHandle = await navigator.storage.getDirectory();
        await storage.saveProject({ id: 'proj-1700000000000-abc', name: 'Thèse 論文', createdAt: 1700000000000, dirHandle, isDirectory: true });
        await storage.saveProject({ id: 'proj-1700000000001-def', name: 'Empty', createdAt: 1700000000001, dirHandle: null });
        await storage.saveDocument('doc-1700000000003-empty', { id: 'doc-1700000000003-empty', name: '空.txt', type: 'text', blob: new Blob([]), projectId: null });
        await storage.saveDocument('doc-1700000000004-lost', { id: 'doc-1700000000004-lost', name: 'lost.pdf', type: 'pdf', blob: null, projectId: null });
        await storage.saveDocument('old/../id ü', { id: 'old/../id ü', name: 'odd id.html', type: 'html', blob: new File(['<p>odd</p>'], 'odd id.html'), projectId: 'proj-1700000000000-abc' });
        await storage.saveDocument('doc-1700000000005-web', {
            id: 'doc-1700000000005-web', name: 'An article', type: 'web', blob: new Blob(['<h1>Hé</h1>'], { type: 'text/html' }), projectId: 'proj-1700000000000-abc', dirHandle,
            meta: { url: 'https://example.com/a', byline: null, siteName: 'Example', excerpt: 'cut in half \ud83d', textContent: 'Hé' },
        });
        await storage.saveMarginalia(pdf, [
            { id: 'margin-1700000001000-a', messages: [{ id: 1700000001001, role: 'user', content: 'Why?' }, { id: 1700000001002, role: 'assistant', content: 'Weil 因為' }], createdAt: 1700000001000, selection: { text: 'attention 注意', page: 3, action: 'explain', type: 'ai', rects: [{ left: 1, top: 2, width: 3, height: 4 }] } },
            { id: 'margin-1700000001003-b', messages: [], createdAt: 1700000001003, note: 'ノート\n"two" lines', type: 'comment', color: 'yellow', selection: { text: 'c', page: 5, type: 'comment', note: 'ノート\n"two" lines', rects: [] } },
        ]);
        await storage.saveMarginalia('old/../id ü', [{ id: 'margin-1700000001004-c', text: 'flat', page: 1, type: 'highlight', messages: [] }]);
        await storage.saveChat('project-proj-1700000000000-abc', [{ id: 1, role: 'user', content: 'Compare' }, { id: 2, role: 'assistant', content: 'Done 👍' }]);
        await storage.saveTutorSessions({ [pdf]: { isActive: true, scope: 'Pages 1-2', depth: 'Recall', messages: [{ id: 1, role: 'assistant', content: 'Hi' }] } });
        await storage.saveReadingPositions({ [pdf]: 12 });
        await storage.saveSettings({ llmModel: 'qwen-测试', geminiApiKey: key });
        return { pdf };
    }, KEY);
    // Left behind by the version that called documents “pdfs”.
    await put(page, { pdfs: { 'doc-1700000000004-lost': { name: 'lost.pdf', blob: '%PDF-older copy' }, 'doc-1600000000000-gone': { name: 'gone.pdf', blob: '%PDF-gone' } } });

    // A plain file, so the web app is not running while its data is read.
    await page.go(`http://localhost:${port}/vite.svg`);
    const before = await page.evaluate(fingerprint);
    assert.ok(before.includes('FileSystemDirectoryHandle') && before.includes(sha256(papers['big.pdf'])));

    const refused = await startExporter(port, out);
    assert.equal(refused.code, 1);
    assert.match(refused.output, /in use/);
    await webApp.stop();

    const exporter = await startExporter(port, out);
    assert.equal(exporter.code, null, exporter.output);
    // A tab left open on the web app leads to the export page, not to the app.
    const old = await chrome.openPage();
    await old.go(`http://localhost:${port}/library`);
    assert.equal(await old.evaluate(() => location.pathname), '/scholarlens-export');
    await old.close();

    const exportPage = await openExport();
    const shown = await table(exportPage);
    assert.deepEqual(
        [shown.Projects, shown.Documents, shown['Documents with their contents'], shown['Documents without contents'], shown['Notes and highlights'], shown.Chats, shown['Tutor sessions']],
        ['2', '8', '8', '0', '3', '1', '1'],
    );
    if (process.env.SCREENSHOT) writeFileSync(process.env.SCREENSHOT, await exportPage.screenshot());
    const folder = await exportNow(exportPage);
    assert.ok(folder, await status(exportPage));
    if (process.env.SCREENSHOT) writeFileSync(process.env.SCREENSHOT + '.done.png', await exportPage.screenshot());
    assert.equal(path.dirname(folder), out);
    assert.match(path.basename(folder), /^ScholarLens library \d{4}-\d\d-\d\d \d\d\.\d\d\.\d\d$/);
    assert.ok(!readFileSync(path.join(folder, 'state.json'), 'utf8').includes(KEY));
    assert.ok(!readFileSync(path.join(folder, 'manifest.json'), 'utf8').includes(KEY));

    // Without the older papers, the lost one is still helped by its old copy, and nothing is overwritten.
    await exportPage.evaluate(() => { document.querySelector('#older').click(); document.querySelector('#key').click(); });
    const second = await exportNow(exportPage);
    assert.notEqual(second, folder);
    assert.equal(json(path.join(second, 'manifest.json')).counts.documents, 7);
    assert.equal(json(path.join(second, 'state.json')).settings.geminiApiKey, KEY);
    assert.deepEqual(readdirSync(out).sort(), [folder, second].map(name => path.basename(name)).sort());

    assert.equal(await exportPage.evaluate(fingerprint), before, 'the browser’s data changed');
    await exportPage.close();
    const readPage = await openExport();
    await onlyReads(readPage);
    await readPage.close();

    await exporter.stop('SIGINT');
    assert.match(exporter.output, /Export finished and checked/);
    webApp = await startWebApp(appFolder, port);

    // Bytes against what was put in, by name.
    const contents = {
        ...papers, '空.txt': Buffer.alloc(0), 'odd id.html': Buffer.from('<p>odd</p>'), 'An article': Buffer.from('<h1>Hé</h1>'),
        'lost.pdf': Buffer.from('%PDF-older copy'), 'gone.pdf': Buffer.from('%PDF-gone'),
    };
    const manifest = json(path.join(folder, 'manifest.json'));
    const documents = json(path.join(folder, 'documents.json'));
    assert.deepEqual(Object.values(documents).map(item => item.name).sort(), Object.keys(contents).sort());
    for (const [id, { name }] of Object.entries(documents)) {
        const bytes = readFileSync(path.join(folder, 'blobs', `${id}.bin`));
        assert.ok(bytes.equals(contents[name]), name);
        assert.deepEqual(manifest.files[`blobs/${id}.bin`], { size: bytes.length, sha256: sha256(bytes) });
    }

    // The Mac app's own importer, into a library of its own.
    const home = path.join(scratch, 'home'), result = path.join(scratch, 'result.json');
    const swift = run('swift', ['test', '-j', '2', '--package-path', path.join(REPOSITORY, 'native'), '--filter', 'WebExportTests'], {
        env: { ...process.env, SCHOLARLENS_HOME: home, WEB_EXPORT_FOLDER: folder, WEB_EXPORT_RESULT: result },
    });
    assert.equal(await swift.exited, 0, swift.output);
    const imported = json(result);
    assert.deepEqual(imported.skipped, []);
    for (const [key, value] of Object.entries(imported.counts)) assert.equal(value, manifest.counts[key], key);
    assert.equal(imported.isGeminiKeyImported, false);
    assert.equal(imported.areSettingsImported, true);
    assert.equal(imported.endpointModel, 'qwen-测试');
    assert.deepEqual(imported.documents.map(item => item.name).sort(), Object.keys(contents).sort());
    for (const item of imported.documents) assert.ok(readFileSync(item.path).equals(contents[item.name]), item.name);
    assert.deepEqual(imported.notes[seeded.pdf], ['attention 注意|', 'c|ノート\n"two" lines']);
    const odd = imported.documents.find(item => item.name === 'odd id.html');
    assert.deepEqual(imported.notes[odd.id], ['flat|']);
    assert.deepEqual(imported.chats.map(chat => chat.texts), [['Compare', 'Done 👍']]);
    assert.deepEqual(imported.positions, { [seeded.pdf]: 12 });
});

test('older, absent and empty storage', { timeout: 120_000 }, async () => {
    const [oldest, none, noStore] = await Promise.all([chrome.newContext(), chrome.newContext(), chrome.newContext()]);
    const setup = async (context, body, ...values) => {
        const page = await chrome.openPage({ context });
        await page.go(`http://localhost:${port}/vite.svg`);
        await body(page, ...values);
        const before = await page.evaluate(fingerprint);
        await page.close();
        return before;
    };
    const before = await setup(oldest, page => put(page, { pdfs: { 'doc-1600000000000-x': { name: 'first.pdf', blob: '%PDF-first', uploadedAt: 1 } } }));
    const beforeNoStore = await setup(noStore, page => page.evaluate(() => new Promise(resolve => {
        indexedDB.open('keyval-store').onsuccess = event => { event.target.result.close(); resolve(); };
    })));
    await webApp.stop();
    const exporter = await startExporter(port, out);

    const legacy = await openExport(oldest);
    const folder = await exportNow(legacy);
    assert.deepEqual(json(path.join(folder, 'documents.json')), { 'doc-1600000000000-x': { name: 'first.pdf', uploadedAt: 1, type: 'pdf' } });
    assert.equal(readFileSync(path.join(folder, 'blobs/doc-1600000000000-x.bin'), 'utf8'), '%PDF-first');
    await onlyReads(legacy);
    assert.equal(await legacy.evaluate(fingerprint), before);

    const absent = await openExport(none);
    assert.match(await status(absent), /No library/);
    assert.equal(await absent.evaluate(() => document.querySelector('#other').href), base.replace('localhost', '127.0.0.1'));
    assert.deepEqual(await absent.evaluate(() => indexedDB.databases()), []);

    // A browser that cannot list databases.
    const blind = await chrome.openPage({ context: none, script: `${WATCH}; IDBFactory.prototype.databases = undefined;` });
    await blind.go(base);
    await until(async () => /No library/.test(await status(blind)), 'the answer');
    assert.deepEqual(await absent.evaluate(() => indexedDB.databases()), []);

    const storeless = await openExport(noStore);
    assert.match(await status(storeless), /No library/);
    assert.equal(await storeless.evaluate(fingerprint), beforeNoStore);

    // The same browser at the other address has no library, and says so.
    const other = await openExport(oldest, base.replace('localhost', '127.0.0.1'));
    assert.match(await status(other), /No library/);
    await exporter.stop();
    webApp = await startWebApp(appFolder, port);
});

test('unreadable papers, broken copies and a foreign service worker', { timeout: 120_000 }, async () => {
    const context = await chrome.newContext(), foreign = await chrome.newContext();
    const page = await chrome.openPage({ context });
    await page.go(`http://localhost:${port}/vite.svg`);
    await put(page, { documents: { 'doc-1': { name: 'good.pdf', blob: '%PDF-good' }, 'doc-2': { name: 'bad.pdf', blob: '%PDF-bad!' } } });
    writeFileSync(path.join(appFolder, 'public/foreign.js'), 'self.addEventListener("activate", event => event.waitUntil(clients.claim())); self.addEventListener("fetch", () => {});');
    const worker = await chrome.openPage({ context: foreign });
    await worker.go(`http://localhost:${port}/vite.svg`);
    await worker.evaluate(async () => { await navigator.serviceWorker.register('/foreign.js'); await navigator.serviceWorker.ready; });
    await webApp.stop();
    const folder = path.join(scratch, 'exports 2');
    const exporter = await startExporter(port, folder);

    const blocked = await openExport(foreign);
    assert.match(await status(blocked), /service worker/);
    assert.equal(await blocked.evaluate(() => document.querySelector('#found').hidden), true);

    const broken = await openExport(context);
    await broken.evaluate(() => {
        const { stream } = Blob.prototype;
        Blob.prototype.stream = function () { if (this.size === 9 && !globalThis.once) { globalThis.once = true; throw new Error('gone'); } return stream.call(this); };
    });
    const saved = await exportNow(broken);
    assert.match(await status(broken), /except for the contents of 1 document/);
    assert.equal(json(path.join(saved, 'manifest.json')).withoutContents.length, 1);
    assert.match(exporter.output, /could not read its contents/);

    // Bytes that change on the way leave no folder behind.
    await broken.evaluate(() => {
        const { fetch } = globalThis;
        globalThis.fetch = (url, init) => fetch(url, url.includes('blobs') ? { ...init, body: '%PDF-evil' } : init);
    });
    assert.equal(await exportNow(broken), null);
    assert.match(await status(broken), /did not finish/);
    assert.deepEqual(readdirSync(folder), [path.basename(saved)]);
    await exporter.stop();
    webApp = await startWebApp(appFolder, port);
});

test('only its own page is heard', { timeout: 60_000 }, async () => {
    const own = await freePort(), folder = path.join(scratch, 'exports 3');
    const exporter = await startExporter(own, folder);
    const host = `localhost:${own}`;
    const send = (method, target, headers = {}, body = '', address = '127.0.0.1') => new Promise((resolve, reject) => {
        const call = request({ host: address, port: own, path: target, method, headers: { host, ...headers } }, response => {
            let text = '';
            response.on('data', data => { text += data; }).on('end', () => resolve({ status: response.statusCode, headers: response.headers, text }));
        });
        call.on('error', reject);
        call.end(body);
    });
    const page = await send('GET', '/scholarlens-export');
    const token = page.text.match(/export-token" content="([0-9a-f]{64})"/)[1];
    assert.equal(page.headers['cache-control'], 'no-store');
    assert.equal(page.headers['clear-site-data'], undefined);
    assert.equal((await send('GET', '/scholarlens-export', {}, '', '::1')).status, 200);
    assert.equal((await send('GET', '/scholarlens-export', { host: `evil.example:${own}` })).status, 403);
    // The web app must read these as “no copy on disk”.
    for (const [method, target] of [['GET', '/api/sync/state'], ['PUT', '/api/sync/documents'], ['GET', '/src/main.jsx']]) assert.equal((await send(method, target)).status, 410);

    const good = { origin: `http://${host}`, 'x-export-token': token };
    const start = (headers, body = '{"bytes":1}') => send('POST', '/scholarlens-export/start', headers, body);
    for (const headers of [{}, { ...good, origin: 'http://evil.example' }, { ...good, origin: `http://127.0.0.1:${own}` }, { origin: good.origin }, { ...good, 'x-export-token': 'x' }, { ...good, 'sec-fetch-site': 'cross-site' }]) {
        assert.equal((await start(headers)).status, 403);
    }
    assert.deepEqual(readdirSync(folder), []);
    assert.equal((await start(good, '{"bytes":1e18}')).status, 507);

    const begin = async () => JSON.parse((await start(good)).text).id;
    const file = (id, name, body, more = {}) => send('POST', `/scholarlens-export/file?${new URLSearchParams({ export: id, path: name })}`, { ...good, 'x-size': Buffer.byteLength(body), 'x-sha256': sha256(body), ...more }, body);
    for (const name of ['../evil', 'blobs/../../evil.bin', '/etc/evil', 'blobs/a/b.bin', 'blobs/.bin', 'manifest.json', 'blobs/é.bin']) assert.equal((await file(await begin(), name, 'x')).status, 400, name);
    assert.equal((await file(await begin(), 'blobs/a.bin', 'x', { 'x-size': 2 })).status, 422);
    assert.equal((await file(await begin(), 'blobs/a.bin', 'x', { 'x-sha256': sha256('y') })).status, 422);
    let id = await begin();
    assert.equal((await file(id, 'blobs/a.bin', 'x')).status, 200);
    assert.equal((await file(id, 'blobs/A.bin', 'x')).status, 409);
    assert.deepEqual(readdirSync(folder), [], 'a refused export leaves nothing');

    // Damage after the copy arrived is caught before the folder gets its name.
    const finish = (id, counts, files) => send('POST', `/scholarlens-export/finish?export=${id}`, good, JSON.stringify({ counts, files }));
    const documents = '{"a":{"name":"n"}}';
    const counts = count(JSON.parse(documents), {}, new Set(['a']));
    for (const damage of [true, false]) {
        id = await begin();
        for (const [name, body] of [['blobs/a.bin', 'x'], ['documents.json', documents], ['state.json', '{}']]) assert.equal((await file(id, name, body)).status, 200);
        const partial = path.join(folder, readdirSync(folder).find(name => name.endsWith('.incomplete')));
        if (damage) writeFileSync(path.join(partial, 'blobs/a.bin'), 'y');
        assert.equal(statSync(partial).mode & 0o077, 0);
        assert.equal((await finish(id, counts, 3)).status, damage ? 422 : 200);
    }
    assert.equal(readdirSync(folder).length, 1);
    await begin();
    assert.equal(readdirSync(folder).length, 2);
    await exporter.stop();
    assert.equal(readdirSync(folder).length, 1, 'stopping removes the unfinished folder');
});

test('it does not start when it should not', { timeout: 60_000 }, async () => {
    for (const address of ['::1', '127.0.0.1', '::']) {
        const server = createServer();
        await new Promise(resolve => server.listen(0, address, resolve));
        const refused = await startExporter(server.address().port, out);
        assert.equal(refused.code, 1, address);
        assert.match(refused.output, /in use/);
        server.close();
    }
    const free = await freePort();
    assert.match((await startExporter(free, out, '--host', '0.0.0.0')).output, /never offered/);
    assert.match((await startExporter('5173x', out)).output, /number/);
    const inside = path.join(REPOSITORY, 'native/build/exports');
    assert.match((await startExporter(free, inside)).output, /inside the ScholarLens repository/);
    assert.ok(!existsSync(inside));
    const locked = path.join(scratch, 'locked');
    mkdirSync(locked);
    chmodSync(locked, 0o500);
    assert.match((await startExporter(free, path.join(locked, 'x'))).output, /cannot be used/);
});
