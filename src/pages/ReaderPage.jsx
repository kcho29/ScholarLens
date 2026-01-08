/**
 * Reader Page - Full PDF reading experience with chat
 * Supports resizable and togglable sidebar/rail panels
 */
import { useState, useEffect, useCallback, useRef } from 'react';
import { useSearchParams, Link } from 'react-router-dom';
import { FileText, Upload, PanelLeftClose, PanelLeftOpen, PanelRightClose, PanelRightOpen } from 'lucide-react';
import { useApp } from '../contexts/AppContext';
import ReaderSidebar from '../components/Reader/ReaderSidebar';
import ReaderMain from '../components/Reader/ReaderMain';
import ReaderRail from '../components/Reader/ReaderRail';

const MIN_PANEL_WIDTH = 200;
const MAX_PANEL_WIDTH = 500;
const DEFAULT_SIDEBAR_WIDTH = 280;
const DEFAULT_RAIL_WIDTH = 380;

export default function ReaderPage() {
    const { state, actions } = useApp();
    const [searchParams] = useSearchParams();
    const docId = searchParams.get('doc');

    // Panel state
    const [sidebarWidth, setSidebarWidth] = useState(DEFAULT_SIDEBAR_WIDTH);
    const [railWidth, setRailWidth] = useState(DEFAULT_RAIL_WIDTH);
    const [sidebarCollapsed, setSidebarCollapsed] = useState(false);
    const [railCollapsed, setRailCollapsed] = useState(false);

    // Resize state
    const [isResizing, setIsResizing] = useState(null); // 'sidebar' | 'rail' | null
    const containerRef = useRef(null);

    // Set active document from URL if present
    useEffect(() => {
        if (docId && state.documents[docId]) {
            actions.setActiveDocument(docId);
        }
    }, [docId, state.documents, actions]);

    // Handle resize
    const handleMouseDown = useCallback((panel) => (e) => {
        e.preventDefault();
        setIsResizing(panel);
    }, []);

    const handleMouseMove = useCallback((e) => {
        if (!isResizing || !containerRef.current) return;

        const containerRect = containerRef.current.getBoundingClientRect();

        if (isResizing === 'sidebar') {
            const newWidth = e.clientX - containerRect.left;
            setSidebarWidth(Math.max(MIN_PANEL_WIDTH, Math.min(MAX_PANEL_WIDTH, newWidth)));
        } else if (isResizing === 'rail') {
            const newWidth = containerRect.right - e.clientX;
            setRailWidth(Math.max(MIN_PANEL_WIDTH, Math.min(MAX_PANEL_WIDTH, newWidth)));
        }
    }, [isResizing]);

    const handleMouseUp = useCallback(() => {
        setIsResizing(null);
    }, []);

    // Add/remove event listeners for resize
    useEffect(() => {
        if (isResizing) {
            document.addEventListener('mousemove', handleMouseMove);
            document.addEventListener('mouseup', handleMouseUp);
            document.body.style.cursor = 'col-resize';
            document.body.style.userSelect = 'none';
        }

        return () => {
            document.removeEventListener('mousemove', handleMouseMove);
            document.removeEventListener('mouseup', handleMouseUp);
            document.body.style.cursor = '';
            document.body.style.userSelect = '';
        };
    }, [isResizing, handleMouseMove, handleMouseUp]);

    const hasDocuments = Object.keys(state.documents).length > 0;

    if (state.isLoading) {
        return (
            <div className="loading-container">
                <div className="loading-spinner"></div>
                <p>Loading your library...</p>
            </div>
        );
    }

    if (!hasDocuments) {
        return (
            <div className="page-container flex items-center justify-center">
                <div className="text-center">
                    <h2 className="text-2xl font-bold text-gray-800 mb-4">No Documents Found</h2>
                    <p className="text-gray-600 mb-6">Upload some documents to get started.</p>
                    <a href="/library" className="btn btn-primary">Go to Library</a>
                </div>
            </div>
        );
    }

    // Layout constants
    const effectiveSidebarCollapsed = sidebarCollapsed || state.isFullscreen;

    return (
        <div
            ref={containerRef}
            className="reader-layout"
            style={{
                gridTemplateColumns: effectiveSidebarCollapsed && railCollapsed
                    ? '0px 1fr 0px'
                    : effectiveSidebarCollapsed
                        ? `0px 1fr auto ${railWidth}px`
                        : railCollapsed
                            ? `${sidebarWidth}px auto 1fr 0px`
                            : `${sidebarWidth}px auto 1fr auto ${railWidth}px`,
            }}
        >
            {/* Sidebar */}
            <div
                className={`reader-sidebar ${effectiveSidebarCollapsed ? 'collapsed' : ''}`}
                style={{ width: effectiveSidebarCollapsed ? 0 : sidebarWidth, overflow: 'hidden' }}
            >
                {!effectiveSidebarCollapsed && <ReaderSidebar />}
            </div>

            {/* Sidebar resize handle */}
            {!effectiveSidebarCollapsed && (
                <div
                    className="resize-handle"
                    onMouseDown={handleMouseDown('sidebar')}
                />
            )}

            {/* Sidebar toggle button (hidden in fullscreen) */}
            {!state.isFullscreen && (
                <button
                    className="panel-toggle panel-toggle-left"
                    onClick={() => setSidebarCollapsed(!sidebarCollapsed)}
                    title={sidebarCollapsed ? 'Show sidebar' : 'Hide sidebar'}
                >
                    {sidebarCollapsed ? <PanelLeftOpen size={16} /> : <PanelLeftClose size={16} />}
                </button>
            )}

            {/* Main content */}
            <ReaderMain />

            {/* Rail toggle button */}
            <button
                className="panel-toggle panel-toggle-right"
                onClick={() => setRailCollapsed(!railCollapsed)}
                title={railCollapsed ? 'Show chat panel' : 'Hide chat panel'}
            >
                {railCollapsed ? <PanelRightOpen size={16} /> : <PanelRightClose size={16} />}
            </button>

            {/* Rail resize handle */}
            {!railCollapsed && (
                <div
                    className="resize-handle"
                    onMouseDown={handleMouseDown('rail')}
                />
            )}

            {/* Rail */}
            <div
                className={`reader-rail ${railCollapsed ? 'collapsed' : ''}`}
                style={{ width: railCollapsed ? 0 : railWidth, overflow: 'hidden' }}
            >
                {!railCollapsed && <ReaderRail />}
            </div>
        </div>
    );
}
