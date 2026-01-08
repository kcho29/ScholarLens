/**
 * Reader Sidebar - Document list for the reader
 */
import { FileText, FileCode, Presentation, Folder, ChevronRight, ArrowLeft } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';
import { Link } from 'react-router-dom';

export default function ReaderSidebar() {
    const { state, actions } = useApp();
    const activeProjectId = state.activeProjectId;
    const activeProject = activeProjectId ? state.projects[activeProjectId] : null;

    // Filter documents for current view
    const documents = Object.values(state.documents)
        .filter(doc => {
            if (activeProjectId) {
                return doc.projectId === activeProjectId;
            }
            // If no active project, maybe show all? Or just root docs?
            // For Reader context, showing all (grouped) or just flat list is common.
            // Let's mirror LibraryPage: if in project, show project docs. If root, show root docs.
            // But users might want to jump between ANY doc in Reader.
            // Let's stick to strict project scoping for now to match Library.
            return !doc.projectId;
        })
        .sort((a, b) => b.uploadedAt - a.uploadedAt);

    // Helper to get icon
    const getDocIcon = (type) => {
        switch (type) {
            case 'pdf': return <FileText size={14} className="text-red-500" />;
            case 'text': return <FileText size={14} className="text-gray-500" />;
            case 'markdown': return <FileCode size={14} className="text-blue-500" />;
            case 'html': return <FileCode size={14} className="text-orange-500" />;
            case 'pptx': return <Presentation size={14} className="text-orange-600" />;
            default: return <FileText size={14} />;
        }
    };

    return (
        <aside className="reader-sidebar">
            <div className="reader-sidebar-header">
                <div style={{ marginBottom: '0.5rem' }}>
                    <Link to="/library" className="btn-link" style={{ fontSize: '0.75rem', display: 'flex', alignItems: 'center', gap: '0.25rem' }}>
                        <ArrowLeft size={12} /> Back
                    </Link>
                </div>

                <h2 className="reader-sidebar-title" style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                    {activeProject ? (
                        <>
                            <Folder size={16} />
                            <span className="truncate">{activeProject.name}</span>
                        </>
                    ) : (
                        'Documents'
                    )}
                </h2>
            </div>

            <div className="reader-sidebar-content">
                {documents.length === 0 ? (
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
                        </div>
                    ))
                )}
            </div>
        </aside>
    );
}
