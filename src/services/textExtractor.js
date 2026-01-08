/**
 * Text Extractor Service
 * Extracts and caches text content from various document types
 */

import { DOCUMENT_TYPES } from './documentTypes';

// Cache for extracted text
const textCache = new Map();

/**
 * Extract text from a Document based on its type
 * @param {Object} doc - Document object { blob, type, ... } or Blob
 * @param {string} docId - Unique identifier for caching
 * @param {Object} typeDef - Document Type Definition (optional, detected if missing)
 * @returns {Promise<Object>} - { fullText, pages: [{ pageNum, text }] }
 */
export async function extractTextFromDocument(doc, docId, typeDef) {
    // Check cache first
    if (textCache.has(docId)) {
        return textCache.get(docId);
    }

    // Determine extractor
    const extractorType = typeDef?.extractor || 'text'; // Default to simple text if unknown

    let result;

    try {
        switch (extractorType) {
            case 'pdf':
                // Note: For PDF we usually get a pdfDocument proxy object, not the raw blob here
                // If it's the blob, we'd need to load it with pdfjs first.
                // Assuming existing caller pattern for PDF is maintained (passing generic object)
                result = await extractTextFromPDF(doc, docId);
                break;

            case 'text': // Plain text, Markdown
            case 'html': // HTML source
                result = await extractTextFromBlob(doc.blob || doc, typeDef);
                break;

            case 'pptx':
                result = await extractTextFromPPTX(doc.blob || doc);
                break;

            default:
                throw new Error(`Unsupported extractor type: ${extractorType}`);
        }
    } catch (error) {
        console.error("Text extraction failed:", error);
        result = { fullText: "Error extracting text.", pages: [{ pageNum: 1, text: "Error extracting text." }] };
    }

    textCache.set(docId, result);
    return result;
}


/**
 * Extract text from a generic text-based Blob (TXT, MD, HTML source)
 */
async function extractTextFromBlob(blob, typeDef) {
    const text = await blob.text();
    // For single page docs suitable for simple text
    return {
        fullText: text,
        pages: [{ pageNum: 1, text: text }]
    };
}

/**
 * Extract text from a PPTX Blob
 * Placeholder for future implementation
 */
async function extractTextFromPPTX(blob) {
    // TODO: Implement PPTX extraction using a library like pptxgenjs or similar
    // For now, return a placeholder
    return {
        fullText: "Slideshow content extraction not yet implemented.",
        pages: [{ pageNum: 1, text: "Slideshow content extraction not yet implemented." }]
    };
}


/**
 * Extract text from a PDF document using pdfjs
 * @param {Object} pdfDocument - PDF.js document object
 * @param {string} pdfId - Unique identifier for caching
 * @returns {Promise<Object>} - { fullText, pages: [{ pageNum, text }] }
 */
export async function extractTextFromPDF(pdfDocument, pdfId) {
    // Check cache first (redundant if called via extractTextFromDocument but useful if called directly)
    if (textCache.has(pdfId)) {
        return textCache.get(pdfId);
    }

    const numPages = pdfDocument.numPages;
    const pages = [];
    let fullText = '';

    for (let pageNum = 1; pageNum <= numPages; pageNum++) {
        const page = await pdfDocument.getPage(pageNum);
        const textContent = await page.getTextContent();

        const pageText = textContent.items
            .map(item => item.str)
            .join(' ')
            .replace(/\s+/g, ' ')
            .trim();

        pages.push({
            pageNum,
            text: pageText,
        });

        fullText += pageText + '\n\n';
    }

    const result = { fullText: fullText.trim(), pages };
    textCache.set(pdfId, result);

    return result;
}

/**
 * Get cached text for a PDF
 * @param {string} pdfId - PDF identifier
 * @returns {Object|null} - Cached text data or null
 */
export function getCachedText(pdfId) {
    return textCache.get(pdfId) || null;
}

/**
 * Clear cached text for a PDF
 * @param {string} pdfId - PDF identifier
 */
export function clearCachedText(pdfId) {
    textCache.delete(pdfId);
}

/**
 * Clear all cached text
 */
export function clearAllCachedText() {
    textCache.clear();
}

/**
 * Extract surrounding paragraph from text given a selection
 * @param {string} fullText - Full document text
 * @param {string} selection - Selected text
 * @param {number} contextChars - Number of characters before/after to include
 * @returns {string} - Surrounding context
 */
export function extractSurroundingContext(fullText, selection, contextChars = 500) {
    const selectionIndex = fullText.indexOf(selection);

    if (selectionIndex === -1) {
        // Selection not found, return empty
        return '';
    }

    const start = Math.max(0, selectionIndex - contextChars);
    const end = Math.min(fullText.length, selectionIndex + selection.length + contextChars);

    let context = fullText.slice(start, end);

    // Try to find paragraph boundaries
    if (start > 0) {
        const paragraphStart = context.indexOf('\n\n');
        if (paragraphStart !== -1 && paragraphStart < contextChars / 2) {
            context = context.slice(paragraphStart + 2);
        } else {
            context = '...' + context;
        }
    }

    if (end < fullText.length) {
        const paragraphEnd = context.lastIndexOf('\n\n');
        if (paragraphEnd !== -1 && paragraphEnd > context.length - contextChars / 2) {
            context = context.slice(0, paragraphEnd);
        } else {
            context = context + '...';
        }
    }

    return context.trim();
}

/**
 * Extract text from the document up to (but not after) the selection position
 * Used for spoiler-free context: only shows what the reader has already seen
 * @param {Object} textData - Text data from extractTextFromPDF
 * @param {string} selection - Selected text
 * @param {number} selectionPage - Page number where selection is located
 * @param {number} maxChars - Maximum characters to return (default 4000)
 * @returns {Object} - { precedingText, selectionPage, totalPages }
 */
export function extractPrecedingText(textData, selection, selectionPage, maxChars = 4000) {
    if (!textData || !textData.pages || !selection) {
        return { precedingText: '', selectionPage: 1, totalPages: 1 };
    }

    const { pages } = textData;
    const totalPages = pages.length;

    // Collect text from all pages up to and including the selection page
    let precedingText = '';

    for (let i = 0; i < Math.min(selectionPage, totalPages); i++) {
        const page = pages[i];
        const pageNum = page.pageNum;

        if (pageNum < selectionPage) {
            // Full page text for pages before selection
            precedingText += `[Page ${pageNum}]\n${page.text}\n\n`;
        } else if (pageNum === selectionPage) {
            // For the selection page, only include text up to the selection
            const selectionIndex = page.text.indexOf(selection);
            if (selectionIndex !== -1) {
                // Include text up to and including the selection
                const textUpToSelection = page.text.slice(0, selectionIndex + selection.length);
                precedingText += `[Page ${pageNum}]\n${textUpToSelection}`;
            } else {
                // Selection not found on this page, include full page
                precedingText += `[Page ${pageNum}]\n${page.text}`;
            }
        }
    }

    // Trim to max characters, preserving page boundaries when possible
    if (precedingText.length > maxChars) {
        // Keep the most recent content (closer to selection)
        precedingText = '...' + precedingText.slice(-maxChars);

        // Try to start at a page boundary
        const pageMarker = precedingText.indexOf('[Page ');
        if (pageMarker !== -1 && pageMarker < 100) {
            precedingText = precedingText.slice(pageMarker);
        }
    }

    return {
        precedingText: precedingText.trim(),
        selectionPage,
        totalPages,
    };
}
