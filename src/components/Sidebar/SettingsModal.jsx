/**
 * SettingsModal - Configure LLM endpoint and other settings
 */
import { useState, useEffect } from 'react';
import { X, CheckCircle, XCircle, Loader } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';
import { testConnection } from '../../services/llm';

export default function SettingsModal({ onClose }) {
    const { state, actions } = useApp();
    const [endpoint, setEndpoint] = useState(state.settings.llmEndpoint);
    const [model, setModel] = useState(state.settings.llmModel);
    const [connectionStatus, setConnectionStatus] = useState(null); // 'testing' | 'success' | 'error'

    const handleTestConnection = async () => {
        setConnectionStatus('testing');
        const success = await testConnection(endpoint);
        setConnectionStatus(success ? 'success' : 'error');
    };

    const handleSave = () => {
        actions.setSettings({
            llmEndpoint: endpoint,
            llmModel: model,
        });
        onClose();
    };

    // Test connection on mount
    useEffect(() => {
        handleTestConnection();
    }, []);

    return (
        <div className="modal-overlay" onClick={onClose}>
            <div className="modal" onClick={(e) => e.stopPropagation()}>
                <div className="flex items-center justify-between mb-4">
                    <h2 className="modal-title">LLM Settings</h2>
                    <button
                        onClick={onClose}
                        className="p-1 hover:bg-gray-100 rounded transition-colors"
                    >
                        <X size={20} className="text-gray-500" />
                    </button>
                </div>

                <div className="space-y-4">
                    {/* Endpoint */}
                    <div>
                        <label className="block text-sm font-medium text-gray-700 mb-1">
                            API Endpoint
                        </label>
                        <div className="flex gap-2">
                            <input
                                type="text"
                                value={endpoint}
                                onChange={(e) => setEndpoint(e.target.value)}
                                placeholder="http://localhost:1234/v1"
                                className="modal-input mb-0 flex-1"
                            />
                            <button
                                onClick={handleTestConnection}
                                className="px-3 py-2 text-sm bg-gray-100 hover:bg-gray-200 rounded-md transition-colors"
                            >
                                Test
                            </button>
                        </div>
                        <div className="flex items-center gap-2 mt-2 text-sm">
                            {connectionStatus === 'testing' && (
                                <>
                                    <Loader size={14} className="animate-spin text-blue-500" />
                                    <span className="text-gray-500">Testing connection...</span>
                                </>
                            )}
                            {connectionStatus === 'success' && (
                                <>
                                    <CheckCircle size={14} className="text-green-500" />
                                    <span className="text-green-600">Connected</span>
                                </>
                            )}
                            {connectionStatus === 'error' && (
                                <>
                                    <XCircle size={14} className="text-red-500" />
                                    <span className="text-red-600">Connection failed</span>
                                </>
                            )}
                        </div>
                    </div>

                    {/* Model */}
                    <div>
                        <label className="block text-sm font-medium text-gray-700 mb-1">
                            Model Name
                        </label>
                        <input
                            type="text"
                            value={model}
                            onChange={(e) => setModel(e.target.value)}
                            placeholder="local-model"
                            className="modal-input"
                        />
                        <p className="text-xs text-gray-500 mt-1">
                            Leave as default if your LLM auto-selects the model
                        </p>
                    </div>
                </div>

                {/* Actions */}
                <div className="modal-actions mt-6">
                    <button onClick={onClose} className="modal-btn modal-btn-secondary">
                        Cancel
                    </button>
                    <button onClick={handleSave} className="modal-btn modal-btn-primary">
                        Save Settings
                    </button>
                </div>
            </div>
        </div>
    );
}
