/**
 * RAG Search Service
 * Naive sliding window keyword search for multi-document context retrieval
 */

import { getCachedText } from './textExtractor';

/**
 * Search for relevant paragraphs across multiple PDFs
 * @param {string} query - User's question
 * @param {Array<string>} pdfIds - Array of PDF identifiers to search
 * @param {Object} options - Search options
 * @param {number} options.maxResults - Maximum number of results (default: 5)
 * @param {number} options.windowSize - Size of text window in characters (default: 800)
 * @returns {Array<Object>} - Array of { pdfId, text, score, pageNum }
 */
export function searchDocuments(query, pdfIds, options = {}) {
    const { maxResults = 5, windowSize = 800 } = options;

    // Extract keywords from query (simple tokenization)
    const keywords = extractKeywords(query);

    if (keywords.length === 0) {
        return [];
    }

    const results = [];

    for (const pdfId of pdfIds) {
        const cachedText = getCachedText(pdfId);
        if (!cachedText) continue;

        const { pages } = cachedText;

        for (const page of pages) {
            const pageResults = findMatchingWindows(
                page.text,
                keywords,
                windowSize,
                pdfId,
                page.pageNum
            );
            results.push(...pageResults);
        }
    }

    // Sort by score (number of keyword matches) and take top results
    results.sort((a, b) => b.score - a.score);

    return results.slice(0, maxResults);
}

/**
 * Extract keywords from a query
 * @param {string} query - Search query
 * @returns {Array<string>} - Lowercase keywords
 */
function extractKeywords(query) {
    // Remove common stop words and extract meaningful terms
    const stopWords = new Set([
        'a', 'an', 'the', 'is', 'are', 'was', 'were', 'be', 'been', 'being',
        'have', 'has', 'had', 'do', 'does', 'did', 'will', 'would', 'could',
        'should', 'may', 'might', 'must', 'shall', 'can', 'need', 'dare',
        'ought', 'used', 'to', 'of', 'in', 'for', 'on', 'with', 'at', 'by',
        'from', 'as', 'into', 'through', 'during', 'before', 'after', 'above',
        'below', 'between', 'under', 'again', 'further', 'then', 'once',
        'here', 'there', 'when', 'where', 'why', 'how', 'all', 'each', 'few',
        'more', 'most', 'other', 'some', 'such', 'no', 'nor', 'not', 'only',
        'own', 'same', 'so', 'than', 'too', 'very', 'just', 'and', 'but',
        'if', 'or', 'because', 'until', 'while', 'what', 'which', 'who',
        'this', 'that', 'these', 'those', 'i', 'me', 'my', 'myself', 'we',
        'our', 'ours', 'ourselves', 'you', 'your', 'yours', 'yourself',
        'he', 'him', 'his', 'himself', 'she', 'her', 'hers', 'herself',
        'it', 'its', 'itself', 'they', 'them', 'their', 'theirs', 'themselves',
    ]);

    return query
        .toLowerCase()
        .replace(/[^\w\s]/g, ' ')
        .split(/\s+/)
        .filter(word => word.length > 2 && !stopWords.has(word));
}

/**
 * Find text windows containing keywords
 * @param {string} text - Text to search
 * @param {Array<string>} keywords - Keywords to find
 * @param {number} windowSize - Size of each window
 * @param {string} pdfId - PDF identifier
 * @param {number} pageNum - Page number
 * @returns {Array<Object>} - Matching windows with scores
 */
function findMatchingWindows(text, keywords, windowSize, pdfId, pageNum) {
    const results = [];
    const lowerText = text.toLowerCase();
    const step = Math.floor(windowSize / 2); // 50% overlap

    for (let i = 0; i < text.length; i += step) {
        const windowEnd = Math.min(i + windowSize, text.length);
        const window = text.slice(i, windowEnd);
        const lowerWindow = lowerText.slice(i, windowEnd);

        // Count keyword matches
        let score = 0;
        const matchedKeywords = new Set();

        for (const keyword of keywords) {
            if (lowerWindow.includes(keyword)) {
                score++;
                matchedKeywords.add(keyword);

                // Bonus for exact whole word match
                const wordRegex = new RegExp(`\\b${keyword}\\b`, 'i');
                if (wordRegex.test(window)) {
                    score += 0.5;
                }
            }
        }

        if (score > 0) {
            // Clean up the window text
            let cleanWindow = window.trim();

            // Add ellipsis if truncated
            if (i > 0) {
                cleanWindow = '...' + cleanWindow;
            }
            if (windowEnd < text.length) {
                cleanWindow = cleanWindow + '...';
            }

            results.push({
                pdfId,
                pageNum,
                text: cleanWindow,
                score,
                matchedKeywords: Array.from(matchedKeywords),
            });
        }
    }

    // Remove duplicates (windows with high overlap)
    return deduplicateWindows(results);
}

/**
 * Remove overlapping windows, keeping the highest scoring ones
 * @param {Array<Object>} windows - Array of windows
 * @returns {Array<Object>} - Deduplicated windows
 */
function deduplicateWindows(windows) {
    if (windows.length <= 1) return windows;

    // Sort by score descending
    windows.sort((a, b) => b.score - a.score);

    const kept = [];
    const seenText = new Set();

    for (const window of windows) {
        // Simple deduplication: check first 100 chars
        const textKey = window.text.slice(0, 100);

        if (!seenText.has(textKey)) {
            kept.push(window);
            seenText.add(textKey);
        }
    }

    return kept;
}

/**
 * Format search results as context for LLM
 * @param {Array<Object>} results - Search results
 * @param {Object} pdfNames - Map of pdfId to document name
 * @returns {string} - Formatted context string
 */
export function formatSearchResultsAsContext(results, pdfNames = {}) {
    if (results.length === 0) {
        return '';
    }

    return results
        .map((result, index) => {
            const docName = pdfNames[result.pdfId] || `Document ${result.pdfId}`;
            return `[Source ${index + 1}: ${docName}, Page ${result.pageNum}]\n${result.text}`;
        })
        .join('\n\n---\n\n');
}
