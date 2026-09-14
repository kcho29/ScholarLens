/**
 * App Context - Global state management for ScholarLens
 * Manages Documents, Projects, chats, marginalia, and settings
 */
import { createContext, useContext, useReducer, useEffect, useCallback, useRef, useMemo } from 'react';
import * as storage from '../services/storage';
import { getDocumentType, getDocumentTypeByName, DOCUMENT_TYPES } from '../services/documentTypes';

// Initial state
const initialState = {
    // Projects
    projects: {},            // { id: { id, name, ... } }
    activeProjectId: null,   // Current folder/project context

    // Documents (formerly PDFs)
    documents: {},           // { id: { id, name, type, projectId, ... } }
    activeDocId: null,       // Renamed from activePdfId

    // Chat states
    projectChat: [],         // Chat events for the current active project
    documentChats: {},       // { docId: [{ id, role, content }] }
    marginalia: {},          // { docId: [{ id, selection, position, messages }] }
    activeMarginalia: null,

    // Tutor sessions
    tutorSessions: {},       // { docId: { isActive, completed, scope, depth, learningGoal, sessionPhase, baselineKnowledge, messages: [], chunks: [], currentChunkIndex: 0, evaluationState: '' } }

    // UI state
    activeTab: 'marginalia', // 'marginalia' | 'project' | 'document' | 'tutor'
    isLoading: true,

    // Settings
    settings: {
        llmProvider: 'local',
        llmEndpoint: 'http://127.0.0.1:1234/v1',
        llmModel: 'local-model',
        geminiApiKey: '',
        geminiModel: 'gemini-2.5-flash',
        theme: 'system', // 'system' | 'light' | 'dark'
        // SSH tunnel (dev-mode convenience for remote LLM)
        sshEnabled: false,
        sshHost: '',
        sshUser: '',
        sshPort: 22,
        sshKeyPath: '~/.ssh/id_ed25519',
        sshRemotePort: 8000,
        sshLocalPort: 8000,
    },

    // Text content cache (in memory, not persisted)
    textContent: {},

    // Document sections (TOC / detected headings)
    documentSections: {},    // { docId: [{ title, startPage, endPage, level, heuristic? }] }
    activeSections: {},      // { docId: [sectionIndex] } - which sections are selected for context

    // Reading positions
    readingPositions: {},    // { docId: pageNum }

    // Current selection
    currentSelection: null,
};

// Action types
const ACTIONS = {
    SET_LOADING: 'SET_LOADING',
    LOAD_STATE: 'LOAD_STATE',

    // Project Actions
    ADD_PROJECT: 'ADD_PROJECT',
    REMOVE_PROJECT: 'REMOVE_PROJECT',
    SET_ACTIVE_PROJECT: 'SET_ACTIVE_PROJECT',

    // Document Actions
    ADD_DOCUMENT: 'ADD_DOCUMENT',
    REMOVE_DOCUMENT: 'REMOVE_DOCUMENT',
    SET_ACTIVE_DOCUMENT: 'SET_ACTIVE_DOCUMENT',

    // Content Actions
    SET_TEXT_CONTENT: 'SET_TEXT_CONTENT',
    SET_DOCUMENT_SECTIONS: 'SET_DOCUMENT_SECTIONS',
    SET_ACTIVE_SECTIONS: 'SET_ACTIVE_SECTIONS',

    // Chat Actions
    ADD_PROJECT_MESSAGE: 'ADD_PROJECT_MESSAGE',
    SET_PROJECT_CHAT: 'SET_PROJECT_CHAT',
    ADD_DOCUMENT_CHAT_MESSAGE: 'ADD_DOCUMENT_CHAT_MESSAGE',
    CLEAR_DOCUMENT_CHAT: 'CLEAR_DOCUMENT_CHAT',

    // Marginalia Actions
    ADD_MARGINALIA: 'ADD_MARGINALIA',
    UPDATE_MARGINALIA: 'UPDATE_MARGINALIA',
    DELETE_MARGINALIA: 'DELETE_MARGINALIA',
    CLEAR_MARGINALIA: 'CLEAR_MARGINALIA',
    TOGGLE_FULLSCREEN: 'TOGGLE_FULLSCREEN',
    SET_ACTIVE_MARGINALIA: 'SET_ACTIVE_MARGINALIA',

    // Tutor Actions
    SET_TUTOR_SESSION: 'SET_TUTOR_SESSION',
    ADD_TUTOR_MESSAGE: 'ADD_TUTOR_MESSAGE',
    END_TUTOR_SESSION: 'END_TUTOR_SESSION',
    UPDATE_TUTOR_PROGRESS: 'UPDATE_TUTOR_PROGRESS',
    COMPLETE_DIAGNOSTIC: 'COMPLETE_DIAGNOSTIC',
    LOAD_TUTOR_SESSIONS: 'LOAD_TUTOR_SESSIONS',

    // UI Actions
    SET_ACTIVE_TAB: 'SET_ACTIVE_TAB',
    SET_SETTINGS: 'SET_SETTINGS',
    SET_SELECTION: 'SET_SELECTION',
    CLEAR_SELECTION: 'CLEAR_SELECTION',
    UPDATE_READING_POSITION: 'UPDATE_READING_POSITION',
};

