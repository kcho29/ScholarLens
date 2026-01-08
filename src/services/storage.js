/**
 * Storage Service - IndexedDB wrapper using idb-keyval
 * Handles persistence for Documents, Projects, chat history, and settings
 */
import { get, set, del, keys } from 'idb-keyval';

// Key prefixes for different data types
const KEYS = {
    DOCUMENTS: 'documents', // Renamed from 'pdfs'
    PROJECTS: 'projects',
    CHATS: 'chats',
    SETTINGS: 'settings',
    MARGINALIA: 'marginalia',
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

    // Note: We might want to cascade delete documents, or move them to 'Uncategorized'
    // For now, we'll keep documents but orphan them (projectId will point to nowhere)
    // Application logic should handle visual cleanup or explicit deletion.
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
}

// --- Settings ---

/**
 * Save application settings
 * @param {Object} settings - Settings object
 */
export async function saveSettings(settings) {
    const currentSettings = await getSettings();
    await set(KEYS.SETTINGS, { ...currentSettings, ...settings });
}

/**
 * Get application settings
 * @returns {Object} - Settings object with defaults
 */
export async function getSettings() {
    const settings = await get(KEYS.SETTINGS);
    return {
        llmEndpoint: 'http://127.0.0.1:1234/v1',
        llmModel: 'local-model',
        spoilerMode: true,
        ...settings,
    };
}

/**
 * Clear all stored data
 */
export async function clearAllData() {
    await del(KEYS.DOCUMENTS);
    await del(KEYS.PROJECTS);
    await del(KEYS.CHATS);
    await del(KEYS.MARGINALIA);
    // Don't clear settings
}
