/**
 * Slideshow Viewer Component
 * Placeholder for PPTX viewing
 */
import { Presentation } from 'lucide-react';

export default function SlideshowViewer({
    content,
    onMouseUp,
    onMouseDown
}) {
    const text = typeof content === 'string' ? content : content?.fullText || '';

    return (
        <div
            className="slideshow-viewer"
            onMouseUp={onMouseUp}
            onMouseDown={onMouseDown}
            style={{
                display: 'flex',
                flexDirection: 'column',
                alignItems: 'center',
                padding: '4rem 2rem',
                backgroundColor: '#f9fafb',
                minHeight: '100%'
            }}
        >
            <div style={{
                backgroundColor: 'white',
                padding: '3rem',
                borderRadius: '1rem',
                boxShadow: '0 4px 6px -1px rgba(0, 0, 0, 0.1)',
                maxWidth: '600px',
                textAlign: 'center'
            }}>
                <div style={{
                    color: '#6366f1',
                    marginBottom: '1.5rem',
                    display: 'flex',
                    justifyContent: 'center'
                }}>
                    <Presentation size={64} />
                </div>

                <h2 style={{ fontSize: '1.5rem', fontWeight: 'bold', marginBottom: '1rem', color: '#111827' }}>
                    Slideshow Preview
                </h2>

                <p style={{ color: '#4b5563', marginBottom: '2rem', lineHeight: '1.6' }}>
                    Full visual slideshow rendering is not yet supported.
                    However, we have extracted the text content for AI analysis.
                    You can view the extracted text below.
                </p>

                <div style={{
                    textAlign: 'left',
                    backgroundColor: '#f3f4f6',
                    padding: '1.5rem',
                    borderRadius: '0.5rem',
                    maxHeight: '300px',
                    overflowY: 'auto',
                    fontSize: '0.9rem',
                    fontFamily: 'monospace',
                    border: '1px solid #e5e7eb'
                }}>
                    {text || "No text content extracted."}
                </div>
            </div>
        </div>
    );
}
