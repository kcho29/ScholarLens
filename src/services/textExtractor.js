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

            case 'web':
                result = await extractTextFromWeb(doc);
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
 */
async function extractTextFromPPTX(blob) {
    // Dynamic import to avoid loading pptxParser unless needed
    const { parsePPTX } = await import('./pptxParser');

    try {
        const result = await parsePPTX(blob);
        return {
            fullText: result.fullText,
            pages: result.slides.map(s => ({ pageNum: s.slideNum, text: s.text })),
        };
    } catch (error) {
        console.error('PPTX extraction failed:', error);
        return {
            fullText: 'Error extracting slideshow content.',
            pages: [{ pageNum: 1, text: 'Error extracting slideshow content.' }],
        };
    }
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

    // We'll collect the raw pages first
    const rawPages = [];

    for (let pageNum = 1; pageNum <= numPages; pageNum++) {
        const page = await pdfDocument.getPage(pageNum);
        const textContent = await page.getTextContent();

        const pageText = textContent.items
            .map(item => item.str)
            .join(' ')
            .replace(/\s+/g, ' ')
            .trim();

        rawPages.push({
            pageNum,
            text: pageText,
        });
    }

    // --- References Filtering Heuristic ---
    // Look for the References or Bibliography section in the last 30% of the document.
    // Since text is joined with spaces, we look for standard headings.
    let cutoffPageLimit = Math.floor(numPages * 0.7);
    if (cutoffPageLimit < 1) cutoffPageLimit = 1;

    let foundReferencesIndex = -1;
    let foundReferencesPageNum = -1;

    // We examine from the end backwards, up to cutoffPageLimit
    for (let i = rawPages.length - 1; i >= cutoffPageLimit - 1; i--) {
        const pageText = rawPages[i].text;

        // Regex to find "References" or "Bibliography" as a standalone heading or followed by typical citation markers like [1] or 1.
        // We look for it with word boundaries, maybe all caps or title case.
        const refRegex = /\b(?:References|REFERENCES|Bibliography|BIBLIOGRAPHY)\b(?:\s*\[1\]|\s*1\.)?/g;

        // Find all matches in this page
        let match;
        let lastMatchIdx = -1;
        while ((match = refRegex.exec(pageText)) !== null) {
            lastMatchIdx = match.index;
        }

        // If found, this might be our section header.
        // Because a document might cite the word "References" earlier, we prefer matches on later pages.
        // The last match on the earliest possible page in the last 30% is a good heuristic.
        // Actually, scanning backwards, the FIRST time we find it (which is the last occurrence in the document, or the header of the references section) 
        // Wait, the References header is before the actual references. 
        // Let's just find the earliest occurrence in the last 30% of pages.

        if (lastMatchIdx !== -1) {
            // We found a candidate. Let's record it.
            // Since we are iterating backwards, to find the EARLIEST occurrence in the last 30%, 
            // we should just keep going backwards and update the candidate until we hit 30%.
            foundReferencesPageNum = rawPages[i].pageNum;

            // To be safe, we just use the first match on this specific page
            const firstMatchIdx = pageText.search(/\b(?:References|REFERENCES|Bibliography|BIBLIOGRAPHY)\b/);
            foundReferencesIndex = firstMatchIdx !== -1 ? firstMatchIdx : lastMatchIdx;
        }
    }

    // Now, apply the truncation
    for (let i = 0; i < rawPages.length; i++) {
        const rp = rawPages[i];

        if (foundReferencesPageNum !== -1) {
            if (rp.pageNum < foundReferencesPageNum) {
                // Keep whole page
                pages.push(rp);
                fullText += rp.text + '\n\n';
            } else if (rp.pageNum === foundReferencesPageNum) {
                // Truncate this page
                const truncatedText = rp.text.substring(0, foundReferencesIndex).trim();
                if (truncatedText.length > 0) {
                    pages.push({
                        pageNum: rp.pageNum,
                        text: truncatedText
                    });
                    fullText += truncatedText + '\n\n';
                }
                // Stop adding pages after this point
                break;
            }
        } else {
            // No references found, keep as is
            pages.push(rp);
            fullText += rp.text + '\n\n';
        }
    }

    const result = { fullText: fullText.trim(), pages };
    textCache.set(pdfId, result);

    return result;
}

