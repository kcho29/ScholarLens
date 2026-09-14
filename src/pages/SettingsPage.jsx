/**
 * Settings Page - Full settings configuration
 */
import { useState, useEffect } from 'react';
import {
    Server, Cpu, Shield, Palette, Database,
    CheckCircle, XCircle, Loader, Trash2, Eye, EyeOff, Cloud,
    Monitor, Wifi, WifiOff, HardDrive
} from 'lucide-react';
import { useApp } from '../contexts/AppContext';
import { testConnection } from '../services/llm';
import { connectTunnel, disconnectTunnel, getTunnelStatus, isDevMode } from '../services/sshTunnel';
import * as storage from '../services/storage';

const GEMINI_MODELS = [
    { id: 'gemini-2.5-flash', label: 'Gemini 2.5 Flash (Recommended)' },
    { id: 'gemini-2.5-flash-lite', label: 'Gemini 2.5 Flash-Lite' },
    { id: 'gemini-2.5-pro', label: 'Gemini 2.5 Pro' },
];

export default function SettingsPage() {
    const { state, actions } = useApp();
    const [activeSection, setActiveSection] = useState('llm');

    // LLM Settings state
    const [provider, setProvider] = useState(state.settings.llmProvider || 'local');
    const [endpoint, setEndpoint] = useState(state.settings.llmEndpoint);
    const [model, setModel] = useState(state.settings.llmModel);
    const [geminiApiKey, setGeminiApiKey] = useState(state.settings.geminiApiKey || '');
    const [geminiModel, setGeminiModel] = useState(state.settings.geminiModel || 'gemini-2.5-flash');
    const [showApiKey, setShowApiKey] = useState(false);

    const [connectionStatus, setConnectionStatus] = useState(null);
    const [isSaving, setIsSaving] = useState(false);

    // SSH tunnel state
    const [sshExpanded, setSshExpanded] = useState(state.settings.sshEnabled || false);
    const [sshHost, setSshHost] = useState(state.settings.sshHost || '');
    const [sshUser, setSshUser] = useState(state.settings.sshUser || '');
    const [sshPort, setSshPort] = useState(state.settings.sshPort || 22);
    const [sshKeyPath, setSshKeyPath] = useState(state.settings.sshKeyPath || '~/.ssh/id_ed25519');
    const [sshRemotePort, setSshRemotePort] = useState(state.settings.sshRemotePort || 8000);
    const [sshLocalPort, setSshLocalPort] = useState(state.settings.sshLocalPort || 8000);
    const [tunnelStatus, setTunnelStatus] = useState(null); // null | 'connecting' | 'connected' | 'error'
    const [tunnelError, setTunnelError] = useState(null);

    // Sync status
    const [syncAvailable, setSyncAvailable] = useState(null); // null = checking, true/false

    // Check sync availability on mount
    useEffect(() => {
        storage.isSyncAvailable().then(setSyncAvailable);
    }, []);

    // Poll tunnel status on mount
    useEffect(() => {
        if (!isDevMode()) return;
        getTunnelStatus().then(status => {
            if (status.connected) {
                setTunnelStatus('connected');
                setSshExpanded(true);
            }
        });
    }, []);

    const handleTunnelConnect = async () => {
        setTunnelStatus('connecting');
        setTunnelError(null);
        const result = await connectTunnel({
            sshHost, sshUser, sshPort, sshKeyPath, sshRemotePort, sshLocalPort,
        });
        if (result.ok) {
            setTunnelStatus('connected');
            // Auto-update endpoint to use the tunneled port
            const tunnelEndpoint = `http://localhost:${sshLocalPort}/v1`;
            setEndpoint(tunnelEndpoint);
        } else {
            setTunnelStatus('error');
            setTunnelError(result.error || 'Failed to connect');
        }
    };

    const handleTunnelDisconnect = async () => {
        await disconnectTunnel();
        setTunnelStatus(null);
        setTunnelError(null);
    };

    const handleTestConnection = async () => {
        setConnectionStatus('testing');
        const success = await testConnection(
            provider,
            endpoint,
            geminiApiKey,
            geminiModel,
        );
        setConnectionStatus(success ? 'success' : 'error');
    };

    const handleSaveLLMSettings = async () => {
        setIsSaving(true);
        actions.setSettings({
            llmProvider: provider,
            llmEndpoint: endpoint,
            llmModel: model,
            geminiApiKey,
            geminiModel,
            sshEnabled: sshExpanded,
            sshHost,
            sshUser,
            sshPort,
            sshKeyPath,
            sshRemotePort,
            sshLocalPort,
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

    // Auto-test on mount for local provider
    useEffect(() => {
        if (provider === 'local') {
            handleTestConnection();
        }
    }, []);

    // Reset connection status when provider changes
    useEffect(() => {
        setConnectionStatus(null);
    }, [provider]);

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

                                    {/* Provider Toggle */}
                                    <div className="settings-item">
                                        <div className="settings-item-info">
                                            <div className="settings-item-label">Provider</div>
                                            <div className="settings-item-desc">
                                                Choose between a local LLM server or Google's Gemini API
                                            </div>
                                        </div>
                                    </div>
                                    <div style={{
                                        display: 'flex',
                                        gap: 0,
                                        marginBottom: '1.5rem',
                                        borderRadius: 'var(--radius-md)',
                                        overflow: 'hidden',
                                        border: '1px solid var(--color-border)',
                                    }}>
                                        <button
                                            onClick={() => setProvider('local')}
                                            style={{
                                                flex: 1,
                                                padding: '0.625rem 1rem',
                                                border: 'none',
                                                cursor: 'pointer',
                                                display: 'flex',
                                                alignItems: 'center',
                                                justifyContent: 'center',
                                                gap: '0.5rem',
                                                fontSize: '0.875rem',
                                                fontWeight: 500,
                                                transition: 'all 0.2s ease',
                                                background: provider === 'local'
                                                    ? 'var(--color-accent)'
                                                    : 'var(--color-bg-tertiary)',
                                                color: provider === 'local'
                                                    ? '#fff'
                                                    : 'var(--color-text-secondary)',
                                            }}
                                        >
                                            <Server size={16} />
                                            Local LLM
                                        </button>
                                        <button
                                            onClick={() => setProvider('gemini')}
                                            style={{
                                                flex: 1,
                                                padding: '0.625rem 1rem',
                                                border: 'none',
                                                borderLeft: '1px solid var(--color-border)',
                                                cursor: 'pointer',
                                                display: 'flex',
                                                alignItems: 'center',
                                                justifyContent: 'center',
                                                gap: '0.5rem',
                                                fontSize: '0.875rem',
                                                fontWeight: 500,
                                                transition: 'all 0.2s ease',
                                                background: provider === 'gemini'
                                                    ? 'var(--color-accent)'
                                                    : 'var(--color-bg-tertiary)',
                                                color: provider === 'gemini'
                                                    ? '#fff'
                                                    : 'var(--color-text-secondary)',
                                            }}
                                        >
                                            <Cloud size={16} />
                                            Gemini API
                                        </button>
                                    </div>

                                    {/* Local LLM Settings */}
                                    {provider === 'local' && (
                                        <>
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
                                                <ConnectionStatusIndicator status={connectionStatus} />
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

                                            {/* SSH Tunnel Section */}
                                            {isDevMode() ? (
                                                <div style={{
                                                    border: '1px solid var(--color-border)',
                                                    borderRadius: 'var(--radius-md)',
                                                    marginBottom: '1.5rem',
                                                    overflow: 'hidden',
                                                }}>
                                                    <button
                                                        onClick={() => setSshExpanded(!sshExpanded)}
                                                        style={{
                                                            width: '100%',
                                                            padding: '0.75rem 1rem',
                                                            background: 'var(--color-bg-tertiary)',
                                                            border: 'none',
                                                            cursor: 'pointer',
                                                            display: 'flex',
                                                            alignItems: 'center',
                                                            gap: '0.5rem',
                                                            fontSize: '0.875rem',
                                                            fontWeight: 500,
                                                            color: 'var(--color-text-primary)',
                                                        }}
                                                    >
                                                        <Monitor size={16} />
                                                        Remote SSH Tunnel
                                                        {tunnelStatus === 'connected' && (
                                                            <span style={{
                                                                marginLeft: 'auto',
                                                                display: 'flex',
                                                                alignItems: 'center',
                                                                gap: '0.375rem',
                                                                fontSize: '0.75rem',
                                                                color: 'var(--color-success)',
                                                            }}>
                                                                <Wifi size={12} />
                                                                Connected
                                                            </span>
                                                        )}
                                                        <span style={{
                                                            marginLeft: tunnelStatus === 'connected' ? 0 : 'auto',
                                                            transform: sshExpanded ? 'rotate(180deg)' : 'rotate(0)',
                                                            transition: 'transform 0.2s',
                                                            fontSize: '0.75rem',
                                                        }}>
                                                            &#9660;
                                                        </span>
                                                    </button>

                                                    {sshExpanded && (
                                                        <div style={{ padding: '1rem' }}>
                                                            <div style={{
                                                                display: 'grid',
                                                                gridTemplateColumns: '1fr 1fr',
                                                                gap: '0.75rem',
                                                                marginBottom: '0.75rem',
                                                            }}>
                                                                <div>
                                                                    <label style={{ fontSize: '0.75rem', color: 'var(--color-text-muted)', display: 'block', marginBottom: '0.25rem' }}>
                                                                        SSH Host
                                                                    </label>
                                                                    <input
                                                                        type="text"
                                                                        value={sshHost}
                                                                        onChange={(e) => setSshHost(e.target.value)}
                                                                        placeholder="192.168.1.x or hostname"
                                                                        className="input"
                                                                        style={{ width: '100%' }}
                                                                    />
                                                                </div>
                                                                <div>
                                                                    <label style={{ fontSize: '0.75rem', color: 'var(--color-text-muted)', display: 'block', marginBottom: '0.25rem' }}>
                                                                        SSH User
                                                                    </label>
                                                                    <input
                                                                        type="text"
                                                                        value={sshUser}
                                                                        onChange={(e) => setSshUser(e.target.value)}
                                                                        placeholder="username"
                                                                        className="input"
                                                                        style={{ width: '100%' }}
                                                                    />
                                                                </div>
                                                            </div>

                                                            <div style={{
                                                                display: 'grid',
                                                                gridTemplateColumns: '1fr 2fr',
                                                                gap: '0.75rem',
                                                                marginBottom: '0.75rem',
                                                            }}>
                                                                <div>
                                                                    <label style={{ fontSize: '0.75rem', color: 'var(--color-text-muted)', display: 'block', marginBottom: '0.25rem' }}>
                                                                        SSH Port
                                                                    </label>
                                                                    <input
                                                                        type="number"
                                                                        value={sshPort}
                                                                        onChange={(e) => setSshPort(Number(e.target.value))}
                                                                        className="input"
                                                                        style={{ width: '100%' }}
                                                                    />
                                                                </div>
                                                                <div>
                                                                    <label style={{ fontSize: '0.75rem', color: 'var(--color-text-muted)', display: 'block', marginBottom: '0.25rem' }}>
                                                                        Key Path
                                                                    </label>
                                                                    <input
                                                                        type="text"
                                                                        value={sshKeyPath}
                                                                        onChange={(e) => setSshKeyPath(e.target.value)}
                                                                        placeholder="~/.ssh/id_ed25519"
                                                                        className="input"
                                                                        style={{ width: '100%' }}
                                                                    />
                                                                </div>
                                                            </div>

                                                            <div style={{
                                                                display: 'grid',
                                                                gridTemplateColumns: '1fr 1fr',
                                                                gap: '0.75rem',
                                                                marginBottom: '1rem',
                                                            }}>
                                                                <div>
                                                                    <label style={{ fontSize: '0.75rem', color: 'var(--color-text-muted)', display: 'block', marginBottom: '0.25rem' }}>
                                                                        Remote LLM Port
                                                                    </label>
                                                                    <input
                                                                        type="number"
                                                                        value={sshRemotePort}
                                                                        onChange={(e) => setSshRemotePort(Number(e.target.value))}
                                                                        placeholder="8000"
                                                                        className="input"
                                                                        style={{ width: '100%' }}
                                                                    />
                                                                </div>
                                                                <div>
                                                                    <label style={{ fontSize: '0.75rem', color: 'var(--color-text-muted)', display: 'block', marginBottom: '0.25rem' }}>
                                                                        Local Forward Port
                                                                    </label>
                                                                    <input
                                                                        type="number"
                                                                        value={sshLocalPort}
                                                                        onChange={(e) => setSshLocalPort(Number(e.target.value))}
                                                                        placeholder="8000"
                                                                        className="input"
                                                                        style={{ width: '100%' }}
                                                                    />
                                                                </div>
                                                            </div>

                                                            <div style={{ display: 'flex', alignItems: 'center', gap: '0.75rem' }}>
                                                                {tunnelStatus === 'connected' ? (
                                                                    <button
                                                                        onClick={handleTunnelDisconnect}
                                                                        className="btn btn-secondary"
                                                                        style={{ color: 'var(--color-error)', borderColor: 'var(--color-error)' }}
                                                                    >
                                                                        <WifiOff size={14} />
                                                                        Disconnect
                                                                    </button>
                                                                ) : (
                                                                    <button
                                                                        onClick={handleTunnelConnect}
                                                                        className="btn btn-secondary"
                                                                        disabled={!sshHost || !sshUser || tunnelStatus === 'connecting'}
                                                                    >
                                                                        {tunnelStatus === 'connecting' ? (
                                                                            <><Loader size={14} style={{ animation: 'spin 1s linear infinite' }} /> Connecting...</>
                                                                        ) : (
                                                                            <><Wifi size={14} /> Connect</>
                                                                        )}
                                                                    </button>
                                                                )}

                                                                {tunnelStatus === 'connected' && (
                                                                    <span style={{ fontSize: '0.75rem', color: 'var(--color-success)', display: 'flex', alignItems: 'center', gap: '0.25rem' }}>
                                                                        <CheckCircle size={12} />
                                                                        Tunnel active on localhost:{sshLocalPort}
                                                                    </span>
                                                                )}
                                                            </div>

                                                            {tunnelStatus === 'error' && tunnelError && (
                                                                <div style={{
                                                                    marginTop: '0.75rem',
                                                                    padding: '0.625rem 0.75rem',
                                                                    background: 'rgba(239, 68, 68, 0.1)',
                                                                    borderRadius: 'var(--radius-sm)',
                                                                    border: '1px solid rgba(239, 68, 68, 0.2)',
                                                                    fontSize: '0.8125rem',
                                                                    color: 'var(--color-error)',
                                                                }}>
                                                                    {tunnelError}
                                                                </div>
                                                            )}
                                                        </div>
                                                    )}
                                                </div>
                                            ) : (
                                                <div style={{
                                                    padding: '0.75rem 1rem',
                                                    background: 'var(--color-bg-tertiary)',
                                                    borderRadius: 'var(--radius-md)',
                                                    fontSize: '0.8125rem',
                                                    color: 'var(--color-text-muted)',
                                                    marginBottom: '1.5rem',
                                                }}>
                                                    For remote inference, set the API Endpoint above to your remote server's URL directly (e.g. http://your-server:8000/v1).
                                                </div>
                                            )}
                                        </>
                                    )}

                                    {/* Gemini Settings */}
                                    {provider === 'gemini' && (
                                        <>
                                            <div className="settings-item">
                                                <div className="settings-item-info">
                                                    <div className="settings-item-label">API Key</div>
                                                    <div className="settings-item-desc">
                                                        Your Gemini API key from{' '}
                                                        <a
                                                            href="https://aistudio.google.com/apikey"
                                                            target="_blank"
                                                            rel="noopener noreferrer"
                                                            style={{ color: 'var(--color-accent-light)' }}
                                                        >
                                                            Google AI Studio
                                                        </a>
                                                    </div>
                                                </div>
                                            </div>
                                            <div style={{ marginBottom: '1.5rem' }}>
                                                <div style={{ display: 'flex', gap: '0.5rem' }}>
                                                    <div style={{ flex: 1, position: 'relative' }}>
                                                        <input
                                                            type={showApiKey ? 'text' : 'password'}
                                                            value={geminiApiKey}
                                                            onChange={(e) => setGeminiApiKey(e.target.value)}
                                                            placeholder="AIza..."
                                                            className="input"
                                                            style={{ width: '100%', paddingRight: '2.5rem' }}
                                                        />
                                                        <button
                                                            onClick={() => setShowApiKey(!showApiKey)}
                                                            style={{
                                                                position: 'absolute',
                                                                right: '0.5rem',
                                                                top: '50%',
                                                                transform: 'translateY(-50%)',
                                                                background: 'none',
                                                                border: 'none',
                                                                cursor: 'pointer',
                                                                color: 'var(--color-text-muted)',
                                                                padding: '0.25rem',
                                                                display: 'flex',
                                                                alignItems: 'center',
                                                            }}
                                                            title={showApiKey ? 'Hide API key' : 'Show API key'}
                                                        >
                                                            {showApiKey ? <EyeOff size={16} /> : <Eye size={16} />}
                                                        </button>
                                                    </div>
                                                    <button
                                                        onClick={handleTestConnection}
                                                        className="btn btn-secondary"
                                                    >
                                                        Test
                                                    </button>
                                                </div>
                                                <ConnectionStatusIndicator status={connectionStatus} />
                                            </div>

                                            <div className="settings-item">
                                                <div className="settings-item-info">
                                                    <div className="settings-item-label">Model</div>
                                                    <div className="settings-item-desc">
                                                        Choose a Gemini model. Flash models are faster and cheaper; Pro is more capable.
                                                    </div>
                                                </div>
                                            </div>
                                            <select
                                                value={geminiModel}
                                                onChange={(e) => setGeminiModel(e.target.value)}
                                                className="input"
                                                style={{ marginBottom: '1.5rem' }}
                                            >
                                                {GEMINI_MODELS.map(m => (
                                                    <option key={m.id} value={m.id}>{m.label}</option>
                                                ))}
                                            </select>
                                        </>
                                    )}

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
                                        <select
                                            className="input"
                                            style={{ width: 'auto' }}
                                            value={state.settings?.theme || 'system'}
                                            onChange={(e) => actions.setSettings({ theme: e.target.value })}
                                        >
                                            <option value="system">System (Auto)</option>
                                            <option value="light">Light Mode</option>
                                            <option value="dark">Dark Mode</option>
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

                                    <div className="settings-item" style={{ marginTop: '0.5rem' }}>
                                        <div className="settings-item-info">
                                            <div className="settings-item-label">Cross-Browser Sync</div>
                                            <div className="settings-item-desc">
                                                {syncAvailable === null
                                                    ? 'Checking sync server...'
                                                    : syncAvailable
                                                        ? 'Data is synced to disk — available in any browser on this machine'
                                                        : 'Browser-only storage — data stays in this browser\'s IndexedDB'}
                                            </div>
                                        </div>
                                        <span style={{
                                            display: 'flex',
                                            alignItems: 'center',
                                            gap: '0.375rem',
                                            fontSize: '0.8125rem',
                                            fontWeight: 500,
                                            color: syncAvailable
                                                ? 'var(--color-success)'
                                                : 'var(--color-text-muted)',
                                            whiteSpace: 'nowrap',
                                        }}>
                                            <HardDrive size={14} />
                                            {syncAvailable === null
                                                ? 'Checking...'
                                                : syncAvailable
                                                    ? 'Synced to disk'
                                                    : 'Browser-only'}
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

/**
 * Connection status indicator component
 */
function ConnectionStatusIndicator({ status }) {
    if (!status) return null;

    return (
        <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem', marginTop: '0.5rem' }}>
            {status === 'testing' && (
                <>
                    <Loader size={14} style={{ animation: 'spin 1s linear infinite' }} />
                    <span style={{ fontSize: '0.8125rem', color: 'var(--color-text-muted)' }}>
                        Testing connection...
                    </span>
                </>
            )}
            {status === 'success' && (
                <>
                    <CheckCircle size={14} style={{ color: 'var(--color-success)' }} />
                    <span style={{ fontSize: '0.8125rem', color: 'var(--color-success)' }}>
                        Connected
                    </span>
                </>
            )}
            {status === 'error' && (
                <>
                    <XCircle size={14} style={{ color: 'var(--color-error)' }} />
                    <span style={{ fontSize: '0.8125rem', color: 'var(--color-error)' }}>
                        Connection failed
                    </span>
                </>
            )}
        </div>
    );
}
