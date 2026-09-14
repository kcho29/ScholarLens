/**
 * Home Page - Dashboard with welcome and quick actions
 */
import { Link } from 'react-router-dom';
import {
    Upload, FileText, MessageSquare, Shield, Sparkles,
    BookOpen, Search, Lightbulb, HardDrive
} from 'lucide-react';
import { useApp } from '../contexts/AppContext';

export default function HomePage() {
    const { state } = useApp();
    const pdfCount = Object.keys(state.pdfs).length;
    const chatCount = state.projectChat.length;
    const marginaliaCount = Object.values(state.marginalia).flat().length;

    return (
        <div className="page-container">
            <div className="page-content">
                {/* Hero Section */}
                <section className="hero-section">
                    <h1 className="hero-title">
                        Read Smarter with AI
                    </h1>
                    <p className="hero-subtitle">
                        Upload your academic PDFs and get context-aware explanations
                        without breaking your reading flow. Powered by your local LLM.
                    </p>
                    <div className="hero-actions">
                        <Link to="/library" className="btn btn-primary">
                            <HardDrive size={18} />
                            Open Folder
                        </Link>
                        <Link to="/reader" className="btn btn-secondary">
                            <BookOpen size={18} />
                            Start Reading
                        </Link>
                    </div>

                    {/* Stats */}
                    <div className="stats-grid">
                        <div className="card stat-card">
                            <div className="stat-value">{pdfCount}</div>
                            <div className="stat-label">Documents</div>
                        </div>
                        <div className="card stat-card">
                            <div className="stat-value">{marginaliaCount}</div>
                            <div className="stat-label">Annotations</div>
                        </div>
                        <div className="card stat-card">
                            <div className="stat-value">{chatCount}</div>
                            <div className="stat-label">Conversations</div>
                        </div>
                    </div>
                </section>

                {/* Features */}
                <section style={{ marginTop: '4rem' }}>
                    <h2 style={{ fontSize: '1.5rem', fontWeight: 600, textAlign: 'center', marginBottom: '0.5rem' }}>
                        Intelligent Reading Experience
                    </h2>
                    <p style={{ textAlign: 'center', color: 'var(--color-text-secondary)', marginBottom: '2rem' }}>
                        Everything you need to understand complex academic papers
                    </p>

                    <div className="features-grid">
                        <div className="card feature-card">
                            <div className="feature-icon">
                                <MessageSquare size={24} />
                            </div>
                            <h3 className="feature-title">Context-Aware Chat</h3>
                            <p className="feature-desc">
                                Highlight any text and get instant explanations.
                                The AI understands exactly what you're reading.
                            </p>
                        </div>

                        <div className="card feature-card">
                            <div className="feature-icon">
                                <Shield size={24} />
                            </div>
                            <h3 className="feature-title">Spoiler Guard</h3>
                            <p className="feature-desc">
                                Reading linearly? The AI won't reveal conclusions
                                or results until you get there naturally.
                            </p>
                        </div>

                        <div className="card feature-card">
                            <div className="feature-icon">
                                <Search size={24} />
                            </div>
                            <h3 className="feature-title">Cross-Reference</h3>
                            <p className="feature-desc">
                                Ask about concepts across all your documents.
                                Find related discussions in other papers.
                            </p>
                        </div>

                        <div className="card feature-card">
                            <div className="feature-icon">
                                <Lightbulb size={24} />
                            </div>
                            <h3 className="feature-title">Define Anything</h3>
                            <p className="feature-desc">
                                Unfamiliar term? Get clear definitions with
                                context from your current reading position.
                            </p>
                        </div>

                        <div className="card feature-card">
                            <div className="feature-icon">
                                <FileText size={24} />
                            </div>
                            <h3 className="feature-title">Filesystem Native</h3>
                            <p className="feature-desc">
                                Open any folder from your computer and instantly
                                browse its documents. No uploading required.
                            </p>
                        </div>

                        <div className="card feature-card">
                            <div className="feature-icon">
                                <Sparkles size={24} />
                            </div>
                            <h3 className="feature-title">Local LLM</h3>
                            <p className="feature-desc">
                                Your data never leaves your machine. Works with
                                LM Studio, Ollama, or any OpenAI-compatible API.
                            </p>
                        </div>
                    </div>
                </section>

                {/* Quick Actions */}
                {pdfCount > 0 && (
                    <section style={{ marginTop: '4rem' }}>
                        <h2 style={{ fontSize: '1.25rem', fontWeight: 600, marginBottom: '1rem' }}>
                            Recent Documents
                        </h2>
                        <div className="documents-grid">
                            {Object.values(state.pdfs)
                                .sort((a, b) => b.uploadedAt - a.uploadedAt)
                                .slice(0, 4)
                                .map((pdf) => (
                                    <Link
                                        key={pdf.id}
                                        to={`/reader?doc=${pdf.id}`}
                                        className="card document-card"
                                        style={{ textDecoration: 'none', color: 'inherit' }}
                                    >
                                        <div className="document-icon">
                                            <FileText size={20} />
                                        </div>
                                        <div className="document-info">
                                            <div className="document-name">{pdf.name}</div>
                                            <div className="document-meta">
                                                {new Date(pdf.uploadedAt).toLocaleDateString()}
                                            </div>
                                        </div>
                                    </Link>
                                ))}
                        </div>
                    </section>
                )}
            </div>
        </div>
    );
}
