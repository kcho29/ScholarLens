/**
 * Text Viewer Component
 * Renders plain text files with selection support
 */
import { useEffect, useRef } from 'react';

export default function TextViewer({
    content,
    onMouseUp,
    onMouseDown,
    fontSize = '1rem',
    fontFamily = 'monospace'
}) {
    // If content is an object (result from extractor), get fullText
    const text = typeof content === 'string' ? content : content?.fullText || '';

    return (
        <div
            className="text-viewer"
            onMouseUp={onMouseUp}
            onMouseDown={onMouseDown}
            style={{
                padding: '2rem',
                maxWidth: '800px',
                margin: '0 auto',
                minHeight: '100%',
                backgroundColor: 'white',
                boxShadow: '0 1px 3px rgba(0,0,0,0.1)',
                borderRadius: '8px'
            }}
        >
            <pre style={{
                whiteSpace: 'pre-wrap',
                wordWrap: 'break-word',
                fontSize,
                fontFamily,
                lineHeight: '1.6',
                color: '#374151'
            }}>
                {text}
            </pre>
        </div>
    );
}
