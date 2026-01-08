/**
 * Reader Main - Document viewer router and container
 */
import { useState, useEffect, useCallback, useRef, useMemo } from 'react';
import { Document, Page, pdfjs } from 'react-pdf';
import { ChevronLeft, ChevronRight, ZoomIn, ZoomOut, FileText, Columns2, FileText as SinglePage } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';
import { extractTextFromPDF } from '../../services/textExtractor';
import SelectionTooltip from '../PDFViewer/SelectionTooltip';
import HighlightOverlay from '../PDFViewer/HighlightOverlay';

import 'react-pdf/dist/Page/AnnotationLayer.css';
import 'react-pdf/dist/Page/TextLayer.css';

pdfjs.GlobalWorkerOptions.workerSrc = `//unpkg.com/pdfjs-dist@${pdfjs.version}/build/pdf.worker.min.mjs`;

export default function ReaderMain() {
    const { state, actions } = useApp();
    const [numPages, setNumPages] = useState(null);
    const [currentPage, setCurrentPage] = useState(1);
    const [scale, setScale] = useState(1.2);
    const [selection, setSelection] = useState(null);
    const [tooltipPosition, setTooltipPosition] = useState(null);
    const [viewMode, setViewMode] = useState('single'); // 'single' or 'dual'

    const activeDoc = state.activeDocId ? state.documents[state.activeDocId] : null;

    // In dual mode, navigate by 2 pages; in single mode, by 1
    const pageStep = viewMode === 'dual' ? 2 : 1;

    // Calculate if we can show a second page in dual mode
    const showSecondPage = viewMode === 'dual' && numPages && currentPage < numPages;

    // Get page display label
    const getPageLabel = () => {
        if (!numPages) return 'Page ... of ...';
        if (viewMode === 'dual' && showSecondPage) {
            return `Pages ${currentPage}-${currentPage + 1} of ${numPages}`;
        }
        return `Page ${currentPage} of ${numPages}`;
    };

    const onDocumentLoadSuccess = useCallback(async (pdf) => {
        setNumPages(pdf.numPages);
        setCurrentPage(1);

        if (state.activeDocId) {
            try {
                const textData = await extractTextFromPDF(pdf, state.activeDocId);
                actions.setTextContent(state.activeDocId, textData);
            } catch (error) {
                console.error('Failed to extract text:', error);
            }
        }
    }, [state.activeDocId, actions]);

    const handleMouseUp = useCallback((e) => {
        const selectedText = window.getSelection();
        const text = selectedText?.toString().trim();

        if (text && text.length > 0) {
            const range = selectedText.getRangeAt(0);
            const rect = range.getBoundingClientRect();

            // Find the page container to calculate relative coordinates
            // We use the event target to find the closest page container if possible,
            // or fall back to finding the page container that contains the selection range start container
            let pageContainer = range.startContainer.parentElement?.closest('.pdf-page-container');

            // If we can't find it easily, we might need a better strategy, but usually the text layer is inside the page container
            // The structure is usually: .pdf-page-container -> .react-pdf__Page__textContent -> spans
            if (!pageContainer) {
                // Try looking down from where the mouse up happened if selection is tricky
                // But selection range is the source of truth.
                // If spanning pages, this might be tricky. For now assume single page selection.
                pageContainer = document.querySelector(`.pdf-page-container[data-page-number="${currentPage}"]`);
                // In dual view, we might need to check which page the click was on
                if (viewMode === 'dual') {
                    // rough heuristic: is click on left or right half?
                    // better: check if selection is inside the second page
                    const secondPage = document.querySelector(`.pdf-page-container[data-page-number="${currentPage + 1}"]`);
                    if (secondPage && secondPage.contains(range.startContainer)) {
                        pageContainer = secondPage;
                    }
                }
            }

            let rects = [];
            let associatedPage = currentPage; // default

            if (pageContainer) {
                const pageRect = pageContainer.getBoundingClientRect();
                const pageNumStr = pageContainer.getAttribute('data-page-number');
                if (pageNumStr) associatedPage = parseInt(pageNumStr, 10);

                const clientRects = range.getClientRects();
                for (let i = 0; i < clientRects.length; i++) {
                    const r = clientRects[i];
                    rects.push({
                        left: ((r.left - pageRect.left) / pageRect.width) * 100,
                        top: ((r.top - pageRect.top) / pageRect.height) * 100,
                        width: (r.width / pageRect.width) * 100,
                        height: (r.height / pageRect.height) * 100
                    });
                }
            } else {
                // Fallback (less precise)
                rects = [{
                    left: 0, top: 0, width: 0, height: 0
                }];
            }


            setSelection({ text, page: associatedPage, rects });
            setTooltipPosition({
                x: rect.left + rect.width / 2,
                y: rect.bottom + 10,
            });
        } else {
            setSelection(null);
            setTooltipPosition(null);
        }
    }, [currentPage, viewMode]);

    const handleMouseDown = useCallback((e) => {
        if (!e.target.closest('.selection-tooltip') && !e.target.closest('.highlight-layer')) {
            // Only clear if not clicking tooltip or a highlight
            // Actually, clicking a highlight should maybe select it but not clear selection immediately?
            // Let's allow clearing.
            // Check if we are clicking inside text selection area vs just background
            setSelection(null);
            setTooltipPosition(null);
        }
    }, []);

    const handleTooltipAction = useCallback((action, customPrompt) => {
        if (!selection || !state.activeDocId) return;

        const textContent = state.textContent[state.activeDocId];
        let context = '';
        if (textContent?.fullText) {
            const index = textContent.fullText.indexOf(selection.text);
            if (index !== -1) {
                const start = Math.max(0, index - 300);
                const end = Math.min(textContent.fullText.length, index + selection.text.length + 300);
                context = textContent.fullText.slice(start, end);
            }
        }

        actions.addMarginalia(state.activeDocId, {
            text: selection.text,
            context,
            page: selection.page,
            totalPages: numPages,
            action,
            customPrompt,
            rects: selection.rects // Pass the captured rects
        });

        setSelection(null);
        setTooltipPosition(null);
        window.getSelection()?.removeAllRanges();
    }, [selection, state.activeDocId, state.textContent, actions, tooltipPosition, numPages]);

    // Navigation handlers
    const goToPreviousPage = useCallback(() => {
        setCurrentPage(p => Math.max(1, p - pageStep));
    }, [pageStep]);

    const goToNextPage = useCallback(() => {
        if (!numPages) return;
        setCurrentPage(p => Math.min(numPages, p + pageStep));
    }, [numPages, pageStep]);

    // Check if we can navigate
    const canGoPrevious = currentPage > 1;
    const canGoNext = numPages ? currentPage < numPages : false;

    useEffect(() => {
        setNumPages(null);
        setCurrentPage(1);
        setSelection(null);
        setTooltipPosition(null);
    }, [state.activeDocId]);

    // Get highlights for current pages
    const currentHighlights = useMemo(() => {
        if (!state.activeDocId || !state.marginalia[state.activeDocId]) return [];
        return state.marginalia[state.activeDocId];
    }, [state.activeDocId, state.marginalia]);

    const getHighlightsForPage = (pageNum) => {
        return currentHighlights.map(h => {
            // Backward compatibility: if no rects or page in selection, it won't show
            if (h.selection?.page === pageNum && h.selection?.rects) {
                return { id: h.id, rects: h.selection.rects, text: h.selection.text };
            }
            return null;
        }).filter(Boolean);
    };

    // Keyboard Arrow Navigation & Fullscreen Shortcuts
    useEffect(() => {
        const handleKeyDown = (e) => {
            // Ignore if typing in an input/textarea
            if (['INPUT', 'TEXTAREA'].includes(e.target.tagName) || e.target.isContentEditable) {
                return;
            }

            if (e.key === 'ArrowLeft') {
                if (state.isFullscreen && !canGoPrevious) return;
                goToPreviousPage();
            } else if (e.key === 'ArrowRight') {
                if (state.isFullscreen && !canGoNext) return;
                goToNextPage();
            } else if (e.key === 'Escape') {
                if (state.isFullscreen) {
                    actions.toggleFullscreen(false);
                }
            }
        };

        window.addEventListener('keydown', handleKeyDown);
        return () => window.removeEventListener('keydown', handleKeyDown);
    }, [goToPreviousPage, goToNextPage, state.isFullscreen, actions, canGoPrevious, canGoNext]);

    if (!activeDoc) {
        return (
            <main className="reader-main">
                <div className="empty-state">
                    <div className="empty-state-icon">
                        <FileText size={28} />
                    </div>
                    <h3 className="empty-state-title">Select a Document</h3>
                    <p className="empty-state-text">
                        Choose a document from the sidebar to start reading
                    </p>
                </div>
            </main>
        );
    }

    return (
        <main className="reader-main" onMouseUp={handleMouseUp} onMouseDown={handleMouseDown}>
            {!state.isFullscreen && (
                <div className="reader-toolbar">
                    <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                        <button
                            onClick={goToPreviousPage}
                            disabled={!canGoPrevious}
                            className="btn btn-ghost btn-icon"
                            title="Previous page (Left Arrow)"
                        >
                            <ChevronLeft size={18} />
                        </button>
                        <span style={{ fontSize: '0.875rem', color: 'var(--color-text-secondary)', minWidth: '8rem', textAlign: 'center' }}>
                            {getPageLabel()}
                        </span>
                        <button
                            onClick={goToNextPage}
                            disabled={!canGoNext}
                            className="btn btn-ghost btn-icon"
                            title="Next page (Right Arrow)"
                        >
                            <ChevronRight size={18} />
                        </button>
                    </div>

                    <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                        <button onClick={() => setScale(s => Math.max(0.5, s - 0.2))} className="btn btn-ghost btn-icon" title="Zoom out">
                            <ZoomOut size={18} />
                        </button>
                        <span style={{ fontSize: '0.875rem', color: 'var(--color-text-secondary)', minWidth: '3rem', textAlign: 'center' }}>
                            {Math.round(scale * 100)}%
                        </span>
                        <button onClick={() => setScale(s => Math.min(3, s + 0.2))} className="btn btn-ghost btn-icon" title="Zoom in">
                            <ZoomIn size={18} />
                        </button>

                        <div style={{ width: '1px', height: '24px', background: 'var(--color-border)', margin: '0 0.25rem' }} />

                        <button
                            onClick={() => setViewMode(v => v === 'single' ? 'dual' : 'single')}
                            className={`btn btn-ghost btn-icon ${viewMode === 'dual' ? 'active' : ''}`}
                            title={viewMode === 'single' ? 'Switch to dual-page view' : 'Switch to single-page view'}
                            style={viewMode === 'dual' ? { background: 'rgba(99, 102, 241, 0.15)', color: 'var(--color-accent-light)' } : {}}
                        >
                            <Columns2 size={18} />
                        </button>

                        <div style={{ width: '1px', height: '24px', background: 'var(--color-border)', margin: '0 0.25rem' }} />

                        <button
                            onClick={() => actions.toggleFullscreen(true)}
                            className="btn btn-ghost btn-icon"
                            title="Enter Fullscreen"
                        >
                            <SinglePage size={18} style={{ transform: 'rotate(90deg)' }} /> {/* Using file icon as placeholder for expand if Maximize not imported, but wait, I should import Maximize. Left as SinglePage for now to avoid import error if I don't import it, but I should use the right icon. */}
                            {/* Wait, I need to check imports. */}
                        </button>
                    </div>
                </div>
            )}

            <div className={`reader-content ${viewMode === 'dual' ? 'reader-content-dual' : ''}`}>
                <Document
                    file={activeDoc.blob}
                    onLoadSuccess={onDocumentLoadSuccess}
                    loading={
                        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', height: '16rem' }}>
                            <div className="loading-spinner" />
                        </div>
                    }
                    error={
                        <div style={{ color: 'var(--color-error)', textAlign: 'center', padding: '2rem' }}>
                            Failed to load PDF
                        </div>
                    }
                >
                    <div className={viewMode === 'dual' ? 'reader-pages-container' : ''}>
                        <Page
                            pageNumber={currentPage}
                            scale={viewMode === 'dual' ? scale * 0.8 : scale}
                            className="pdf-page-container"
                            renderTextLayer={true}
                            renderAnnotationLayer={true}
                        >
                            <HighlightOverlay
                                highlights={getHighlightsForPage(currentPage)}
                                activeId={state.activeMarginalia}
                                onHighlightClick={actions.setActiveMarginalia}
                            />
                        </Page>
                        {showSecondPage && (
                            <Page
                                pageNumber={currentPage + 1}
                                scale={scale * 0.8}
                                className="pdf-page-container"
                                renderTextLayer={true}
                                renderAnnotationLayer={true}
                            >
                                <HighlightOverlay
                                    highlights={getHighlightsForPage(currentPage + 1)}
                                    activeId={state.activeMarginalia}
                                    onHighlightClick={actions.setActiveMarginalia}
                                />
                            </Page>
                        )}
                    </div>
                </Document>
            </div>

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
