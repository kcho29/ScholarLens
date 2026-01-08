/**
 * SelectionTooltip - Floating tooltip for text selection actions
 * Supports custom prompt input for explain action
 */
import { useState } from 'react';
import { BookOpen, Lightbulb, GitCompare, Send, X } from 'lucide-react';

export default function SelectionTooltip({ position, onAction, onClose }) {
    const [showExplainInput, setShowExplainInput] = useState(false);
    const [customPrompt, setCustomPrompt] = useState('');

    const baseActions = [
        { id: 'define', label: 'Define', icon: BookOpen },
        { id: 'explain', label: 'Explain', icon: Lightbulb, hasInput: true },
        { id: 'cross-reference', label: 'Cross-Ref', icon: GitCompare },
    ];

    const handleAction = (action) => {
        if (action.hasInput) {
            setShowExplainInput(true);
        } else {
            onAction(action.id);
        }
    };

    const handleExplainSubmit = () => {
        onAction('explain', customPrompt.trim() || undefined);
        setShowExplainInput(false);
        setCustomPrompt('');
    };

    const handleKeyDown = (e) => {
        if (e.key === 'Enter' && !e.shiftKey) {
            e.preventDefault();
            handleExplainSubmit();
        } else if (e.key === 'Escape') {
            setShowExplainInput(false);
            setCustomPrompt('');
        }
    };

    return (
        <div
            className="selection-tooltip"
            style={{
                left: position.x,
                top: position.y,
                transform: 'translateX(-50%)',
                minWidth: showExplainInput ? '280px' : 'auto',
            }}
        >
            {showExplainInput ? (
                <div className="tooltip-explain-input">
                    <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem', marginBottom: '0.5rem' }}>
                        <Lightbulb size={14} style={{ color: 'var(--color-accent-light)' }} />
                        <span style={{ fontSize: '0.75rem', fontWeight: 500, color: 'var(--color-text-secondary)' }}>
                            How should this be explained?
                        </span>
                        <button
                            onClick={() => { setShowExplainInput(false); setCustomPrompt(''); }}
                            style={{ marginLeft: 'auto', background: 'none', border: 'none', cursor: 'pointer', color: 'var(--color-text-muted)', padding: '2px' }}
                        >
                            <X size={14} />
                        </button>
                    </div>
                    <div style={{ display: 'flex', gap: '0.375rem' }}>
                        <input
                            type="text"
                            value={customPrompt}
                            onChange={(e) => setCustomPrompt(e.target.value)}
                            onKeyDown={handleKeyDown}
                            placeholder="e.g., in simple terms, for a beginner..."
                            autoFocus
                            style={{
                                flex: 1,
                                padding: '0.5rem 0.75rem',
                                fontSize: '0.8125rem',
                                background: 'var(--color-bg-tertiary)',
                                border: '1px solid var(--color-border)',
                                borderRadius: 'var(--radius-sm)',
                                color: 'var(--color-text-primary)',
                                outline: 'none',
                            }}
                        />
                        <button
                            onClick={handleExplainSubmit}
                            style={{
                                padding: '0.5rem',
                                background: 'var(--gradient-primary)',
                                border: 'none',
                                borderRadius: 'var(--radius-sm)',
                                color: 'white',
                                cursor: 'pointer',
                                display: 'flex',
                                alignItems: 'center',
                                justifyContent: 'center',
                            }}
                        >
                            <Send size={14} />
                        </button>
                    </div>
                    <p style={{ fontSize: '0.6875rem', color: 'var(--color-text-muted)', marginTop: '0.375rem' }}>
                        Press Enter to submit, or leave empty for default explanation
                    </p>
                </div>
            ) : (
                baseActions.map(({ id, label, icon: Icon, hasInput }) => (
                    <button
                        key={id}
                        className="tooltip-btn"
                        onClick={() => handleAction({ id, hasInput })}
                    >
                        <Icon size={14} />
                        <span>{label}</span>
                    </button>
                ))
            )}
        </div>
    );
}
