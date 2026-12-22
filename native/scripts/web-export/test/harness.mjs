// A throwaway Chrome, a scratch copy of the web app, and the export script, for tests. No dependencies.
import { execFileSync, spawn } from 'node:child_process';
import { cpSync, existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const REPOSITORY = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../../..');
const CHROME = process.env.CHROME ?? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const running = new Set();
process.on('exit', () => running.forEach(child => child.kill('SIGKILL')));

export const temporaryFolder = () => mkdtempSync(path.join(process.env.SCRATCH ?? tmpdir(), 'web-export-'));

export const freePort = () => new Promise(resolve => {
    const server = createServer().listen(0, '127.0.0.1', () => {
        const { port } = server.address();
        server.close(() => resolve(port));
    });
});

export async function until(check, what, timeout = 60_000) {
    for (const end = Date.now() + timeout; Date.now() < end; await new Promise(resolve => setTimeout(resolve, 100))) {
        const value = await check();
        if (value) return value;
    }
    throw new Error(`Timed out waiting for ${what}`);
}

export function run(command, args, options = {}) {
    const child = spawn(command, args, { stdio: ['ignore', 'pipe', 'pipe'], ...options });
    running.add(child);
    const process = {
        output: '',
        exited: new Promise(resolve => child.once('exit', code => { running.delete(child); resolve(code); })),
        stop: signal => { child.kill(signal ?? 'SIGTERM'); return process.exited; },
    };
    for (const stream of [child.stdout, child.stderr]) stream.on('data', data => { process.output += data; });
    return process;
}

/** The real web app, in a folder of its own. `revision` takes its source from an older commit. */
export function copyWebApp(folder, revision) {
    const modules = process.env.NODE_MODULES ?? path.join(REPOSITORY, 'node_modules');
    if (!existsSync(modules)) throw new Error('Set NODE_MODULES to the web app’s node_modules.');
    for (const name of ['src', 'public', 'index.html', 'package.json', 'vite.config.js']) {
        if (!revision) cpSync(path.join(REPOSITORY, name), path.join(folder, name), { recursive: true });
    }
    if (revision) {
        const archive = execFileSync('git', ['archive', revision, 'src', 'public', 'index.html', 'package.json', 'vite.config.js'], { cwd: REPOSITORY, maxBuffer: 1e9 });
        execFileSync('tar', ['x', '-C', folder], { input: archive });
    }
    // A clone, not a link: Vite writes a cache into node_modules.
    execFileSync('cp', ['-Rc', modules, path.join(folder, 'node_modules')]);
}

export async function startWebApp(folder, port) {
    const vite = run(process.execPath, ['node_modules/vite/bin/vite.js', '--port', port, '--strictPort'], { cwd: folder });
    await until(() => vite.output.includes('ready in'), `the web app\n${vite.output}`);
    return vite;
}

export async function startExporter(port, out, ...more) {
    const exporter = run(process.execPath, [path.join(REPOSITORY, 'native/scripts/web-export/export.mjs'), '--port', port, '--out', out, ...more]);
    const code = await Promise.race([exporter.exited, until(() => exporter.output.includes('Control-C to quit'), 'the export script').then(() => null)]);
    return Object.assign(exporter, { code });
}

/** Headless, with a profile that is deleted afterwards. Never the person's own browser. */
export async function startChrome() {
    const profile = temporaryFolder();
    const chrome = run(CHROME, ['--headless=new', `--user-data-dir=${profile}`, '--remote-debugging-port=0', '--no-first-run',
        '--no-default-browser-check', '--use-mock-keychain', '--password-store=basic', '--disable-extensions', '--disable-sync', 'about:blank']);
    const active = path.join(profile, 'DevToolsActivePort');
    await until(() => existsSync(active) && readFileSync(active, 'utf8').includes('\n/'), 'Chrome');
    const [port, address] = readFileSync(active, 'utf8').split('\n');
    const socket = new WebSocket(`ws://127.0.0.1:${port}${address}`);
    await new Promise((resolve, reject) => { socket.onopen = resolve; socket.onerror = reject; });

    let next = 0;
    const waiting = new Map(), listeners = new Set();
    socket.onmessage = ({ data }) => {
        const message = JSON.parse(data);
        if (!message.id) return listeners.forEach(listener => listener(message));
        const { resolve, reject } = waiting.get(message.id);
        waiting.delete(message.id);
        if (message.error) reject(new Error(message.error.message)); else resolve(message.result);
    };
    const send = (method, params = {}, sessionId) => new Promise((resolve, reject) => {
        waiting.set(++next, { resolve, reject });
        socket.send(JSON.stringify({ id: next, method, params, sessionId }));
    });

    async function openPage({ script, context } = {}) {
        const { targetId } = await send('Target.createTarget', { url: 'about:blank', browserContextId: context });
        const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
        const call = (method, params) => send(method, params, sessionId);
        const page = { problems: [], call, requests: [] };
        listeners.add(({ method, params, sessionId: from }) => {
            if (from !== sessionId) return;
            if (method === 'Runtime.exceptionThrown') page.problems.push(params.exceptionDetails.exception?.description ?? params.exceptionDetails.text);
            if (method === 'Network.requestWillBeSent') page.requests.push(params.request.url);
            if (method === 'Page.javascriptDialogOpening') call('Page.handleJavaScriptDialog', { accept: true });
        });
        await Promise.all([call('Page.enable'), call('Runtime.enable'), call('DOM.enable'), call('Network.enable')]);
        if (script) await call('Page.addScriptToEvaluateOnNewDocument', { source: script });
        page.go = async url => {
            await page.evaluate(() => { globalThis.isOldPage = true; });
            const { errorText } = await call('Page.navigate', { url });
            if (errorText) throw new Error(`${url}: ${errorText}`);
            await until(() => page.evaluate(() => !globalThis.isOldPage && document.readyState === 'complete').catch(() => false), url);
        };
        /** Runs a function in the page. Its arguments and result travel as JSON. */
        page.evaluate = async (body, ...args) => {
            const { result, exceptionDetails } = await call('Runtime.evaluate', {
                expression: `(${body})(...${JSON.stringify(args)})`, awaitPromise: true, returnByValue: true, userGesture: true,
            });
            if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text);
            return result.value;
        };
        page.attach = async (selector, files) => {
            const { root } = await call('DOM.getDocument');
            const { nodeId } = await call('DOM.querySelector', { nodeId: root.nodeId, selector });
            await call('DOM.setFileInputFiles', { nodeId, files });
        };
        page.screenshot = async () => Buffer.from((await call('Page.captureScreenshot', { captureBeyondViewport: true })).data, 'base64');
        page.close = () => send('Target.closeTarget', { targetId });
        return page;
    }

    return {
        profile, openPage,
        newContext: async () => (await send('Target.createBrowserContext')).browserContextId,
        stop: async () => {
            await Promise.race([send('Browser.close').catch(() => {}), chrome.exited]);
            await Promise.race([chrome.exited, new Promise(resolve => setTimeout(resolve, 5000))]);
            await chrome.stop('SIGKILL');
            rmSync(profile, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
        },
    };
}

/** Everything in the origin's databases as text, with a checksum for every file. Runs in the page, and only reads. */
export async function fingerprint() {
    const hex = async bytes => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', bytes)), byte => byte.toString(16).padStart(2, '0')).join('');
    const describe = async value => {
        if (value instanceof Blob) return { $: value.constructor.name, type: value.type, size: value.size, sha256: await hex(await value.arrayBuffer()) };
        if (value instanceof ArrayBuffer || ArrayBuffer.isView(value)) return { $: value.constructor.name, sha256: await hex(value) };
        if (value instanceof FileSystemHandle) return { $: value.constructor.name, name: value.name };
        if (value instanceof Date) return { $: 'Date', time: value.getTime() };
        if (value === undefined || typeof value === 'bigint' || Number.isNaN(value)) return { $: typeof value, text: String(value) };
        if (Array.isArray(value)) return Promise.all(value.map(describe));
        if (typeof value === 'object' && value !== null) return { $: 'Object', entries: await Promise.all(Object.entries(value).map(async ([key, item]) => [key, await describe(item)])) };
        return value;
    };
    const result = [];
    for (const { name, version } of await indexedDB.databases()) {
        const db = await new Promise((resolve, reject) => {
            const request = indexedDB.open(name);
            request.onsuccess = () => resolve(request.result);
            request.onerror = () => reject(request.error);
        });
        for (const store of db.objectStoreNames) {
            const read = method => new Promise((resolve, reject) => {
                const request = db.transaction(store, 'readonly').objectStore(store)[method]();
                request.onsuccess = () => resolve(request.result);
                request.onerror = () => reject(request.error);
            });
            result.push({ name, version, store, keys: await read('getAllKeys'), values: await describe(await read('getAll')) });
        }
        if (db.objectStoreNames.length === 0) result.push({ name, version });
        db.close();
    }
    return JSON.stringify(result);
}
