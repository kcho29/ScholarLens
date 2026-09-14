/**
 * Reader Main - Document viewer router and container
 */
import { useState, useEffect, useCallback, useRef, useMemo } from 'react';
import { Document, Page, pdfjs } from 'react-pdf';
import { ChevronLeft, ChevronRight, ZoomIn, ZoomOut, FileText, Columns2, BookOpen, Maximize, Minimize, Presentation, MessageSquarePlus, Search } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';
import { extractTextFromPDF, extractDocumentOutline } from '../../services/textExtractor';
import { DOCUMENT_TYPES } from '../../services/documentTypes';
import SelectionTooltip from '../PDFViewer/SelectionTooltip';
import HighlightOverlay from '../PDFViewer/HighlightOverlay';
import TextBoxOverlay from '../PDFViewer/TextBoxOverlay';
import SearchBar from './SearchBar';
import SlideshowViewer from './SlideshowViewer';
import ArticleViewer from './ArticleViewer';

import 'react-pdf/dist/Page/AnnotationLayer.css';
import 'react-pdf/dist/Page/TextLayer.css';
import ReaderErrorBoundary from './ReaderErrorBoundary';

import pdfWorkerUrl from 'pdfjs-dist/build/pdf.worker.min.mjs?url';

pdfjs.GlobalWorkerOptions.workerSrc = pdfWorkerUrl;

