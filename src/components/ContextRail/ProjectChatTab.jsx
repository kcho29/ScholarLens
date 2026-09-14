/**
 * ProjectChatTab - Cross-document chat with RAG search
 */
import { useState, useCallback, useRef, useEffect } from 'react';
import { Send, Search } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';
import { streamChatCompletion } from '../../services/llm';
import { searchDocuments, formatSearchResultsAsContext } from '../../services/ragSearch';
import { getCachedText } from '../../services/textExtractor';
import ChatMessage from './ChatMessage';
import QuoteTooltip from './QuoteTooltip';

export default function ProjectChatTab() {
    const { state, actions } = useApp();
    const [input, setInput] = useState('');
    const [isStreaming, setIsStreaming] = useState(false);
    const [streamingContent, setStreamingContent] = useState('');
    const chatContainerRef = useRef(null);
    const messagesEndRef = useRef(null);
    const streamingMessageRef = useRef(null);
    const [isAtBottom, setIsAtBottom] = useState(false); // Start false, user must scroll down to enable follow

    const activeProjectId = state.activeProjectId;
    const activeProject = activeProjectId ? state.projects[activeProjectId] : null;

    // Track if user is at bottom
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

    // Scroll to bottom when loading existing chat
    useEffect(() => {
        if (chatContainerRef.current && !isStreaming) {
            const container = chatContainerRef.current;
            container.scrollTop = container.scrollHeight;
        }
    }, []);

    const handleSendMessage = useCallback(async () => {
        if (!input.trim() || isStreaming) return;

        const userMessage = { id: Date.now(), role: 'user', content: input.trim() };
        actions.addProjectMessage(userMessage);
        setInput('');
        setIsStreaming(true);
        setStreamingContent('');

        // Get documents for this project (or all if at root)
        const relevantDocs = Object.values(state.documents).filter(doc => {
            if (activeProjectId) return doc.projectId === activeProjectId;
            return true;
        });

        const docIds = relevantDocs.map(d => d.id);
        const docNames = Object.fromEntries(relevantDocs.map(d => [d.id, d.name]));

        // --- Build context: full document text with smart budgeting ---
        const MAX_TOTAL_CHARS = 20000;
        let fullTextParts = [];
        let totalCharsUsed = 0;
        let truncatedDocIds = [];

        // Calculate per-document budget
        const docsWithText = docIds.map(id => {
            const cached = getCachedText(id);
            return { id, text: cached?.fullText || '', name: docNames[id] || id };
        }).filter(d => d.text.length > 0);

        if (docsWithText.length > 0) {
            const perDocBudget = Math.floor(MAX_TOTAL_CHARS / docsWithText.length);

            for (const doc of docsWithText) {
                if (doc.text.length <= perDocBudget) {
                    fullTextParts.push(`--- ${doc.name} ---\n${doc.text}`);
                    totalCharsUsed += doc.text.length;
                } else {
                    // Truncate, and mark for RAG supplementation
                    fullTextParts.push(`--- ${doc.name} (truncated) ---\n${doc.text.slice(0, perDocBudget)}\n[...document truncated...]`);
                    totalCharsUsed += perDocBudget;
                    truncatedDocIds.push(doc.id);
                }
            }
        }

        // For truncated docs, supplement with RAG keyword search
        let ragSupplement = '';
        if (truncatedDocIds.length > 0) {
            const ragResults = searchDocuments(input.trim(), truncatedDocIds, { maxResults: 5, windowSize: 800 });
            ragSupplement = formatSearchResultsAsContext(ragResults, docNames);
        }

        // Combine context
        let combinedContext = '';
        if (fullTextParts.length > 0) {
            combinedContext = `Full text from project documents:\n\n${fullTextParts.join('\n\n')}`;
        }
        if (ragSupplement) {
            combinedContext += `\n\nAdditional relevant excerpts from larger documents:\n\n${ragSupplement}`;
        }

        try {
            const generator = streamChatCompletion({
                provider: state.settings.llmProvider,
                endpoint: state.settings.llmEndpoint,
                model: state.settings.llmProvider === 'gemini' ? state.settings.geminiModel : state.settings.llmModel,
                apiKey: state.settings.geminiApiKey,
                messages: [...state.projectChat, userMessage].map(m => ({ role: m.role, content: m.content })),
                spoilerMode: state.settings.spoilerMode,
                context: combinedContext,
            });

            let fullResponse = '';
            for await (const chunk of generator) {
                fullResponse += chunk;
                setStreamingContent(fullResponse);
            }

            actions.addProjectMessage({ id: Date.now(), role: 'assistant', content: fullResponse });
        } catch (error) {
            actions.addProjectMessage({ id: Date.now(), role: 'assistant', content: `Error: ${error.message}` });
        } finally {
            setIsStreaming(false);
            setStreamingContent('');
        }
    }, [input, isStreaming, state.documents, activeProjectId, state.projectChat, state.settings, actions]);

    const docCount = Object.values(state.documents).filter(doc => activeProjectId ? doc.projectId === activeProjectId : true).length;

    // Quote Logic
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

    return (
        <div className="chat-container">
            <div style={{ padding: '0.625rem 1rem', background: 'var(--color-bg-tertiary)', borderBottom: '1px solid var(--color-border)', display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                <Search size={14} style={{ color: 'var(--color-text-muted)' }} />
                <span style={{ fontSize: '0.75rem', color: 'var(--color-text-muted)' }}>
                    Searching {activeProject ? `in "${activeProject.name}"` : 'across all documents'} ({docCount})
                </span>
            </div>

            <div
                className="chat-messages"
                ref={chatContainerRef}
                onScroll={handleScroll}
                onMouseUp={handleMouseUp}
            >
                {state.projectChat.length === 0 && !isStreaming ? (
                    <div style={{ textAlign: 'center', color: 'var(--color-text-muted)', fontSize: '0.875rem', padding: '2rem' }}>
                        <p>Ask questions about your documents</p>
                        <p style={{ fontSize: '0.75rem', marginTop: '0.25rem' }}>AI will search across all papers</p>
                    </div>
                ) : (
                    <>
                        {state.projectChat.map((message) => <ChatMessage key={message.id} message={message} />)}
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

            <div className="chat-input-container">
                <div className="chat-input-wrapper">
                    <textarea
                        value={input}
                        onChange={(e) => setInput(e.target.value)}
                        onKeyDown={(e) => { if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); handleSendMessage(); } }}
                        placeholder="Ask about your documents..."
                        className="chat-input"
                        rows={1}
                        disabled={isStreaming}
                    />
                    <button onClick={handleSendMessage} disabled={!input.trim() || isStreaming} className="chat-send-btn">
                        <Send size={18} />
                    </button>
                </div>
            </div>
        </div>
    );
}
