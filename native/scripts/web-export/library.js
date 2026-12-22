// Turns the web app's stored values into the files `WebLibraryImporter` reads. Runs in the browser and in Node, and
// never touches storage itself.

export const DATABASE = 'keyval-store';
export const STORE = 'keyval';
/** Everything the web app has ever stored. `pdfs` is what `documents` was called before. */
export const KEYS = ['documents', 'pdfs', 'projects', 'chats', 'marginalia', 'tutorSessions', 'readingPositions', 'settings'];

const MAPS = KEYS.filter(key => key !== 'settings');
const SAFE_ID = /^[A-Za-z0-9_-]{1,200}$/;
const FILE_NAME = /^(documents\.json|state\.json|blobs\/[A-Za-z0-9_-]{1,200}\.bin)$/;

export const isFileName = name => typeof name === 'string' && FILE_NAME.test(name);
export const blobName = id => `blobs/${id}.bin`;

const isObject = value => typeof value === 'object' && value !== null && !Array.isArray(value);
const list = value => (Array.isArray(value) ? value : []);
const text = value => (typeof value === 'string' ? value : '');

/**
 * @param raw    values by key, as read from the browser
 * @param options `includeKey`: keep the Gemini key. `includeOlder`: add papers found only in the old `pdfs` storage.
 * @returns `documents` and `state` to write as JSON, `files` with the original bytes, and what to tell the person.
 */
export function convert(raw, { includeKey = false, includeOlder = true } = {}) {
    for (const key of MAPS) {
        if (raw[key] && Object.prototype.toString.call(raw[key]) !== '[object Object]') {
            throw new Error(`The stored “${key}” are in a form this tool does not know.`);
        }
    }
    const repaired = { count: 0 };
    const older = raw.pdfs || {};
    // The web app reads `pdfs` only until `documents` exists, and calls everything in it a PDF.
    const records = Object.entries(raw.documents || {});
    const known = new Set(records.map(([id]) => id));
    const onlyOlder = Object.entries(older).filter(([id]) => !known.has(id));
    const olderRemoved = raw.documents ? onlyOlder.length : 0;
    if (!raw.documents || includeOlder) {
        for (const [id, record] of onlyOlder) records.push([id, isObject(record) ? { ...record, type: 'pdf' } : record]);
    }

    const newID = safeIDs(records.map(([id]) => id));
    const documents = Object.create(null);
    const files = [], missing = [], empty = [], recovered = [];
    for (const [id, record] of records) {
        const safe = newID.get(id);
        const name = (isObject(record) && text(record.name)) || 'Untitled';
        if (!isObject(record)) {
            documents[safe] = clean(record, repaired) ?? null;
            missing.push({ id: safe, name, reason: 'Its record is damaged.' });
            continue;
        }
        const { blob, dirHandle, ...details } = record;
        if (details.id === id) details.id = safe;
        documents[safe] = clean(details, repaired);

        let contents = asBlob(blob);
        if (!contents && Object.hasOwn(older, id) && asBlob(older[id]?.blob)) {
            contents = asBlob(older[id].blob);
            if (raw.documents && known.has(id)) recovered.push({ id: safe, name });
        }
        if (!contents) {
            missing.push({ id: safe, name, reason: blob ? 'Its contents are in an unknown form.' : 'The browser has no contents for it.' });
            continue;
        }
        if (contents.size === 0) empty.push({ id: safe, name });
        files.push({ id: safe, name, blob: contents });
    }

    const state = Object.create(null);
    state.projects = clean(raw.projects || {}, repaired);
    for (const key of ['chats', 'marginalia', 'tutorSessions', 'readingPositions']) {
        state[key] = Object.create(null);
        for (const [id, value] of Object.entries(raw[key] || {})) {
            state[key][wellFormed(newID.get(id) ?? id, repaired)] = clean(value, repaired) ?? null;
        }
    }
    const hasKey = text(raw.settings?.geminiApiKey).trim() !== '';
    if (isObject(raw.settings)) {
        const { geminiApiKey, ...settings } = raw.settings;
        state.settings = clean(includeKey && hasKey ? raw.settings : settings, repaired);
    }

    return {
        documents, state, files, missing, empty, recovered, olderRemoved, hasKey,
        renamed: [...newID].filter(([id, safe]) => id !== safe).map(([, safe]) => ({ id: safe, name: text(documents[safe]?.name) || 'Untitled' })),
        repairedText: repaired.count,
        counts: count(documents, state, new Set(files.map(file => file.id))),
    };
}

