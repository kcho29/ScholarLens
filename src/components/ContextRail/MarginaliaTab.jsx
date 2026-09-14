/**
 * MarginaliaTab - Context-specific chat threads for text selections
 */
import { useState, useCallback, useRef, useEffect } from 'react';
import { MessageSquare, Send, Trash2, ArrowLeft, MoreVertical, X, ChevronDown, ChevronUp, Highlighter, Pencil, MessageSquarePlus } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';
import { streamChatCompletion } from '../../services/llm';
import { extractPrecedingText } from '../../services/textExtractor';
import ChatMessage from './ChatMessage';
import QuoteTooltip from './QuoteTooltip';

export default function MarginaliaTab() {
    const { state, actions } = useApp();
    const [input, setInput] = useState('');
    const [isStreaming, setIsStreaming] = useState(false);
    const [streamingContent, setStreamingContent] = useState('');
    const [confirmClear, setConfirmClear] = useState(false);
    const [showQuote, setShowQuote] = useState(false); // Collapsible state
    const messagesEndRef = useRef(null);
    const chatContainerRef = useRef(null);
    const abortControllerRef = useRef(null);
    const streamingMessageRef = useRef(null);
    const [isAtBottom, setIsAtBottom] = useState(false); // Start false, only true if user scrolls down

    const activeDocId = state.activeDocId;
    const marginalia = activeDocId ? state.marginalia[activeDocId] || [] : [];
    const activeItem = marginalia.find(m => m.id === state.activeMarginalia);



    // Scroll to show the start of the response when streaming begins
    useEffect(() => {
        if (isStreaming && streamingMessageRef.current && chatContainerRef.current) {
            // Scroll to put the streaming message at the top of the viewport
            const container = chatContainerRef.current;
            container.scrollTop = streamingMessageRef.current.offsetTop;
            setIsAtBottom(false); // Reset, user must scroll to bottom to enable follow
        }
    }, [isStreaming]); // Only when streaming starts

    // Scroll to bottom during streaming ONLY if already at bottom
    useEffect(() => {
        if (isStreaming && isAtBottom && chatContainerRef.current) {
            const container = chatContainerRef.current;
            container.scrollTop = container.scrollHeight;
        }
    }, [streamingContent, isStreaming, isAtBottom]);

    // Scroll to bottom when active item changes (loading existing chat)
    useEffect(() => {
        if (activeItem && chatContainerRef.current && !isStreaming) {
            const container = chatContainerRef.current;
            container.scrollTop = container.scrollHeight;
        }
    }, [activeItem?.id]);

    useEffect(() => {
        const itemType = activeItem?.selection?.type || activeItem?.type;
        if (activeItem && activeItem.messages.length === 0 && activeItem.selection?.action && !isStreaming && itemType !== 'highlight' && itemType !== 'comment') {
            const action = activeItem.selection.action;
            const customPrompt = activeItem.selection.customPrompt;
            let query = '';

            switch (action) {
                case 'define':
                    query = `Define "${activeItem.selection.text}". Provide a general definition drawing on broad academic knowledge, then explain how it is used in this specific context.`;
                    break;
                case 'explain':
                    if (customPrompt) {
                        query = `Briefly explain this highlighted passage: "${activeItem.selection.text}"\n\nFocus: ${customPrompt}`;
                    } else {
                        query = `Briefly explain this highlighted passage: "${activeItem.selection.text}"\n\nKeep your explanation concise and focused on just what is highlighted. Use the surrounding document context only as background reference.`;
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
        // Build context with spoiler protection always enforced
        let context = '';
        let selectionPage = selection?.page || 1;
        let totalPages = selection?.totalPages || 1;

        if (textContent) {
            // Use preceding text only for spoiler protection
            const { precedingText } = extractPrecedingText(
                textContent,
                selection?.text || '',
                selectionPage
            );
            context = precedingText
                ? `Selected text: "${selection?.text}"\n\n${precedingText}`
                : `Selected text: "${selection?.text}"`;
        }

        try {
            abortControllerRef.current = new AbortController();

            const generator = streamChatCompletion({
                provider: state.settings.llmProvider,
                endpoint: state.settings.llmEndpoint,
                model: state.settings.llmProvider === 'gemini' ? state.settings.geminiModel : state.settings.llmModel,
                apiKey: state.settings.geminiApiKey,
                messages: updatedMessages.map(m => ({ role: m.role, content: m.content })),
                spoilerMode: true, // Always ON
                context,
                selectionPage,
                totalPages,
                signal: abortControllerRef.current.signal,
                broadDefinition: activeItem?.selection?.action === 'define',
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

    // Text Selection for Quote
    const [quotePosition, setQuotePosition] = useState(null);
    const [selectedText, setSelectedText] = useState('');

    const handleMouseUp = () => {
        const selection = window.getSelection();
        if (!selection || selection.isCollapsed) {
            setQuotePosition(null);
            setSelectedText('');
            return;
        }

        const text = selection.toString().trim();
        if (!text) return;

        // Ensure selection is inside the chat container
        if (!chatContainerRef.current?.contains(selection.anchorNode)) return;

        const range = selection.getRangeAt(0);
        const rect = range.getBoundingClientRect();
        const containerRect = chatContainerRef.current.getBoundingClientRect();

        // Calculate position relative to chat container
        // But we want it relative to viewport usually if using portal, or relative to container?
        // Let's use fixed position for tooltip or absolute relative to body if portal'd.
        // Easiest is fixed position since we have client rects.
        setQuotePosition({
            top: rect.top - 40, // Above selection
            left: rect.left + (rect.width / 2) - 30, // Centered
        });
        setSelectedText(text);
    };

    const handleQuote = () => {
        if (!selectedText) return;

        // Format as markdown blockquote
        const quoteBlock = `> ${selectedText}\n\n`;
        setInput(prev => quoteBlock + prev);

        // Clear selection
        window.getSelection().removeAllRanges();
        setQuotePosition(null);
        setSelectedText('');

        // Focus input
        setTimeout(() => document.querySelector('.chat-input')?.focus(), 0);
    };

    // Close tooltip on scroll
    const handleScroll = () => {
        if (quotePosition) {
            setQuotePosition(null);
            window.getSelection().removeAllRanges();
        }

        if (!chatContainerRef.current) return;
        const { scrollTop, scrollHeight, clientHeight } = chatContainerRef.current;
        const atBottom = scrollHeight - scrollTop - clientHeight < 150;
        setIsAtBottom(atBottom);
    };

    // Delete a single marginalia/highlight
    const handleDeleteItem = (e, itemId) => {
        e.stopPropagation();
        if (activeDocId) {
            actions.deleteMarginalia(activeDocId, itemId);
        }
    };

    // Clear all marginalia for current document
    const handleClearAll = () => {
        if (activeDocId) {
            actions.clearMarginalia(activeDocId);
        }
        setConfirmClear(false);
    };

    // --- RENDER ---

    if (marginalia.length === 0) {
        // ... (existing empty state)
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
        const itemType = activeItem.selection?.type || activeItem.type;
        const isUserAnnotation = itemType === 'highlight' || itemType === 'comment' || itemType === 'textbox';

        return (
            <div className="chat-container">
                {/* Header */}
                <div style={{ display: 'flex', alignItems: 'center', padding: '0.75rem', gap: '0.5rem', background: 'var(--color-bg-secondary)', borderBottom: '1px solid var(--color-border)' }}>
                    <button
                        onClick={() => actions.setActiveMarginalia(null)}
                        className="btn btn-ghost btn-icon"
                        style={{ width: '32px', height: '32px' }}
                        title="Back to list"
                    >
                        <ArrowLeft size={18} />
                    </button>
                    <div style={{ flex: 1, minWidth: 0, display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                        <div style={{ fontSize: '0.75rem', color: 'var(--color-text-muted)', textTransform: 'uppercase', letterSpacing: '0.05em' }}>
                            {itemType === 'highlight' ? 'Highlight' : itemType === 'comment' ? 'Note' : itemType === 'textbox' ? 'Margin Note' : 'AI Chat'} — Page {activeItem.page || activeItem.selection?.page || '?'}
                        </div>
                        <button
                            onClick={() => {
                                const page = activeItem.page || activeItem.selection?.page;
                                if (page) {
                                    window.dispatchEvent(new CustomEvent('jump-to-page', { detail: { page } }));
                                }
                            }}
                            className="btn btn-ghost"
                            style={{ fontSize: '0.6875rem', padding: '0.125rem 0.375rem', height: 'auto', color: 'var(--color-accent)' }}
                            title="Jump to highlighted page"
                        >
                            Jump to Page
                        </button>
                    </div>
                    <button
                        onClick={(e) => handleDeleteItem(e, activeItem.id)}
                        className="btn btn-ghost btn-icon"
                        style={{ width: '32px', height: '32px', color: 'var(--color-text-error)' }}
                        title="Delete"
                    >
                        <Trash2 size={16} />
                    </button>
                </div>

                {/* Quoted text (collapsible) - Only show if there is actually selected text */}
                {activeItem.selection?.text && (
                    <>
                        <button
                            onClick={() => setShowQuote(!showQuote)}
                            style={{
                                width: '100%',
                                display: 'flex',
                                alignItems: 'center',
                                justifyContent: 'space-between',
                                padding: '0.5rem 1rem',
                                background: 'rgba(99,102,241,0.05)',
                                borderBottom: '1px solid var(--color-border)',
                                border: 'none',
                                cursor: 'pointer',
                                color: 'var(--color-text-secondary)',
                                fontSize: '0.75rem',
                            }}
                        >
                            <span>{showQuote ? 'Hide selection' : 'Show selection'}</span>
                            {showQuote ? <ChevronUp size={14} /> : <ChevronDown size={14} />}
                        </button>
                        {showQuote && (
                            <div style={{ padding: '0.75rem 1rem', background: 'rgba(99,102,241,0.05)', borderBottom: '1px solid var(--color-border)' }}>
                                <p style={{ fontSize: '0.875rem', fontFamily: 'var(--font-serif)', fontStyle: 'italic', color: 'var(--color-text-primary)', margin: 0 }}>
                                    "{activeItem.selection.text}"
                                </p>
                            </div>
                        )}
                    </>
                )}

                {isUserAnnotation ? (
                    /* User annotation detail: just shows the note, editable */
                    <AnnotationDetail item={activeItem} docId={activeDocId} actions={actions} />
                ) : (
                    /* AI chat thread */
                    <>
                        <div
                            className="chat-messages"
                            ref={chatContainerRef}
                            onScroll={handleScroll}
                            onMouseUp={handleMouseUp}
                        >
                            {activeItem.messages?.map((message) => <ChatMessage key={message.id} message={message} />)}
                            {isStreaming && streamingContent && (
                                <div ref={streamingMessageRef}>
                                    <ChatMessage message={{ role: 'assistant', content: streamingContent }} isStreaming />
                                </div>
                            )}
                            <div ref={messagesEndRef} />

                            {quotePosition && (
                                <QuoteTooltip position={quotePosition} onQuote={handleQuote} />
                            )}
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
                    </>
                )}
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
                    {marginalia.map((item) => {
                        const itemType = item.selection?.type || item.type;
                        const itemColor = item.selection?.color || item.color;
                        const itemNote = item.selection?.note || item.note;

                        const COLORS = {
                            yellow: 'rgb(255, 235, 59)',
                            green: 'rgb(129, 199, 132)',
                            blue: 'rgb(100, 181, 246)',
                            pink: 'rgb(244, 143, 177)',
                        };

                        const isTextBox = itemType === 'textbox';

                        return (
                            <div
                                key={item.id}
                                onClick={() => {
                                    const page = item.page || item.selection?.page;
                                    if (page) {
                                        window.dispatchEvent(new CustomEvent('jump-to-page', { detail: { page } }));
                                    }
                                    actions.setActiveMarginalia(item.id);
                                }}
                                style={{
                                    padding: '0.75rem',
                                    background: 'var(--color-bg-tertiary)',
                                    border: '1px solid var(--color-border)',
                                    borderLeft: (itemType === 'highlight' || itemType === 'comment')
                                        ? `4px solid ${COLORS[itemColor] || COLORS.yellow}`
                                        : isTextBox ? '4px solid var(--color-accent)' : '1px solid var(--color-border)',
                                    borderRadius: 'var(--radius-md)',
                                    cursor: 'pointer',
                                    transition: 'all 0.2s ease',
                                    position: 'relative',
                                }}
                                className="marginalia-card"
                                onMouseEnter={(e) => e.currentTarget.style.borderColor = 'var(--color-accent)'}
                                onMouseLeave={(e) => e.currentTarget.style.borderColor = 'var(--color-border)'}
                            >
                                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', marginBottom: '0.375rem' }}>
                                    <div style={{ display: 'flex', alignItems: 'center', gap: '0.375rem' }}>
                                        {itemType === 'highlight' ? (
                                            <Highlighter size={12} style={{ color: COLORS[itemColor] || COLORS.yellow }} />
                                        ) : itemType === 'comment' ? (
                                            <Pencil size={12} style={{ color: COLORS[itemColor] || 'var(--color-accent-light)' }} />
                                        ) : isTextBox ? (
                                            <MessageSquarePlus size={12} style={{ color: 'var(--color-accent)' }} />
                                        ) : (
                                            <MessageSquare size={12} style={{ color: 'var(--color-accent-light)' }} />
                                        )}
                                        <span style={{ fontSize: '0.6875rem', color: 'var(--color-text-muted)', fontWeight: 500 }}>
                                            {itemType === 'highlight' ? 'Highlight' : itemType === 'comment' ? 'Note' : isTextBox ? 'Margin Note' : (item.selection?.action || 'AI')}
                                        </span>
                                        <span style={{ fontSize: '0.6875rem', color: 'var(--color-accent-light)', fontWeight: 500, background: 'rgba(99,102,241,0.1)', padding: '0.125rem 0.375rem', borderRadius: '4px' }}>
                                            p.{item.page || item.selection?.page || '?'}
                                        </span>
                                    </div>
                                    <button
                                        onClick={(e) => handleDeleteItem(e, item.id)}
                                        className="btn btn-ghost btn-icon"
                                        style={{ width: '24px', height: '24px', color: 'var(--color-text-muted)', marginLeft: '0.5rem', flexShrink: 0 }}
                                        title="Delete"
                                    >
                                        <Trash2 size={14} />
                                    </button>
                                </div>
                                {!isTextBox && (
                                    <p style={{ fontSize: '0.8125rem', color: 'var(--color-text-primary)', display: '-webkit-box', WebkitLineClamp: 2, WebkitBoxOrient: 'vertical', overflow: 'hidden', lineHeight: '1.4', margin: 0 }}>
                                        "{item.selection?.text}"
                                    </p>
                                )}
                                {/* Show note preview for comments and textboxes */}
                                {itemNote && (
                                    <p style={{ fontSize: '0.75rem', color: 'var(--color-text-secondary)', marginTop: '0.375rem', fontStyle: 'italic', display: '-webkit-box', WebkitLineClamp: 2, WebkitBoxOrient: 'vertical', overflow: 'hidden' }}>
                                        {itemNote}
                                    </p>
                                )}
                                {/* Show message count for AI items */}
                                {itemType !== 'highlight' && itemType !== 'comment' && item.messages && item.messages.length > 0 && (
                                    <div style={{ display: 'flex', alignItems: 'center', gap: '0.25rem', marginTop: '0.375rem', fontSize: '0.6875rem', color: 'var(--color-text-muted)' }}>
                                        <MessageSquare size={11} />
                                        <span>{item.messages.length} messages</span>
                                    </div>
                                )}
                            </div>
                        );
                    })}
                </div>
            </div>
        </div>
    );
}

/**
 * AnnotationDetail — inline note editor for highlights and comments
 */
function AnnotationDetail({ item, docId, actions }) {
    const itemNote = item.selection?.note || item.note || '';
    const [note, setNote] = useState(itemNote);
    const [isEditing, setIsEditing] = useState(false);

    const handleSave = () => {
        actions.updateMarginalia(docId, item.id, {
            note,
            selection: { ...item.selection, note },
        });
        setIsEditing(false);
    };

    return (
        <div style={{ flex: 1, display: 'flex', flexDirection: 'column', padding: '1rem' }}>
            {isEditing ? (
                <div style={{ display: 'flex', flexDirection: 'column', gap: '0.5rem' }}>
                    <textarea
                        value={note}
                        onChange={(e) => setNote(e.target.value)}
                        autoFocus
                        rows={4}
                        placeholder="Write your note..."
                        style={{
                            padding: '0.75rem',
                            fontSize: '0.875rem',
                            background: 'var(--color-bg-tertiary)',
                            border: '1px solid var(--color-border)',
                            borderRadius: 'var(--radius-md)',
                            color: 'var(--color-text-primary)',
                            outline: 'none',
                            resize: 'vertical',
                            fontFamily: 'inherit',
                            lineHeight: '1.5',
                        }}
                        onKeyDown={(e) => {
                            if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) {
                                e.preventDefault();
                                handleSave();
                            }
                        }}
                    />
                    <div style={{ display: 'flex', gap: '0.5rem', justifyContent: 'flex-end' }}>
                        <button onClick={() => { setNote(itemNote); setIsEditing(false); }} className="btn btn-ghost" style={{ fontSize: '0.8125rem' }}>
                            Cancel
                        </button>
                        <button onClick={handleSave} className="btn btn-primary" style={{ fontSize: '0.8125rem' }}>
                            Save
                        </button>
                    </div>
                    <p style={{ fontSize: '0.6875rem', color: 'var(--color-text-muted)' }}>⌘+Enter to save</p>
                </div>
            ) : (
                <div>
                    {note ? (
                        <div
                            onClick={() => setIsEditing(true)}
                            style={{
                                padding: '0.75rem',
                                fontSize: '0.875rem',
                                color: 'var(--color-text-primary)',
                                lineHeight: '1.6',
                                background: 'var(--color-bg-tertiary)',
                                borderRadius: 'var(--radius-md)',
                                cursor: 'pointer',
                                border: '1px solid transparent',
                                transition: 'border-color 0.2s ease',
                                whiteSpace: 'pre-wrap',
                            }}
                            onMouseEnter={(e) => e.currentTarget.style.borderColor = 'var(--color-border)'}
                            onMouseLeave={(e) => e.currentTarget.style.borderColor = 'transparent'}
                        >
                            {note}
                        </div>
                    ) : (
                        <button
                            onClick={() => setIsEditing(true)}
                            className="btn btn-ghost"
                            style={{ width: '100%', justifyContent: 'center', padding: '1.5rem', fontSize: '0.8125rem', color: 'var(--color-text-muted)' }}
                        >
                            <Pencil size={14} />
                            Click to add a note
                        </button>
                    )}
                    {note && (
                        <p style={{ fontSize: '0.6875rem', color: 'var(--color-text-muted)', marginTop: '0.5rem' }}>
                            Click the note to edit
                        </p>
                    )}
                </div>
            )}
        </div>
    );
}
