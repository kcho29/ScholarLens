/**
 * PDFReader - Main PDF viewing component with text selection
 */
import { useState, useEffect, useCallback, useRef } from 'react';
import { Document, Page, pdfjs } from 'react-pdf';
import { FileText, ChevronLeft, ChevronRight, ZoomIn, ZoomOut } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';
import { extractTextFromPDF } from '../../services/textExtractor';
import SelectionTooltip from './SelectionTooltip';

import 'react-pdf/dist/Page/AnnotationLayer.css';
import 'react-pdf/dist/Page/TextLayer.css';

// Configure PDF.js worker
pdfjs.GlobalWorkerOptions.workerSrc = `//unpkg.com/pdfjs-dist@${pdfjs.version}/build/pdf.worker.min.mjs`;

export default function PDFReader() {
    const { state, actions } = useApp();
    const [numPages, setNumPages] = useState(null);
    const [currentPage, setCurrentPage] = useState(1);
    const [scale, setScale] = useState(1.2);
    const [pdfDocument, setPdfDocument] = useState(null);
    const [selection, setSelection] = useState(null);
    const [tooltipPosition, setTooltipPosition] = useState(null);
    const containerRef = useRef(null);

    const activePdf = state.activePdfId ? state.pdfs[state.activePdfId] : null;

    // Handle document load
    const onDocumentLoadSuccess = useCallback(async (pdf) => {
        setNumPages(pdf.numPages);
        setCurrentPage(1);
        setPdfDocument(pdf);

        // Extract text content for RAG
        if (state.activePdfId) {
            try {
                const textData = await extractTextFromPDF(pdf, state.activePdfId);
                actions.setTextContent(state.activePdfId, textData);
            } catch (error) {
                console.error('Failed to extract text:', error);
            }
        }
    }, [state.activePdfId, actions]);

    // Handle text selection
    const handleMouseUp = useCallback(() => {
        const selectedText = window.getSelection();
        const text = selectedText?.toString().trim();

        if (text && text.length > 0) {
            const range = selectedText.getRangeAt(0);
            const rect = range.getBoundingClientRect();

            setSelection({
                text,
                page: currentPage,
            });

            setTooltipPosition({
                x: rect.left + rect.width / 2,
                y: rect.bottom + 10,
            });
        } else {
            setSelection(null);
            setTooltipPosition(null);
        }
    }, [currentPage]);

    // Clear selection when clicking outside
    const handleMouseDown = useCallback((e) => {
        if (!e.target.closest('.selection-tooltip')) {
            setSelection(null);
            setTooltipPosition(null);
        }
    }, []);

    // Navigation
    const goToPage = useCallback((page) => {
        setCurrentPage(Math.max(1, Math.min(page, numPages || 1)));
    }, [numPages]);

    // Zoom
    const zoomIn = useCallback(() => {
        setScale(s => Math.min(s + 0.2, 10));
    }, []);

    const zoomOut = useCallback(() => {
        setScale(s => Math.max(s - 0.2, 0.5));
    }, []);

    // Reset when PDF changes
    useEffect(() => {
        setNumPages(null);
        setCurrentPage(1);
        setSelection(null);
        setTooltipPosition(null);
    }, [state.activePdfId]);

    // Handle tooltip action
    const handleTooltipAction = useCallback((action) => {
        if (!selection || !state.activePdfId) return;

        // Get surrounding context
        const textContent = state.textContent[state.activePdfId];
        let context = '';
        if (textContent?.fullText) {
            const index = textContent.fullText.indexOf(selection.text);
            if (index !== -1) {
                const start = Math.max(0, index - 300);
                const end = Math.min(textContent.fullText.length, index + selection.text.length + 300);
                context = textContent.fullText.slice(start, end);
            }
        }

        // Create marginalia
        const marginaliaId = actions.addMarginalia(state.activePdfId, {
            text: selection.text,
            context,
            page: selection.page,
            action,
        }, tooltipPosition);

        // Clear selection
        setSelection(null);
        setTooltipPosition(null);
        window.getSelection()?.removeAllRanges();
    }, [selection, state.activePdfId, state.textContent, actions, tooltipPosition]);

    if (!activePdf) {
        return (
            <div className="empty-state">
                <FileText size={48} className="empty-state-icon" />
                <h3 className="empty-state-title">No Document Selected</h3>
                <p className="empty-state-text">
                    Upload a PDF from the sidebar to start reading
                </p>
            </div>
        );
    }

    return (
        <div
            className="flex flex-col h-full w-full"
            ref={containerRef}
            onMouseUp={handleMouseUp}
            onMouseDown={handleMouseDown}
        >
            {/* Toolbar */}
            <div className="flex items-center justify-between px-4 py-2 bg-white border-b border-gray-200 flex-shrink-0">
                <div className="flex items-center gap-2">
                    <button
                        onClick={() => goToPage(currentPage - 1)}
                        disabled={currentPage <= 1}
                        className="p-1.5 hover:bg-gray-100 rounded disabled:opacity-30 disabled:cursor-not-allowed"
                    >
                        <ChevronLeft size={18} />
                    </button>
                    <span className="text-sm text-gray-600">
                        Page {currentPage} of {numPages || '...'}
                    </span>
                    <button
                        onClick={() => goToPage(currentPage + 1)}
                        disabled={currentPage >= (numPages || 1)}
                        className="p-1.5 hover:bg-gray-100 rounded disabled:opacity-30 disabled:cursor-not-allowed"
                    >
                        <ChevronRight size={18} />
                    </button>
                </div>

                <div className="flex items-center gap-2">
                    <button
                        onClick={zoomOut}
                        className="p-1.5 hover:bg-gray-100 rounded"
                    >
                        <ZoomOut size={18} />
                    </button>
                    <span className="text-sm text-gray-600 w-12 text-center">
                        {Math.round(scale * 100)}%
                    </span>
                    <button
                        onClick={zoomIn}
                        className="p-1.5 hover:bg-gray-100 rounded"
                    >
                        <ZoomIn size={18} />
                    </button>
                </div>
            </div>

            {/* PDF Container */}
            <div className="flex-1 overflow-auto flex flex-col items-center py-4">
                <Document
                    file={activePdf.blob}
                    onLoadSuccess={onDocumentLoadSuccess}
                    loading={
                        <div className="flex items-center justify-center h-64">
                            <div className="loading-spinner" />
                        </div>
                    }
                    error={
                        <div className="text-red-500 text-center py-8">
                            Failed to load PDF
                        </div>
                    }
                >
                    <Page
                        pageNumber={currentPage}
                        scale={scale}
                        className="pdf-page-container"
                        renderTextLayer={true}
                        renderAnnotationLayer={true}
                    />
                </Document>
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
        </div>
    );
}
