#!/usr/bin/env node
// Copies a ScholarLens web library out of the browser and into a folder the Mac app can import. See README.md.
import { createHash, randomBytes, randomUUID, timingSafeEqual } from 'node:crypto';
import { createReadStream, lstatSync, mkdirSync, readFileSync, realpathSync, rmSync } from 'node:fs';
import { mkdir, open, readdir, readFile, rename, rm, statfs } from 'node:fs/promises';
import { createServer } from 'node:http';
import { connect } from 'node:net';
import { homedir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';
import { count, isFileName } from './library.js';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const REPOSITORY = path.resolve(HERE, '../../..');
const BASE = '/scholarlens-export';
const HOSTS = ['localhost', '127.0.0.1', '[::1]'];
const HELP = `Copies a ScholarLens web library out of the browser. It only reads the library.

Usage: node native/scripts/web-export/export.mjs [options]

  --port <number>   port the web app ran on (default 5173)
  --host <name>     address the web app was opened at: localhost, 127.0.0.1 or ::1 (default localhost)
  --out <folder>    where to put the exported folder (default ~/Documents/ScholarLens Exports)

Stop the web app first.`;

class Refusal extends Error {
    constructor(status, message) { super(message); this.status = status; }
}

const quit = message => { console.error(message); process.exit(1); };
const visible = value => String(value).replace(/[\p{Cc}\p{Cf}\u2028\u2029]/gu, ' ');

const { port, host, out } = readOptions();
const origin = name => new URL(`http://${name}:${port}`);
const allowedHosts = new Set(HOSTS.map(name => origin(name).host));
const token = randomBytes(32).toString('hex');
/** Exports under way, by id. */
const exports = new Map();

function readOptions() {
    let values;
    try {
        ({ values } = parseArgs({ options: {
            port: { type: 'string', default: '5173' },
            host: { type: 'string', default: 'localhost' },
            out: { type: 'string', default: path.join(homedir(), 'Documents', 'ScholarLens Exports') },
            help: { type: 'boolean', short: 'h' },
        } }));
    } catch (error) {
        quit(`${error.message}\n\n${HELP}`);
    }
    if (values.help) { console.log(HELP); process.exit(0); }
    const port = Number(values.port);
    if (!/^\d+$/.test(values.port) || port < 1 || port > 65535) quit('--port must be a number from 1 to 65535.');
    const host = values.host === '::1' ? '[::1]' : values.host;
    if (!HOSTS.includes(host)) quit('--host must be localhost, 127.0.0.1 or ::1. The page is never offered to other computers.');
    return { port, host, out: path.resolve(values.out) };
}

/** Where `folder` really is, following links, even if its last parts do not exist yet. */
function realLocation(folder) {
    try { return realpathSync.native(folder); } catch (error) {
        if (error.code !== 'ENOENT' || folder === path.dirname(folder)) throw error;
        return path.join(realLocation(path.dirname(folder)), path.basename(folder));
    }
}

function prepareFolder() {
    try {
        const inside = path.relative(realpathSync.native(REPOSITORY), realLocation(out));
        if (inside === '' || (!inside.startsWith('..' + path.sep) && inside !== '..' && !path.isAbsolute(inside))) {
            quit('--out is inside the ScholarLens repository, where your papers could be committed by accident. Choose another folder.');
        }
        mkdirSync(out, { recursive: true });
    } catch (error) {
        quit(`The folder “${out}” cannot be used: ${error.message}\nChoose another with --out, or allow Terminal to use it in System Settings, Privacy & Security, Files and Folders.`);
    }
}

// MARK: Exports

const pad = number => String(number).padStart(2, '0');
function timestamp(date) {
    return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${pad(date.getHours())}.${pad(date.getMinutes())}.${pad(date.getSeconds())}`;
}

function exists(file) {
    try { lstatSync(file); return true; } catch (error) {
        if (error.code === 'ENOENT') return false;
        throw error;
    }
}

async function start({ bytes }) {
    const disk = await statfs(out);
    if (!(bytes >= 0)) throw new Refusal(400, 'The size of the library is missing.');
    if (bytes * 1.05 + 5e7 > disk.bavail * disk.bsize) throw new Refusal(507, 'There is not enough free space on the disk.');

    const startedAt = new Date();
    const name = `ScholarLens library ${timestamp(startedAt)}`;
    for (let attempt = 1; ; attempt++) {
        const final = path.join(out, attempt === 1 ? name : `${name} (${attempt})`);
        const partial = `${final}.incomplete`;
        if (exists(final)) continue;
        try { await mkdir(partial, { mode: 0o700 }); } catch (error) {
            if (error.code === 'EEXIST') continue;
            throw error;
        }
        const id = randomUUID();
        exports.set(id, { startedAt, final, partial, files: new Map(), claimed: new Set() });
        await mkdir(path.join(partial, 'blobs'), { mode: 0o700 });
        return { id };
    }
}

function find(id) {
    const found = exports.get(id);
    if (!found) throw new Refusal(404, 'This export has ended. Start it again.');
    return found;
}

async function abandon(id) {
    const found = exports.get(id);
    if (!found) return;
    exports.delete(id);
    await rm(found.partial, { recursive: true, force: true });
}

async function receive(current, name, request) {
    const size = Number(request.headers['x-size']), sha256 = request.headers['x-sha256'];
    if (!isFileName(name)) throw new Refusal(400, 'That file name is not allowed.');
    if (!Number.isSafeInteger(size) || size < 0 || !/^[0-9a-f]{64}$/.test(sha256)) throw new Refusal(400, 'The size or checksum is missing.');
    // Names that differ only by case are one file on most Macs.
    if (current.claimed.has(name.toLowerCase())) throw new Refusal(409, 'That file was already sent.');
    current.claimed.add(name.toLowerCase());

    const hash = createHash('sha256');
    let written = 0;
    const file = await open(path.join(current.partial, name), 'wx', 0o600);
    try {
        for await (const chunk of request) {
            written += chunk.length;
            if (written > size) throw new Refusal(422, 'More bytes arrived than the browser announced.');
            hash.update(chunk);
            await file.writeFile(chunk);
        }
        await file.sync();
    } finally {
        await file.close();
    }
    if (written !== size || hash.digest('hex') !== sha256) throw new Refusal(422, 'The copy does not match the browser’s.');
    current.files.set(name, { size, sha256 });
    return {};
}

async function digest(file) {
    const hash = createHash('sha256');
    let size = 0;
    for await (const chunk of createReadStream(file, { highWaterMark: 1 << 20 })) {
        hash.update(chunk);
        size += chunk.length;
    }
    return { size, sha256: hash.digest('hex') };
}

/** Checks what is on disk, not what was sent, then gives the folder its final name. */
async function finish(id, report) {
    const current = find(id);
    const { partial, final, files } = current;
    const different = message => new Refusal(422, `The copy did not pass its check: ${message}`);

    const onDisk = (await readdir(partial, { recursive: true, withFileTypes: true }))
        .filter(entry => !entry.isDirectory())
        .map(entry => path.relative(partial, path.join(entry.parentPath, entry.name)));
    if (onDisk.length !== files.size || files.size !== report.files || !onDisk.every(name => files.has(name))) {
        throw different('the number of files is not the same.');
    }
    if (!files.has('documents.json') || !files.has('state.json')) throw different('a file is missing.');
    for (const [name, expected] of files) {
        const actual = await digest(path.join(partial, name));
        if (actual.size !== expected.size || actual.sha256 !== expected.sha256) throw different(`${name} is not the same.`);
    }

    const [documents, state] = await Promise.all(['documents.json', 'state.json'].map(async name => JSON.parse(await readFile(path.join(partial, name), 'utf8'))));
    const withFile = new Set([...files.keys()].filter(name => name.startsWith('blobs/')).map(name => name.slice(6, -4)));
    const counts = count(documents, state, withFile);
    if (counts.documentsWithFile !== withFile.size) throw different('a file belongs to no document.');
    for (const [key, value] of Object.entries(counts)) {
        if (report.counts?.[key] !== value) throw different(`the number of ${key} is not the same.`);
    }
    const withoutFile = Object.keys(documents).filter(document => !withFile.has(document));
    const told = new Set((report.withoutContents ?? []).map(item => item.id));
    if (told.size !== withoutFile.length || !withoutFile.every(document => told.has(document))) throw different('a document is missing without a reason.');
    const hasKey = state.settings != null && 'geminiApiKey' in state.settings;
    if (hasKey !== (report.includesGeminiKey === true)) throw different('the Gemini key was not handled as asked.');

    const manifest = {
        createdAt: current.startedAt.toISOString(),
        origin: report.origin,
        counts,
        includesGeminiKey: hasKey,
        withoutContents: report.withoutContents ?? [],
        emptyFiles: report.emptyFiles ?? [],
        recovered: report.recovered ?? [],
        renamed: report.renamed ?? [],
        repairedText: report.repairedText ?? 0,
        files: Object.fromEntries(files),
    };
    const file = await open(path.join(partial, 'manifest.json'), 'wx', 0o600);
    try {
        await file.writeFile(JSON.stringify(manifest, null, 2) + '\n');
        await file.sync();
    } finally {
        await file.close();
    }
    // Renaming would silently replace an empty folder.
    if (!exports.has(id)) throw new Refusal(404, 'This export has ended. Start it again.');
    if (exists(final)) throw new Refusal(409, `“${path.basename(final)}” already exists.`);
    await rename(partial, final);
    exports.delete(id);
    announce(final, manifest);
    return { folder: final, counts };
}

function announce(folder, { counts, withoutContents, emptyFiles, recovered, renamed, repairedText, includesGeminiKey }) {
    console.log(`
Export finished and checked: ${folder}

  Projects                     ${counts.projects}
  Documents                    ${counts.documents}
    with their contents        ${counts.documentsWithFile}
    without contents           ${withoutContents.length}
  Notes and highlights         ${counts.annotations}
  Chats                        ${counts.chats} (${counts.chatMessages} messages)
  Tutor sessions               ${counts.tutorSessions}
  Reading positions            ${counts.readingPositions}
  Gemini key                   ${includesGeminiKey ? 'included, as plain text' : 'left out'}`);
    const listed = (title, items) => {
        if (items.length) console.log(`\n${title}\n${items.map(item => `  - ${visible(item.name)}${item.reason ? `: ${visible(item.reason)}` : ''}`).join('\n')}`);
    };
    listed('The browser had no contents for these documents, so the Mac app cannot import them:', withoutContents);
    listed('Stored as empty files:', emptyFiles);
    listed('Contents taken from an older copy in the browser:', recovered);
    listed('Given a new id, because the old one cannot be a file name:', renamed);
    if (repairedText) console.log(`\n${repairedText} texts contained half a character, now saved as \uFFFD.`);
    console.log('\nImport the folder in the Mac app, then press Control-C here.');
}

// MARK: Server

const page = readFileSync(path.join(HERE, 'page.html'), 'utf8');
const escapeHTML = value => value.replace(/[&<>"]/g, character => `&#${character.charCodeAt(0)};`);
const PAGES = {
    [BASE]: ['text/html', page.replace('{{TOKEN}}', () => token).replace('{{FOLDER}}', () => escapeHTML(out))],
    ...Object.fromEntries([['page.css', 'text/css'], ['page.js', 'text/javascript'], ['library.js', 'text/javascript']]
        .map(([name, type]) => [`${BASE}/${name}`, [type, readFileSync(path.join(HERE, name), 'utf8')]])),
};
const HEADERS = {
    'Cache-Control': 'no-store',
    'Content-Security-Policy': "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
    'Cross-Origin-Resource-Policy': 'same-origin',
    'Cross-Origin-Opener-Policy': 'same-origin',
    'Referrer-Policy': 'no-referrer',
    'X-Content-Type-Options': 'nosniff',
};

function reply(response, status, type, body, headers = {}) {
    if (response.destroyed || response.headersSent) return;
    response.writeHead(status, { ...HEADERS, 'Content-Type': `${type}; charset=utf-8`, ...headers });
    response.end(body);
}

async function readJSON(request) {
    const chunks = [];
    let length = 0;
    for await (const chunk of request) {
        length += chunk.length;
        if (length > 1e8) throw new Refusal(413, 'The request is too large.');
        chunks.push(chunk);
    }
    let value;
    try { value = JSON.parse(Buffer.concat(chunks).toString('utf8')); } catch { /* reported below */ }
    if (typeof value !== 'object' || value === null) throw new Refusal(400, 'The request could not be read.');
    return value;
}

function checkSender({ headers }) {
    const sent = Buffer.from(String(headers['x-export-token'] ?? '')), expected = Buffer.from(token);
    const isOwnPage = headers.origin === `http://${headers.host}` && (headers['sec-fetch-site'] ?? 'same-origin') === 'same-origin';
    if (!isOwnPage || sent.length !== expected.length || !timingSafeEqual(sent, expected)) {
        throw new Refusal(403, 'This request did not come from the export page. Reload the page and try again.');
    }
}

async function handle(request, response) {
    // A foreign name that points at this Mac must not reach the page or its token.
    if (!allowedHosts.has(request.headers.host)) return reply(response, 403, 'text/plain', 'Forbidden');
    const url = new URL(request.url, `http://${request.headers.host}`);

    if (request.method === 'GET' || request.method === 'HEAD') {
        if (Object.hasOwn(PAGES, url.pathname)) return reply(response, 200, ...PAGES[url.pathname]);
        // Any address of the web app leads here, so a tab left open cannot start it again.
        if (request.headers['sec-fetch-dest'] === 'document' || url.pathname === '/') return reply(response, 302, 'text/plain', '', { Location: BASE });
    }
    // Not 404: the web app takes that for a working, empty copy on disk.
    if (request.method !== 'POST' || !url.pathname.startsWith(`${BASE}/`)) return reply(response, 410, 'text/plain', 'The web app is not running.');

    const id = url.searchParams.get('export');
    let isOwn = false;
    try {
        checkSender(request);
        isOwn = true;
        let answer;
        switch (url.pathname.slice(BASE.length + 1)) {
        case 'start': answer = await start(await readJSON(request)); break;
        case 'file': answer = await receive(find(id), url.searchParams.get('path'), request); break;
        case 'finish': answer = await finish(id, { ...await readJSON(request), origin: request.headers.origin }); break;
        case 'abandon': await abandon(id); answer = {}; break;
        default: throw new Refusal(404, 'Not found.');
        }
        reply(response, 200, 'application/json', JSON.stringify(answer));
    } catch (error) {
        if (isOwn) await abandon(id).catch(() => {});
        if (!(error instanceof Refusal) && error.code !== 'ECONNRESET') console.error(`The export stopped: ${error.message}`);
        reply(response, error.status ?? 500, 'application/json', JSON.stringify({ error: error.message }), { Connection: 'close' });
    }
}

/** True when anything answers, including a server on all addresses, which would not stop us from taking the port. */
const isTaken = address => new Promise(resolve => {
    const socket = connect({ host: address, port });
    const answer = value => { socket.destroy(); resolve(value); };
    socket.once('connect', () => answer(true));
    socket.once('error', () => answer(false));
    socket.setTimeout(2000, () => answer(true));
});

const listen = address => new Promise((resolve, reject) => {
    const server = createServer((request, response) => {
        handle(request, response).catch(error => {
            console.error(error.message);
            response.destroy();
        });
    });
    // A large paper may take longer than the default five minutes.
    server.requestTimeout = 0;
    server.once('error', reject);
    server.listen({ host: address, port, exclusive: true, ipv6Only: true }, () => resolve(server));
});

const taken = `Port ${port} is in use, probably by the web app. Stop it (Control-C where “npm run dev” runs) and start this again.
It must stay stopped: once its copy on disk is incomplete, loading it can replace your stored papers with empty ones.`;

// Both loopback addresses, always: a browser may turn “localhost” into either, and must not find the web app on the other.
const addresses = ['127.0.0.1', '::1'];
if ((await Promise.all(addresses.map(isTaken))).includes(true)) quit(taken);
prepareFolder();
for (const address of addresses) {
    try { await listen(address); } catch (error) {
        if (error.code === 'EADDRNOTAVAIL' && address === '::1') continue;
        quit(error.code === 'EADDRINUSE' ? taken : `Port ${port} could not be opened: ${error.message}`);
    }
}

process.on('exit', () => {
    for (const { partial } of exports.values()) rmSync(partial, { recursive: true, force: true });
});
for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(signal, () => process.exit(0));

console.log(`Open this page in the browser where you used ScholarLens:

  ${origin(host).origin}${BASE}

Exports go to: ${out}
Keep the web app stopped. Press Control-C to quit.`);
