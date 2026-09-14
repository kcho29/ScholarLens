/**
 * Storage Service - IndexedDB wrapper using idb-keyval
 * Handles persistence for Documents, Projects, chat history, and settings
 */
import { get, set, del, keys } from 'idb-keyval';
import * as sync from './syncService.js';

// Key prefixes for different data types
export const KEYS = {
    DOCUMENTS: 'documents', // Renamed from 'pdfs'
    PROJECTS: 'projects',
    CHATS: 'chats',
    SETTINGS: 'settings',
    MARGINALIA: 'marginalia',
    TUTOR_SESSIONS: 'tutorSessions',
    READING_POSITIONS: 'readingPositions',
};

// --- Projects ---

/**
 * Save a Project to IndexedDB
 * @param {Object} project - Project object { id, name, createdAt, ... }
 */
export async function saveProject(project) {
    const projects = await getProjects();
    projects[project.id] = {
        ...project,
        updatedAt: Date.now(),
    };
    await set(KEYS.PROJECTS, projects);
    _pushFullState();
}

/**
 * Get all Projects
 * @returns {Object} - Map of Project ID to Project data
 */
export async function getProjects() {
    const projects = await get(KEYS.PROJECTS);
    return projects || {};
}

/**
 * Delete a Project
 * @param {string} id - Project ID
 */
export async function deleteProject(id) {
    const projects = await getProjects();
    delete projects[id];
    await set(KEYS.PROJECTS, projects);
    _pushFullState();
}

// --- Documents (formerly PDFs) ---

/**
 * Save a Document to IndexedDB
 * @param {string} id - Unique identifier for the document
 * @param {Object} docData - { name, blob, type, projectId, textContent, ... }
 */
export async function saveDocument(id, docData) {
    // Try to get from new key first, fall back to old 'pdfs' key for migration if needed
    let docs = await getDocuments();

    docs[id] = {
        ...docData,
        uploadedAt: docData.uploadedAt || Date.now(),
    };
    await set(KEYS.DOCUMENTS, docs);

    // Push doc metadata + blob to sync server
    sync.pushDocumentsNow(docs);
    if (docData.blob) {
        sync.pushBlob(id, docData.blob);
    }
}

/**
 * Get all Documents (migrating old 'pdfs' if needed)
 * @returns {Object} - Map of ID to Document data
 */
export async function getDocuments() {
    let docs = await get(KEYS.DOCUMENTS);

    if (!docs) {
        // Migration check: do we have old 'pdfs'?
        const oldPdfs = await get('pdfs');
        if (oldPdfs) {
            // Migrate them to documents format
            docs = {};
            for (const [id, pdf] of Object.entries(oldPdfs)) {
                docs[id] = { ...pdf, type: 'pdf' }; // Add default type
            }
            // Save to new key
            await set(KEYS.DOCUMENTS, docs);
            // Optional: delete old key? Keeping it for safety for now.
        } else {
            docs = {};
        }
    }
    return docs;
}

/**
 * Get a single Document by ID
 * @param {string} id - Document identifier
 * @returns {Object|null} - Document data or null
 */
export async function getDocument(id) {
    const docs = await getDocuments();
    return docs[id] || null;
}

/**
 * Delete a Document from IndexedDB
 * @param {string} id - Document identifier
 */
export async function deleteDocument(id) {
    const docs = await getDocuments();
    delete docs[id];
    await set(KEYS.DOCUMENTS, docs);

    // Also delete associated marginalia
    await deleteMarginalia(id);

    // Remove from sync server
    sync.pushDocumentsNow(docs);
    sync.deleteBlob(id);
}

// Alias for backward compatibility if needed, though we should update callers
export const savePDF = saveDocument;
export const getPDFs = getDocuments;
export const getPDF = getDocument;
export const deletePDF = deleteDocument;


// --- Chat ---

/**
 * Save chat history for a specific context
 * @param {string} context - 'project-PROJECT_ID' or document ID
 * @param {Array} messages - Chat messages
 */
export async function saveChat(context, messages) {
    const chats = await getChats();
    chats[context] = messages;
    await set(KEYS.CHATS, chats);
    _pushFullState();
}

