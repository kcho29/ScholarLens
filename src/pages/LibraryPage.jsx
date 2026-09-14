/**
 * Library Page - Document management with upload and projects
 */
import { useState, useCallback, useMemo } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { Upload, FileText, Trash2, ExternalLink, FolderOpen, Folder, ChevronRight, FileCode, Presentation, Home, RefreshCw, HardDrive, Globe, Loader2 } from 'lucide-react';
import { useApp } from '../contexts/AppContext';
import { getDocumentType, DOCUMENT_TYPES } from '../services/documentTypes';

export default function LibraryPage() {
    const { state, actions } = useApp();
    const [isDragging, setIsDragging] = useState(false);
    const [isRefreshing, setIsRefreshing] = useState(false);
    const [urlInput, setUrlInput] = useState('');
    const [isFetchingUrl, setIsFetchingUrl] = useState(false);
    const [urlError, setUrlError] = useState('');
    const navigate = useNavigate();

    // Determine current view (Root or Project)
    const activeProjectId = state.activeProjectId;
    const activeProject = activeProjectId ? state.projects[activeProjectId] : null;

    const handleUrlSubmit = async () => {
        if (!urlInput.trim()) return;
        try {
            new URL(urlInput.trim());
        } catch {
            setUrlError('Please enter a valid URL');
            return;
        }
        setIsFetchingUrl(true);
        setUrlError('');
        try {
            const { fetchUrl, extractArticle } = await import('../services/webArticleService');
            const result = await fetchUrl(urlInput.trim());

            if (result.type === 'pdf') {
                // Create a PDF document from the fetched blob
                const url = new URL(result.finalUrl);
                const filename = url.pathname.split('/').pop() || 'document.pdf';
                const file = new File([result.pdfBlob], filename, { type: 'application/pdf' });
                await actions.addDocument(file, activeProjectId);
            } else {
                // HTML article
                const article = extractArticle(result.html, result.finalUrl);
                await actions.addWebDocument(article, activeProjectId);
            }
            setUrlInput('');
        } catch (err) {
            setUrlError(err.message || 'Failed to fetch content');
        } finally {
            setIsFetchingUrl(false);
        }
    };

    const handleDragOver = useCallback((e) => {
        e.preventDefault();
        e.stopPropagation();
        setIsDragging(true);
    }, []);

    const handleDragLeave = useCallback((e) => {
        e.preventDefault();
        e.stopPropagation();
        setIsDragging(false);
    }, []);

    const handleDrop = useCallback(async (e) => {
        e.preventDefault();
        e.stopPropagation();
        setIsDragging(false);

        const files = Array.from(e.dataTransfer.files);

        // Filter for supported types
        const supportedFiles = files.filter(file => getDocumentType(file) !== null);

        for (const file of supportedFiles) {
            await actions.addDocument(file, activeProjectId);
        }
    }, [actions, activeProjectId]);

    const handleFileSelect = useCallback(async (e) => {
        const files = Array.from(e.target.files);
        for (const file of files) {
            if (getDocumentType(file)) {
                await actions.addDocument(file, activeProjectId);
            }
        }
        e.target.value = '';
    }, [actions, activeProjectId]);

    const handleOpenFolder = async () => {
        await actions.openDirectory();
    };

    const handleRefreshFolder = async () => {
        if (!activeProjectId) return;
        setIsRefreshing(true);
        try {
            await actions.refreshDirectory(activeProjectId);
        } finally {
            setIsRefreshing(false);
        }
    };

    const handleNavigateRoot = () => {
        actions.setActiveProject(null);
    };

    const handleNavigateProject = (projectId) => {
        actions.setActiveProject(projectId);
    };

    // Filter content based on current view
    const visibleProjects = useMemo(() => {
        if (activeProjectId) return []; // No sub-projects for now (1-level depth)
        return Object.values(state.projects).sort((a, b) => b.createdAt - a.createdAt);
    }, [state.projects, activeProjectId]);

    const visibleDocuments = useMemo(() => {
        // Filter documents by projectId vs activeProjectId
        // If activeProjectId is null, show those with NO projectId (Uncategorized)
        // OR show all? Let's show Uncategorized if at root.

        const docs = Object.values(state.documents);
        return docs.filter(doc => {
            if (activeProjectId) {
                return doc.projectId === activeProjectId;
            } else {
                return !doc.projectId; // Root only shows uncategorized docs
            }
        }).sort((a, b) => b.uploadedAt - a.uploadedAt);
    }, [state.documents, activeProjectId]);

    const formatFileSize = (bytes) => {
        if (!bytes) return 'Unknown size';
        const kb = bytes / 1024;
        if (kb < 1024) return `${kb.toFixed(1)} KB`;
        return `${(kb / 1024).toFixed(1)} MB`;
    };

    // Helper to get icon for document type
    const getDocIcon = (type) => {
        switch (type) {
            case 'pdf': return <FileText size={20} className="text-red-500" />;
            case 'text': return <FileText size={20} className="text-gray-500" />;
            case 'markdown': return <FileCode size={20} className="text-blue-500" />;
            case 'html': return <FileCode size={20} className="text-orange-500" />;
            case 'pptx': return <Presentation size={20} className="text-orange-600" />;
            default: return <FileText size={20} />;
        }
    };

    return (
        <div className="page-container">
            <div className="page-content">
                {/* Header & Breadcrumbs */}
                <div className="library-header">
                    <div>
                        <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem', marginBottom: '0.5rem', color: 'var(--color-text-secondary)', fontSize: '0.875rem' }}>
                            <button
                                onClick={handleNavigateRoot}
                                className={`btn-link ${!activeProjectId ? 'font-bold text-primary' : ''}`}
                                style={{ display: 'flex', alignItems: 'center', gap: '0.25rem', padding: 0 }}
                            >
                                <Home size={14} /> Library
                            </button>

                            {activeProject && (
                                <>
                                    <ChevronRight size={14} />
                                    <span className="font-bold text-primary">{activeProject.name}</span>
                                </>
                            )}
                        </div>

                        <h1 className="library-title">
                            {activeProject ? activeProject.name : 'Document Library'}
                        </h1>
                        <p style={{ color: 'var(--color-text-secondary)', fontSize: '0.875rem', marginTop: '0.25rem' }}>
                            {visibleProjects.length > 0 && `${visibleProjects.length} folders • `}
                            {visibleDocuments.length} document{visibleDocuments.length !== 1 ? 's' : ''}
                        </p>
                    </div>

                    <div style={{ display: 'flex', gap: '0.5rem' }}>
                        {!activeProjectId && (
                            <button
                                className="btn btn-primary"
                                onClick={handleOpenFolder}
                            >
                                <HardDrive size={18} />
                                Open Folder
                            </button>
                        )}
                        {activeProject && activeProject.dirHandle && (
                            <button
                                className="btn btn-secondary"
                                onClick={handleRefreshFolder}
                                disabled={isRefreshing}
                            >
                                <RefreshCw size={18} className={isRefreshing ? 'spin' : ''} />
                                {isRefreshing ? 'Scanning...' : 'Refresh'}
                            </button>
                        )}
                    </div>
                </div>



                {/* URL Import */}
                <div style={{
                    display: 'flex', gap: '0.5rem', alignItems: 'center',
                    marginBottom: '1rem', padding: '0.75rem 1rem',
                    background: 'var(--color-bg-secondary)', border: '1px solid var(--color-border)',
                    borderRadius: 'var(--radius-md)',
                }}>
                    <Globe size={18} style={{ color: 'var(--color-text-muted)', flexShrink: 0 }} />
                    <input
                        type="text"
                        value={urlInput}
                        onChange={(e) => { setUrlInput(e.target.value); setUrlError(''); }}
                        onKeyDown={(e) => { if (e.key === 'Enter') handleUrlSubmit(); }}
                        placeholder="Paste article URL..."
                        disabled={isFetchingUrl}
                        style={{
                            flex: 1, background: 'var(--color-bg-tertiary)', border: '1px solid var(--color-border)',
                            borderRadius: 'var(--radius-sm)', padding: '0.5rem 0.75rem',
                            fontSize: '0.875rem', color: 'var(--color-text-primary)', outline: 'none',
                        }}
                    />
                    <button
                        onClick={handleUrlSubmit}
                        disabled={isFetchingUrl || !urlInput.trim()}
                        className="btn btn-primary"
                        style={{ padding: '0.5rem 1rem', fontSize: '0.875rem', whiteSpace: 'nowrap' }}
                    >
                        {isFetchingUrl ? <Loader2 size={16} className="spin" /> : 'Import'}
                    </button>
                </div>
                {urlError && (
                    <p style={{ fontSize: '0.75rem', color: 'var(--color-error)', marginBottom: '0.75rem', marginTop: '-0.5rem' }}>
                        {urlError}
                    </p>
                )}

                {/* Upload Zone */}
                <label
                    className={`upload-zone ${isDragging ? 'active' : ''}`}
                    onDragOver={handleDragOver}
                    onDragLeave={handleDragLeave}
                    onDrop={handleDrop}
                >
                    <input
                        type="file"
                        // Accept all supported types
                        accept=".pdf,.txt,.md,.markdown,.html,.htm,.pptx"
                        multiple
                        onChange={handleFileSelect}
                        style={{ display: 'none' }}
                    />
                    <div className="upload-icon">
                        <Upload size={28} />
                    </div>
                    <p className="upload-text">
                        Drag and drop files here, or <strong>click to browse</strong>
                    </p>
                    <p style={{ fontSize: '0.75rem', color: 'var(--color-text-muted)', marginTop: '0.5rem' }}>
                        Supports PDF, TXT, MD, HTML, PPTX
                    </p>
                </label>

                {/* Content Grid */}
                {visibleProjects.length === 0 && visibleDocuments.length === 0 ? (
                    <div className="empty-state" style={{ marginTop: '3rem' }}>
                        <div className="empty-state-icon">
                            <FolderOpen size={28} />
                        </div>
                        <h3 className="empty-state-title">
                            {activeProjectId ? 'Empty Folder' : 'No Documents Yet'}
                        </h3>
                        <p className="empty-state-text">
                            Upload documents to start reading
                        </p>
                    </div>
                ) : (
                    <div className="library-content-wrapper" style={{ position: 'relative' }}>

                        <div className="documents-grid">
                            {/* Render Projects First */}
                            {visibleProjects.map(project => (
                                <div
                                    key={project.id}
                                    className="card document-card project-card with-connector"
                                    onClick={() => handleNavigateProject(project.id)}
                                    style={{ cursor: 'pointer', borderLeft: '4px solid var(--color-primary)' }}
                                >
                                    <div className="connector-dot" />
                                    <div className="document-icon" style={{ backgroundColor: 'var(--color-primary-light)', color: 'var(--color-primary)' }}>
                                        {project.isDirectory ? <HardDrive size={20} /> : <Folder size={20} />}
                                    </div>
                                    <div className="document-info">
                                        <div className="document-name">{project.name}</div>
                                        <div className="document-meta">
                                            Created {new Date(project.createdAt).toLocaleDateString()}
                                        </div>
                                    </div>
                                    <button
                                        className="btn btn-ghost btn-icon"
                                        onClick={(e) => {
                                            e.stopPropagation();
                                            if (confirm('Delete this folder and its contents?')) {
                                                actions.removeProject(project.id);
                                            }
                                        }}
                                        style={{ color: 'var(--color-error)' }}
                                    >
                                        <Trash2 size={16} />
                                    </button>
                                </div>
                            ))}

                            {/* Render Documents */}
                            {visibleDocuments.map((doc) => (
                                <div key={doc.id} className="card document-card with-connector">
                                    <div className="connector-dot" />
                                    <div className="document-icon">
                                        {getDocIcon(doc.type)}
                                    </div>
                                    <div className="document-info">
                                        <div className="document-name">{doc.name}</div>
                                        <div className="document-meta">
                                            {new Date(doc.uploadedAt).toLocaleDateString()} • {formatFileSize(doc.blob?.size)}
                                        </div>
                                    </div>
                                    <div className="document-actions" style={{ display: 'flex', gap: '0.25rem' }}>
                                        <Link
                                            to={`/reader?doc=${doc.id}`}
                                            className="btn btn-ghost btn-icon"
                                            title="Open in Reader"
                                            onClick={() => actions.setActiveDocument(doc.id)}
                                        >
                                            <ExternalLink size={16} />
                                        </Link>
                                        <button
                                            className="btn btn-ghost btn-icon"
                                            title="Delete"
                                            onClick={() => actions.removeDocument(doc.id)}
                                            style={{ color: 'var(--color-error)' }}
                                        >
                                            <Trash2 size={16} />
                                        </button>
                                    </div>
                                </div>
                            ))}
                        </div>
                    </div>
                )}
            </div>
        </div>
    );
}
