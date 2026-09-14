/**
 * ArticleViewer - Viewer for web articles, HTML, markdown, and text documents
 * Supports text selection, marginalia highlights, and font size controls
 */
import { useState, useEffect, useLayoutEffect, useCallback, useRef, useMemo } from 'react';
import { Globe, ExternalLink, ZoomIn, ZoomOut, Maximize, Minimize } from 'lucide-react';
import DOMPurify from 'dompurify';
import { useApp } from '../../contexts/AppContext';
import { extractTextFromDocument } from '../../services/textExtractor';
import { getDocumentTypeById } from '../../services/documentTypes';
import SelectionTooltip from '../PDFViewer/SelectionTooltip';

/**
 * Simple Markdown to HTML parser
 * Supports headers, lists, bold, italic, code blocks, links, blockquotes
 */
function parseMarkdown(text) {
    if (!text) return '';
    return text
        .replace(/^### (.*$)/gim, '<h3>$1</h3>')
        .replace(/^## (.*$)/gim, '<h2>$1</h2>')
        .replace(/^# (.*$)/gim, '<h1>$1</h1>')
        .replace(/^\> (.*$)/gim, '<blockquote>$1</blockquote>')
        .replace(/\*\*(.*?)\*\*/gim, '<strong>$1</strong>')
        .replace(/__(.*?)__/gim, '<strong>$1</strong>')
        .replace(/\*(.*?)\*/gim, '<em>$1</em>')
        .replace(/_(.*?)_/gim, '<em>$1</em>')
        .replace(/```([\s\S]*?)```/gim, '<pre><code>$1</code></pre>')
        .replace(/`([^`]+)`/gim, '<code>$1</code>')
        .replace(/\[([^\]]+)\]\(([^)]+)\)/gim, '<a href="$2" target="_blank" rel="noopener noreferrer">$1</a>')
        .replace(/^\s*-\s(.*$)/gim, '<ul><li>$1</li></ul>')
        .replace(/<\/ul>\s*<ul>/gim, '')
        .replace(/\n\n/gim, '<br/><br/>')
        .replace(/\n/gim, ' ');
}

export default function ArticleViewer() {
    const { state, actions } = useApp();
    const [content, setContent] = useState('');
    const [fontSize, setFontSize] = useState(1); // rem
    const [selection, setSelection] = useState(null);
    const [tooltipPosition, setTooltipPosition] = useState(null);
    const contentRef = useRef(null);
    const highlightAppliedRef = useRef(false);
    const selectionRangeRef = useRef(null);

    const activeDoc = state.activeDocId ? state.documents[state.activeDocId] : null;
    const activeDocId = state.activeDocId;
    const docType = activeDoc?.type;
    const meta = activeDoc?.meta;

    // Load content from blob on mount/doc change
    useEffect(() => {
        if (!activeDoc?.blob) return;
        let cancelled = false;

        async function loadContent() {
            try {
                const text = await activeDoc.blob.text();
                if (!cancelled) setContent(text);
            } catch (err) {
                console.error('Failed to read document blob:', err);
                if (!cancelled) setContent('Error loading document content.');
            }
        }

        loadContent();
        return () => { cancelled = true; };
    }, [activeDoc?.blob, activeDocId]);

    // Extract text for chat/marginalia context
    useEffect(() => {
        if (!activeDoc || !activeDocId) return;
        if (state.textContent[activeDocId]) return; // already extracted

        const typeDef = getDocumentTypeById(activeDoc.type);

        async function extractText() {
            try {
                const textData = await extractTextFromDocument(activeDoc, activeDocId, typeDef);
                actions.setTextContent(activeDocId, textData);
            } catch (err) {
                console.error('Failed to extract text:', err);
            }
        }

        extractText();
    }, [activeDoc, activeDocId, state.textContent, actions]);

    // Compute rendered HTML based on doc type
    const renderedHtml = useMemo(() => {
        if (!content) return '';
        switch (docType) {
            case 'web':
                // Content was already sanitized during extraction
                return content;
            case 'html':
                // Sanitize uploaded HTML files
                return DOMPurify.sanitize(content, {
                    ADD_TAGS: ['iframe'],
                    ADD_ATTR: ['target', 'rel'],
                });
            case 'markdown':
                return parseMarkdown(content);
            case 'text':
                // Will render in <pre>, no HTML needed
                return null;
            default:
                return content;
        }
    }, [content, docType]);

    // Get highlights for this document
    const currentHighlights = useMemo(() => {
        if (!activeDocId || !state.marginalia[activeDocId]) return [];
        return state.marginalia[activeDocId];
    }, [activeDocId, state.marginalia]);

    // Apply highlights to the content DOM
    useEffect(() => {
        if (!contentRef.current || currentHighlights.length === 0) return;

        // Remove existing highlight marks first
        const existingMarks = contentRef.current.querySelectorAll('mark[data-highlight-id]');
        existingMarks.forEach(mark => {
            const parent = mark.parentNode;
            while (mark.firstChild) {
                parent.insertBefore(mark.firstChild, mark);
            }
            parent.removeChild(mark);
            parent.normalize();
        });

        // Apply highlights using TreeWalker
        currentHighlights.forEach(h => {
            const highlightText = h.selection?.text;
            if (!highlightText) return;

            const walker = document.createTreeWalker(
                contentRef.current,
                NodeFilter.SHOW_TEXT,
                null,
                false
            );

            let node;
            while (node = walker.nextNode()) {
                const idx = node.textContent.indexOf(highlightText);
                if (idx === -1) continue;

                const range = document.createRange();
                range.setStart(node, idx);
                range.setEnd(node, idx + highlightText.length);

                const mark = document.createElement('mark');
                mark.setAttribute('data-highlight-id', h.id);
                mark.className = `highlight-${h.selection?.color || 'yellow'}`;
                mark.style.cursor = 'pointer';
                mark.style.borderRadius = '2px';
                mark.style.padding = '0 1px';

                mark.addEventListener('click', () => {
                    actions.setActiveMarginalia(h.id);
                });

                try {
                    range.surroundContents(mark);
                } catch (e) {
                    // Can fail if range spans multiple nodes
                }
                break; // Only highlight first occurrence
            }
        });
    }, [currentHighlights, renderedHtml, content, actions]);

    // Text selection handler
    const handleMouseUp = useCallback(() => {
        const sel = window.getSelection();
        const text = sel?.toString().trim();

        if (text && text.length > 0) {
            const range = sel.getRangeAt(0);
            const rect = range.getBoundingClientRect();

            // Save the range so we can restore the native highlight after re-render
            selectionRangeRef.current = range.cloneRange();

            // Compute charOffset for disambiguation
            let charOffset = 0;
            const textContent = state.textContent[activeDocId];
            if (textContent?.fullText) {
                charOffset = textContent.fullText.indexOf(text);
            }

            setSelection({
                text,
                page: 1,
                rects: [],
                charOffset,
            });
            setTooltipPosition({
                x: rect.left + rect.width / 2,
                y: rect.bottom + 10,
            });
        } else {
            selectionRangeRef.current = null;
            setSelection(null);
            setTooltipPosition(null);
        }
    }, [activeDocId, state.textContent]);

    // Restore native browser selection after re-render clears it
    useLayoutEffect(() => {
        if (selection && selectionRangeRef.current) {
            try {
                const sel = window.getSelection();
                if (!sel.toString().trim()) {
                    sel.removeAllRanges();
                    sel.addRange(selectionRangeRef.current);
                }
            } catch (e) {
                // Range may be invalid if DOM changed significantly
            }
        }
    }, [selection]);

    const handleMouseDown = useCallback((e) => {
        if (!e.target.closest('.selection-tooltip')) {
            selectionRangeRef.current = null;
            setSelection(null);
            setTooltipPosition(null);
        }
    }, []);

    // Handle tooltip action - create marginalia
    const handleTooltipAction = useCallback((action, extra) => {
        if (!selection || !activeDocId) return;

        const textContent = state.textContent[activeDocId];
        let context = '';
        if (textContent?.fullText) {
            const index = textContent.fullText.indexOf(selection.text);
            if (index !== -1) {
                const start = Math.max(0, index - 300);
                const end = Math.min(textContent.fullText.length, index + selection.text.length + 300);
                context = textContent.fullText.slice(start, end);
            }
        }

        if (action === 'highlight') {
            actions.addMarginalia(activeDocId, {
                text: selection.text,
                context,
                page: 1,
                totalPages: 1,
                action: 'highlight',
                type: 'highlight',
                color: extra?.color || 'yellow',
                rects: [],
            });
        } else if (action === 'comment') {
            actions.addMarginalia(activeDocId, {
                text: selection.text,
                context,
                page: 1,
                totalPages: 1,
                action: 'comment',
                type: 'comment',
                note: extra?.note || '',
                color: 'yellow',
                rects: [],
            });
        } else {
            // AI actions (define, explain, cross-reference)
            actions.addMarginalia(activeDocId, {
                text: selection.text,
                context,
                page: 1,
                totalPages: 1,
                action,
                type: 'ai',
                customPrompt: extra,
                rects: [],
            });
        }

        selectionRangeRef.current = null;
        setSelection(null);
        setTooltipPosition(null);
        window.getSelection()?.removeAllRanges();
    }, [selection, activeDocId, state.textContent, actions]);

    // Reset state on doc change
    useEffect(() => {
        setSelection(null);
        setTooltipPosition(null);
        setContent('');
    }, [activeDocId]);

    if (!activeDoc) return null;

    const isWeb = docType === 'web';
    const isText = docType === 'text';

    return (
        <main className="reader-main" onMouseUp={handleMouseUp} onMouseDown={handleMouseDown}>
            {/* Toolbar */}
            <div className="reader-toolbar">
                <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                    {isWeb && meta?.url && (
                        <>
                            <Globe size={16} style={{ color: 'var(--color-accent-light)' }} />
                            <span style={{
                                fontSize: '0.8125rem',
                                color: 'var(--color-text-secondary)',
                                maxWidth: '300px',
                                overflow: 'hidden',
                                textOverflow: 'ellipsis',
                                whiteSpace: 'nowrap',
                            }}>
                                {meta.siteName || new URL(meta.url).hostname}
                            </span>
                            <a
                                href={meta.url}
                                target="_blank"
                                rel="noopener noreferrer"
                                className="btn btn-ghost btn-icon"
                                title="Open original article"
                                style={{ width: '32px', height: '32px' }}
                            >
                                <ExternalLink size={14} />
                            </a>
                        </>
                    )}
                </div>

                <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                    <button
                        onClick={() => setFontSize(s => Math.max(0.875, s - 0.0625))}
                        className="btn btn-ghost btn-icon"
                        title="Decrease font size"
                        style={{ width: '32px', height: '32px' }}
                    >
                        <ZoomOut size={16} />
                    </button>
                    <span style={{
                        fontSize: '0.8125rem',
                        color: 'var(--color-text-secondary)',
                        minWidth: '3rem',
                        textAlign: 'center',
                    }}>
                        {Math.round(fontSize * 100)}%
                    </span>
                    <button
                        onClick={() => setFontSize(s => Math.min(1.25, s + 0.0625))}
                        className="btn btn-ghost btn-icon"
                        title="Increase font size"
                        style={{ width: '32px', height: '32px' }}
                    >
                        <ZoomIn size={16} />
                    </button>

                    <div style={{ width: '1px', height: '24px', background: 'var(--color-border)', margin: '0 0.25rem' }} />

                    <button
                        onClick={() => actions.toggleFullscreen(!state.isFullscreen)}
                        className="btn btn-ghost btn-icon"
                        title={state.isFullscreen ? 'Exit fullscreen' : 'Enter fullscreen'}
                        style={{ width: '32px', height: '32px' }}
                    >
                        {state.isFullscreen ? <Minimize size={16} /> : <Maximize size={16} />}
                    </button>
                </div>
            </div>

            {/* Content Area */}
            <div className="article-viewer">
                <div
                    className="article-viewer-content"
                    ref={contentRef}
                    style={{ '--article-font-size': `${fontSize}rem` }}
                >
                    {/* Web article metadata header */}
                    {isWeb && (
                        <header style={{ marginBottom: '2rem' }}>
                            <h1 style={{
                                fontSize: '1.75em',
                                fontWeight: 700,
                                lineHeight: 1.2,
                                marginBottom: '0.75rem',
                                color: 'var(--color-text-primary)',
                            }}>
                                {meta?.title || activeDoc.name}
                            </h1>
                            {(meta?.byline || meta?.siteName) && (
                                <p style={{
                                    fontSize: '0.875rem',
                                    color: 'var(--color-text-secondary)',
                                    marginBottom: '0.5rem',
                                }}>
                                    {meta.byline && <span>{meta.byline}</span>}
                                    {meta.byline && meta.siteName && <span> &middot; </span>}
                                    {meta.siteName && <span>{meta.siteName}</span>}
                                </p>
                            )}
                            {meta?.url && (
                                <a
                                    href={meta.url}
                                    target="_blank"
                                    rel="noopener noreferrer"
                                    style={{
                                        fontSize: '0.8125rem',
                                        color: 'var(--color-accent-light)',
                                        textDecoration: 'underline',
                                        display: 'inline-flex',
                                        alignItems: 'center',
                                        gap: '0.25rem',
                                    }}
                                >
                                    View original <ExternalLink size={12} />
                                </a>
                            )}
                            <hr style={{
                                marginTop: '1.5rem',
                                border: 'none',
                                borderTop: '1px solid var(--color-border)',
                            }} />
                        </header>
                    )}

                    {/* Render content based on type */}
                    {isText ? (
                        <pre style={{
                            whiteSpace: 'pre-wrap',
                            wordWrap: 'break-word',
                            fontFamily: 'var(--font-sans)',
                            fontSize: 'inherit',
                            lineHeight: 'inherit',
                            margin: 0,
                        }}>
                            {content}
                        </pre>
                    ) : renderedHtml ? (
                        <div dangerouslySetInnerHTML={{ __html: renderedHtml }} />
                    ) : (
                        <div style={{
                            display: 'flex',
                            alignItems: 'center',
                            justifyContent: 'center',
                            minHeight: '200px',
                        }}>
                            <div className="loading-spinner" />
                        </div>
                    )}
                </div>
            </div>

            {/* Selection Tooltip */}
            {selection && tooltipPosition && (
                <SelectionTooltip
                    position={tooltipPosition}
                    onAction={handleTooltipAction}
                    onClose={() => {
                        setSelection(null);
                        setTooltipPosition(null);
                    }}
                />
            )}
        </main>
    );
}