/**
 * Get all chat histories
 * @returns {Object} - Map of context to messages
 */
export async function getChats() {
    const chats = await get(KEYS.CHATS);
    return chats || {};
}

/**
 * Get chat history for a specific context
 * @param {string} context - 'project-PROJECT_ID' or document ID
 * @returns {Array} - Chat messages
 */
export async function getChat(context) {
    const chats = await getChats();
    return chats[context] || [];
}

// --- Marginalia ---

/**
 * Save marginalia for a specific Document
 * @param {string} docId - Document identifier
 * @param {Array} marginalia - Array of marginalia items
 */
export async function saveMarginalia(docId, marginalia) {
    const allMarginalia = await getAllMarginalia();
    allMarginalia[docId] = marginalia;
    await set(KEYS.MARGINALIA, allMarginalia);
    _pushFullState();
}

/**
 * Get all marginalia
 * @returns {Object} - Map of Document id to marginalia items
 */
export async function getAllMarginalia() {
    const marginalia = await get(KEYS.MARGINALIA);
    return marginalia || {};
}

/**
 * Get marginalia for a specific Document
 * @param {string} docId - Document identifier
 * @returns {Array} - Marginalia items
 */
export async function getMarginalia(docId) {
    const allMarginalia = await getAllMarginalia();
    return allMarginalia[docId] || [];
}

/**
 * Delete marginalia for a specific Document
 * @param {string} docId - Document identifier
 */
export async function deleteMarginalia(docId) {
    const allMarginalia = await getAllMarginalia();
    delete allMarginalia[docId];
    await set(KEYS.MARGINALIA, allMarginalia);
    _pushFullState();
}

// --- Tutor Sessions ---

/**
 * Save all tutor sessions
 * @param {Object} sessions - { [docId]: { isActive, completed, scope, depth, learningGoal, sessionPhase, baselineKnowledge, messages, chunks, currentChunkIndex, evaluationState } }
 */
export async function saveTutorSessions(sessions) {
    await set(KEYS.TUTOR_SESSIONS, sessions);
    _pushFullState();
}

/**
 * Get all tutor sessions (with legacy migration)
 * @returns {Object} - Map of docId to session data
 */
export async function getTutorSessions() {
    const sessions = await get(KEYS.TUTOR_SESSIONS);
    if (!sessions) return {};

    // Migrate legacy sessions that lack the new chunking / diagnostic fields
    let migrated = false;
    for (const docId of Object.keys(sessions)) {
        const s = sessions[docId];
        if (!('chunks' in s) || !('currentChunkIndex' in s) || !('evaluationState' in s) || !('sessionPhase' in s)) {
            sessions[docId] = {
                ...s,
                chunks: s.chunks || [],
                currentChunkIndex: s.currentChunkIndex ?? 0,
                evaluationState: s.evaluationState || '',
                sessionPhase: s.sessionPhase || (s.isActive ? 'EVALUATING' : (s.completed ? 'COMPLETED' : 'EVALUATING')),
                baselineKnowledge: s.baselineKnowledge || '',
                learningGoal: s.learningGoal || '',
            };
            migrated = true;
        }
    }

    // Persist the migrated data so we only pay the cost once
    if (migrated) {
        await set(KEYS.TUTOR_SESSIONS, sessions);
    }

    return sessions;
}

// --- Settings ---

/**
 * Save application settings
 * @param {Object} settings - Settings object
 */
export async function saveSettings(settings) {
    const currentSettings = await getSettings();
    await set(KEYS.SETTINGS, { ...currentSettings, ...settings });
    _pushFullState();
}

/**
 * Get application settings
 * @returns {Object} - Settings object with defaults
 */
export async function getSettings() {
    const settings = await get(KEYS.SETTINGS);
    return {
        llmProvider: 'local',
        llmEndpoint: 'http://127.0.0.1:1234/v1',
        llmModel: 'local-model',
        geminiApiKey: '',
        geminiModel: 'gemini-2.5-flash',
        spoilerMode: true,
        ...settings,
    };
}

/**
 * Save all reading positions
 * @param {Object} positions - Map of docId to pageNum
 */
