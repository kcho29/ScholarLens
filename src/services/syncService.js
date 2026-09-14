/**
 * Sync Service — HTTP client for the filesystem sync API (Vite dev server).
 * All methods fail silently so the app degrades gracefully to IndexedDB-only.
 */

let _available = null; // null = unchecked, true/false after first probe

/**
 * Check whether the sync server is reachable. Result is cached for the session.
 */
export async function isAvailable() {
    if (_available !== null) return _available;
    try {
        const res = await fetch('/api/sync/state', { method: 'GET' });
        // 200 or 404 both mean the server is running
        _available = res.ok || res.status === 404;
    } catch {
        _available = false;
    }
    return _available;
}

// --- State (projects, chats, marginalia, tutorSessions, readingPositions, settings) ---

export async function fetchState() {
    if (!(await isAvailable())) return null;
    try {
        const res = await fetch('/api/sync/state');
        if (!res.ok) return null;
        return await res.json();
    } catch (e) {
        console.warn('[sync] fetchState failed:', e.message);
        return null;
    }
}

let _pushStateTimer = null;

export function pushState(state) {
    if (!_available) return;
    clearTimeout(_pushStateTimer);
    _pushStateTimer = setTimeout(async () => {
        try {
            await fetch('/api/sync/state', {
                method: 'PUT',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify(state),
            });
        } catch (e) {
            console.warn('[sync] pushState failed:', e.message);
        }
    }, 1000);
}

/** Push state immediately (no debounce). Used during document add/remove. */
export async function pushStateNow(state) {
    if (!_available) return;
    try {
        await fetch('/api/sync/state', {
            method: 'PUT',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify(state),
        });
    } catch (e) {
        console.warn('[sync] pushStateNow failed:', e.message);
    }
}

// --- Documents metadata ---

export async function fetchDocuments() {
    if (!(await isAvailable())) return null;
    try {
        const res = await fetch('/api/sync/documents');
        if (!res.ok) return null;
        return await res.json();
    } catch (e) {
        console.warn('[sync] fetchDocuments failed:', e.message);
        return null;
    }
}

let _pushDocsTimer = null;

export function pushDocuments(docs) {
    if (!_available) return;
    clearTimeout(_pushDocsTimer);
    _pushDocsTimer = setTimeout(async () => {
        try {
            // Strip blobs and non-serializable fields before sending metadata
            const metadata = {};
            for (const [id, doc] of Object.entries(docs)) {
                const { blob, dirHandle, ...meta } = doc;
                metadata[id] = meta;
            }
            await fetch('/api/sync/documents', {
                method: 'PUT',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify(metadata),
            });
        } catch (e) {
            console.warn('[sync] pushDocuments failed:', e.message);
        }
    }, 1000);
}

/** Push documents metadata immediately (no debounce). */
export async function pushDocumentsNow(docs) {
    if (!_available) return;
    try {
        const metadata = {};
        for (const [id, doc] of Object.entries(docs)) {
            const { blob, dirHandle, ...meta } = doc;
            metadata[id] = meta;
        }
        await fetch('/api/sync/documents', {
            method: 'PUT',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify(metadata),
        });
    } catch (e) {
        console.warn('[sync] pushDocumentsNow failed:', e.message);
    }
}

// --- Blobs ---

export async function fetchBlob(docId) {
    if (!(await isAvailable())) return null;
    try {
        const res = await fetch(`/api/sync/blob/${docId}`);
        if (!res.ok) return null;
        return await res.blob();
    } catch (e) {
        console.warn(`[sync] fetchBlob(${docId}) failed:`, e.message);
        return null;
    }
}

export async function pushBlob(docId, blob) {
    if (!_available) return;
    try {
        await fetch(`/api/sync/blob/${docId}`, {
            method: 'PUT',
            headers: { 'Content-Type': 'application/octet-stream' },
            body: blob,
        });
    } catch (e) {
        console.warn(`[sync] pushBlob(${docId}) failed:`, e.message);
    }
}

export async function deleteBlob(docId) {
    if (!_available) return;
    try {
        await fetch(`/api/sync/blob/${docId}`, { method: 'DELETE' });
    } catch (e) {
        console.warn(`[sync] deleteBlob(${docId}) failed:`, e.message);
    }
}
