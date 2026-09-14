/**
 * TutorTab - Chunked Socratic Tutor Mode with Diagnostic Phase
 * FSM: INIT -> DIAGNOSTIC -> EVALUATING -> COMPLETED
 * Quizzes users on sequential document chunks with progress tracking.
 * When a chunk is mastered, auto-advances to the next section.
 */
import { useState, useCallback, useRef, useEffect } from 'react';
import { Send, GraduationCap, Trophy, StopCircle, Sparkles, CheckCircle2, Brain } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';
import { streamTutorChat } from '../../services/llm';
import { extractAndChunk, extractScopeText, getScopeOutline } from '../../services/textExtractor';
import ChatMessage from './ChatMessage';

const DEPTH_LEVELS = ['Recall', 'Comprehension', 'Mastery'];

export default function TutorTab() {
    const { state, actions } = useApp();

    const activeDocId = state.activeDocId;
    const activeDoc = activeDocId ? state.documents[activeDocId] : null;
    const textContent = activeDocId ? state.textContent[activeDocId] : null;
    const session = activeDocId ? state.tutorSessions[activeDocId] : null;

    // Pre-quiz form state
    const [scope, setScope] = useState('');
    const [depth, setDepth] = useState('Comprehension');
    const [learningGoal, setLearningGoal] = useState('');

    // Section selection for scope
    const documentSections = activeDocId ? (state.documentSections?.[activeDocId] || []) : [];
    const [selectedSectionIndices, setSelectedSectionIndices] = useState([]);

    // Chat state
    const [input, setInput] = useState('');
    const [isStreaming, setIsStreaming] = useState(false);
    const [streamingContent, setStreamingContent] = useState('');
    const chatContainerRef = useRef(null);
    const streamingMessageRef = useRef(null);
    const [isAtBottom, setIsAtBottom] = useState(true);

    // Mastery badge state
    const [showMasteryBadge, setShowMasteryBadge] = useState(false);

    // Scope outline cache (computed at session start)
    const scopeOutlineRef = useRef('');

    const isActive = session?.isActive && !session?.completed;
    const isCompleted = session?.completed || session?.sessionPhase === 'COMPLETED';

    // Derived chunk progress
    const chunks = session?.chunks || [];
    const currentChunkIndex = session?.currentChunkIndex ?? 0;
    const totalChunks = chunks.length;
    const progressPercent = totalChunks > 0 ? (currentChunkIndex / totalChunks) * 100 : 0;
    const sessionPhase = session?.sessionPhase || 'EVALUATING';

    // Scroll management
    const handleScroll = () => {
        if (!chatContainerRef.current) return;
        const { scrollTop, scrollHeight, clientHeight } = chatContainerRef.current;
        setIsAtBottom(scrollHeight - scrollTop - clientHeight < 150);
    };

    useEffect(() => {
        if (isStreaming && streamingMessageRef.current && chatContainerRef.current) {
            chatContainerRef.current.scrollTop = streamingMessageRef.current.offsetTop;
            setIsAtBottom(false);
        }
    }, [isStreaming]);

    useEffect(() => {
        if (isStreaming && isAtBottom && chatContainerRef.current) {
            chatContainerRef.current.scrollTop = chatContainerRef.current.scrollHeight;
        }
    }, [streamingContent, isStreaming, isAtBottom]);

    useEffect(() => {
        if (chatContainerRef.current && !isStreaming) {
            chatContainerRef.current.scrollTop = chatContainerRef.current.scrollHeight;
        }
    }, [activeDocId, session?.messages?.length]);

    // --- Helper: send a tutor turn and handle the response ---
    const sendTutorTurn = useCallback(async (messages, chunkText, depthLevel, docId, currentSession, isDiagnostic = false) => {
        setIsStreaming(true);
        setStreamingContent('');

        try {
            const result = await streamTutorChat({
                settings: state.settings,
                depth: depthLevel,
                chunkText,
                conversationMessages: messages,
                previousEvaluationState: currentSession?.evaluationState || null,
                baselineKnowledge: currentSession?.baselineKnowledge || '',
                learningGoal: currentSession?.learningGoal || '',
                isDiagnostic,
                scopeOutline: scopeOutlineRef.current,
                onChunk: (partialContent) => {
                    setStreamingContent(partialContent);
                },
            });

            // Save assistant message
            actions.addTutorMessage(docId, {
                id: Date.now(), role: 'assistant', content: result.content, raw: result.raw,
            });

            // --- Handle status transitions ---
            if (result.status === 'DIAGNOSTIC_COMPLETE') {
                // Transition from DIAGNOSTIC -> EVALUATING
                actions.completeDiagnosticPhase(docId, result.evaluationState);

                // Auto-send hidden message to trigger first chunk evaluation
                const transitionMsg = { id: Date.now() + 1, role: 'user', content: 'Let\'s begin the specific section evaluations.', hidden: true };
                actions.addTutorMessage(docId, transitionMsg);

                // Fire the first EVALUATING turn
                const firstChunkText = currentSession?.chunks?.[0] || '';
                setIsStreaming(true);
                setStreamingContent('');

                const evalResult = await streamTutorChat({
                    settings: state.settings,
                    depth: depthLevel,
                    chunkText: firstChunkText,
                    conversationMessages: [{ role: 'user', content: 'Begin the quiz session. Ask your first question.' }],
                    previousEvaluationState: null,
                    baselineKnowledge: result.evaluationState, // Use the diagnostic assessment as baseline
                    learningGoal: currentSession?.learningGoal || '',
                    isDiagnostic: false,
                    onChunk: (partialContent) => {
                        setStreamingContent(partialContent);
                    },
                });

                actions.addTutorMessage(docId, {
                    id: Date.now() + 2, role: 'assistant', content: evalResult.content, raw: evalResult.raw,
                });

                if (evalResult.status === 'CONTINUE') {
                    actions.updateTutorSessionProgress(docId, evalResult.evaluationState, false);
                }

            } else if (result.status === 'CHUNK_MASTERED') {
                const sess = currentSession;
                const nextIndex = (sess?.currentChunkIndex ?? 0) + 1;
                const allDone = nextIndex >= (sess?.chunks?.length || 0);

                if (!allDone) {
                    // Show transient mastery badge
                    setShowMasteryBadge(true);
                    setTimeout(() => setShowMasteryBadge(false), 2500);
                }

                // Advance chunk or complete session
                actions.updateTutorSessionProgress(docId, result.evaluationState, true);

                if (!allDone) {
                    // Auto-send a hidden message to prompt the LLM for the next chunk
                    const nextMsg = { id: Date.now() + 1, role: 'user', content: 'I am ready for the next section.', hidden: true };
                    actions.addTutorMessage(docId, nextMsg);

                    // Trigger next chunk's first question
                    const nextChunkText = sess.chunks[nextIndex];
                    setIsStreaming(true);
                    setStreamingContent('');

                    const nextResult = await streamTutorChat({
                        settings: state.settings,
                        depth: depthLevel,
                        chunkText: nextChunkText,
                        conversationMessages: [{ role: 'user', content: 'I am ready for the next section. Ask your first question.' }],
                        previousEvaluationState: null,
                        baselineKnowledge: sess?.baselineKnowledge || '',
                        learningGoal: sess?.learningGoal || '',
                        isDiagnostic: false,
                        onChunk: (partialContent) => {
                            setStreamingContent(partialContent);
                        },
                    });

                    actions.addTutorMessage(docId, {
                        id: Date.now() + 2, role: 'assistant', content: nextResult.content, raw: nextResult.raw,
                    });

                    if (nextResult.status === 'CONTINUE') {
                        actions.updateTutorSessionProgress(docId, nextResult.evaluationState, false);
                    }
                }
            } else {
                // CONTINUE — just update evaluation state
                actions.updateTutorSessionProgress(docId, result.evaluationState, false);
            }
        } catch (error) {
            actions.addTutorMessage(docId, {
                id: Date.now(), role: 'assistant', content: `Error: ${error.message}`,
            });
        } finally {
            setIsStreaming(false);
            setStreamingContent('');
        }
    }, [state.settings, actions]);

    // --- Start a new tutor session ---
    const handleStartSession = useCallback(async () => {
        if (!activeDocId || !textContent) return;

        const scopeStr = scope.trim() || `Pages 1-${textContent.pages?.length || 1}`;

        // If sections are selected, build scope from them
        let effectiveScopeStr = scopeStr;
        if (selectedSectionIndices.length > 0 && documentSections.length > 0) {
            const selectedSecs = selectedSectionIndices.map(i => documentSections[i]).filter(Boolean);
            const minPage = Math.min(...selectedSecs.map(s => s.startPage));
            const maxPage = Math.max(...selectedSecs.map(s => s.endPage));
            effectiveScopeStr = `Pages ${minPage}-${maxPage}`;
        }

        // Resolve scope string to page range, then chunk
        const { startPage, endPage } = extractScopeText(textContent, effectiveScopeStr);
        const generatedChunks = extractAndChunk(textContent, startPage, endPage);

        // Get scope outline for diagnostic phase
        const outline = getScopeOutline(textContent, startPage, endPage);
        scopeOutlineRef.current = outline;

        // Initialize session with chunks and learning goal (starts in DIAGNOSTIC phase)
        actions.startTutorSession(activeDocId, effectiveScopeStr, depth, generatedChunks, learningGoal.trim());

        // Save the initial hidden user message
        actions.addTutorMessage(activeDocId, {
            id: Date.now() - 1, role: 'user', content: '[Session started]', hidden: true,
        });

        // Start DIAGNOSTIC phase — ask the LLM for baseline assessment questions
        await sendTutorTurn(
            [{ role: 'user', content: 'Begin the diagnostic assessment. Ask your baseline questions.' }],
            '', // No chunk text for diagnostic
            depth,
            activeDocId,
            { chunks: generatedChunks, currentChunkIndex: 0, learningGoal: learningGoal.trim(), sessionPhase: 'DIAGNOSTIC' },
            true, // isDiagnostic = true
        );
    }, [activeDocId, textContent, scope, depth, learningGoal, actions, sendTutorTurn]);

    // --- Send user answer ---
    const handleSendMessage = useCallback(async () => {
        if (!input.trim() || isStreaming || !activeDocId || !session?.isActive) return;

        const userMessage = { id: Date.now(), role: 'user', content: input.trim() };
        actions.addTutorMessage(activeDocId, userMessage);
        setInput('');

        // Build conversation history (visible messages only)
        const visibleHistory = session.messages.filter(m => !m.hidden).map(m => ({
            role: m.role,
            content: m.role === 'assistant' ? (m.raw || m.content) : m.content,
        }));
        const allMessages = [...visibleHistory, { role: 'user', content: input.trim() }];

        // Get current chunk text (empty during diagnostic)
        const isDiag = session.sessionPhase === 'DIAGNOSTIC';
        const chunkText = isDiag ? '' : (chunks[currentChunkIndex] || '');

        await sendTutorTurn(allMessages, chunkText, session.depth, activeDocId, session, isDiag);
    }, [input, isStreaming, activeDocId, session, chunks, currentChunkIndex, sendTutorTurn, actions]);

    const handleEndSession = () => {
        if (activeDocId) {
            actions.endTutorSession(activeDocId, false);
        }
    };

    const handleNewSession = () => {
        if (activeDocId) {
            actions.endTutorSession(activeDocId, false);
            actions.startTutorSession(activeDocId, '', '', [], '');
            actions.endTutorSession(activeDocId, false);
        }
        setScope('');
        setDepth('Comprehension');
        setLearningGoal('');
    };

    // --- No Document Selected ---
    if (!activeDoc) {
        return (
            <div className="empty-state">
                <div className="empty-state-icon"><GraduationCap size={24} /></div>
                <h3 className="empty-state-title">No Document Selected</h3>
                <p className="empty-state-text">Open a document to start a tutor session</p>
            </div>
        );
    }

    // --- Mastery Achieved (all chunks completed) ---
    if (isCompleted) {
        return (
            <div className="chat-container">
                <div style={{
                    padding: '0.625rem 1rem',
                    background: 'var(--color-bg-tertiary)',
                    borderBottom: '1px solid var(--color-border)',
                    display: 'flex', alignItems: 'center', justifyContent: 'space-between',
                }}>
                    <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                        <GraduationCap size={14} style={{ color: 'var(--color-text-muted)' }} />
                        <span style={{ fontSize: '0.75rem', color: 'var(--color-text-muted)' }}>
                            {session.scope} • {session.depth}
                        </span>
                    </div>
                </div>

                <div className="chat-messages" ref={chatContainerRef} onScroll={handleScroll}>
                    {session.messages.filter(m => !m.hidden).map(msg => (
                        <ChatMessage key={msg.id} message={msg} />
                    ))}

                    {/* Mastery Banner */}
                    <div style={{
                        margin: '1.5rem 1rem',
                        padding: '1.25rem',
                        background: 'linear-gradient(135deg, rgba(34,197,94,0.15), rgba(16,185,129,0.1))',
                        border: '1px solid rgba(34,197,94,0.3)',
                        borderRadius: 'var(--radius-lg)',
                        textAlign: 'center',
                    }}>
                        <Trophy size={32} style={{ color: '#22c55e', margin: '0 auto 0.75rem' }} />
                        <h3 style={{ fontSize: '1.125rem', fontWeight: 700, color: '#22c55e', marginBottom: '0.25rem' }}>
                            Mastery Achieved!
                        </h3>
                        <p style={{ fontSize: '0.8125rem', color: 'var(--color-text-secondary)' }}>
                            You've demonstrated <strong>{session.depth}</strong>-level understanding of{' '}
                            {totalChunks > 1 ? `all ${totalChunks} sections of ` : ''}
                            <strong>{session.scope}</strong>.
                        </p>
                        <button
                            onClick={handleNewSession}
                            className="btn btn-primary"
                            style={{ marginTop: '1rem', fontSize: '0.8125rem' }}
                        >
                            <Sparkles size={14} /> New Session
                        </button>
                    </div>
                </div>
            </div>
        );
    }

    // --- Active Quiz ---
    if (isActive) {
        const visibleMessages = session.messages.filter(m => !m.hidden);
        const isDiagnosticPhase = sessionPhase === 'DIAGNOSTIC';

        return (
            <div className="chat-container">
                {/* Header with progress */}
                <div style={{
                    background: 'var(--color-bg-tertiary)',
                    borderBottom: '1px solid var(--color-border)',
                }}>
                    <div style={{
                        padding: '0.625rem 1rem',
                        display: 'flex', alignItems: 'center', justifyContent: 'space-between',
                    }}>
                        <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                            <GraduationCap size={14} style={{ color: 'var(--color-accent-light)' }} />
                            <span style={{ fontSize: '0.75rem', color: 'var(--color-text-muted)', maxWidth: '120px', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                                {session.scope}
                            </span>
                            <span style={{
                                fontSize: '0.625rem',
                                padding: '0.125rem 0.5rem',
                                borderRadius: '999px',
                                background: session.depth === 'Mastery' ? 'rgba(168,85,247,0.2)' : session.depth === 'Comprehension' ? 'rgba(59,130,246,0.2)' : 'rgba(34,197,94,0.2)',
                                color: session.depth === 'Mastery' ? '#a855f7' : session.depth === 'Comprehension' ? '#3b82f6' : '#22c55e',
                                fontWeight: 600,
                            }}>
                                {session.depth}
                            </span>
                        </div>
                        <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                            {isDiagnosticPhase ? (
                                <span style={{
                                    fontSize: '0.6875rem',
                                    color: '#f59e0b',
                                    fontWeight: 600,
                                    display: 'flex',
                                    alignItems: 'center',
                                    gap: '0.25rem',
                                }}>
                                    <Brain size={12} />
                                    Establishing Baseline…
                                </span>
                            ) : totalChunks > 1 && (
                                <span style={{
                                    fontSize: '0.6875rem',
                                    color: 'var(--color-text-muted)',
                                    fontVariantNumeric: 'tabular-nums',
                                }}>
                                    Section {currentChunkIndex + 1}/{totalChunks}
                                </span>
                            )}
                            <button
                                onClick={handleEndSession}
                                className="btn btn-ghost btn-icon"
                                style={{ width: '24px', height: '24px', color: 'var(--color-error)' }}
                                title="End session"
                            >
                                <StopCircle size={14} />
                            </button>
                        </div>
                    </div>

                    {/* Progress bar (only during EVALUATING with multiple chunks) */}
                    {!isDiagnosticPhase && totalChunks > 1 && (
                        <div style={{
                            height: '3px',
                            background: 'var(--color-border)',
                            overflow: 'hidden',
                        }}>
                            <div style={{
                                height: '100%',
                                width: `${progressPercent}%`,
                                background: 'linear-gradient(90deg, #3b82f6, #8b5cf6)',
                                borderRadius: '0 2px 2px 0',
                                transition: 'width 0.5s ease',
                            }} />
                        </div>
                    )}
                </div>

                {/* Mastery Badge (transient) */}
                {showMasteryBadge && (
                    <div style={{
                        padding: '0.5rem 1rem',
                        background: 'linear-gradient(135deg, rgba(34,197,94,0.15), rgba(16,185,129,0.08))',
                        borderBottom: '1px solid rgba(34,197,94,0.2)',
                        display: 'flex', alignItems: 'center', gap: '0.5rem',
                        animation: 'fadeIn 0.3s ease',
                    }}>
                        <CheckCircle2 size={14} style={{ color: '#22c55e' }} />
                        <span style={{ fontSize: '0.75rem', fontWeight: 600, color: '#22c55e' }}>
                            Section Mastered! Moving to next...
                        </span>
                    </div>
                )}

                {/* Messages */}
                <div className="chat-messages" ref={chatContainerRef} onScroll={handleScroll}>
                    {visibleMessages.map(msg => (
                        <div key={msg.id} style={msg.role === 'assistant' ? {
                            borderLeft: '3px solid var(--color-accent)',
                            paddingLeft: '0.5rem',
                            marginLeft: '0.25rem',
                        } : undefined}>
                            <ChatMessage message={msg} />
                        </div>
                    ))}
                    {isStreaming && (
                        <div ref={streamingMessageRef} style={{
                            borderLeft: '3px solid var(--color-accent)',
                            paddingLeft: '0.5rem',
                            marginLeft: '0.25rem',
                        }}>
                            <ChatMessage message={{ role: 'assistant', content: streamingContent || '*Thinking...*' }} isStreaming />
                        </div>
                    )}
                </div>

                {/* Input */}
                <div className="chat-input-container">
                    <div className="chat-input-wrapper">
                        <textarea
                            value={input}
                            onChange={(e) => setInput(e.target.value)}
                            onKeyDown={(e) => { if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); handleSendMessage(); } }}
                            placeholder="Type your answer..."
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

    // --- Pre-Quiz Form ---
    return (
        <div className="chat-container" style={{ justifyContent: 'center' }}>
            <div style={{ padding: '1.5rem', flex: 1, display: 'flex', flexDirection: 'column', justifyContent: 'center' }}>
                <div style={{ textAlign: 'center', marginBottom: '2rem' }}>
                    <GraduationCap size={36} style={{ color: 'var(--color-accent-light)', margin: '0 auto 0.75rem' }} />
                    <h3 style={{ fontSize: '1rem', fontWeight: 600, marginBottom: '0.25rem' }}>Socratic Tutor</h3>
                    <p style={{ fontSize: '0.8125rem', color: 'var(--color-text-secondary)' }}>
                        Quiz yourself on a section of <strong>{activeDoc.name}</strong>
                    </p>
                </div>

                {/* Scope Input */}
                <div style={{ marginBottom: '1rem' }}>
                    <label style={{ fontSize: '0.8125rem', fontWeight: 500, marginBottom: '0.375rem', display: 'block' }}>
                        Target Scope
                    </label>
                    <input
                        type="text"
                        value={scope}
                        onChange={(e) => setScope(e.target.value)}
                        placeholder={`e.g. Pages 1-${textContent?.pages?.length || 5}`}
                        className="input"
                        style={{ width: '100%' }}
                    />
                    <p style={{ fontSize: '0.6875rem', color: 'var(--color-text-muted)', marginTop: '0.25rem' }}>
                        Leave blank to quiz on the entire document
                    </p>
                </div>

                {/* Section Picker */}
                {documentSections.length > 0 && (
                    <div style={{ marginBottom: '0.75rem' }}>
                        <label style={{ fontSize: '0.75rem', fontWeight: 500, color: 'var(--color-text-secondary)', marginBottom: '0.25rem', display: 'block' }}>
                            Or select sections:
                        </label>
                        <div style={{ maxHeight: '120px', overflowY: 'auto', border: '1px solid var(--color-border)', borderRadius: 'var(--radius-sm)', padding: '0.375rem' }}>
                            {documentSections.map((section, idx) => (
                                <label key={idx} style={{
                                    display: 'flex', alignItems: 'center', gap: '0.375rem',
                                    fontSize: '0.6875rem', color: 'var(--color-text-secondary)',
                                    padding: '0.125rem 0', paddingLeft: `${section.level * 0.75}rem`,
                                    cursor: 'pointer',
                                }}>
                                    <input
                                        type="checkbox"
                                        checked={selectedSectionIndices.includes(idx)}
                                        onChange={() => {
                                            setSelectedSectionIndices(prev =>
                                                prev.includes(idx) ? prev.filter(i => i !== idx) : [...prev, idx]
                                            );
                                        }}
                                        style={{ accentColor: 'var(--color-accent)' }}
                                    />
                                    <span>{section.title}</span>
                                    <span style={{ fontSize: '0.5625rem', color: 'var(--color-text-muted)' }}>
                                        p.{section.startPage}-{section.endPage}
                                    </span>
                                </label>
                            ))}
                        </div>
                    </div>
                )}

                {/* Depth Dropdown */}
                <div style={{ marginBottom: '1rem' }}>
                    <label style={{ fontSize: '0.8125rem', fontWeight: 500, marginBottom: '0.375rem', display: 'block' }}>
                        Depth Level
                    </label>
                    <select
                        value={depth}
                        onChange={(e) => setDepth(e.target.value)}
                        className="input"
                        style={{ width: '100%' }}
                    >
                        {DEPTH_LEVELS.map(d => (
                            <option key={d} value={d}>{d}</option>
                        ))}
                    </select>
                    <p style={{ fontSize: '0.6875rem', color: 'var(--color-text-muted)', marginTop: '0.25rem' }}>
                        {depth === 'Recall' && 'Test basic facts — definitions, key terms, and direct recall.'}
                        {depth === 'Comprehension' && 'Test understanding — explain relationships, reasoning, and "why" questions.'}
                        {depth === 'Mastery' && 'Test deep mastery — analysis, synthesis, and applying concepts to new scenarios.'}
                    </p>
                </div>

                {/* Learning Goal */}
                <div style={{ marginBottom: '1.5rem' }}>
                    <label style={{ fontSize: '0.8125rem', fontWeight: 500, marginBottom: '0.375rem', display: 'block' }}>
                        Learning Goal
                        <span style={{ fontWeight: 400, color: 'var(--color-text-muted)', marginLeft: '0.25rem' }}>(optional)</span>
                    </label>
                    <textarea
                        value={learningGoal}
                        onChange={(e) => setLearningGoal(e.target.value)}
                        placeholder="e.g. Studying for a final exam, understanding the methodology, preparing a presentation..."
                        className="input"
                        style={{ width: '100%', minHeight: '3.5rem', resize: 'vertical', fontFamily: 'inherit' }}
                        rows={2}
                    />
                    <p style={{ fontSize: '0.6875rem', color: 'var(--color-text-muted)', marginTop: '0.25rem' }}>
                        Helps the tutor tailor questions to your specific needs
                    </p>
                </div>

                {/* Start Button */}
                <button
                    onClick={handleStartSession}
                    className="btn btn-primary"
                    disabled={!textContent || isStreaming}
                    style={{ width: '100%', justifyContent: 'center' }}
                >
                    <GraduationCap size={16} />
                    {isStreaming ? 'Starting...' : 'Start Session'}
                </button>

                {!textContent && (
                    <p style={{ fontSize: '0.75rem', color: 'var(--color-text-muted)', textAlign: 'center', marginTop: '0.75rem' }}>
                        Waiting for document text to load...
                    </p>
                )}
            </div>
        </div>
    );
}