// Reducer
function appReducer(state, action) {
    switch (action.type) {
        case ACTIONS.SET_LOADING:
            return { ...state, isLoading: action.payload };

        case ACTIONS.LOAD_STATE:
            return {
                ...state,
                ...action.payload,
                // Backward compatibility mapping if needed happens in loadState payload prep
                activeDocId: action.payload.activeDocId || null,
                isLoading: false,
            };

        // --- Project Reducers ---
        case ACTIONS.ADD_PROJECT:
            return {
                ...state,
                projects: {
                    ...state.projects,
                    [action.payload.id]: action.payload,
                },
                activeProjectId: action.payload.id, // Auto-switch to new project
            };

        case ACTIONS.REMOVE_PROJECT: {
            const newProjects = { ...state.projects };
            delete newProjects[action.payload];
            // Note: Documents belonging to this project will be orphaned in UI or shown in "Uncategorized"
            // If we want to delete documents too, we'd do it here.

            return {
                ...state,
                projects: newProjects,
                activeProjectId: state.activeProjectId === action.payload ? null : state.activeProjectId,
            };
        }

        case ACTIONS.SET_ACTIVE_PROJECT:
            return {
                ...state,
                activeProjectId: action.payload,
                activeDocId: null, // Clear active doc when switching projects? Maybe optional.
                projectChat: [], // Clear chat, will reload in effect
            };


        // --- Document Reducers ---
        case ACTIONS.ADD_DOCUMENT:
            return {
                ...state,
                documents: {
                    ...state.documents,
                    [action.payload.id]: action.payload,
                },
                activeDocId: action.payload.id,
            };

        case ACTIONS.REMOVE_DOCUMENT: {
            const newDocs = { ...state.documents };
            delete newDocs[action.payload];
            const newTextContent = { ...state.textContent };
            delete newTextContent[action.payload];
            const newMarginalia = { ...state.marginalia };
            delete newMarginalia[action.payload];

            return {
                ...state,
                documents: newDocs,
                textContent: newTextContent,
                marginalia: newMarginalia,
                activeDocId: state.activeDocId === action.payload
                    ? null
                    : state.activeDocId,
            };
        }

        case ACTIONS.SET_ACTIVE_DOCUMENT:
            return { ...state, activeDocId: action.payload };

        case ACTIONS.SET_TEXT_CONTENT:
            return {
                ...state,
                textContent: {
                    ...state.textContent,
                    [action.payload.docId]: action.payload.content,
                },
            };

        case ACTIONS.SET_DOCUMENT_SECTIONS:
            return {
                ...state,
                documentSections: {
                    ...state.documentSections,
                    [action.payload.docId]: action.payload.sections,
                },
            };

        case ACTIONS.SET_ACTIVE_SECTIONS:
            return {
                ...state,
                activeSections: {
                    ...state.activeSections,
                    [action.payload.docId]: action.payload.sectionIndices,
                },
            };

        case ACTIONS.ADD_PROJECT_MESSAGE:
            return {
                ...state,
                projectChat: [...state.projectChat, action.payload],
            };

        case ACTIONS.SET_PROJECT_CHAT:
            return { ...state, projectChat: action.payload };

        case ACTIONS.ADD_DOCUMENT_CHAT_MESSAGE: {
            const { docId, message } = action.payload;
            const existing = state.documentChats[docId] || [];
            return {
                ...state,
                documentChats: {
                    ...state.documentChats,
                    [docId]: [...existing, message],
                },
            };
        }

        case ACTIONS.CLEAR_DOCUMENT_CHAT: {
            const docId = action.payload;
            return {
                ...state,
                documentChats: {
                    ...state.documentChats,
                    [docId]: [],
                },
            };
        }

        case ACTIONS.ADD_MARGINALIA: {
            const docId = action.payload.docId;
            const existing = state.marginalia[docId] || [];
            return {
                ...state,
                marginalia: {
                    ...state.marginalia,
                    [docId]: [...existing, action.payload.marginalia],
                },
                activeMarginalia: action.payload.marginalia.id,
                activeTab: 'marginalia',
            };
        }

        case ACTIONS.UPDATE_MARGINALIA: {
            const { docId, marginaliaId, updates } = action.payload;
            const docMarginalia = state.marginalia[docId] || [];
            return {
                ...state,
                marginalia: {
                    ...state.marginalia,
                    [docId]: docMarginalia.map(m =>
                        m.id === marginaliaId ? { ...m, ...updates } : m
                    ),
                },
            };
        }

        case ACTIONS.DELETE_MARGINALIA: {
            const { docId, marginaliaId } = action.payload;
            const docMarginalia = state.marginalia[docId] || [];
            return {
                ...state,
                marginalia: {
                    ...state.marginalia,
                    [docId]: docMarginalia.filter(m => m.id !== marginaliaId),
                },
                activeMarginalia: state.activeMarginalia === marginaliaId ? null : state.activeMarginalia,
            };
        }

        case ACTIONS.CLEAR_MARGINALIA: {
            const { docId } = action.payload;
            const newMarginalia = { ...state.marginalia };
            delete newMarginalia[docId]; // Or set to empty array? Let's remove key or set to empty.
            // Consistency with removeDocument: delete key.
            // Actually, better to set to [] so we don't have undefined checks issues if not careful,
            // but initial state has no keys. Let's delete it.
            delete newMarginalia[docId];

            return {
                ...state,
                marginalia: newMarginalia,
                activeMarginalia: null,
            };
        }

        case ACTIONS.TOGGLE_FULLSCREEN: {
            return {
                ...state,
                isFullscreen: typeof action.payload === 'boolean' ? action.payload : !state.isFullscreen,
            };
        }

        case ACTIONS.SET_ACTIVE_MARGINALIA:
            return { ...state, activeMarginalia: action.payload, activeTab: 'marginalia' };

        // --- Tutor Reducers ---
        case ACTIONS.SET_TUTOR_SESSION: {
            const { docId, session } = action.payload;
            return {
                ...state,
                tutorSessions: {
                    ...state.tutorSessions,
                    [docId]: session,
                },
            };
        }

        case ACTIONS.ADD_TUTOR_MESSAGE: {
            const { docId, message } = action.payload;
            const existing = state.tutorSessions[docId];
            if (!existing) return state;
            return {
                ...state,
                tutorSessions: {
                    ...state.tutorSessions,
                    [docId]: {
                        ...existing,
                        messages: [...existing.messages, message],
                    },
                },
            };
        }

        case ACTIONS.END_TUTOR_SESSION: {
            const { docId, completed } = action.payload;
            const existing = state.tutorSessions[docId];
            if (!existing) return state;
            return {
                ...state,
                tutorSessions: {
                    ...state.tutorSessions,
                    [docId]: {
                        ...existing,
                        isActive: false,
                        completed: !!completed,
                    },
                },
            };
        }

        case ACTIONS.UPDATE_TUTOR_PROGRESS: {
            const { docId, evaluationState, advance } = action.payload;
            const existing = state.tutorSessions[docId];
            if (!existing) return state;
            const newIndex = advance ? existing.currentChunkIndex + 1 : existing.currentChunkIndex;
            const allMastered = advance && newIndex >= (existing.chunks?.length || 0);
            return {
                ...state,
                tutorSessions: {
                    ...state.tutorSessions,
                    [docId]: {
                        ...existing,
                        evaluationState,
                        currentChunkIndex: newIndex,
                        isActive: !allMastered,
                        completed: allMastered,
                        sessionPhase: allMastered ? 'COMPLETED' : existing.sessionPhase,
                    },
                },
            };
        }

        case ACTIONS.COMPLETE_DIAGNOSTIC: {
            const { docId, baselineKnowledge } = action.payload;
            const existing = state.tutorSessions[docId];
            if (!existing) return state;
            return {
                ...state,
                tutorSessions: {
                    ...state.tutorSessions,
                    [docId]: {
                        ...existing,
                        sessionPhase: 'EVALUATING',
                        baselineKnowledge,
                        evaluationState: '',
                        currentChunkIndex: 0,
                    },
                },
            };
        }

        case ACTIONS.LOAD_TUTOR_SESSIONS:
            return { ...state, tutorSessions: action.payload };

        case ACTIONS.SET_ACTIVE_TAB:
            return { ...state, activeTab: action.payload };

        case ACTIONS.SET_SETTINGS:
            return {
                ...state,
                settings: { ...state.settings, ...action.payload },
            };

        case ACTIONS.UPDATE_READING_POSITION:
            return {
                ...state,
                readingPositions: {
                    ...state.readingPositions,
                    [action.payload.docId]: action.payload.pageNum,
                }
            };

        case ACTIONS.SET_SELECTION:
            return { ...state, currentSelection: action.payload };

        case ACTIONS.CLEAR_SELECTION:
            return { ...state, currentSelection: null };

        default:
            return state;
    }
}

