/**
 * ProjectChatTab - Cross-document chat with RAG search
 */
import { useState, useCallback, useRef, useEffect } from 'react';
import { Send, Search } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';
import { streamChatCompletion } from '../../services/llm';
import { searchDocuments, formatSearchResultsAsContext } from '../../services/ragSearch';
import ChatMessage from './ChatMessage';

export default function ProjectChatTab() {
    const { state, actions } = useApp();
    const [input, setInput] = useState('');
    const [isStreaming, setIsStreaming] = useState(false);
    const [streamingContent, setStreamingContent] = useState('');
    const messagesEndRef = useRef(null);

    const activeProjectId = state.activeProjectId;
    const activeProject = activeProjectId ? state.projects[activeProjectId] : null;

    useEffect(() => {
        messagesEndRef.current?.scrollIntoView({ behavior: 'smooth' });
    }, [state.projectChat, streamingContent]);

    const handleSendMessage = useCallback(async () => {
        if (!input.trim() || isStreaming) return;

        const userMessage = { id: Date.now(), role: 'user', content: input.trim() };
        actions.addProjectMessage(userMessage);
        setInput('');
        setIsStreaming(true);
        setStreamingContent('');

        // Filter documents to search: only those in active project, or all if root?
        // Let's adhere to the current view scope.
        const relevantDocs = Object.values(state.documents).filter(doc => {
            if (activeProjectId) return doc.projectId === activeProjectId;
            return true; // Search all if at root? Or just root docs? Let's search ALL if at root for "Global Search".
        });

        const docIds = relevantDocs.map(d => d.id);
        const docNames = Object.fromEntries(relevantDocs.map(d => [d.id, d.name]));

        let ragContext = '';
        if (docIds.length > 0) {
            const searchResults = searchDocuments(input.trim(), docIds, { maxResults: 5, windowSize: 600 });
            ragContext = formatSearchResultsAsContext(searchResults, docNames);
        }

        try {
            const generator = streamChatCompletion({
                endpoint: state.settings.llmEndpoint,
                model: state.settings.llmModel,
                messages: [...state.projectChat, userMessage].map(m => ({ role: m.role, content: m.content })),
                spoilerMode: state.settings.spoilerMode,
                context: ragContext ? `Relevant excerpts from project documents:\n\n${ragContext}` : '',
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

    return (
        <div className="chat-container">
            <div style={{ padding: '0.625rem 1rem', background: 'var(--color-bg-tertiary)', borderBottom: '1px solid var(--color-border)', display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                <Search size={14} style={{ color: 'var(--color-text-muted)' }} />
                <span style={{ fontSize: '0.75rem', color: 'var(--color-text-muted)' }}>
                    Searching {activeProject ? `in "${activeProject.name}"` : 'across all documents'} ({docCount})
                </span>
            </div>

            <div className="chat-messages">
                {state.projectChat.length === 0 && !isStreaming ? (
                    <div style={{ textAlign: 'center', color: 'var(--color-text-muted)', fontSize: '0.875rem', padding: '2rem' }}>
                        <p>Ask questions about your documents</p>
                        <p style={{ fontSize: '0.75rem', marginTop: '0.25rem' }}>AI will search across all papers</p>
                    </div>
                ) : (
                    <>
                        {state.projectChat.map((message) => <ChatMessage key={message.id} message={message} />)}
                        {isStreaming && streamingContent && <ChatMessage message={{ role: 'assistant', content: streamingContent }} isStreaming />}
                    </>
                )}
                <div ref={messagesEndRef} />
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