/**
 * Extract document outline (TOC) from a PDF
 * Tries built-in PDF outline first, falls back to heuristic heading detection
 * @param {Object} pdfDocument - PDF.js document proxy
 * @param {Object} textData - Extracted text data { fullText, pages }
 * @returns {Promise<Array>} - [{ title, startPage, endPage, level }]
 */
export async function extractDocumentOutline(pdfDocument, textData) {
    let sections = [];

    // Try built-in PDF outline first
    try {
        const outline = await pdfDocument.getOutline();
        if (outline && outline.length > 0) {
            sections = await flattenOutline(pdfDocument, outline, 0);
        }
    } catch (e) {
        console.warn('Failed to get PDF outline:', e);
    }

    // Fallback: heuristic heading detection from text
    if (sections.length === 0 && textData?.pages) {
        sections = detectHeadingsFromText(textData.pages);
    }

    // Compute endPage for each section (next section's startPage - 1)
    for (let i = 0; i < sections.length; i++) {
        if (i < sections.length - 1) {
            sections[i].endPage = sections[i + 1].startPage - 1;
        } else {
            sections[i].endPage = textData?.pages?.length || sections[i].startPage;
        }
        // Ensure endPage >= startPage
        if (sections[i].endPage < sections[i].startPage) {
            sections[i].endPage = sections[i].startPage;
        }
    }

    return sections;
}

/**
 * Flatten nested PDF outline into flat array with page numbers
 */
async function flattenOutline(pdfDocument, items, level) {
    const result = [];
    for (const item of items) {
        let pageNum = 1;
        try {
            if (item.dest) {
                let dest = item.dest;
                if (typeof dest === 'string') {
                    dest = await pdfDocument.getDestination(dest);
                }
                if (Array.isArray(dest) && dest[0]) {
                    const pageIndex = await pdfDocument.getPageIndex(dest[0]);
                    pageNum = pageIndex + 1; // 0-indexed → 1-indexed
                }
            }
        } catch (e) {
            // Skip items with unresolvable destinations
        }

        result.push({
            title: item.title || 'Untitled',
            startPage: pageNum,
            endPage: pageNum, // Will be computed later
            level,
        });

        // Recurse into nested items
        if (item.items && item.items.length > 0) {
            const children = await flattenOutline(pdfDocument, item.items, level + 1);
            result.push(...children);
        }
    }
    return result;
}

/**
 * Heuristic heading detection from page text
 */
function detectHeadingsFromText(pages) {
    const sections = [];
    // Common heading patterns in academic papers
    const headingPatterns = [
        /^(\d+\.(?:\d+\.)*)\s+([A-Z][A-Za-z\s,:-]+)$/,  // "1. Introduction", "2.1 Methods"
        /^((?:I{1,3}V?|VI{0,3})\.)\s+([A-Z][A-Za-z\s,:-]+)$/,  // "I. Introduction"
        /^([A-Z][A-Z\s]{4,})$/,  // ALL CAPS headings (min 5 chars)
    ];

    for (const page of pages) {
        // Split page text into potential heading lines (short segments)
        const lines = page.text.split(/\s{2,}|\n+/).map(l => l.trim()).filter(l => l.length > 3 && l.length < 80);

        for (const line of lines) {
            for (const pattern of headingPatterns) {
                const match = line.match(pattern);
                if (match) {
                    const title = match[2] || match[1] || line;
                    // Avoid duplicates
                    if (!sections.some(s => s.title === title.trim())) {
                        sections.push({
                            title: title.trim(),
                            startPage: page.pageNum,
                            endPage: page.pageNum,
                            level: 0,
                            heuristic: true, // Flag as detected, not from PDF TOC
                        });
                    }
                    break;
                }
            }
        }
    }

    return sections;
}

/**
 * Extract text from selected sections
 * @param {Object} textData - { fullText, pages }
 * @param {Array} sections - [{ startPage, endPage, ... }]
 * @returns {string} - Concatenated text from selected sections
 */
export function extractSectionText(textData, sections) {
    if (!textData?.pages || !sections?.length) return textData?.fullText || '';

    const selectedPages = new Set();
    for (const section of sections) {
        for (let p = section.startPage; p <= section.endPage; p++) {
            selectedPages.add(p);
        }
    }

    return textData.pages
        .filter(p => selectedPages.has(p.pageNum))
        .map(p => `[Page ${p.pageNum}]\n${p.text}`)
        .join('\n\n');
}

