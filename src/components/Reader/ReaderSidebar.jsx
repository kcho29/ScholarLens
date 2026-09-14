/**
 * Reader Sidebar - Document list + Table of Contents with add/remove
 */
import { useState, useCallback, useRef } from 'react';
import { FileText, FileCode, Presentation, Folder, ArrowLeft, HardDrive, Globe, Plus, Trash2, X, Link as LinkIcon, Loader2, List, ChevronRight } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';
import { getDocumentType } from '../../services/documentTypes';
import { Link } from 'react-router-dom';

export default function ReaderSidebar() {
    const { state, actions } = useApp();
    const [sidebarTab, setSidebarTab] = useState('docs'); // 'docs' | 'toc'
    const [confirmDeleteId, setConfirmDeleteId] = useState(null);
    const [showUrlInput, setShowUrlInput] = useState(false);
    const [urlInput, setUrlInput] = useState('');
    const [isFetchingUrl, setIsFetchingUrl] = useState(false);
    const [urlError, setUrlError] = useState('');
    const fileInputRef = useRef(null);
    const activeProjectId = state.activeProjectId;
    const activeProject = activeProjectId ? state.projects[activeProjectId] : null;
    const activeDocId = state.activeDocId;

    // Document sections (TOC) for the active document
    const sections = activeDocId ? (state.documentSections?.[activeDocId] || []) : [];

    // Filter documents for current view
    const documents = Object.values(state.documents)
        .filter(doc => {
            if (activeProjectId) {
                return doc.projectId === activeProjectId;
            }
            return !doc.projectId;
        })
        .sort((a, b) => b.uploadedAt - a.uploadedAt);

    const getDocIcon = (type) => {
        switch (type) {
            case 'pdf': return <FileText size={14} className="text-red-500" />;
            case 'text': return <FileText size={14} className="text-gray-500" />;
            case 'markdown': return <FileCode size={14} className="text-blue-500" />;
            case 'html': return <FileCode size={14} className="text-orange-500" />;
            case 'pptx': return <Presentation size={14} className="text-orange-600" />;
            case 'web': return <Globe size={14} className="text-emerald-500" />;
            default: return <FileText size={14} />;
        }
    };

    const handleFileSelect = useCallback(async (e) => {
        const files = Array.from(e.target.files);
        for (const file of files) {
            if (getDocumentType(file)) {
                await actions.addDocument(file, activeProjectId);
            }
        }
        e.target.value = '';
    }, [actions, activeProjectId]);

    const handleRemoveDoc = useCallback((e, docId) => {
        e.stopPropagation();
        if (confirmDeleteId === docId) {
            actions.removeDocument(docId);
            setConfirmDeleteId(null);
        } else {
            setConfirmDeleteId(docId);
        }
    }, [actions, confirmDeleteId]);

    const handleUrlSubmit = useCallback(async () => {
        if (!urlInput.trim()) return;
        try { new URL(urlInput.trim()); } catch { setUrlError('Invalid URL'); return; }
        setIsFetchingUrl(true);
        setUrlError('');
        try {
            const { fetchUrl, extractArticle } = await import('../../services/webArticleService');
            const result = await fetchUrl(urlInput.trim());
            if (result.type === 'pdf') {
                const url = new URL(result.finalUrl);
                const filename = url.pathname.split('/').pop() || 'document.pdf';
                const file = new File([result.pdfBlob], filename, { type: 'application/pdf' });
                await actions.addDocument(file, activeProjectId);
            } else {
                const article = extractArticle(result.html, result.finalUrl);
                await actions.addWebDocument(article, activeProjectId);
            }
            setUrlInput('');
            setShowUrlInput(false);
        } catch (err) {
            setUrlError(err.message || 'Failed to fetch');
        } finally {
            setIsFetchingUrl(false);
        }
    }, [urlInput, actions, activeProjectId]);

    const handleJumpToSection = (section) => {
        window.dispatchEvent(new CustomEvent('jump-to-page', { detail: { page: section.startPage } }));
    };

    return (
        <aside className="reader-sidebar">
            <div className="reader-sidebar-header">
                <div style={{ marginBottom: '0.5rem', display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
                    <Link to="/library" className="btn-link" style={{ fontSize: '0.75rem', display: 'flex', alignItems: 'center', gap: '0.25rem' }}>
                        <ArrowLeft size={12} /> Back
                    </Link>
                    <div style={{ display: 'flex', gap: '0.125rem' }}>
                        <button
                            onClick={() => { setShowUrlInput(v => !v); setUrlError(''); }}
                            className={`btn btn-ghost btn-icon ${showUrlInput ? 'active' : ''}`}
                            title="Import from URL"
                            style={{ width: '28px', height: '28px', ...(showUrlInput ? { background: 'rgba(99,102,241,0.15)', color: 'var(--color-accent-light)' } : {}) }}
                        >
                            <LinkIcon size={14} />
                        </button>
                        <button
                            onClick={() => fileInputRef.current?.click()}
                            className="btn btn-ghost btn-icon"
                            title="Add file"
                            style={{ width: '28px', height: '28px' }}
                        >
                            <Plus size={14} />
                        </button>
                    </div>
                    <input
                        ref={fileInputRef}
                        type="file"
                        accept=".pdf,.txt,.md,.markdown,.html,.htm,.pptx"
                        multiple
                        onChange={handleFileSelect}
                        style={{ display: 'none' }}
                    />
                </div>

                <h2 className="reader-sidebar-title" style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                    {activeProject ? (
                        <>
                            {activeProject.isDirectory ? <HardDrive size={16} /> : <Folder size={16} />}
                            <span className="truncate">{activeProject.name}</span>
                        </>
                    ) : (
                        'Documents'
                    )}
                </h2>

                {/* Tabs */}
                <div style={{
                    display: 'flex', gap: '0', marginTop: '0.5rem',
                    borderBottom: '1px solid var(--color-border)',
                }}>
                    <button
                        onClick={() => setSidebarTab('docs')}
                        style={{
                            flex: 1, padding: '0.375rem 0', fontSize: '0.6875rem', fontWeight: 500,
                            background: 'none', border: 'none', cursor: 'pointer',
                            color: sidebarTab === 'docs' ? 'var(--color-accent-light)' : 'var(--color-text-muted)',
                            borderBottom: sidebarTab === 'docs' ? '2px solid var(--color-accent-light)' : '2px solid transparent',
                            transition: 'color 0.15s, border-color 0.15s',
                        }}
                    >
                        Documents
                    </button>
                    <button
                        onClick={() => setSidebarTab('toc')}
                        style={{
                            flex: 1, padding: '0.375rem 0', fontSize: '0.6875rem', fontWeight: 500,
                            background: 'none', border: 'none', cursor: 'pointer',
                            color: sidebarTab === 'toc' ? 'var(--color-accent-light)' : 'var(--color-text-muted)',
                            borderBottom: sidebarTab === 'toc' ? '2px solid var(--color-accent-light)' : '2px solid transparent',
                            transition: 'color 0.15s, border-color 0.15s',
                        }}
                    >
                        Contents
                    </button>
                </div>
            </div>

            {showUrlInput && (
                <div style={{ padding: '0.5rem 0.75rem', borderBottom: '1px solid var(--color-border)', background: 'var(--color-bg-tertiary)' }}>
                    <div style={{ display: 'flex', gap: '0.375rem' }}>
                        <input
                            type="text"
                            value={urlInput}
                            onChange={(e) => { setUrlInput(e.target.value); setUrlError(''); }}
                            onKeyDown={(e) => { if (e.key === 'Enter') handleUrlSubmit(); if (e.key === 'Escape') { setShowUrlInput(false); setUrlError(''); } }}
                            placeholder="Paste URL..."
                            disabled={isFetchingUrl}
                            autoFocus
                            style={{
                                flex: 1, padding: '0.375rem 0.5rem', fontSize: '0.75rem',
                                background: 'var(--color-bg-secondary)', border: '1px solid var(--color-border)',
                                borderRadius: 'var(--radius-sm)', color: 'var(--color-text-primary)', outline: 'none',
                                minWidth: 0,
                            }}
                        />
                        <button
                            onClick={handleUrlSubmit}
                            disabled={isFetchingUrl || !urlInput.trim()}
                            className="btn btn-primary"
                            style={{ padding: '0.375rem 0.5rem', fontSize: '0.6875rem', whiteSpace: 'nowrap' }}
                        >
                            {isFetchingUrl ? <Loader2 size={12} className="spin" /> : 'Add'}
                        </button>
                    </div>
                    {urlError && (
                        <p style={{ fontSize: '0.625rem', color: 'var(--color-error)', marginTop: '0.25rem' }}>{urlError}</p>
                    )}
                </div>
            )}

            <div className="reader-sidebar-content">
                {sidebarTab === 'docs' ? (
                    /* ---- Documents Tab ---- */
                    documents.length === 0 ? (
                        <div className="p-4 text-center text-sm text-gray-400">
                            No documents in this {activeProject ? 'folder' : 'view'}
                        </div>
                    ) : (
                        documents.map((doc) => (
                            <div
                                key={doc.id}
                                className={`file-item ${state.activeDocId === doc.id ? 'active' : ''}`}
                                onClick={() => actions.setActiveDocument(doc.id)}
                            >
                                <div className="file-item-icon">
                                    {getDocIcon(doc.type)}
                                </div>
                                <div className="file-item-info">
                                    <div className="file-item-name">{doc.name}</div>
                                    <div className="file-item-meta">
                                        {new Date(doc.uploadedAt).toLocaleDateString()}
                                    </div>
                                </div>
                                {confirmDeleteId === doc.id ? (
                                    <div style={{ display: 'flex', alignItems: 'center', gap: '0.25rem', flexShrink: 0 }}>
                                        <button
                                            onClick={(e) => handleRemoveDoc(e, doc.id)}
                                            style={{ fontSize: '0.625rem', color: 'var(--color-error)', fontWeight: 600, background: 'none', border: 'none', cursor: 'pointer' }}
                                        >
                                            Delete
                                        </button>
                                        <button
                                            onClick={(e) => { e.stopPropagation(); setConfirmDeleteId(null); }}
                                            className="btn btn-ghost btn-icon"
                                            style={{ width: '20px', height: '20px' }}
                                        >
                                            <X size={10} />
                                        </button>
                                    </div>
                                ) : (
                                    <button
                                        onClick={(e) => handleRemoveDoc(e, doc.id)}
                                        className="btn btn-ghost btn-icon"
                                        title="Remove document"
                                        style={{
                                            width: '24px', height: '24px',
                                            opacity: 0, flexShrink: 0,
                                            transition: 'opacity 0.15s',
                                        }}
                                        onMouseEnter={(e) => e.currentTarget.style.opacity = 1}
                                    >
                                        <Trash2 size={12} style={{ color: 'var(--color-text-muted)' }} />
                                    </button>
                                )}
                            </div>
                        ))
                    )
                ) : (
                    /* ---- Table of Contents Tab ---- */
                    !activeDocId ? (
                        <div style={{ padding: '2rem 1rem', textAlign: 'center', color: 'var(--color-text-muted)', fontSize: '0.8125rem' }}>
                            Select a document to view its contents
                        </div>
                    ) : sections.length === 0 ? (
                        <div style={{ padding: '2rem 1rem', textAlign: 'center', color: 'var(--color-text-muted)', fontSize: '0.8125rem' }}>
                            <List size={20} style={{ margin: '0 auto 0.5rem', opacity: 0.5 }} />
                            <p>No table of contents detected</p>
                            <p style={{ fontSize: '0.6875rem', marginTop: '0.25rem', opacity: 0.7 }}>
                                This document may not have structured headings
                            </p>
                        </div>
                    ) : (
                        <div style={{ padding: '0.25rem 0' }}>
                            {sections.map((section, idx) => (
                                <button
                                    key={idx}
                                    onClick={() => handleJumpToSection(section)}
                                    style={{
                                        display: 'flex', alignItems: 'flex-start', gap: '0.5rem',
                                        width: '100%', textAlign: 'left',
                                        padding: `0.5rem 0.75rem 0.5rem ${0.75 + section.level * 0.75}rem`,
                                        background: 'none', border: 'none', cursor: 'pointer',
                                        color: 'var(--color-text-secondary)',
                                        fontSize: section.level === 0 ? '0.8125rem' : '0.75rem',
                                        fontWeight: section.level === 0 ? 500 : 400,
                                        lineHeight: '1.35',
                                        transition: 'background 0.15s, color 0.15s',
                                        borderLeft: '2px solid transparent',
                                    }}
                                    onMouseEnter={(e) => {
                                        e.currentTarget.style.background = 'var(--color-bg-card-hover)';
                                        e.currentTarget.style.color = 'var(--color-text-primary)';
                                        e.currentTarget.style.borderLeftColor = 'var(--color-accent-light)';
                                    }}
                                    onMouseLeave={(e) => {
                                        e.currentTarget.style.background = 'none';
                                        e.currentTarget.style.color = 'var(--color-text-secondary)';
                                        e.currentTarget.style.borderLeftColor = 'transparent';
                                    }}
                                >
                                    <span style={{ flex: 1 }}>{section.title}</span>
                                    <span style={{
                                        fontSize: '0.625rem', color: 'var(--color-text-muted)',
                                        flexShrink: 0, marginTop: '0.125rem',
                                    }}>
                                        p.{section.startPage}
                                    </span>
                                </button>
                            ))}
                            {sections.some(s => s.heuristic) && (
                                <p style={{
                                    fontSize: '0.5625rem', color: 'var(--color-text-muted)',
                                    padding: '0.5rem 0.75rem', opacity: 0.6,
                                }}>
                                    Sections detected from headings (approximate)
                                </p>
                            )}
                        </div>
                    )
                )}
            </div>
        </aside>
    );
}
