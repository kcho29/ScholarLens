/**
 * PDF Viewer Component
 * Renders PDF documents using react-pdf
 */
import { useState, useCallback } from 'react';
import { Document, Page, pdfjs } from 'react-pdf';
import { ChevronLeft, ChevronRight, ZoomIn, ZoomOut, Columns2 } from 'lucide-react';

import 'react-pdf/dist/Page/AnnotationLayer.css';
import 'react-pdf/dist/Page/TextLayer.css';

pdfjs.GlobalWorkerOptions.workerSrc = `//unpkg.com/pdfjs-dist@${pdfjs.version}/build/pdf.worker.min.mjs`;

export default function PDFViewer({
    file,
    onDocumentLoadSuccess,
    onMouseUp,
    onMouseDown,
    activePdfId
}) {
    const [numPages, setNumPages] = useState(null);
    const [currentPage, setCurrentPage] = useState(1);
    const [scale, setScale] = useState(1.2);
    const [viewMode, setViewMode] = useState('single'); // 'single' or 'dual'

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

    const onLoadSuccess = useCallback((pdf) => {
        setNumPages(pdf.numPages);
        setCurrentPage(1);
        if (onDocumentLoadSuccess) {
            onDocumentLoadSuccess(pdf);
        }
    }, [onDocumentLoadSuccess]);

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

    return (
        <div className="pdf-viewer-container" style={{ height: '100%', display: 'flex', flexDirection: 'column' }}>
            {/* Toolbar */}
            <div className="reader-toolbar">
                <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                    <button
                        onClick={goToPreviousPage}
                        disabled={!canGoPrevious}
                        className="btn btn-ghost btn-icon"
                        title="Previous page"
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
                        title="Next page"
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

                    <div style={{ width: '1px', height: '24px', background: 'var(--color-border)', margin: '0 0.25rem' }} />

                    <button
                        onClick={() => setViewMode(v => v === 'single' ? 'dual' : 'single')}
                        className={`btn btn-ghost btn-icon ${viewMode === 'dual' ? 'active' : ''}`}
                        title={viewMode === 'single' ? 'Switch to dual-page view' : 'Switch to single-page view'}
                        style={viewMode === 'dual' ? { background: 'rgba(99, 102, 241, 0.15)', color: 'var(--color-accent-light)' } : {}}
                    >
                        <Columns2 size={18} />
                    </button>
                </div>
            </div>

            {/* Content */}
            <div
                className={`reader-content ${viewMode === 'dual' ? 'reader-content-dual' : ''}`}
                onMouseUp={onMouseUp}
                onMouseDown={onMouseDown}
            >
                <Document
                    file={file}
                    onLoadSuccess={onLoadSuccess}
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
                        />
                        {showSecondPage && (
                            <Page
                                pageNumber={currentPage + 1}
                                scale={scale * 0.8}
                                className="pdf-page-container"
                                renderTextLayer={true}
                                renderAnnotationLayer={true}
                            />
                        )}
                    </div>
                </Document>
            </div>
        </div>
    );
}