/**
 * Search for pages most relevant to a query using keyword matching
 * @param {Object} textData - { fullText, pages }
 * @param {string} query - User's question
 * @param {number} maxChars - Maximum characters to return
 * @returns {string} - Relevant page text within budget
 */
export function searchRelevantPages(textData, query, maxChars = 8000) {
    if (!textData?.pages || !query) return textData?.fullText?.slice(0, maxChars) || '';

    const STOP_WORDS = new Set([
        'the', 'a', 'an', 'is', 'are', 'was', 'were', 'be', 'been', 'being',
        'have', 'has', 'had', 'do', 'does', 'did', 'will', 'would', 'could',
        'should', 'may', 'might', 'shall', 'can', 'need', 'dare', 'ought',
        'used', 'to', 'of', 'in', 'for', 'on', 'with', 'at', 'by', 'from',
        'as', 'into', 'through', 'during', 'before', 'after', 'above', 'below',
        'between', 'out', 'off', 'over', 'under', 'again', 'further', 'then',
        'once', 'here', 'there', 'when', 'where', 'why', 'how', 'all', 'each',
        'every', 'both', 'few', 'more', 'most', 'other', 'some', 'such', 'no',
        'nor', 'not', 'only', 'own', 'same', 'so', 'than', 'too', 'very',
        'just', 'because', 'but', 'and', 'or', 'if', 'while', 'about', 'what',
        'which', 'who', 'whom', 'this', 'that', 'these', 'those', 'it', 'its',
    ]);

    // Extract keywords from query
    const keywords = query.toLowerCase().split(/\W+/)
        .filter(w => w.length > 2 && !STOP_WORDS.has(w));

    if (keywords.length === 0) {
        return textData.fullText?.slice(0, maxChars) || '';
    }

    // Score each page
    const scored = textData.pages.map(page => {
        const lowerText = page.text.toLowerCase();
        let score = 0;
        for (const kw of keywords) {
            const regex = new RegExp(`\\b${kw}\\b`, 'gi');
            const matches = lowerText.match(regex);
            if (matches) score += matches.length;
        }
        return { ...page, score };
    });

    // Always include page 1 (abstract/intro)
    const page1 = scored.find(p => p.pageNum === 1);
    const rest = scored.filter(p => p.pageNum !== 1).sort((a, b) => b.score - a.score);

    // Build result within budget
    const selected = [];
    let charsUsed = 0;

    if (page1 && page1.text.length <= maxChars) {
        selected.push(page1);
        charsUsed += page1.text.length + 20; // +20 for page label
    }

    for (const page of rest) {
        if (page.score === 0) continue;
        const pageLen = page.text.length + 20;
        if (charsUsed + pageLen > maxChars) continue;
        selected.push(page);
        charsUsed += pageLen;
    }

    // Sort by page number for coherent reading order
    selected.sort((a, b) => a.pageNum - b.pageNum);

    return selected.map(p => `[Page ${p.pageNum}]\n${p.text}`).join('\n\n');
}

/**
 * Extract text from a web article document
 */