export async function saveReadingPositions(positions) {
    await set(KEYS.READING_POSITIONS, positions);
    _pushFullState();
}

/**
 * Get all reading positions
 * @returns {Object} - Map of docId to pageNum
 */
export async function getReadingPositions() {
    const positions = await get(KEYS.READING_POSITIONS);
    return positions || {};
}

/**
 * Clear all stored data
 */
export async function clearAllData() {
    await del(KEYS.DOCUMENTS);
    await del(KEYS.PROJECTS);
    await del(KEYS.CHATS);
    await del(KEYS.MARGINALIA);
    await del(KEYS.TUTOR_SESSIONS);
    await del(KEYS.READING_POSITIONS);
    // Don't clear settings
}

// --- Sync helpers ---

/**
 * Gather all non-document state and push to sync server (debounced).
 * Called after every IndexedDB write so the filesystem stays in sync.
 */
function _pushFullState() {
    // Async gather + push — fire-and-forget
    (async () => {
        try {
            const [projects, chats, marginalia, tutorSessions, readingPositions, settings] = await Promise.all([
                getProjects(),
                getChats(),
                getAllMarginalia(),
                getTutorSessions(),
                getReadingPositions(),
                getSettings(),
            ]);
            // Strip non-serializable dirHandle from projects
            const cleanProjects = {};
            for (const [id, proj] of Object.entries(projects)) {
                const { dirHandle, ...rest } = proj;
                cleanProjects[id] = rest;
            }
            sync.pushState({ projects: cleanProjects, chats, marginalia, tutorSessions, readingPositions, settings });
        } catch (e) {
            console.warn('[sync] _pushFullState failed:', e.message);
        }
    })();
}

/**
 * Load all data from the sync server. Returns null if unavailable.
 * Documents are returned with blobs fetched from the blob store.
 */
export async function loadFromSync() {
    const available = await sync.isAvailable();
    if (!available) return null;

    const [serverState, serverDocs] = await Promise.all([
        sync.fetchState(),
        sync.fetchDocuments(),
    ]);

    // Need at least one to have data
    if (!serverState && !serverDocs) return null;

    // Fetch blobs for each document
    const documents = {};
    if (serverDocs) {
        const docEntries = Object.entries(serverDocs);
        const blobs = await Promise.all(
            docEntries.map(([id]) => sync.fetchBlob(id))
        );
        for (let i = 0; i < docEntries.length; i++) {
            const [id, meta] = docEntries[i];
            documents[id] = { ...meta, blob: blobs[i] || null, dirHandle: null };
        }
    }

    return {
        documents,
        projects: serverState?.projects || {},
        chats: serverState?.chats || {},
        marginalia: serverState?.marginalia || {},
        tutorSessions: serverState?.tutorSessions || {},
        readingPositions: serverState?.readingPositions || {},
        settings: serverState?.settings || null,
    };
}

/**
 * Backfill IndexedDB from sync data so subsequent loads are fast.
 */
export async function backfillIndexedDB(data) {
    if (data.documents && Object.keys(data.documents).length > 0) {
        await set(KEYS.DOCUMENTS, data.documents);
    }
    if (data.projects && Object.keys(data.projects).length > 0) {
        await set(KEYS.PROJECTS, data.projects);
    }
    if (data.chats && Object.keys(data.chats).length > 0) {
        await set(KEYS.CHATS, data.chats);
    }
    if (data.marginalia && Object.keys(data.marginalia).length > 0) {
        await set(KEYS.MARGINALIA, data.marginalia);
    }
    if (data.tutorSessions && Object.keys(data.tutorSessions).length > 0) {
        await set(KEYS.TUTOR_SESSIONS, data.tutorSessions);
    }
    if (data.readingPositions && Object.keys(data.readingPositions).length > 0) {
        await set(KEYS.READING_POSITIONS, data.readingPositions);
    }
    if (data.settings) {
        await set(KEYS.SETTINGS, data.settings);
    }
}

/**
 * Check if the sync server is available (re-export for UI).
 */
export async function isSyncAvailable() {
    return sync.isAvailable();
}
