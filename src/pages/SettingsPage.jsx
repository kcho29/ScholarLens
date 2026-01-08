/**
 * Settings Page - Full settings configuration
 */
import { useState, useEffect } from 'react';
import {
    Server, Cpu, Shield, Palette, Database,
    CheckCircle, XCircle, Loader, Trash2
} from 'lucide-react';
import { useApp } from '../contexts/AppContext';
import { testConnection } from '../services/llm';
import * as storage from '../services/storage';

export default function SettingsPage() {
    const { state, actions } = useApp();
    const [activeSection, setActiveSection] = useState('llm');
    const [endpoint, setEndpoint] = useState(state.settings.llmEndpoint);
    const [model, setModel] = useState(state.settings.llmModel);
    const [connectionStatus, setConnectionStatus] = useState(null);
    const [isSaving, setIsSaving] = useState(false);

    const handleTestConnection = async () => {
        setConnectionStatus('testing');
        const success = await testConnection(endpoint);
        setConnectionStatus(success ? 'success' : 'error');
    };

    const handleSaveLLMSettings = async () => {
        setIsSaving(true);
        actions.setSettings({
            llmEndpoint: endpoint,
            llmModel: model,
        });
        await new Promise(r => setTimeout(r, 500));
        setIsSaving(false);
    };

    const handleClearData = async () => {
        if (confirm('Are you sure you want to clear all data? This cannot be undone.')) {
            await storage.clearAllData();
            window.location.reload();
        }
    };

    useEffect(() => {
        handleTestConnection();
    }, []);

    const sections = [
        { id: 'llm', label: 'LLM Configuration', icon: Server },
        { id: 'spoiler', label: 'Spoiler Guard', icon: Shield },
        { id: 'appearance', label: 'Appearance', icon: Palette },
        { id: 'data', label: 'Data & Storage', icon: Database },
    ];

    return (
        <div className="page-container">
            <div className="page-content">
                <h1 style={{ fontSize: '1.5rem', fontWeight: 600, marginBottom: '2rem' }}>
                    Settings
                </h1>

                <div className="settings-layout">
                    {/* Sidebar Navigation */}
                    <nav className="settings-nav">
                        {sections.map(({ id, label, icon: Icon }) => (
                            <div
                                key={id}
                                className={`settings-nav-item ${activeSection === id ? 'active' : ''}`}
                                onClick={() => setActiveSection(id)}
                            >
                                <Icon size={18} />
                                <span>{label}</span>
                            </div>
                        ))}
                    </nav>

                    {/* Content */}
                    <div className="card" style={{ padding: '1.5rem' }}>
                        {activeSection === 'llm' && (
                            <div>
                                <div className="settings-section">
                                    <h2 className="settings-section-title">LLM Configuration</h2>

                                    <div className="settings-item">
                                        <div className="settings-item-info">
                                            <div className="settings-item-label">API Endpoint</div>
                                            <div className="settings-item-desc">
                                                The URL of your local LLM server (LM Studio, Ollama, etc.)
                                            </div>
                                        </div>
                                    </div>
                                    <div style={{ marginBottom: '1.5rem' }}>
                                        <div style={{ display: 'flex', gap: '0.5rem' }}>
                                            <input
                                                type="text"
                                                value={endpoint}
                                                onChange={(e) => setEndpoint(e.target.value)}
                                                placeholder="http://localhost:1234/v1"
                                                className="input"
                                                style={{ flex: 1 }}
                                            />
                                            <button
                                                onClick={handleTestConnection}
                                                className="btn btn-secondary"
                                            >
                                                Test
                                            </button>
                                        </div>
                                        <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem', marginTop: '0.5rem' }}>
                                            {connectionStatus === 'testing' && (
                                                <>
                                                    <Loader size={14} style={{ animation: 'spin 1s linear infinite' }} />
                                                    <span style={{ fontSize: '0.8125rem', color: 'var(--color-text-muted)' }}>
                                                        Testing connection...
                                                    </span>
                                                </>
                                            )}
                                            {connectionStatus === 'success' && (
                                                <>
                                                    <CheckCircle size={14} style={{ color: 'var(--color-success)' }} />
                                                    <span style={{ fontSize: '0.8125rem', color: 'var(--color-success)' }}>
                                                        Connected
                                                    </span>
                                                </>
                                            )}
                                            {connectionStatus === 'error' && (
                                                <>
                                                    <XCircle size={14} style={{ color: 'var(--color-error)' }} />
                                                    <span style={{ fontSize: '0.8125rem', color: 'var(--color-error)' }}>
                                                        Connection failed
                                                    </span>
                                                </>
                                            )}
                                        </div>
                                    </div>

                                    <div className="settings-item">
                                        <div className="settings-item-info">
                                            <div className="settings-item-label">Model Name</div>
                                            <div className="settings-item-desc">
                                                Leave as default if your LLM server auto-selects the model
                                            </div>
                                        </div>
                                    </div>
                                    <input
                                        type="text"
                                        value={model}
                                        onChange={(e) => setModel(e.target.value)}
                                        placeholder="local-model"
                                        className="input"
                                        style={{ marginBottom: '1.5rem' }}
                                    />

                                    <button
                                        onClick={handleSaveLLMSettings}
                                        className="btn btn-primary"
                                        disabled={isSaving}
                                    >
                                        {isSaving ? 'Saving...' : 'Save Changes'}
                                    </button>
                                </div>
                            </div>
                        )}

                        {activeSection === 'spoiler' && (
                            <div>
                                <div className="settings-section">
                                    <h2 className="settings-section-title">Spoiler Guard</h2>

                                    <div className="settings-item">
                                        <div className="settings-item-info">
                                            <div className="settings-item-label">Enable Spoiler Guard</div>
                                            <div className="settings-item-desc">
                                                When enabled, the AI will not reveal findings, results, or conclusions
                                                from later sections of papers. It will only explain based on general
                                                knowledge or text preceding your current reading position.
                                            </div>
                                        </div>
                                        <button
                                            className={`toggle-switch ${state.settings.spoilerMode ? 'active' : ''}`}
                                            onClick={() => actions.setSettings({ spoilerMode: !state.settings.spoilerMode })}
                                        />
                                    </div>

                                    <div style={{
                                        marginTop: '1rem',
                                        padding: '1rem',
                                        background: 'rgba(99, 102, 241, 0.1)',
                                        borderRadius: 'var(--radius-md)',
                                        border: '1px solid rgba(99, 102, 241, 0.2)'
                                    }}>
                                        <p style={{ fontSize: '0.875rem', color: 'var(--color-text-secondary)' }}>
                                            <strong>Tip:</strong> Turn off Spoiler Guard when you've finished reading
                                            and want to discuss the paper's full findings with the AI.
                                        </p>
                                    </div>
                                </div>
                            </div>
                        )}

                        {activeSection === 'appearance' && (
                            <div>
                                <div className="settings-section">
                                    <h2 className="settings-section-title">Appearance</h2>

                                    <div className="settings-item">
                                        <div className="settings-item-info">
                                            <div className="settings-item-label">Theme</div>
                                            <div className="settings-item-desc">
                                                Choose your preferred color scheme
                                            </div>
                                        </div>
                                        <select className="input" style={{ width: 'auto' }} disabled>
                                            <option>Dark (Default)</option>
                                            <option>Light (Coming Soon)</option>
                                        </select>
                                    </div>

                                    <p style={{
                                        fontSize: '0.8125rem',
                                        color: 'var(--color-text-muted)',
                                        marginTop: '1rem'
                                    }}>
                                        More appearance options coming in future updates.
                                    </p>
                                </div>
                            </div>
                        )}

                        {activeSection === 'data' && (
                            <div>
                                <div className="settings-section">
                                    <h2 className="settings-section-title">Data & Storage</h2>

                                    <div className="settings-item">
                                        <div className="settings-item-info">
                                            <div className="settings-item-label">Documents Stored</div>
                                            <div className="settings-item-desc">
                                                PDFs are stored locally in your browser's IndexedDB
                                            </div>
                                        </div>
                                        <span style={{
                                            fontSize: '1.5rem',
                                            fontWeight: 600,
                                            color: 'var(--color-accent-light)'
                                        }}>
                                            {Object.keys(state.pdfs).length}
                                        </span>
                                    </div>

                                    <div className="settings-item">
                                        <div className="settings-item-info">
                                            <div className="settings-item-label">Chat History</div>
                                            <div className="settings-item-desc">
                                                All conversations are stored locally
                                            </div>
                                        </div>
                                        <span style={{
                                            fontSize: '1.5rem',
                                            fontWeight: 600,
                                            color: 'var(--color-accent-light)'
                                        }}>
                                            {state.projectChat.length + Object.values(state.marginalia).flat().length}
                                        </span>
                                    </div>

                                    <div style={{ marginTop: '1.5rem' }}>
                                        <button
                                            onClick={handleClearData}
                                            className="btn btn-secondary"
                                            style={{ color: 'var(--color-error)', borderColor: 'var(--color-error)' }}
                                        >
                                            <Trash2 size={16} />
                                            Clear All Data
                                        </button>
                                        <p style={{
                                            fontSize: '0.75rem',
                                            color: 'var(--color-text-muted)',
                                            marginTop: '0.5rem'
                                        }}>
                                            This will delete all documents and chat history. Settings will be preserved.
                                        </p>
                                    </div>
                                </div>
                            </div>
                        )}
                    </div>
                </div>
            </div>
        </div>
    );
}