/** Counted the way `WebImportReport` counts, so an export can be compared with its import. */
export function count(documents, state, withFile) {
    const chats = Object.values(state.chats ?? {}).map(list).filter(messages => messages.length > 0);
    return {
        projects: Object.keys(state.projects ?? {}).length,
        documents: Object.keys(documents).length,
        documentsWithFile: Object.keys(documents).filter(id => withFile.has(id)).length,
        annotations: Object.values(state.marginalia ?? {}).reduce((sum, items) => sum + list(items).length, 0),
        chats: chats.length,
        chatMessages: chats.reduce((sum, messages) => sum + messages.length, 0),
        // “New session” in the web app stores a blank one.
        tutorSessions: Object.values(state.tutorSessions ?? {})
            .filter(session => session && (session.scope || list(session.messages).length || list(session.chunks).length)).length,
        readingPositions: Object.keys(state.readingPositions ?? {}).length,
    };
}

/** Ids become file names. Any that cannot, or that differ from another only by case, get a new one that is the same every time. */
function safeIDs(ids) {
    const result = new Map(), used = new Set();
    const claim = (id, safe) => { result.set(id, safe); used.add(safe.toLowerCase()); };
    for (const id of ids) if (SAFE_ID.test(id) && !used.has(id.toLowerCase())) claim(id, id);
    for (const id of ids) {
        if (result.has(id)) continue;
        let safe = 'doc-' + sha256(new TextEncoder().encode(id)).slice(0, 32);
        while (used.has(safe)) safe += '-2';
        claim(id, safe);
    }
    return new Map(ids.map(id => [id, result.get(id)]));
}

function asBlob(value) {
    if (value instanceof Blob) return value;
    if (value instanceof ArrayBuffer || ArrayBuffer.isView(value)) return new Blob([value]);
    return null;
}

/** Half a character, left where the web app cut a text in the middle of an emoji, makes the whole file unreadable in Swift. */
function wellFormed(value, repaired) {
    const fixed = value.replace(/\p{Surrogate}/gu, '\uFFFD');
    if (fixed !== value) repaired.count += 1;
    return fixed;
}

/** A copy that JSON can hold. Folder handles are dropped, as the web app's own copy on disk does. */
function clean(value, repaired, depth = 0) {
    if (depth > 200) throw new Error('A stored record is nested too deeply to export.');
    if (typeof value === 'string') return wellFormed(value, repaired);
    if (typeof value === 'bigint') return String(value);
    if (typeof value !== 'object' || value === null) return value;
    if (value instanceof Date) return value.getTime();
    if (Array.isArray(value)) return Array.from(value, item => clean(item, repaired, depth + 1));
    if (Object.prototype.toString.call(value) !== '[object Object]') return undefined;
    const copy = Object.create(null);
    for (const [key, item] of Object.entries(value)) copy[wellFormed(key, repaired)] = clean(item, repaired, depth + 1);
    return copy;
}

/** One record at a time, because a whole library can be longer than the longest string a browser allows. */
export function jsonBlob(object) {
    const parts = ['{'];
    for (const [key, value] of Object.entries(object)) {
        const json = JSON.stringify(value);
        if (json !== undefined) parts.push(parts.length > 1 ? ',\n' : '\n', JSON.stringify(key), ':', json);
    }
    return new Blob([...parts, '\n}\n']);
}

// SHA-256 in pieces: the browser's own can only hash a file that is entirely in memory.

