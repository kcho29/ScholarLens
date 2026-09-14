/**
 * DocumentChatTab - Chat with the entire current document
 */
import { useState, useCallback, useRef, useEffect } from 'react';
import { Send, FileText, Trash2, ChevronDown } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';
import { streamChatCompletion } from '../../services/llm';
import { searchRelevantPages, extractSectionText } from '../../services/textExtractor';
import ChatMessage from './ChatMessage';
import QuoteTooltip from './QuoteTooltip';

export default function DocumentChatTab() {
    const { state, actions } = useApp();
    const [input, setInput] = useState('');
    const [isStreaming, setIsStreaming] = useState(false);
    const [streamingContent, setStreamingContent] = useState('');
    const chatContainerRef = useRef(null);
    const messagesEndRef = useRef(null);
    const streamingMessageRef = useRef(null);
    const [isAtBottom, setIsAtBottom] = useState(false);

    const activeDocId = state.activeDocId;
    const activeDoc = activeDocId ? state.documents[activeDocId] : null;
    const documentChat = activeDocId ? (state.documentChats[activeDocId] || []) : [];
    const textContent = activeDocId ? state.textContent[activeDocId] : null;

    // Section selection state
    const documentSections = activeDocId ? (state.documentSections?.[activeDocId] || []) : [];
    const activeSections = activeDocId ? (state.activeSections?.[activeDocId] || []) : [];
    const [showSectionPicker, setShowSectionPicker] = useState(false);

    // Context cache ref for KV-cache reuse
    const contextRef = useRef(null);
    const contextDocIdRef = useRef(null);

    // Quote Logic
    const [quotePosition, setQuotePosition] = useState(null);
    const [selectedText, setSelectedText] = useState('');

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

    const handleMouseUp = () => {
        const selection = window.getSelection();
        if (!selection || selection.isCollapsed) {
            setQuotePosition(null);
            setSelectedText('');
            return;
        }

        const text = selection.toString().trim();
        if (!text) return;

        if (!chatContainerRef.current?.contains(selection.anchorNode)) return;

        const range = selection.getRangeAt(0);
        const rect = range.getBoundingClientRect();

        setQuotePosition({
            top: rect.top - 40,
            left: rect.left + (rect.width / 2) - 30,
        });
        setSelectedText(text);
    };

    const handleQuote = () => {
        if (!selectedText) return;
        const quoteBlock = `> ${selectedText}\n\n`;
        setInput(prev => quoteBlock + prev);
        window.getSelection().removeAllRanges();
        setQuotePosition(null);
        setSelectedText('');
        setTimeout(() => document.querySelector('.chat-input')?.focus(), 0);
    };

    // Scroll to show the start of the response when streaming begins
    useEffect(() => {
        if (isStreaming && streamingMessageRef.current && chatContainerRef.current) {
            const container = chatContainerRef.current;
            container.scrollTop = streamingMessageRef.current.offsetTop;
            setIsAtBottom(false);
        }
    }, [isStreaming]);

    // Scroll to bottom during streaming ONLY if already at bottom
    useEffect(() => {
        if (isStreaming && isAtBottom && chatContainerRef.current) {
            const container = chatContainerRef.current;
            container.scrollTop = container.scrollHeight;
        }
    }, [streamingContent, isStreaming, isAtBottom]);

    // Scroll to bottom when loading existing chat or document changes
    useEffect(() => {
        if (chatContainerRef.current && !isStreaming) {
            const container = chatContainerRef.current;
            container.scrollTop = container.scrollHeight;
        }
    }, [activeDocId]);

    // Reset context cache when document changes
    useEffect(() => {
        contextRef.current = null;
        contextDocIdRef.current = null;
    }, [activeDocId]);

    const handleSendMessage = useCallback(async () => {
        if (!input.trim() || isStreaming || !activeDocId) return;

        const userMessage = { id: Date.now(), role: 'user', content: input.trim() };
        actions.addDocumentChatMessage(activeDocId, userMessage);
        setInput('');
        setIsStreaming(true);
        setStreamingContent('');

        // Build context - use cached context for KV-cache reuse, or compute new
        let context = '';
        if (textContent) {
            if (contextRef.current && contextDocIdRef.current === activeDocId) {
                // Reuse cached context (byte-identical for KV-cache hit)
                context = contextRef.current;
            } else if (activeSections.length > 0 && documentSections.length > 0) {
                // Use selected sections
                const selectedSecs = activeSections.map(i => documentSections[i]).filter(Boolean);
                context = extractSectionText(textContent, selectedSecs);
                if (context.length > 10000) {
                    context = context.slice(0, 10000) + '\n\n[Section text truncated...]';
                }
            } else if (textContent.fullText) {
                // Smart retrieval: use relevant pages instead of dumping everything
                context = searchRelevantPages(textContent, input.trim(), 8000);
            }
            // Cache for subsequent messages
            if (!contextRef.current) {
                contextRef.current = context;
                contextDocIdRef.current = activeDocId;
            }
        }

        // For PPTX, try to capture the current slide as an image
        let slideImageUrl = null;
        if (activeDoc?.type === 'pptx' && typeof window.__captureCurrentSlide === 'function') {
            try {
                slideImageUrl = await window.__captureCurrentSlide();
                const currentSlideNum = window.__currentSlideNum || 1;
                context = `Currently viewing Slide ${currentSlideNum}.\n\n${context}`;
            } catch (e) {
                console.warn('Failed to capture slide image:', e);
            }
        }

        try {
            const generator = streamChatCompletion({
                provider: state.settings.llmProvider,
                endpoint: state.settings.llmEndpoint,
                model: state.settings.llmProvider === 'gemini' ? state.settings.geminiModel : state.settings.llmModel,
                apiKey: state.settings.geminiApiKey,
                messages: [...documentChat, userMessage].map(m => ({ role: m.role, content: m.content })),
                spoilerMode: false, // Full document context, no spoiler protection
                context: context ? `Full document text:\n\n${context}` : '',
                imageUrl: slideImageUrl, // Send slide image if available
            });

            let fullResponse = '';
            for await (const chunk of generator) {
                fullResponse += chunk;
                setStreamingContent(fullResponse);
            }

            actions.addDocumentChatMessage(activeDocId, { id: Date.now(), role: 'assistant', content: fullResponse });
        } catch (error) {
            actions.addDocumentChatMessage(activeDocId, { id: Date.now(), role: 'assistant', content: `Error: ${error.message}` });
        } finally {
            setIsStreaming(false);
            setStreamingContent('');
        }
    }, [input, isStreaming, activeDocId, activeDoc?.type, documentChat, textContent, state.settings, actions, activeSections, documentSections]);

    const handleClearChat = () => {
        if (activeDocId) {
            actions.clearDocumentChat(activeDocId);
        }
    };

    if (!activeDoc) {
        return (
            <div className="empty-state">
                <div className="empty-state-icon">
                    <FileText size={24} />
                </div>
                <h3 className="empty-state-title">No Document Selected</h3>
                <p className="empty-state-text">Open a document to chat about its contents</p>
            </div>
        );
    }

    return (
        <div className="chat-container">
            <div style={{
                padding: '0.625rem 1rem',
                background: 'var(--color-bg-tertiary)',
                borderBottom: '1px solid var(--color-border)',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between'
            }}>
                <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                    <FileText size={14} style={{ color: 'var(--color-text-muted)' }} />
                    <span style={{ fontSize: '0.75rem', color: 'var(--color-text-muted)', maxWidth: '180px', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                        {activeDoc.name}
                    </span>
                </div>
                {documentChat.length > 0 && (
                    <button
                        onClick={handleClearChat}
                        className="btn btn-ghost btn-icon"
                        style={{ width: '24px', height: '24px' }}
                        title="Clear chat"
                    >
                        <Trash2 size={14} />
                    </button>
                )}
            </div>

            <div
                className="chat-messages"
                ref={chatContainerRef}
                onScroll={handleScroll}
                onMouseUp={handleMouseUp}
            >
                {documentChat.length === 0 && !isStreaming ? (
                    <div style={{ textAlign: 'center', color: 'var(--color-text-muted)', fontSize: '0.875rem', padding: '2rem' }}>
                        <p>Ask questions about this document</p>
                        <p style={{ fontSize: '0.75rem', marginTop: '0.25rem' }}>AI has access to the full text</p>
                    </div>
                ) : (
                    <>
                        {documentChat.map((message) => <ChatMessage key={message.id} message={message} />)}
                        {isStreaming && streamingContent && (
                            <div ref={streamingMessageRef}>
                                <ChatMessage message={{ role: 'assistant', content: streamingContent }} isStreaming />
                            </div>
                        )}
                    </>
                )}
                <div ref={messagesEndRef} />

                {quotePosition && (
                    <QuoteTooltip position={quotePosition} onQuote={handleQuote} />
                )}
            </div>

            {/* Section picker */}
            {documentSections.length > 0 && (
                <div style={{ padding: '0.5rem 1rem', borderTop: '1px solid var(--color-border)', background: 'var(--color-bg-tertiary)' }}>
                    <button
                        onClick={() => setShowSectionPicker(!showSectionPicker)}
                        style={{
                            display: 'flex', alignItems: 'center', gap: '0.375rem',
                            fontSize: '0.6875rem', color: 'var(--color-text-muted)',
                            background: 'none', border: 'none', cursor: 'pointer', padding: 0,
                        }}
                    >
                        <ChevronDown size={12} style={{ transform: showSectionPicker ? 'rotate(180deg)' : 'none', transition: 'transform 0.2s' }} />
                        {activeSections.length > 0
                            ? `${activeSections.length} section${activeSections.length > 1 ? 's' : ''} selected`
                            : 'Filter by section'}
                        {documentSections.some(s => s.heuristic) && (
                            <span style={{ fontSize: '0.5625rem', opacity: 0.6 }}>(detected)</span>
                        )}
                    </button>
                    {showSectionPicker && (
                        <div style={{ maxHeight: '150px', overflowY: 'auto', marginTop: '0.375rem' }}>
                            {documentSections.map((section, idx) => (
                                <label key={idx} style={{
                                    display: 'flex', alignItems: 'center', gap: '0.375rem',
                                    fontSize: '0.6875rem', color: 'var(--color-text-secondary)',
                                    padding: '0.25rem 0', paddingLeft: `${section.level * 0.75}rem`,
                                    cursor: 'pointer',
                                }}>
                                    <input
                                        type="checkbox"
                                        checked={activeSections.includes(idx)}
                                        onChange={() => {
                                            const newSections = activeSections.includes(idx)
                                                ? activeSections.filter(i => i !== idx)
                                                : [...activeSections, idx];
                                            actions.setActiveSections(activeDocId, newSections);
                                            contextRef.current = null; // Invalidate cache
                                        }}
                                        style={{ accentColor: 'var(--color-accent)' }}
                                    />
                                    <span>{section.title}</span>
                                    <span style={{ fontSize: '0.5625rem', color: 'var(--color-text-muted)' }}>
                                        p.{section.startPage}{section.endPage !== section.startPage ? `-${section.endPage}` : ''}
                                    </span>
                                </label>
                            ))}
                            {activeSections.length > 0 && (
                                <button
                                    onClick={() => { actions.setActiveSections(activeDocId, []); contextRef.current = null; }}
                                    style={{ fontSize: '0.625rem', color: 'var(--color-accent)', background: 'none', border: 'none', cursor: 'pointer', marginTop: '0.25rem' }}
                                >
                                    Clear selection
                                </button>
                            )}
                        </div>
                    )}
                </div>
            )}

            <div className="chat-input-container">
                <div className="chat-input-wrapper">
                    <textarea
                        value={input}
                        onChange={(e) => setInput(e.target.value)}
                        onKeyDown={(e) => { if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); handleSendMessage(); } }}
                        placeholder="Ask about this document..."
                        className="chat-input"
                        rows={1}
                        disabled={isStreaming || !textContent}
                    />
                    <button onClick={handleSendMessage} disabled={!input.trim() || isStreaming || !textContent} className="chat-send-btn">
                        <Send size={18} />
                    </button>
                </div>
            </div>
        </div>
    );
}
