/**
 * SelectionTooltip - Floating tooltip for text selection actions
 * Supports highlight colors, comments, and AI-driven actions
 */
import { useState } from 'react';
import { BookOpen, Lightbulb, GitCompare, Send, X, MessageSquare, Highlighter } from 'lucide-react';

const HIGHLIGHT_COLORS = [
    { id: 'yellow', color: 'rgb(255, 235, 59)', label: 'Yellow' },
    { id: 'green', color: 'rgb(129, 199, 132)', label: 'Green' },
    { id: 'blue', color: 'rgb(100, 181, 246)', label: 'Blue' },
    { id: 'pink', color: 'rgb(244, 143, 177)', label: 'Pink' },
];

export default function SelectionTooltip({ position, onAction, onClose }) {
    const [showExplainInput, setShowExplainInput] = useState(false);
    const [showCommentInput, setShowCommentInput] = useState(false);
    const [customPrompt, setCustomPrompt] = useState('');
    const [commentText, setCommentText] = useState('');

    const aiActions = [
        { id: 'define', label: 'Define', icon: BookOpen },
        { id: 'explain', label: 'Explain', icon: Lightbulb, hasInput: true },
        { id: 'cross-reference', label: 'Cross-Ref', icon: GitCompare },
    ];

    const handleAction = (action) => {
        if (action.hasInput) {
            setShowExplainInput(true);
            setShowCommentInput(false);
        } else {
            onAction(action.id);
        }
    };

    const handleExplainSubmit = () => {
        onAction('explain', customPrompt.trim() || undefined);
        setShowExplainInput(false);
        setCustomPrompt('');
    };

    const handleCommentSubmit = () => {
        onAction('comment', { note: commentText.trim() });
        setShowCommentInput(false);
        setCommentText('');
    };

    const handleKeyDown = (e) => {
        if (e.key === 'Enter' && !e.shiftKey) {
            e.preventDefault();
            if (showExplainInput) handleExplainSubmit();
            if (showCommentInput && commentText.trim()) handleCommentSubmit();
        } else if (e.key === 'Escape') {
            setShowExplainInput(false);
            setShowCommentInput(false);
            setCustomPrompt('');
            setCommentText('');
        }
    };

    return (
        <div
            className="selection-tooltip"
            onMouseDown={(e) => e.preventDefault()}
            style={{
                left: position.x,
                top: position.y,
                transform: 'translateX(-50%)',
                minWidth: (showExplainInput || showCommentInput) ? '280px' : 'auto',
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
            ) : showCommentInput ? (
                <div className="tooltip-explain-input">
                    <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem', marginBottom: '0.5rem' }}>
                        <MessageSquare size={14} style={{ color: 'var(--color-accent-light)' }} />
                        <span style={{ fontSize: '0.75rem', fontWeight: 500, color: 'var(--color-text-secondary)' }}>
                            Add a note
                        </span>
                        <button
                            onClick={() => { setShowCommentInput(false); setCommentText(''); }}
                            style={{ marginLeft: 'auto', background: 'none', border: 'none', cursor: 'pointer', color: 'var(--color-text-muted)', padding: '2px' }}
                        >
                            <X size={14} />
                        </button>
                    </div>
                    <div style={{ display: 'flex', gap: '0.375rem' }}>
                        <textarea
                            value={commentText}
                            onChange={(e) => setCommentText(e.target.value)}
                            onKeyDown={handleKeyDown}
                            placeholder="Write your note..."
                            autoFocus
                            rows={2}
                            style={{
                                flex: 1,
                                padding: '0.5rem 0.75rem',
                                fontSize: '0.8125rem',
                                background: 'var(--color-bg-tertiary)',
                                border: '1px solid var(--color-border)',
                                borderRadius: 'var(--radius-sm)',
                                color: 'var(--color-text-primary)',
                                outline: 'none',
                                resize: 'vertical',
                                fontFamily: 'inherit',
                            }}
                        />
                        <button
                            onClick={handleCommentSubmit}
                            disabled={!commentText.trim()}
                            style={{
                                padding: '0.5rem',
                                background: commentText.trim() ? 'var(--gradient-primary)' : 'var(--color-bg-tertiary)',
                                border: 'none',
                                borderRadius: 'var(--radius-sm)',
                                color: 'white',
                                cursor: commentText.trim() ? 'pointer' : 'default',
                                display: 'flex',
                                alignItems: 'center',
                                justifyContent: 'center',
                                alignSelf: 'flex-end',
                            }}
                        >
                            <Send size={14} />
                        </button>
                    </div>
                    <p style={{ fontSize: '0.6875rem', color: 'var(--color-text-muted)', marginTop: '0.375rem' }}>
                        Press Enter to save
                    </p>
                </div>
            ) : (
                <>
                    {/* Annotation actions: highlight + comment */}
                    <div style={{ display: 'flex', alignItems: 'center', gap: '0.25rem', padding: '0.25rem 0.375rem' }}>
                        {HIGHLIGHT_COLORS.map(({ id, color, label }) => (
                            <button
                                key={id}
                                onClick={() => onAction('highlight', { color: id })}
                                title={`Highlight ${label}`}
                                style={{
                                    width: '22px',
                                    height: '22px',
                                    borderRadius: '50%',
                                    background: color,
                                    border: '2px solid rgba(255,255,255,0.3)',
                                    cursor: 'pointer',
                                    transition: 'transform 0.15s ease, box-shadow 0.15s ease',
                                    flexShrink: 0,
                                }}
                                onMouseEnter={(e) => {
                                    e.target.style.transform = 'scale(1.2)';
                                    e.target.style.boxShadow = `0 0 0 2px ${color}`;
                                }}
                                onMouseLeave={(e) => {
                                    e.target.style.transform = 'scale(1)';
                                    e.target.style.boxShadow = 'none';
                                }}
                            />
                        ))}
                        <div style={{ width: '1px', height: '18px', background: 'var(--color-border)', margin: '0 0.25rem' }} />
                        <button
                            className="tooltip-btn"
                            onClick={() => { setShowCommentInput(true); setShowExplainInput(false); }}
                            style={{ padding: '0.25rem 0.375rem' }}
                        >
                            <MessageSquare size={14} />
                            <span>Note</span>
                        </button>
                    </div>

                    {/* Divider */}
                    <div style={{ height: '1px', background: 'var(--color-border)', margin: '0.125rem 0' }} />

                    {/* AI actions */}
                    <div style={{ display: 'flex', alignItems: 'center', gap: '0.125rem' }}>
                        {aiActions.map(({ id, label, icon: Icon, hasInput }) => (
                            <button
                                key={id}
                                className="tooltip-btn"
                                onClick={() => handleAction({ id, hasInput })}
                            >
                                <Icon size={14} />
                                <span>{label}</span>
                            </button>
                        ))}
                    </div>
                </>
            )}
        </div>
    );
}