// Context
const AppContext = createContext(null);

// Provider component
export function AppProvider({ children }) {
    const [state, dispatch] = useReducer(appReducer, initialState);
    const saveTimeoutRef = useRef(null);

    // Load initial state — try sync server first, fall back to IndexedDB
    useEffect(() => {
        async function loadState() {
            try {
                // Try loading from the filesystem sync server (cross-browser)
                const syncData = await storage.loadFromSync();

                if (syncData && (Object.keys(syncData.documents).length > 0 || Object.keys(syncData.projects).length > 0)) {
                    // Server has data — use it and backfill IndexedDB
                    const settings = syncData.settings || await storage.getSettings();

                    dispatch({
                        type: ACTIONS.LOAD_STATE,
                        payload: {
                            documents: syncData.documents,
                            projects: syncData.projects,
                            projectChat: [],
                            marginalia: syncData.marginalia,
                            tutorSessions: syncData.tutorSessions,
                            settings,
                            readingPositions: syncData.readingPositions,
                            activeDocId: null,
                        },
                    });

                    // Backfill IndexedDB in the background
                    storage.backfillIndexedDB(syncData);
                } else {
                    // No sync data — load from IndexedDB (existing behavior)
                    const [documents, projects, chats, marginaliaData, settings, tutorSessions, readingPositions] = await Promise.all([
                        storage.getDocuments(),
                        storage.getProjects(),
                        storage.getChats(),
                        storage.getAllMarginalia(),
                        storage.getSettings(),
                        storage.getTutorSessions(),
                        storage.getReadingPositions(),
                    ]);

                    dispatch({
                        type: ACTIONS.LOAD_STATE,
                        payload: {
                            documents,
                            projects,
                            projectChat: [],
                            marginalia: marginaliaData,
                            tutorSessions,
                            settings,
                            readingPositions,
                            activeDocId: null,
                        },
                    });
                }
            } catch (error) {
                console.error('Failed to load state:', error);
                dispatch({ type: ACTIONS.SET_LOADING, payload: false });
            }
        }

        loadState();
    }, []);

    // Load Project Chat when activeProjectId changes
    useEffect(() => {
        async function loadProjectChat() {
            if (state.activeProjectId) {
                const chat = await storage.getChat(`project-${state.activeProjectId}`);
                dispatch({ type: ACTIONS.SET_PROJECT_CHAT, payload: chat });
            } else {
                dispatch({ type: ACTIONS.SET_PROJECT_CHAT, payload: [] });
            }
        }
        loadProjectChat();
    }, [state.activeProjectId]);

    // Debounced save to IndexedDB
    const saveState = useCallback((type, data, contextId) => {
        if (saveTimeoutRef.current && saveTimeoutRef.current.type === type && saveTimeoutRef.current.contextId === contextId) {
            clearTimeout(saveTimeoutRef.current.timeout);
        }

        const timeout = setTimeout(async () => {
            try {
                switch (type) {
                    case 'documents':
                        // Documents saved individually
                        break;
                    case 'projectChat':
                        if (contextId) {
                            await storage.saveChat(`project-${contextId}`, data);
                        }
                        break;
                    case 'marginalia':
                        for (const [docId, items] of Object.entries(data)) {
                            await storage.saveMarginalia(docId, items);
                        }
                        break;
                    case 'settings':
                        await storage.saveSettings(data);
                        break;
                    case 'readingPositions':
                        await storage.saveReadingPositions(data);
                        break;
                }
            } catch (error) {
                console.error('Failed to save state:', error);
            }
        }, 500);

        // Store timeout ref to allow cancelling
        saveTimeoutRef.current = { timeout, type, contextId };

    }, []);

    // Action creators
    // Action creators
    const actions = useMemo(() => {
        const actionCreators = {
            // --- Project Actions ---
            addProject: async (name, meta = {}) => {
                const id = `proj-${Date.now()}-${Math.random().toString(36).substr(2, 9)}`;
                const project = {
                    id,
                    name,
                    createdAt: Date.now(),
                    dirHandle: meta.dirHandle || null,
                    dirPath: meta.dirPath || null,
                };

                await storage.saveProject(project);
                dispatch({ type: ACTIONS.ADD_PROJECT, payload: project });
                return id;
            },

            /**
             * Open an OS directory, create a project from it, and import all supported files
             */
            openDirectory: async () => {
                if (!window.showDirectoryPicker) {
                    alert('Your browser does not support the File System Access API. Please use Chrome, Edge, or another Chromium-based browser.');
                    return null;
                }

                try {
                    const dirHandle = await window.showDirectoryPicker({ mode: 'read' });
                    const folderName = dirHandle.name;

                    // Create the project
                    const projId = `proj-${Date.now()}-${Math.random().toString(36).substr(2, 9)}`;
                    const project = {
                        id: projId,
                        name: folderName,
                        createdAt: Date.now(),
                        dirHandle,
                        isDirectory: true,
                    };

                    await storage.saveProject(project);
                    dispatch({ type: ACTIONS.ADD_PROJECT, payload: project });

                    // Scan directory for supported files
                    let addedCount = 0;
                    for await (const [name, handle] of dirHandle.entries()) {
                        if (handle.kind !== 'file') continue;
                        const typeDef = getDocumentTypeByName(name);
                        if (!typeDef) continue;

                        try {
                            const file = await handle.getFile();
                            const arrayBuffer = await file.arrayBuffer();
                            const blob = new Blob([arrayBuffer], { type: file.type || 'application/octet-stream' });

                            const docId = `doc-${Date.now()}-${Math.random().toString(36).substr(2, 9)}`;
                            const docData = {
                                id: docId,
                                name: file.name,
                                blob,
                                type: typeDef.id,
                                projectId: projId,
                                uploadedAt: file.lastModified || Date.now(),
                            };

                            await storage.saveDocument(docId, docData);
                            dispatch({ type: ACTIONS.ADD_DOCUMENT, payload: docData });
                            addedCount++;
                        } catch (err) {
                            console.warn(`Failed to read file ${name}:`, err);
                        }
                    }

                    // Set active to the project (not last document)
                    dispatch({ type: ACTIONS.SET_ACTIVE_PROJECT, payload: projId });
                    // Clear activeDocId so we don't auto-navigate to the last added doc
                    dispatch({ type: ACTIONS.SET_ACTIVE_DOCUMENT, payload: null });

                    console.log(`Opened directory "${folderName}" with ${addedCount} files.`);
                    return projId;
                } catch (err) {
                    if (err.name === 'AbortError') {
                        // User cancelled the picker
                        return null;
                    }
                    console.error('Failed to open directory:', err);
                    return null;
                }
            },

            /**
             * Re-scan a directory handle to sync files (add new ones, flag removed)
             */
            refreshDirectory: async (projectId) => {
                const project = state.projects[projectId];
                if (!project || !project.dirHandle) {
                    console.warn('No directory handle for project', projectId);
                    return;
                }

                const dirHandle = project.dirHandle;

                // Verify we still have permission
                try {
                    const perm = await dirHandle.queryPermission({ mode: 'read' });
                    if (perm !== 'granted') {
                        const requested = await dirHandle.requestPermission({ mode: 'read' });
                        if (requested !== 'granted') {
                            alert('Permission to read this folder was denied.');
                            return;
                        }
                    }
                } catch (err) {
                    console.error('Permission check failed:', err);
                    return;
                }

                // Get current doc names for this project
                const existingDocs = Object.values(state.documents)
                    .filter(d => d.projectId === projectId);
                const existingNames = new Set(existingDocs.map(d => d.name));

                // Scan directory for files on disk
                const diskFileNames = new Set();
                let addedCount = 0;

                for await (const [name, handle] of dirHandle.entries()) {
                    if (handle.kind !== 'file') continue;
                    const typeDef = getDocumentTypeByName(name);
                    if (!typeDef) continue;

                    diskFileNames.add(name);

                    if (!existingNames.has(name)) {
                        // New file – add it
                        try {
                            const file = await handle.getFile();
                            const arrayBuffer = await file.arrayBuffer();
                            const blob = new Blob([arrayBuffer], { type: file.type || 'application/octet-stream' });

                            const docId = `doc-${Date.now()}-${Math.random().toString(36).substr(2, 9)}`;
                            const docData = {
                                id: docId,
                                name: file.name,
                                blob,
                                type: typeDef.id,
                                projectId,
                                uploadedAt: file.lastModified || Date.now(),
                            };

                            await storage.saveDocument(docId, docData);
                            dispatch({ type: ACTIONS.ADD_DOCUMENT, payload: docData });
                            addedCount++;
                        } catch (err) {
                            console.warn(`Failed to read file ${name}:`, err);
                        }
                    }
                }

                // Remove docs that are no longer on disk
                let removedCount = 0;
                for (const doc of existingDocs) {
                    if (!diskFileNames.has(doc.name)) {
                        await storage.deleteDocument(doc.id);
                        dispatch({ type: ACTIONS.REMOVE_DOCUMENT, payload: doc.id });
                        removedCount++;
                    }
                }

                console.log(`Refreshed directory: ${addedCount} added, ${removedCount} removed.`);
            },

            removeProject: async (id) => {
                await storage.deleteProject(id);
                dispatch({ type: ACTIONS.REMOVE_PROJECT, payload: id });
            },

            setActiveProject: (id) => {
                dispatch({ type: ACTIONS.SET_ACTIVE_PROJECT, payload: id });
            },


            // --- Document Actions ---
            addDocument: async (file, projectId = null) => {
                const id = `doc-${Date.now()}-${Math.random().toString(36).substr(2, 9)}`;
                const arrayBuffer = await file.arrayBuffer();
                const typeDef = getDocumentType(file);

                // For text based we might want to store text content too? 
                // For now we persist the blob just like PDF.
                const blob = new Blob([arrayBuffer], { type: file.type });

                const docData = {
                    id,
                    name: file.name,
                    blob,
                    type: typeDef ? typeDef.id : 'unknown',
                    projectId: projectId || state.activeProjectId, // Assign to current project if exists
                    uploadedAt: Date.now(),
                };

                await storage.saveDocument(id, docData);
                dispatch({ type: ACTIONS.ADD_DOCUMENT, payload: docData });

                return id;
            },

            removeDocument: async (id) => {
                await storage.deleteDocument(id);
                dispatch({ type: ACTIONS.REMOVE_DOCUMENT, payload: id });
            },

            setActiveDocument: (id) => {
                dispatch({ type: ACTIONS.SET_ACTIVE_DOCUMENT, payload: id });
            },

            // Alias for backward compatibility
            setActivePDF: (id) => {
                dispatch({ type: ACTIONS.SET_ACTIVE_DOCUMENT, payload: id });
            },

            setTextContent: (docId, content) => {
                dispatch({ type: ACTIONS.SET_TEXT_CONTENT, payload: { docId, content } });
            },

            addProjectMessage: (message) => {
                dispatch({ type: ACTIONS.ADD_PROJECT_MESSAGE, payload: message });
            },

            setProjectChat: (messages) => {
                // We dispatch, but for saving we need the current activeProjectId.
                const projectId = state.activeProjectId;
                dispatch({ type: ACTIONS.SET_PROJECT_CHAT, payload: messages });
                // We rely on the AppProvider Effect to save chat if it depends on state.
                // Or we can save directly if we have projectId?
                // The original code relied on external saveState.
                // We can use it here if captured in closure.
                if (projectId) {
                    // saveState('projectChat', messages, projectId); 
                    // Using the captured saveState from component scope
                    saveState('projectChat', messages, projectId);
                }
            },

            addDocumentChatMessage: (docId, message) => {
                dispatch({ type: ACTIONS.ADD_DOCUMENT_CHAT_MESSAGE, payload: { docId, message } });
            },

            clearDocumentChat: (docId) => {
                dispatch({ type: ACTIONS.CLEAR_DOCUMENT_CHAT, payload: docId });
            },

            addMarginalia: (docId, marginaliaData) => {
                let marginalia;
                if (marginaliaData.selection || marginaliaData.text) {
                    // It is the data object or object with selection
                    marginalia = {
                        id: `margin-${Date.now()}-${Math.random().toString(36).substr(2, 9)}`,
                        messages: [],
                        createdAt: Date.now(),
                        selection: marginaliaData.selection || marginaliaData,
                        ...marginaliaData
                    };
                    // Cleanup: if we just assigned 'marginaliaData' to 'selection', ensure consistency
                    if (!marginalia.selection.text && marginalia.text) {
                        // It was a flat object passed as data
                        marginalia.selection = {
                            text: marginalia.text,
                            page: marginalia.page,
                            rects: marginalia.rects,
                            context: marginalia.context,
                            action: marginalia.action,
                            customPrompt: marginalia.customPrompt
                        };
                    }
                } else {
                    // Fallback/Legacy
                    marginalia = marginaliaData;
                }

                if (!marginalia.id) marginalia.id = `margin-${Date.now()}-${Math.random().toString(36).substr(2, 9)}`;
                if (!marginalia.messages) marginalia.messages = [];

                dispatch({ type: ACTIONS.ADD_MARGINALIA, payload: { docId, marginalia } });
                return marginalia.id;
            },

            updateMarginalia: (docId, marginaliaId, updates) => {
                dispatch({ type: ACTIONS.UPDATE_MARGINALIA, payload: { docId, marginaliaId, updates } });
            },

            deleteMarginalia: (docId, marginaliaId) => {
                dispatch({ type: ACTIONS.DELETE_MARGINALIA, payload: { docId, marginaliaId } });
            },

            clearMarginalia: (docId) => {
                dispatch({ type: ACTIONS.CLEAR_MARGINALIA, payload: { docId } });
            },

            toggleFullscreen: (forceState) => {
                dispatch({ type: ACTIONS.TOGGLE_FULLSCREEN, payload: forceState });
            },

            updateReadingPosition: (docId, pageNum) => {
                const updatedPositions = { ...state.readingPositions, [docId]: pageNum };
                dispatch({ type: ACTIONS.UPDATE_READING_POSITION, payload: { docId, pageNum } });
                saveState('readingPositions', updatedPositions, null);
            },

            setActiveMarginalia: (id) => {
                dispatch({ type: ACTIONS.SET_ACTIVE_MARGINALIA, payload: id });
            },

            setActiveTab: (tab) => {
                dispatch({ type: ACTIONS.SET_ACTIVE_TAB, payload: tab });
            },

            setSettings: (settings) => {
                dispatch({ type: ACTIONS.SET_SETTINGS, payload: settings });
                saveState('settings', { ...state.settings, ...settings });
            },

            setSelection: (selection) => {
                dispatch({ type: ACTIONS.SET_SELECTION, payload: selection });
            },

            clearSelection: () => {
                dispatch({ type: ACTIONS.CLEAR_SELECTION });
            },

            // --- Tutor Actions ---
            startTutorSession: (docId, scope, depth, chunks = [], learningGoal = '') => {
                const session = {
                    isActive: true,
                    completed: false,
                    scope,
                    depth,
                    learningGoal,
                    sessionPhase: 'DIAGNOSTIC',
                    baselineKnowledge: '',
                    messages: [],
                    chunks,
                    currentChunkIndex: 0,
                    evaluationState: '',
                    startedAt: Date.now(),
                };
                dispatch({ type: ACTIONS.SET_TUTOR_SESSION, payload: { docId, session } });
            },

            addTutorMessage: (docId, message) => {
                dispatch({ type: ACTIONS.ADD_TUTOR_MESSAGE, payload: { docId, message } });
            },

            endTutorSession: (docId, completed = false) => {
                dispatch({ type: ACTIONS.END_TUTOR_SESSION, payload: { docId, completed } });
            },

            updateTutorSessionProgress: (docId, evaluationState, advance = false) => {
                dispatch({ type: ACTIONS.UPDATE_TUTOR_PROGRESS, payload: { docId, evaluationState, advance } });
            },

            completeDiagnosticPhase: (docId, baselineKnowledge) => {
                dispatch({ type: ACTIONS.COMPLETE_DIAGNOSTIC, payload: { docId, baselineKnowledge } });
            },

            setDocumentSections: (docId, sections) => dispatch({ type: ACTIONS.SET_DOCUMENT_SECTIONS, payload: { docId, sections } }),
            setActiveSections: (docId, sectionIndices) => dispatch({ type: ACTIONS.SET_ACTIVE_SECTIONS, payload: { docId, sectionIndices } }),

            addWebDocument: async (articleData, projectId = null) => {
                const id = `doc-${Date.now()}-${Math.random().toString(36).substr(2, 9)}`;
                const blob = new Blob([articleData.content], { type: 'text/html' });
                const docData = {
                    id,
                    name: articleData.title || new URL(articleData.url).hostname,
                    blob,
                    type: 'web',
                    projectId: projectId || state.activeProjectId,
                    uploadedAt: Date.now(),
                    meta: {
                        url: articleData.url,
                        byline: articleData.byline,
                        siteName: articleData.siteName,
                        excerpt: articleData.excerpt,
                        textContent: articleData.textContent,
                    },
                };
                await storage.saveDocument(id, docData);
                dispatch({ type: ACTIONS.ADD_DOCUMENT, payload: docData });
                return id;
            },
        };

        // Add aliases
        actionCreators.addPDF = actionCreators.addDocument;
        actionCreators.removePDF = actionCreators.removeDocument;

        return actionCreators;
    }, [state.activeProjectId, saveState]);


    // Save marginalia when it changes
    useEffect(() => {
        if (!state.isLoading && Object.keys(state.marginalia).length > 0) {
            saveState('marginalia', state.marginalia);
        }
    }, [state.marginalia, state.isLoading, saveState]);

    // Save project chat when it changes - Handled in setProjectChat with 'activeProjectId'
    // But we also need to catch updates that might not go through setProjectChat (like ADD_PROJECT_MESSAGE)
    useEffect(() => {
        if (!state.isLoading && state.activeProjectId && state.projectChat.length > 0) {
            saveState('projectChat', state.projectChat, state.activeProjectId);
        }
    }, [state.projectChat, state.activeProjectId, state.isLoading, saveState]);

    // Save tutor sessions when they change
    useEffect(() => {
        if (!state.isLoading && Object.keys(state.tutorSessions).length > 0) {
            storage.saveTutorSessions(state.tutorSessions);
        }
    }, [state.tutorSessions, state.isLoading]);

    // Apply Theme to DOM
    useEffect(() => {
        if (state.isLoading) return;

        const theme = state.settings?.theme || 'system';
        const root = document.documentElement;

        const applyTheme = (isDark) => {
            if (isDark) {
                root.removeAttribute('data-theme'); // Default is dark
            } else {
                root.setAttribute('data-theme', 'light');
            }
        };

        if (theme === 'system') {
            const mediaQuery = window.matchMedia('(prefers-color-scheme: dark)');
            applyTheme(mediaQuery.matches);

            const listener = (e) => applyTheme(e.matches);
            mediaQuery.addEventListener('change', listener);
            return () => mediaQuery.removeEventListener('change', listener);
        } else {
            applyTheme(theme === 'dark');
        }
    }, [state.settings?.theme, state.isLoading]);

    // Derived state for easier consumption
    // Get documents filtered by active project
    const activeProjectDocuments = Object.values(state.documents).filter(doc => {
        if (state.activeProjectId) {
            return doc.projectId === state.activeProjectId;
        }
        // If no project active, maybe show all? Or show only those with no project?
        // Let's show only 'Uncategorized' (no projectId) if at root?
        // Actually, let's treat root as "All Projects" list, so this might not be relevant there.
        // But for "Uncategorized" documents, we might need a special ID or just null checks.
        return !doc.projectId;
    });


    return (
        <AppContext.Provider value={{ state: { ...state, pdfs: state.documents, activeProjectDocuments }, actions, dispatch }}>
            {children}
        </AppContext.Provider>
    );
}

// Hook to use app context
export function useApp() {
    const context = useContext(AppContext);
    if (!context) {
        throw new Error('useApp must be used within an AppProvider');
    }
    return context;
}

// Export actions for external use
export { ACTIONS };
