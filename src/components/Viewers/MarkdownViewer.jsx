/**
 * Markdown Viewer Component
 * Renders Markdown content with selection support
 */
import { useMemo } from 'react';

// Simple Markdown Parser (to avoid heavy dependencies for now)
// Supports headers, lists, bold, italic, code blocks, links
function parseMarkdown(text) {
    if (!text) return '';

    let html = text
        // Headers
        .replace(/^### (.*$)/gim, '<h3>$1</h3>')
        .replace(/^## (.*$)/gim, '<h2>$1</h2>')
        .replace(/^# (.*$)/gim, '<h1>$1</h1>')
        // Blockquotes
        .replace(/^\> (.*$)/gim, '<blockquote>$1</blockquote>')
        // Bold
        .replace(/\*\*(.*)\*\*/gim, '<strong>$1</strong>')
        .replace(/__(.*)__/gim, '<strong>$1</strong>')
        // Italic
        .replace(/\*(.*)\*/gim, '<em>$1</em>')
        .replace(/_(.*)_/gim, '<em>$1</em>')
        // Code block
        .replace(/```([\s\S]*?)```/gim, '<pre><code>$1</code></pre>')
        // Inline code
        .replace(/`([^`]+)`/gim, '<code>$1</code>')
        // Links
        .replace(/\[([^\]]+)\]\(([^)]+)\)/gim, '<a href="$2" target="_blank">$1</a>')
        // Lists (unordered)
        .replace(/^\s*-\s(.*$)/gim, '<ul><li>$1</li></ul>')
        .replace(/<\/ul>\s*<ul>/gim, '') // Merge adjacent lists
        // Paragraphs (double newline)
        .replace(/\n\n/gim, '<br/><br/>')
        // Line breaks
        .replace(/\n/gim, ' ');

    return html;
}

export default function MarkdownViewer({
    content,
    onMouseUp,
    onMouseDown,
    fontSize = '1rem'
}) {
    const text = typeof content === 'string' ? content : content?.fullText || '';

    // Parse markdown to HTML
    const htmlContent = useMemo(() => parseMarkdown(text), [text]);

    return (
        <div
            className="markdown-viewer"
            onMouseUp={onMouseUp}
            onMouseDown={onMouseDown}
            style={{
                padding: '3rem',
                maxWidth: '800px',
                margin: '0 auto',
                minHeight: '100%',
                backgroundColor: 'white',
                boxShadow: '0 1px 3px rgba(0,0,0,0.1)',
                borderRadius: '8px',
                fontSize,
                lineHeight: '1.7',
                color: '#374151'
            }}
        >
            <div
                className="markdown-content prose"
                dangerouslySetInnerHTML={{ __html: htmlContent }}
            />

            {/* Basic Styles for standard markdown elements if Tailwind 'prose' isn't fully set up */}
            <style>{`
                .markdown-content h1 { font-size: 2em; font-weight: bold; margin-bottom: 1rem; margin-top: 2rem; color: #111827; }
                .markdown-content h2 { font-size: 1.5em; font-weight: bold; margin-bottom: 0.75rem; margin-top: 1.5rem; color: #374151; border-bottom: 1px solid #e5e7eb; padding-bottom: 0.5rem; }
                .markdown-content h3 { font-size: 1.25em; font-weight: bold; margin-bottom: 0.5rem; margin-top: 1.25rem; color: #4b5563; }
                .markdown-content p { margin-bottom: 1rem; }
                .markdown-content ul { list-style-type: disc; padding-left: 1.5rem; margin-bottom: 1rem; }
                .markdown-content li { margin-bottom: 0.25rem; }
                .markdown-content blockquote { border-left: 4px solid #e5e7eb; padding-left: 1rem; font-style: italic; color: #6b7280; margin: 1.5rem 0; }
                .markdown-content pre { background-color: #f3f4f6; padding: 1rem; border-radius: 0.5rem; overflow-x: auto; margin: 1.5rem 0; font-family: monospace; }
                .markdown-content code { background-color: #f3f4f6; padding: 0.2rem 0.4rem; border-radius: 0.25rem; font-family: monospace; font-size: 0.9em; }
                .markdown-content a { color: #2563eb; text-decoration: underline; }
                .markdown-content img { max-width: 100%; border-radius: 0.5rem; margin: 1.5rem 0; }
            `}</style>
        </div>
    );
}