const firstPrimes = Array.from({ length: 312 }, (_, n) => n).filter(n => n > 1 && !Array.from({ length: n }, (_, d) => d).some(d => d > 1 && n % d === 0));
const fraction = (value, root) => {
    // The first 32 bits of the fractional part of a root, worked out exactly.
    const target = BigInt(value) << BigInt(32 * root);
    let low = 0n, high = 1n << 40n;
    while (high - low > 1n) {
        const middle = (low + high) >> 1n;
        if (middle ** BigInt(root) <= target) low = middle; else high = middle;
    }
    return Number(BigInt.asUintN(32, low)) | 0;
};
const K = Int32Array.from(firstPrimes.slice(0, 64), prime => fraction(prime, 3));
const INITIAL = Int32Array.from(firstPrimes.slice(0, 8), prime => fraction(prime, 2));

export class Sha256 {
    #hash = INITIAL.slice();
    #words = new Int32Array(64);
    #block = new Uint8Array(64);
    #used = 0;
    #length = 0;

    update(bytes) {
        this.#length += bytes.length;
        let start = 0;
        if (this.#used > 0) {
            start = Math.min(64 - this.#used, bytes.length);
            this.#block.set(bytes.subarray(0, start), this.#used);
            this.#used += start;
            if (this.#used < 64) return this;
            this.#compress(this.#block, 0);
            this.#used = 0;
        }
        for (; start + 64 <= bytes.length; start += 64) this.#compress(bytes, start);
        this.#block.set(bytes.subarray(start));
        this.#used = bytes.length - start;
        return this;
    }

    hex() {
        const length = this.#length;
        const padding = new Uint8Array((this.#used < 56 ? 64 : 128) - this.#used);
        padding[0] = 0x80;
        const view = new DataView(padding.buffer);
        view.setUint32(padding.length - 8, Math.floor(length / 0x20000000));
        view.setUint32(padding.length - 4, (length % 0x20000000) * 8);
        this.update(padding);
        return Array.from(this.#hash, word => (word >>> 0).toString(16).padStart(8, '0')).join('');
    }

    #compress(bytes, offset) {
        const w = this.#words, hash = this.#hash;
        for (let i = 0; i < 16; i++, offset += 4) {
            w[i] = (bytes[offset] << 24) | (bytes[offset + 1] << 16) | (bytes[offset + 2] << 8) | bytes[offset + 3];
        }
        for (let i = 16; i < 64; i++) {
            const x = w[i - 15], y = w[i - 2];
            const s0 = ((x >>> 7) | (x << 25)) ^ ((x >>> 18) | (x << 14)) ^ (x >>> 3);
            const s1 = ((y >>> 17) | (y << 15)) ^ ((y >>> 19) | (y << 13)) ^ (y >>> 10);
            w[i] = (w[i - 16] + s0 + w[i - 7] + s1) | 0;
        }
        let a = hash[0], b = hash[1], c = hash[2], d = hash[3], e = hash[4], f = hash[5], g = hash[6], h = hash[7];
        for (let i = 0; i < 64; i++) {
            const s1 = ((e >>> 6) | (e << 26)) ^ ((e >>> 11) | (e << 21)) ^ ((e >>> 25) | (e << 7));
            const t1 = (h + s1 + ((e & f) ^ (~e & g)) + K[i] + w[i]) | 0;
            const s0 = ((a >>> 2) | (a << 30)) ^ ((a >>> 13) | (a << 19)) ^ ((a >>> 22) | (a << 10));
            const t2 = (s0 + ((a & b) ^ (a & c) ^ (b & c))) | 0;
            h = g; g = f; f = e; e = (d + t1) | 0; d = c; c = b; b = a; a = (t1 + t2) | 0;
        }
        hash[0] += a; hash[1] += b; hash[2] += c; hash[3] += d; hash[4] += e; hash[5] += f; hash[6] += g; hash[7] += h;
    }
}

const sha256 = bytes => new Sha256().update(bytes).hex();
