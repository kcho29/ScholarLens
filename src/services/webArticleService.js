/**
 * Web Article Service
 * Fetches and extracts readable content from web URLs
 */
import { Readability } from '@mozilla/readability';
import DOMPurify from 'dompurify';

/**
 * Fetch a URL via the server-side proxy
 * Returns either HTML content or PDF binary depending on the response content-type
 * @param {string} url - The URL to fetch
 * @returns {Promise<{type: 'html'|'pdf', html?: string, pdfBlob?: Blob, finalUrl: string}>}
 */
export async function fetchUrl(url) {
    const response = await fetch(`/api/fetch-url?url=${encodeURIComponent(url)}`);
    const data = await response.json();

    if (!response.ok || data.error) {
        throw new Error(data.error || `Failed to fetch URL (status ${response.status})`);
    }

    if (data.pdf) {
        // Decode base64 PDF to Blob
        const binaryString = atob(data.pdf);
        const bytes = new Uint8Array(binaryString.length);
        for (let i = 0; i < binaryString.length; i++) {
            bytes[i] = binaryString.charCodeAt(i);
        }
        return { type: 'pdf', pdfBlob: new Blob([bytes], { type: 'application/pdf' }), finalUrl: data.finalUrl };
    }

    return { type: 'html', html: data.html, finalUrl: data.finalUrl };
}

/** @deprecated Use fetchUrl instead */
export async function fetchArticle(url) {
    const result = await fetchUrl(url);
    if (result.type !== 'html') throw new Error('URL is not an HTML page');
    return { html: result.html, finalUrl: result.finalUrl };
}

/**
 * Extract readable article content from raw HTML
 * Uses Mozilla Readability for extraction and DOMPurify for sanitization
 * @param {string} html - Raw HTML string
 * @param {string} url - The source URL (used for resolving relative links)
 * @returns {Object} - { title, byline, siteName, excerpt, content, textContent, url }
 */
export function extractArticle(html, url) {
    const parser = new DOMParser();
    const doc = parser.parseFromString(html, 'text/html');

    // Set base href so relative URLs resolve correctly
    const base = doc.createElement('base');
    base.href = url;
    doc.head.appendChild(base);

    const reader = new Readability(doc);
    const article = reader.parse();

    if (!article) {
        throw new Error('Could not extract article content. The page may not contain a readable article.');
    }

    // Sanitize the HTML content
    const sanitizedContent = DOMPurify.sanitize(article.content, {
        ADD_TAGS: ['iframe'],
        ADD_ATTR: ['target', 'rel'],
    });

    return {
        title: article.title || '',
        byline: article.byline || '',
        siteName: article.siteName || '',
        excerpt: article.excerpt || '',
        content: sanitizedContent,
        textContent: article.textContent || '',
        url,
    };
}