async function extractTextFromWeb(doc) {
    if (doc.meta?.textContent) {
        return {
            fullText: doc.meta.textContent,
            pages: [{ pageNum: 1, text: doc.meta.textContent }],
        };
    }
    const html = await (doc.blob || doc).text();
    const parser = new DOMParser();
    const parsed = parser.parseFromString(html, 'text/html');
    const text = parsed.body.textContent || '';
    return {
        fullText: text,
        pages: [{ pageNum: 1, text }],
    };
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

/**
 * Extract text from a specific scope (page range) of the document
 * Parses user input like "Pages 5-10", "Page 3", "Slides 2-4"
 * @param {Object} textData - { fullText, pages: [{ pageNum, text }] }
 * @param {string} scopeString - User-specified scope (e.g., "Pages 5-10")
 * @returns {{ scopeText: string, startPage: number, endPage: number, totalPages: number }}
 */
export function extractScopeText(textData, scopeString) {
    if (!textData || !textData.pages || textData.pages.length === 0) {
        return { scopeText: '', startPage: 1, endPage: 1, totalPages: 0 };
    }

    const totalPages = textData.pages.length;
    const scope = scopeString.trim();

    // Try to parse a range: "Pages 5-10", "pages 5 to 10", "Slides 2-4"
    const rangeMatch = scope.match(/(?:pages?|slides?)\s*(\d+)\s*[-–to]+\s*(\d+)/i);
    if (rangeMatch) {
        const startPage = parseInt(rangeMatch[1], 10);
        const endPage = parseInt(rangeMatch[2], 10);
        const filtered = textData.pages.filter(
            p => p.pageNum >= startPage && p.pageNum <= endPage
        );
        const scopeText = filtered.map(p => `[Page ${p.pageNum}]\n${p.text}`).join('\n\n');
        return { scopeText: scopeText || textData.fullText, startPage, endPage, totalPages };
    }

    // Try to parse a single page: "Page 3", "Slide 1"
    const singleMatch = scope.match(/(?:pages?|slides?)\s*(\d+)/i);
    if (singleMatch) {
        const pageNum = parseInt(singleMatch[1], 10);
        const page = textData.pages.find(p => p.pageNum === pageNum);
        const scopeText = page ? `[Page ${page.pageNum}]\n${page.text}` : textData.fullText;
        return { scopeText, startPage: pageNum, endPage: pageNum, totalPages };
    }

    // Fallback: return full text
    return { scopeText: textData.fullText, startPage: 1, endPage: totalPages, totalPages };
}

/**
 * Extract text from a page range and split into overlapping word-based chunks.
 * Used by the Socratic Tutor to feed manageable context windows to the LLM.
 *
 * @param {Object} textData - { fullText, pages: [{ pageNum, text }] }
 * @param {number} startPage - First page number (inclusive)
 * @param {number} endPage - Last page number (inclusive)
 * @param {number} [chunkSize=800] - Approximate words per chunk
 * @param {number} [overlapSize=100] - Words of overlap between consecutive chunks
 * @returns {string[]} - Array of text chunks
 */
export function extractAndChunk(textData, startPage, endPage, chunkSize = 800, overlapSize = 100) {
    if (!textData || !textData.pages || textData.pages.length === 0) {
        return [];
    }

    // Filter pages to the requested range
    const filteredPages = textData.pages.filter(
        p => p.pageNum >= startPage && p.pageNum <= endPage
    );

    if (filteredPages.length === 0) {
        return [];
    }

    // Concatenate page texts
    const combinedText = filteredPages.map(p => p.text).join('\n\n');

    // Split into words (whitespace-delimited)
    const words = combinedText.split(/\s+/).filter(w => w.length > 0);

    if (words.length === 0) {
        return [];
    }

    // If the entire text fits in one chunk, return it as-is
    if (words.length <= chunkSize) {
        return [words.join(' ')];
    }

    const chunks = [];
    const step = chunkSize - overlapSize; // how far to advance the window each iteration

    for (let i = 0; i < words.length; i += step) {
        const chunkWords = words.slice(i, i + chunkSize);
        chunks.push(chunkWords.join(' '));

        // Stop if this chunk consumed all remaining words
        if (i + chunkSize >= words.length) {
            break;
        }
    }

    return chunks;
}

/**
 * Get a lightweight outline/overview of a page range.
 * Returns the first ~200 words from the scoped pages as a condensed
 * summary string for the Socratic Tutor diagnostic phase.
 *
 * @param {Object} textData - { fullText, pages: [{ pageNum, text }] }
 * @param {number} startPage - First page number (inclusive)
 * @param {number} endPage - Last page number (inclusive)
 * @param {number} [maxWords=200] - Approximate word limit for the outline
 * @returns {string} - Condensed overview text
 */
export function getScopeOutline(textData, startPage, endPage, maxWords = 200) {
    if (!textData || !textData.pages || textData.pages.length === 0) {
        return '';
    }

    const filteredPages = textData.pages.filter(
        p => p.pageNum >= startPage && p.pageNum <= endPage
    );

    if (filteredPages.length === 0) {
        return '';
    }

    const combinedText = filteredPages.map(p => p.text).join('\n\n');
    const words = combinedText.split(/\s+/).filter(w => w.length > 0);

    return words.slice(0, maxWords).join(' ') + (words.length > maxWords ? '...' : '');
}
