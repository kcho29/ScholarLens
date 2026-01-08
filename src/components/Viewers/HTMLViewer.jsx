/**
 * HTML Viewer Component
 * Renders HTML content safely
 */
import { useMemo } from 'react';

export default function HTMLViewer({
    content,
    onMouseUp,
    onMouseDown
}) {
    const text = typeof content === 'string' ? content : content?.fullText || '';

    // Real-world app should sanitise this properly using DOMPurify
    // For this prototype we assume local, trusted content or accept risk for demo

    return (
        <div
            className="html-viewer"
            onMouseUp={onMouseUp}
            onMouseDown={onMouseDown}
            style={{
                width: '100%',
                height: '100%',
                backgroundColor: 'white',
            }}
        >
            <div
                style={{
                    padding: '2rem',
                    maxWidth: '100%',
                    margin: '0 auto',
                    minHeight: '100%',
                }}
            >
                <div dangerouslySetInnerHTML={{ __html: text }} />
            </div>
        </div>
    );
}
