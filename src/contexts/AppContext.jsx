/**
 * App Context - Global state management for ScholarLens
 * Manages Documents, Projects, chats, marginalia, and settings
 */
import { createContext, useContext, useReducer, useEffect, useCallback, useRef, useMemo } from 'react';
import * as storage from '../services/storage';
import { getDocumentType, DOCUMENT_TYPES } from '../services/documentTypes';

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
    marginalia: {},          // { docId: [{ id, selection, position, messages }] }
    activeMarginalia: null,

    // UI state
    activeTab: 'marginalia', // 'marginalia' | 'project'
    isLoading: true,

    // Settings
    settings: {
        llmEndpoint: 'http://127.0.0.1:1234/v1',
        llmModel: 'local-model',
        spoilerMode: true,
    },

    // Text content cache (in memory, not persisted)
    textContent: {},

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

    // Chat Actions
    ADD_PROJECT_MESSAGE: 'ADD_PROJECT_MESSAGE',
    SET_PROJECT_CHAT: 'SET_PROJECT_CHAT',

    // Marginalia Actions
    ADD_MARGINALIA: 'ADD_MARGINALIA',
    UPDATE_MARGINALIA: 'UPDATE_MARGINALIA',
    DELETE_MARGINALIA: 'DELETE_MARGINALIA',
    CLEAR_MARGINALIA: 'CLEAR_MARGINALIA',
    TOGGLE_FULLSCREEN: 'TOGGLE_FULLSCREEN',
    SET_ACTIVE_MARGINALIA: 'SET_ACTIVE_MARGINALIA',

    // UI Actions
    SET_ACTIVE_TAB: 'SET_ACTIVE_TAB',
    SET_SETTINGS: 'SET_SETTINGS',
    SET_SELECTION: 'SET_SELECTION',
    CLEAR_SELECTION: 'CLEAR_SELECTION',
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

        case ACTIONS.ADD_PROJECT_MESSAGE:
            return {
                ...state,
                projectChat: [...state.projectChat, action.payload],
            };

        case ACTIONS.SET_PROJECT_CHAT:
            return { ...state, projectChat: action.payload };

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

        case ACTIONS.SET_ACTIVE_TAB:
            return { ...state, activeTab: action.payload };

        case ACTIONS.SET_SETTINGS:
            return {
                ...state,
                settings: { ...state.settings, ...action.payload },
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

    // Load initial state from IndexedDB
    useEffect(() => {
        async function loadState() {
            try {
                const [documents, projects, chats, marginaliaData, settings] = await Promise.all([
                    storage.getDocuments(),
                    storage.getProjects(),
                    storage.getChats(),
                    storage.getAllMarginalia(),
                    storage.getSettings(),
                ]);

                dispatch({
                    type: ACTIONS.LOAD_STATE,
                    payload: {
                        documents,
                        projects,
                        // Load stored chat for initial project if one exists? 
                        // For now redundant, will be loaded by effect when activeProjectId changes
                        projectChat: [],
                        marginalia: marginaliaData,
                        settings,
                        activeDocId: null, // Start with no active doc
                    },
                });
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
            addProject: async (name) => {
                const id = `proj-${Date.now()}-${Math.random().toString(36).substr(2, 9)}`;
                const project = {
                    id,
                    name,
                    createdAt: Date.now(),
                };

                await storage.saveProject(project);
                dispatch({ type: ACTIONS.ADD_PROJECT, payload: project });
                return id;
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
