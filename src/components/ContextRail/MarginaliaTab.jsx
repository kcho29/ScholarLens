/**
 * MarginaliaTab - Context-specific chat threads for text selections
 */
import { useState, useCallback, useRef, useEffect } from 'react';
import { MessageSquare, Send, Trash2, ArrowLeft, MoreVertical, X } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';
import { streamChatCompletion } from '../../services/llm';
import { extractPrecedingText } from '../../services/textExtractor';
import ChatMessage from './ChatMessage';

export default function MarginaliaTab() {
    const { state, actions } = useApp();
    const [input, setInput] = useState('');
    const [isStreaming, setIsStreaming] = useState(false);
    const [streamingContent, setStreamingContent] = useState('');
    const [confirmClear, setConfirmClear] = useState(false);
    const messagesEndRef = useRef(null);
    const abortControllerRef = useRef(null);

    const activeDocId = state.activeDocId;
    const marginalia = activeDocId ? state.marginalia[activeDocId] || [] : [];
    const activeItem = marginalia.find(m => m.id === state.activeMarginalia);

    // Scroll to bottom of chat
    useEffect(() => {
        if (activeItem) {
            messagesEndRef.current?.scrollIntoView({ behavior: 'smooth' });
        }
    }, [activeItem?.messages, streamingContent, activeItem]);

    // Auto-send initial prompt if new and using an action
    useEffect(() => {
        if (activeItem && activeItem.messages.length === 0 && activeItem.selection?.action && !isStreaming) {
            const action = activeItem.selection.action;
            const customPrompt = activeItem.selection.customPrompt;
            let query = '';

            switch (action) {
                case 'define':
                    query = `Define the following term or concept: "${activeItem.selection.text}"`;
                    break;
                case 'explain':
                    if (customPrompt) {
                        query = `Explain "${activeItem.selection.text}" ${customPrompt}`;
                    } else {
                        query = `Explain the following in simple terms (spoiler-free): "${activeItem.selection.text}"`;
                    }
                    break;
                case 'cross-reference':
                    query = `How is "${activeItem.selection.text}" used or defined in other papers in this project?`;
                    break;
                default:
                    return;
            }

            handleSendMessage(query);
        }
    }, [activeItem?.id]);


    const handleSendMessage = useCallback(async (messageText = input) => {
        if (!messageText.trim() || !activeItem || !activeDocId || isStreaming) return;

        const userMessage = {
            id: Date.now(),
            role: 'user',
            content: messageText.trim(),
        };

        const updatedMessages = [...(activeItem.messages || []), userMessage];
        actions.updateMarginalia(activeDocId, activeItem.id, { messages: updatedMessages });

        setInput('');
        setIsStreaming(true);
        setStreamingContent('');

        const textContent = state.textContent[activeDocId];
        const selection = activeItem.selection;

        // Build context based on spoiler mode
        let context = '';
        let selectionPage = selection?.page || 1;
        let totalPages = selection?.totalPages || 1;

        if (state.settings.spoilerMode && textContent) {
            // Use preceding text only for spoiler protection
            const { precedingText } = extractPrecedingText(
                textContent,
                selection?.text || '',
                selectionPage
            );
            context = precedingText
                ? `Selected text: "${selection?.text}"\n\n${precedingText}`
                : `Selected text: "${selection?.text}"`;
        } else {
            // Use full surrounding context when spoiler mode is off
            context = selection?.context
                ? `Selected text: "${selection?.text}"\n\nSurrounding context:\n${selection.context}`
                : '';
        }

        try {
            abortControllerRef.current = new AbortController();

            const generator = streamChatCompletion({
                endpoint: state.settings.llmEndpoint,
                model: state.settings.llmModel,
                messages: updatedMessages.map(m => ({ role: m.role, content: m.content })),
                spoilerMode: state.settings.spoilerMode,
                context,
                selectionPage,
                totalPages,
                signal: abortControllerRef.current.signal,
            });

            let fullResponse = '';
            for await (const chunk of generator) {
                fullResponse += chunk;
                setStreamingContent(fullResponse);
            }

            actions.updateMarginalia(activeDocId, activeItem.id, {
                messages: [...updatedMessages, { id: Date.now(), role: 'assistant', content: fullResponse }],
            });
        } catch (error) {
            if (error.name !== 'AbortError') {
                actions.updateMarginalia(activeDocId, activeItem.id, {
                    messages: [...updatedMessages, { id: Date.now(), role: 'assistant', content: `Error: ${error.message}` }],
                });
            }
        } finally {
            setIsStreaming(false);
            setStreamingContent('');
        }
    }, [input, activeItem, activeDocId, isStreaming, state.settings, actions]);

    const handleClearAll = () => {
        actions.clearMarginalia(activeDocId);
        setConfirmClear(false);
    };

    const handleDeleteItem = (e, id) => {
        e.stopPropagation();
        actions.deleteMarginalia(activeDocId, id);
    };

    // --- RENDER ---

    if (marginalia.length === 0) {
        return (
            <div className="empty-state">
                <div className="empty-state-icon">
                    <MessageSquare size={24} />
                </div>
                <h3 className="empty-state-title">No Annotations Yet</h3>
                <p className="empty-state-text">Select text in the PDF to create a context-aware note</p>
            </div>
        );
    }

    // Detail View
    if (activeItem) {
        return (
            <div className="chat-container">
                <div style={{ display: 'flex', alignItems: 'center', padding: '0.75rem', gap: '0.5rem', background: 'var(--color-bg-secondary)', borderBottom: '1px solid var(--color-border)' }}>
                    <button
                        onClick={() => actions.setActiveMarginalia(null)}
                        className="btn btn-ghost btn-icon"
                        style={{ width: '32px', height: '32px' }}
                        title="Back to list"
                    >
                        <ArrowLeft size={18} />
                    </button>
                    <div style={{ flex: 1, minWidth: 0 }}>
                        <div style={{ fontSize: '0.75rem', color: 'var(--color-text-muted)', textTransform: 'uppercase', letterSpacing: '0.05em' }}>
                            Page {activeItem.selection?.page || '?'}
                        </div>
                    </div>
                    <button
                        onClick={(e) => handleDeleteItem(e, activeItem.id)}
                        className="btn btn-ghost btn-icon"
                        style={{ width: '32px', height: '32px', color: 'var(--color-error)' }}
                        title="Delete note"
                    >
                        <Trash2 size={16} />
                    </button>
                </div>

                <div style={{ padding: '1rem', background: 'rgba(99,102,241,0.05)', borderBottom: '1px solid var(--color-border)' }}>
                    <p style={{ fontSize: '0.875rem', fontFamily: 'var(--font-serif)', fontStyle: 'italic', color: 'var(--color-text-primary)' }}>
                        "{activeItem.selection?.text}"
                    </p>
                </div>

                <div className="chat-messages">
                    {activeItem.messages?.map((message) => <ChatMessage key={message.id} message={message} />)}
                    {isStreaming && streamingContent && <ChatMessage message={{ role: 'assistant', content: streamingContent }} isStreaming />}
                    <div ref={messagesEndRef} />
                </div>

                <div className="chat-input-container">
                    <div className="chat-input-wrapper">
                        <textarea
                            value={input}
                            onChange={(e) => setInput(e.target.value)}
                            onKeyDown={(e) => { if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); handleSendMessage(); } }}
                            placeholder="Ask a follow-up question..."
                            className="chat-input"
                            rows={1}
                            disabled={isStreaming}
                        />
                        <button onClick={() => handleSendMessage()} disabled={!input.trim() || isStreaming} className="chat-send-btn">
                            <Send size={18} />
                        </button>
                    </div>
                </div>
            </div>
        );
    }

    // List View
    return (
        <div className="chat-container">
            <div style={{ padding: '0.75rem 1rem', display: 'flex', alignItems: 'center', justifyContent: 'space-between', borderBottom: '1px solid var(--color-border)', background: 'var(--color-bg-secondary)' }}>
                <span style={{ fontSize: '0.75rem', fontWeight: 600, color: 'var(--color-text-secondary)', textTransform: 'uppercase' }}>
                    {marginalia.length} Annotation{marginalia.length !== 1 ? 's' : ''}
                </span>

                {confirmClear ? (
                    <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                        <span style={{ fontSize: '0.75rem', color: 'var(--color-error)' }}>Clear all?</span>
                        <button onClick={handleClearAll} style={{ fontSize: '0.75rem', color: 'var(--color-error)', fontWeight: 600, cursor: 'pointer', background: 'none', border: 'none' }}>Yes</button>
                        <button onClick={() => setConfirmClear(false)} style={{ fontSize: '0.75rem', color: 'var(--color-text-secondary)', cursor: 'pointer', background: 'none', border: 'none' }}>No</button>
                    </div>
                ) : (
                    <button
                        onClick={() => setConfirmClear(true)}
                        className="btn btn-ghost"
                        style={{ fontSize: '0.75rem', padding: '0.25rem 0.5rem', height: 'auto', gap: '0.25rem' }}
                    >
                        Clean up
                    </button>
                )}
            </div>

            <div style={{ flex: 1, overflowY: 'auto', padding: '0.5rem' }}>
                <div style={{ display: 'flex', flexDirection: 'column', gap: '0.5rem' }}>
                    {marginalia.map((item) => (
                        <div
                            key={item.id}
                            onClick={() => actions.setActiveMarginalia(item.id)}
                            style={{
                                padding: '0.75rem',
                                background: 'var(--color-bg-tertiary)',
                                border: '1px solid var(--color-border)',
                                borderRadius: 'var(--radius-md)',
                                cursor: 'pointer',
                                transition: 'all 0.2s ease',
                                position: 'relative',
                            }}
                            className="marginalia-card"
                            onMouseEnter={(e) => e.currentTarget.style.borderColor = 'var(--color-accent)'}
                            onMouseLeave={(e) => e.currentTarget.style.borderColor = 'var(--color-border)'}
                        >
                            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', marginBottom: '0.5rem' }}>
                                <span style={{ fontSize: '0.6875rem', color: 'var(--color-accent-light)', fontWeight: 500, background: 'rgba(99,102,241,0.1)', padding: '0.125rem 0.375rem', borderRadius: '4px' }}>
                                    Page {item.selection?.page || '?'}
                                </span>
                                <button
                                    onClick={(e) => handleDeleteItem(e, item.id)}
                                    className="btn btn-ghost btn-icon"
                                    style={{ width: '24px', height: '24px', color: 'var(--color-text-muted)', marginLeft: '0.5rem' }}
                                    title="Delete"
                                >
                                    <Trash2 size={14} />
                                </button>
                            </div>
                            <p style={{ fontSize: '0.875rem', color: 'var(--color-text-primary)', display: '-webkit-box', WebkitLineClamp: 3, WebkitBoxOrient: 'vertical', overflow: 'hidden', lineHeight: '1.4' }}>
                                "{item.selection?.text}"
                            </p>
                            {item.messages && item.messages.length > 0 && (
                                <div style={{ display: 'flex', alignItems: 'center', gap: '0.25rem', marginTop: '0.5rem', fontSize: '0.75rem', color: 'var(--color-text-muted)' }}>
                                    <MessageSquare size={12} />
                                    <span>{item.messages.length} messages</span>
                                </div>
                            )}
                        </div>
                    ))}
                </div>
            </div>
        </div>
    );
}
