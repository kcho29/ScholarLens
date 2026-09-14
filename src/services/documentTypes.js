/**
 * Document Type Registry
 * Defines supported document types, their mime types, and capability flags
 */
import { FileText, FileCode, Presentation, FileType } from 'lucide-react';

export const DOCUMENT_TYPES = {
    PDF: {
        id: 'pdf',
        name: 'PDF Document',
        icon: 'FileText', // Using string name to resolve component dynamically if needed, or we can map deeply
        mimeTypes: ['application/pdf'],
        extensions: ['.pdf'],
        viewer: 'pdf',
        extractor: 'pdf',
        isTextBased: false,
    },
    TEXT: {
        id: 'text',
        name: 'Plain Text',
        icon: 'FileText',
        mimeTypes: ['text/plain'],
        extensions: ['.txt'],
        viewer: 'text',
        extractor: 'text',
        isTextBased: true,
    },
    MARKDOWN: {
        id: 'markdown',
        name: 'Markdown',
        icon: 'FileCode',
        mimeTypes: ['text/markdown', 'text/x-markdown'],
        extensions: ['.md', '.markdown'],
        viewer: 'markdown',
        extractor: 'text', // Key difference: extracted text is just the raw content
        isTextBased: true,
    },
    HTML: {
        id: 'html',
        name: 'HTML Document',
        icon: 'FileCode',
        mimeTypes: ['text/html'],
        extensions: ['.html', '.htm'],
        viewer: 'html',
        extractor: 'html',
        isTextBased: true,
    },
    PPTX: {
        id: 'pptx',
        name: 'Presentation',
        icon: 'Presentation',
        mimeTypes: ['application/vnd.openxmlformats-officedocument.presentationml.presentation'],
        extensions: ['.pptx'],
        viewer: 'slideshow',
        extractor: 'pptx',
        isTextBased: false,
    },
    WEB: {
        id: 'web',
        name: 'Web Article',
        icon: 'Globe',
        mimeTypes: [],
        extensions: [],
        viewer: 'article',
        extractor: 'web',
        isTextBased: true,
    },
};

/**
 * Detect document type from file
 * @param {File} file - File object
 * @returns {Object|null} - Document type definition or null if not supported
 */
export function getDocumentType(file) {
    const extension = '.' + file.name.split('.').pop().toLowerCase();

    // Check by mime type first
    for (const type of Object.values(DOCUMENT_TYPES)) {
        if (type.mimeTypes.includes(file.type)) {
            return type;
        }
    }

    // Fallback to extension check (especially for MD which might have generic text/plain mime)
    for (const type of Object.values(DOCUMENT_TYPES)) {
        if (type.extensions.includes(extension)) {
            return type;
        }
    }

    return null;
}

/**
 * Detect document type from filename string (for directory scanning)
 * @param {string} filename - Filename string
 * @returns {Object|null} - Document type definition or null if not supported
 */
export function getDocumentTypeByName(filename) {
    const extension = '.' + filename.split('.').pop().toLowerCase();
    for (const type of Object.values(DOCUMENT_TYPES)) {
        if (type.extensions.includes(extension)) {
            return type;
        }
    }
    return null;
}

export function getDocumentTypeById(id) {
    return Object.values(DOCUMENT_TYPES).find(t => t.id === id) || DOCUMENT_TYPES.PDF; // Default to PDF
}