function ReaderMainContent() {
    const { state, actions } = useApp();
    const [numPages, setNumPages] = useState(null);
    const [currentPage, setCurrentPage] = useState(() => {
        return state.activeDocId ? (state.readingPositions[state.activeDocId] || 1) : 1;
    });
    const [scale, setScale] = useState(1.2);
    const [selection, setSelection] = useState(null);
    const [tooltipPosition, setTooltipPosition] = useState(null);
    const [viewMode, setViewMode] = useState('dual'); // 'single' or 'dual'
    const [spreadMode, setSpreadMode] = useState('paired'); // 'paired' or 'book'
    const [isAddingNote, setIsAddingNote] = useState(false);
    const [pageOverlap, setPageOverlap] = useState(() => {
        return parseInt(localStorage.getItem('scholarlens-page-overlap') || '0', 10);
    });

    // Search state
    const [showSearch, setShowSearch] = useState(false);
    const [searchQuery, setSearchQuery] = useState('');
    const [searchResults, setSearchResults] = useState([]);
    const [currentMatchIndex, setCurrentMatchIndex] = useState(-1);

    // Fullscreen auto-hide controls
    const [showFullscreenControls, setShowFullscreenControls] = useState(true);
    const [isHoveringControls, setIsHoveringControls] = useState(false);
    const mouseIdleTimerRef = useRef(null);

    const activeDoc = state.activeDocId ? state.documents[state.activeDocId] : null;

    // Compute which pages to display based on view mode and spread mode
    let leftPage = currentPage;
    let rightPage = null;

    if (viewMode === 'dual' && numPages) {
        if (spreadMode === 'book') {
            if (currentPage === 1) {
                // Cover page: show page 1 alone on the right
                leftPage = null;
                rightPage = 1;
            } else {
                // Book spreads: even page on left, odd on right (2,3 | 4,5 | ...)
                const base = currentPage % 2 === 0 ? currentPage : currentPage - 1;
                leftPage = base;
                rightPage = base + 1 <= numPages ? base + 1 : null;
            }
        } else {
            // Paired mode (original): 1,2 | 3,4 | 5,6 | ...
            leftPage = currentPage;
            rightPage = currentPage + 1 <= numPages ? currentPage + 1 : null;
        }
    }

    const showSecondPage = rightPage !== null;

    // Get page display label
    const getPageLabel = () => {
        if (!numPages) return 'Page ... of ...';
        if (viewMode === 'dual') {
            if (leftPage && rightPage) return `Pages ${leftPage}-${rightPage} of ${numPages}`;
            if (rightPage) return `Page ${rightPage} of ${numPages}`; // book cover
            if (leftPage) return `Page ${leftPage} of ${numPages}`; // last page alone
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

                // Extract document outline for section picker
                try {
                    const sections = await extractDocumentOutline(pdf, textData);
                    if (sections.length > 0) {
                        actions.setDocumentSections(state.activeDocId, sections);
                    }
                } catch (err) {
                    console.warn('Failed to extract document outline:', err);
                }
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
                    const secondPageNum = rightPage;
                    const secondPage = secondPageNum ? document.querySelector(`.pdf-page-container[data-page-number="${secondPageNum}"]`) : null;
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
    }, [currentPage, viewMode, rightPage]);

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

    const handlePageClick = useCallback((e, pageNum) => {
        if (!isAddingNote || !state.activeDocId) return;

        // Current target is the react-pdf page container
        const rect = e.currentTarget.getBoundingClientRect();

        // Calculate relative percentages
        const x = ((e.clientX - rect.left) / rect.width) * 100;
        const y = ((e.clientY - rect.top) / rect.height) * 100;

        actions.addMarginalia(state.activeDocId, {
            type: 'textbox',
            page: pageNum,
            position: { x, y },
            note: '', // Wait for user to type
            color: 'yellow',
        });

        // Toggle off after placing one box
        setIsAddingNote(false);
    }, [isAddingNote, state.activeDocId, actions]);

    const handleTooltipAction = useCallback((action, extra) => {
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

        if (action === 'highlight') {
            // User highlight — no AI, just persist with color
            actions.addMarginalia(state.activeDocId, {
                text: selection.text,
                context,
                page: selection.page,
                totalPages: numPages,
                action: 'highlight',
                type: 'highlight',
                color: extra?.color || 'yellow',
                rects: selection.rects,
            });
        } else if (action === 'comment') {
            // User comment — persist with note, no AI
            actions.addMarginalia(state.activeDocId, {
                text: selection.text,
                context,
                page: selection.page,
                totalPages: numPages,
                action: 'comment',
                type: 'comment',
                note: extra?.note || '',
                color: 'yellow',
                rects: selection.rects,
            });
        } else {
            // AI actions (define, explain, cross-reference)
            actions.addMarginalia(state.activeDocId, {
                text: selection.text,
                context,
                page: selection.page,
                totalPages: numPages,
                action,
                type: 'ai',
                customPrompt: extra,
                rects: selection.rects,
            });
        }

        setSelection(null);
        setTooltipPosition(null);
        window.getSelection()?.removeAllRanges();
    }, [selection, state.activeDocId, state.textContent, actions, tooltipPosition, numPages]);

    // Navigation handlers
    const goToPreviousPage = useCallback(() => {
        if (viewMode !== 'dual') {
            setCurrentPage(p => Math.max(1, p - 1));
            return;
        }
        if (spreadMode === 'book') {
            setCurrentPage(p => p <= 2 ? 1 : Math.max(2, p - 2));
        } else {
            setCurrentPage(p => Math.max(1, p - 2));
        }
    }, [viewMode, spreadMode]);

    const goToNextPage = useCallback(() => {
        if (!numPages) return;
        if (viewMode !== 'dual') {
            setCurrentPage(p => Math.min(numPages, p + 1));
            return;
        }
        if (spreadMode === 'book') {
            setCurrentPage(p => {
                if (p === 1) return 2; // cover → first spread
                return Math.min(numPages, p + 2);
            });
        } else {
            setCurrentPage(p => Math.min(numPages, p + 2));
        }
    }, [numPages, viewMode, spreadMode]);

    // Check if we can navigate
    const canGoPrevious = currentPage > 1;
    const canGoNext = numPages ? currentPage < numPages : false;

    // Snap currentPage to valid position when switching spread modes
    useEffect(() => {
        if (viewMode === 'dual' && spreadMode === 'book' && currentPage > 1 && currentPage % 2 !== 0) {
            setCurrentPage(p => Math.max(2, p - 1));
        }
    }, [spreadMode]);

    useEffect(() => {
        setNumPages(null);
        setCurrentPage(state.activeDocId ? (state.readingPositions[state.activeDocId] || 1) : 1);
        setSelection(null);
        setTooltipPosition(null);
    }, [state.activeDocId]);

    // Save reading position whenever currentPage changes
    useEffect(() => {
        if (state.activeDocId && currentPage) {
            actions.updateReadingPosition(state.activeDocId, currentPage);
        }
    }, [currentPage, state.activeDocId, actions]);

    useEffect(() => {
        localStorage.setItem('scholarlens-page-overlap', String(pageOverlap));
    }, [pageOverlap]);

    // Custom event listener for jumping to a specific page
    useEffect(() => {
        const handleJump = (e) => {
            const { page } = e.detail;
            if (page && typeof page === 'number') {
                setCurrentPage(page);
            }
        };
        window.addEventListener('jump-to-page', handleJump);
        return () => window.removeEventListener('jump-to-page', handleJump);
    }, []);

    // Perform Search
    useEffect(() => {
        if (!searchQuery.trim() || !state.activeDocId || !state.textContent[state.activeDocId]) {
            setSearchResults([]);
            setCurrentMatchIndex(-1);
            return;
        }

        const textData = state.textContent[state.activeDocId];
        const lowerQuery = searchQuery.toLowerCase();
        const queryLength = searchQuery.length;
        const results = [];
        let globalIndex = 0;

        // Iterate through all pages to just find the indices and counts
        textData.pages.forEach(page => {
            const lowerText = page.text.toLowerCase();
            let startIndex = 0;
            let matchIndex;

            while ((matchIndex = lowerText.indexOf(lowerQuery, startIndex)) > -1) {
                results.push({
                    pageIndex: page.pageNum,
                    globalMatchIndex: globalIndex++,
                });
                startIndex = matchIndex + queryLength;
            }
        });

        setSearchResults(results);

        // Reset current match if out of bounds or new search
        if (results.length > 0) {
            setCurrentMatchIndex(0);
            setCurrentPage(results[0].pageIndex); // Jump to first match
        } else {
            setCurrentMatchIndex(-1);
        }

    }, [searchQuery, state.activeDocId, state.textContent]);

    const handleNextMatch = useCallback(() => {
        if (searchResults.length === 0) return;
        const nextIndex = (currentMatchIndex + 1) % searchResults.length;
        setCurrentMatchIndex(nextIndex);
        setCurrentPage(searchResults[nextIndex].pageIndex);
    }, [searchResults, currentMatchIndex]);

    const handlePrevMatch = useCallback(() => {
        if (searchResults.length === 0) return;
        const prevIndex = (currentMatchIndex - 1 + searchResults.length) % searchResults.length;
        setCurrentMatchIndex(prevIndex);
        setCurrentPage(searchResults[prevIndex].pageIndex);
    }, [searchResults, currentMatchIndex]);

    // Handle CMD+F or CTRL+F to open search
    useEffect(() => {
        const handleKeyDown = (e) => {
            if ((e.metaKey || e.ctrlKey) && e.key === 'f' && !e.shiftKey) {
                e.preventDefault();
                setShowSearch(true);
            }
        };
        window.addEventListener('keydown', handleKeyDown);
        return () => window.removeEventListener('keydown', handleKeyDown);
    }, []);

    // Highlight search matches in the rendered text layer via CSS Highlight API / DOM manipulation
    useEffect(() => {
        if (!searchQuery.trim()) {
            // Remove all existing highlights
            document.querySelectorAll('.search-highlight').forEach(el => {
                const parent = el.parentNode;
                parent.replaceChild(document.createTextNode(el.textContent), el);
                parent.normalize();
            });
            return;
        }

        // Small delay to let react-pdf finish rendering the text layer
        const timer = setTimeout(() => {
            // Remove old highlights first
            document.querySelectorAll('.search-highlight').forEach(el => {
                const parent = el.parentNode;
                parent.replaceChild(document.createTextNode(el.textContent), el);
                parent.normalize();
            });

            const textLayers = document.querySelectorAll('.react-pdf__Page__textContent');
            const lowerQuery = searchQuery.toLowerCase();

            textLayers.forEach(layer => {
                const spans = layer.querySelectorAll('span');
                spans.forEach(span => {
                    // Skip if already processed or is a highlight
                    if (span.classList.contains('search-highlight')) return;
                    const text = span.textContent;
                    const lowerText = text.toLowerCase();
                    const idx = lowerText.indexOf(lowerQuery);
                    if (idx === -1) return;

                    // Split the text node and wrap match
                    const before = text.substring(0, idx);
                    const match = text.substring(idx, idx + searchQuery.length);
                    const after = text.substring(idx + searchQuery.length);

                    const fragment = document.createDocumentFragment();
                    if (before) fragment.appendChild(document.createTextNode(before));
                    const mark = document.createElement('mark');
                    mark.className = 'search-highlight';
                    mark.textContent = match;
                    mark.style.cssText = 'background-color: rgba(255, 213, 0, 0.4); color: inherit; border-radius: 2px; padding: 0;';
                    fragment.appendChild(mark);
                    if (after) fragment.appendChild(document.createTextNode(after));

                    span.textContent = '';
                    span.appendChild(fragment);
                });
            });
        }, 200);

        return () => clearTimeout(timer);
    }, [searchQuery, currentPage, currentMatchIndex]);

    // Get highlights for current pages
    const currentHighlights = useMemo(() => {
        if (!state.activeDocId || !state.marginalia[state.activeDocId]) return [];
        return state.marginalia[state.activeDocId];
    }, [state.activeDocId, state.marginalia]);

    const getHighlightsForPage = (pageNum) => {
        return currentHighlights.map(h => {
            if (h.selection?.page === pageNum && h.selection?.rects) {
                return {
                    id: h.id,
                    rects: h.selection.rects,
                    text: h.selection.text,
                    color: h.selection?.color || h.color,
                    hasNote: !!(h.selection?.note || h.note),
                };
            }
            return null;
        }).filter(Boolean);
    };

    const getTextBoxesForPage = (pageNum) => {
        return currentHighlights.filter(h =>
            h.type === 'textbox' && h.page === pageNum
        );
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
            } else if ((e.key === 'f' || e.key === 'F') && !e.metaKey && !e.ctrlKey && !e.altKey) {
                actions.toggleFullscreen();
            } else if (e.key === 'Escape') {
                if (state.isFullscreen) {
                    actions.toggleFullscreen(false);
                }
            }
        };

        window.addEventListener('keydown', handleKeyDown);
        return () => window.removeEventListener('keydown', handleKeyDown);
    }, [goToPreviousPage, goToNextPage, state.isFullscreen, actions, canGoPrevious, canGoNext]);

    // Auto-hide controls in fullscreen on mouse idle
    useEffect(() => {
        if (!state.isFullscreen) {
            setShowFullscreenControls(true);
            return;
        }

        const handleMouseMove = () => {
            setShowFullscreenControls(true);
            if (mouseIdleTimerRef.current) clearTimeout(mouseIdleTimerRef.current);
            if (!isHoveringControls) {
                mouseIdleTimerRef.current = setTimeout(() => {
                    setShowFullscreenControls(false);
                }, 10000);
            }
        };

        // Show initially, then start the timer
        setShowFullscreenControls(true);
        if (mouseIdleTimerRef.current) clearTimeout(mouseIdleTimerRef.current);
        if (!isHoveringControls) {
            mouseIdleTimerRef.current = setTimeout(() => {
                setShowFullscreenControls(false);
            }, 2500);
        }

        window.addEventListener('mousemove', handleMouseMove);
        return () => {
            window.removeEventListener('mousemove', handleMouseMove);
            if (mouseIdleTimerRef.current) clearTimeout(mouseIdleTimerRef.current);
        };
    }, [state.isFullscreen, isHoveringControls]);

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

    // Route to appropriate viewer based on document type
    if (activeDoc.type === 'pptx') {
        return <SlideshowViewer />;
    }
    if (['web', 'html', 'markdown', 'text'].includes(activeDoc.type)) {
        return <ArticleViewer />;
    }

    // Default: PDF viewer (below)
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
                        <button onClick={() => setScale(s => Math.min(10, s + 0.2))} className="btn btn-ghost btn-icon" title="Zoom in">
                            <ZoomIn size={18} />
                        </button>

                        {/* Margin crop slider */}
                        <div style={{ width: '1px', height: '24px', background: 'var(--color-border)', margin: '0 0.25rem' }} />
                        <div style={{ display: 'flex', alignItems: 'center', gap: '0.375rem' }}>
                            <span style={{ fontSize: '0.6875rem', color: 'var(--color-text-muted)', whiteSpace: 'nowrap' }}>
                                Crop
                            </span>
                            <input
                                type="range"
                                min="0"
                                max="15"
                                step="1"
                                value={pageOverlap}
                                onChange={(e) => setPageOverlap(Number(e.target.value))}
                                className="margin-slider"
                                title={`Crop margins: ${pageOverlap}%`}
                            />
                        </div>

                        <div style={{ width: '1px', height: '24px', background: 'var(--color-border)', margin: '0 0.25rem' }} />

                        <button
                            onClick={() => setViewMode(v => v === 'single' ? 'dual' : 'single')}
                            className={`btn btn-ghost btn-icon ${viewMode === 'dual' ? 'active' : ''}`}
                            title={viewMode === 'single' ? 'Switch to dual-page view' : 'Switch to single-page view'}
                            style={viewMode === 'dual' ? { background: 'rgba(99, 102, 241, 0.15)', color: 'var(--color-accent-light)' } : {}}
                        >
                            <Columns2 size={18} />
                        </button>

                        {viewMode === 'dual' && (
                            <button
                                onClick={() => setSpreadMode(s => s === 'paired' ? 'book' : 'paired')}
                                className={`btn btn-ghost btn-icon ${spreadMode === 'book' ? 'active' : ''}`}
                                title={spreadMode === 'paired' ? 'Switch to book spread (odd pages right)' : 'Switch to paired spread'}
                                style={spreadMode === 'book' ? { background: 'rgba(99, 102, 241, 0.15)', color: 'var(--color-accent-light)' } : {}}
                            >
                                <BookOpen size={18} />
                            </button>
                        )}

                        <div style={{ width: '1px', height: '24px', background: 'var(--color-border)', margin: '0 0.25rem' }} />

                        <button
                            onClick={() => setIsAddingNote(!isAddingNote)}
                            className={`btn btn-ghost btn-icon ${isAddingNote ? 'active' : ''}`}
                            title="Add Note Box"
                            style={isAddingNote ? { background: 'rgba(99, 102, 241, 0.15)', color: 'var(--color-accent-light)' } : {}}
                        >
                            <MessageSquarePlus size={18} />
                        </button>

                        <div style={{ width: '1px', height: '24px', background: 'var(--color-border)', margin: '0 0.25rem' }} />

                        <button
                            onClick={() => setShowSearch(!showSearch)}
                            className={`btn btn-ghost btn-icon ${showSearch ? 'active' : ''}`}
                            title="Search in Document (Cmd/Ctrl+F)"
                            style={showSearch ? { background: 'rgba(99, 102, 241, 0.15)', color: 'var(--color-accent-light)' } : {}}
                        >
                            <Search size={18} />
                        </button>

                        <button
                            onClick={() => actions.toggleFullscreen(true)}
                            className="btn btn-ghost btn-icon"
                            title="Enter Fullscreen (F)"
                        >
                            <Maximize size={18} />
                        </button>
                    </div>
                </div>
            )}

            <div className={`reader-content ${viewMode === 'dual' ? 'reader-content-dual' : ''}`}>
                <Document
                    file={activeDoc.blob}
                    onLoadSuccess={onDocumentLoadSuccess}
                    onItemClick={({ pageNumber }) => {
                        if (pageNumber) setCurrentPage(pageNumber);
                    }}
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
                    <div style={{
                        display: 'flex',
                        justifyContent: 'center',
                        width: '100%',
                    }}>
                        <div className={viewMode === 'dual' ? 'reader-pages-container' : ''}
                            style={viewMode === 'dual' && pageOverlap > 0 ? { gap: 0 } : {}}
                        >
                            {/* Left page (or single page) */}
                            {leftPage ? (
                                <div onClick={(e) => handlePageClick(e, leftPage)} style={{
                                    cursor: isAddingNote ? 'crosshair' : 'auto',
                                    position: 'relative',
                                    overflow: 'hidden',
                                    ...(pageOverlap > 0 && viewMode === 'dual' ? {
                                        clipPath: `inset(0 ${pageOverlap}% 0 0)`,
                                        transform: `translateX(${pageOverlap}%)`,
                                    } : pageOverlap > 0 ? {
                                        clipPath: `inset(${pageOverlap}% ${pageOverlap * 0.5}% ${pageOverlap}% ${pageOverlap * 0.5}%)`,
                                    } : {}),
                                }}>
                                    <Page
                                        pageNumber={leftPage}
                                        scale={viewMode === 'dual' ? scale * 0.8 : scale}
                                        className="pdf-page-container"
                                        renderTextLayer={true}
                                        renderAnnotationLayer={true}
                                    >
                                        <HighlightOverlay
                                            highlights={getHighlightsForPage(leftPage)}
                                            activeId={state.activeMarginalia}
                                            onHighlightClick={(id) => {
                                                actions.setActiveMarginalia(id);
                                                actions.setActiveTab('marginalia');
                                            }}
                                        />
                                        {selection?.page === leftPage && selection.rects && (
                                            <div className="highlight-layer" style={{ position: 'absolute', top: 0, left: 0, width: '100%', height: '100%', pointerEvents: 'none', zIndex: 5 }}>
                                                {selection.rects.map((rect, i) => (
                                                    <div key={`sel-${i}`} style={{
                                                        position: 'absolute',
                                                        top: `${rect.top}%`,
                                                        left: `${rect.left}%`,
                                                        width: `${rect.width}%`,
                                                        height: `${rect.height}%`,
                                                        backgroundColor: 'rgba(100, 149, 237, 0.35)',
                                                        borderRadius: '2px',
                                                        mixBlendMode: 'multiply',
                                                    }} />
                                                ))}
                                            </div>
                                        )}
                                        <TextBoxOverlay
                                            textboxes={getTextBoxesForPage(leftPage)}
                                            onMoveTextBox={(id, x, y) => actions.updateMarginalia(state.activeDocId, id, { position: { x, y } })}
                                            onUpdateTextBox={(id, note) => actions.updateMarginalia(state.activeDocId, id, { note })}
                                            onDeleteTextBox={(id) => actions.deleteMarginalia(state.activeDocId, id)}
                                        />
                                    </Page>
                                </div>
                            ) : viewMode === 'dual' ? (
                                /* Blank placeholder for book-mode cover spread (left side empty) */
                                <div style={{ width: '50%', minHeight: '200px' }} />
                            ) : null}

                            {/* Right page (dual mode only) */}
                            {showSecondPage && (
                                <div onClick={(e) => handlePageClick(e, rightPage)} style={{
                                    cursor: isAddingNote ? 'crosshair' : 'auto',
                                    position: 'relative',
                                    overflow: 'hidden',
                                    ...(pageOverlap > 0 ? {
                                        clipPath: `inset(0 0 0 ${pageOverlap}%)`,
                                        transform: `translateX(-${pageOverlap}%)`,
                                    } : {}),
                                }}>
                                    <Page
                                        pageNumber={rightPage}
                                        scale={scale * 0.8}
                                        className="pdf-page-container"
                                        renderTextLayer={true}
                                        renderAnnotationLayer={true}
                                    >
                                        <HighlightOverlay
                                            highlights={getHighlightsForPage(rightPage)}
                                            activeId={state.activeMarginalia}
                                            onHighlightClick={(id) => {
                                                actions.setActiveMarginalia(id);
                                                actions.setActiveTab('marginalia');
                                            }}
                                        />
                                        {selection?.page === rightPage && selection.rects && (
                                            <div className="highlight-layer" style={{ position: 'absolute', top: 0, left: 0, width: '100%', height: '100%', pointerEvents: 'none', zIndex: 5 }}>
                                                {selection.rects.map((rect, i) => (
                                                    <div key={`sel-${i}`} style={{
                                                        position: 'absolute',
                                                        top: `${rect.top}%`,
                                                        left: `${rect.left}%`,
                                                        width: `${rect.width}%`,
                                                        height: `${rect.height}%`,
                                                        backgroundColor: 'rgba(100, 149, 237, 0.35)',
                                                        borderRadius: '2px',
                                                        mixBlendMode: 'multiply',
                                                    }} />
                                                ))}
                                            </div>
                                        )}
                                        <TextBoxOverlay
                                            textboxes={getTextBoxesForPage(rightPage)}
                                            onMoveTextBox={(id, x, y) => actions.updateMarginalia(state.activeDocId, id, { position: { x, y } })}
                                            onUpdateTextBox={(id, note) => actions.updateMarginalia(state.activeDocId, id, { note })}
                                            onDeleteTextBox={(id) => actions.deleteMarginalia(state.activeDocId, id)}
                                        />
                                    </Page>
                                </div>
                            )}
                        </div>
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

            {/* Search Bar Overlay */}
            {showSearch && (
                <SearchBar
                    query={searchQuery}
                    onQueryChange={setSearchQuery}
                    onSearch={() => { }}
                    onClose={() => {
                        setShowSearch(false);
                        setSearchQuery('');
                        setSearchResults([]);
                        setCurrentMatchIndex(-1);
                    }}
                    matchCount={searchResults.length}
                    currentMatchIndex={currentMatchIndex}
                    onNextMatch={handleNextMatch}
                    onPrevMatch={handlePrevMatch}
                />
            )}

            {/* Floating controls in fullscreen — auto-hide on mouse idle */}
            {state.isFullscreen && (
                <div
                    onMouseEnter={() => setIsHoveringControls(true)}
                    onMouseLeave={() => setIsHoveringControls(false)}
                    style={{
                        position: 'fixed',
                        bottom: '1.5rem',
                        left: '50%',
                        transform: 'translateX(-50%)',
                        display: 'flex',
                        alignItems: 'center',
                        gap: '0.5rem',
                        padding: '0.5rem 1rem',
                        background: 'rgba(15, 15, 30, 0.85)',
                        backdropFilter: 'blur(12px)',
                        borderRadius: 'var(--radius-lg)',
                        border: '1px solid rgba(255,255,255,0.1)',
                        boxShadow: '0 8px 32px rgba(0,0,0,0.4)',
                        zIndex: 9999,
                        opacity: showFullscreenControls ? 1 : 0,
                        pointerEvents: showFullscreenControls ? 'auto' : 'none',
                        transition: 'opacity 0.35s ease',
                    }}
                >
                    {/* Navigation */}
                    <button onClick={goToPreviousPage} disabled={!canGoPrevious} className="btn btn-ghost btn-icon" style={{ color: '#fff' }}>
                        <ChevronLeft size={18} />
                    </button>
                    <span style={{ fontSize: '0.8125rem', color: 'rgba(255,255,255,0.7)', minWidth: '6rem', textAlign: 'center' }}>
                        {getPageLabel()}
                    </span>
                    <button onClick={goToNextPage} disabled={!canGoNext} className="btn btn-ghost btn-icon" style={{ color: '#fff' }}>
                        <ChevronRight size={18} />
                    </button>

                    <div style={{ width: '1px', height: '24px', background: 'rgba(255,255,255,0.15)', margin: '0 0.25rem' }} />

                    {/* Zoom */}
                    <button onClick={() => setScale(s => Math.max(0.5, s - 0.2))} className="btn btn-ghost btn-icon" style={{ color: '#fff' }}>
                        <ZoomOut size={18} />
                    </button>
                    <span style={{ fontSize: '0.8125rem', color: 'rgba(255,255,255,0.7)', minWidth: '3rem', textAlign: 'center' }}>
                        {Math.round(scale * 100)}%
                    </span>
                    <button onClick={() => setScale(s => Math.min(10, s + 0.2))} className="btn btn-ghost btn-icon" style={{ color: '#fff' }}>
                        <ZoomIn size={18} />
                    </button>

                    <div style={{ width: '1px', height: '24px', background: 'rgba(255,255,255,0.15)', margin: '0 0.25rem' }} />

                    {/* Margin crop slider (fullscreen) */}
                    <div style={{ display: 'flex', alignItems: 'center', gap: '0.375rem' }}>
                        <span style={{ fontSize: '0.6875rem', color: 'rgba(255,255,255,0.5)', whiteSpace: 'nowrap' }}>
                            Crop
                        </span>
                        <input
                            type="range"
                            min="0"
                            max="15"
                            step="1"
                            value={pageOverlap}
                            onChange={(e) => setPageOverlap(Number(e.target.value))}
                            className="margin-slider margin-slider-dark"
                            title={`Crop margins: ${pageOverlap}%`}
                        />
                    </div>

                    <div style={{ width: '1px', height: '24px', background: 'rgba(255,255,255,0.15)', margin: '0 0.25rem' }} />

                    <button
                        onClick={() => setIsAddingNote(!isAddingNote)}
                        className={`btn btn-ghost btn-icon ${isAddingNote ? 'active' : ''}`}
                        title="Add Note Box"
                        style={isAddingNote ? { background: 'rgba(99, 102, 241, 0.15)', color: 'var(--color-accent-light)' } : { color: '#fff' }}
                    >
                        <MessageSquarePlus size={18} />
                    </button>

                    <button
                        onClick={() => setShowSearch(!showSearch)}
                        className={`btn btn-ghost btn-icon ${showSearch ? 'active' : ''}`}
                        title="Search in Document (Cmd/Ctrl+F)"
                        style={showSearch ? { background: 'rgba(99, 102, 241, 0.15)', color: 'var(--color-accent-light)' } : { color: '#fff' }}
                    >
                        <Search size={18} />
                    </button>

                    <button
                        onClick={() => setViewMode(v => v === 'single' ? 'dual' : 'single')}
                        className={`btn btn-ghost btn-icon ${viewMode === 'dual' ? 'active' : ''}`}
                        title={viewMode === 'single' ? 'Switch to side-by-side view' : 'Switch to single-page view'}
                        style={viewMode === 'dual' ? { background: 'rgba(99, 102, 241, 0.15)', color: 'var(--color-accent-light)' } : { color: '#fff' }}
                    >
                        <Columns2 size={18} />
                    </button>

                    {viewMode === 'dual' && (
                        <button
                            onClick={() => setSpreadMode(s => s === 'paired' ? 'book' : 'paired')}
                            className={`btn btn-ghost btn-icon ${spreadMode === 'book' ? 'active' : ''}`}
                            title={spreadMode === 'paired' ? 'Switch to book spread' : 'Switch to paired spread'}
                            style={spreadMode === 'book' ? { background: 'rgba(99, 102, 241, 0.15)', color: 'var(--color-accent-light)' } : { color: '#fff' }}
                        >
                            <BookOpen size={18} />
                        </button>
                    )}

                    <div style={{ width: '1px', height: '24px', background: 'rgba(255,255,255,0.15)', margin: '0 0.25rem' }} />

                    {/* Exit fullscreen */}
                    <button
                        onClick={() => actions.toggleFullscreen(false)}
                        className="btn btn-ghost btn-icon"
                        style={{ color: '#fff' }}
                        title="Exit Fullscreen (F or Esc)"
                    >
                        <Minimize size={18} />
                    </button>
                </div>
            )}
        </main>
    );
}

export default function ReaderMain() {
    return (
        <ReaderErrorBoundary>
            <ReaderMainContent />
        </ReaderErrorBoundary>
    );
}
