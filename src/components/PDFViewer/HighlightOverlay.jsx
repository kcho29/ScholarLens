/**
 * HighlightOverlay - Renders visual highlights on top of PDF page
 */
export default function HighlightOverlay({ highlights, onHighlightClick, activeId }) {
    if (!highlights || highlights.length === 0) return null;

    return (
        <div className="highlight-layer" style={{ position: 'absolute', top: 0, left: 0, width: '100%', height: '100%', pointerEvents: 'none' }}>
            {highlights.map((highlight) => (
                <div key={highlight.id}>
                    {highlight.rects.map((rect, i) => (
                        <div
                            key={`${highlight.id}-${i}`}
                            onClick={(e) => {
                                e.stopPropagation();
                                onHighlightClick(highlight.id);
                            }}
                            style={{
                                position: 'absolute',
                                top: `${rect.top}%`,
                                left: `${rect.left}%`,
                                width: `${rect.width}%`,
                                height: `${rect.height}%`,
                                backgroundColor: activeId === highlight.id ? 'rgba(255, 255, 0, 0.4)' : 'rgba(99, 102, 241, 0.2)',
                                border: activeId === highlight.id ? '2px solid rgba(255, 255, 0, 0.8)' : '1px solid rgba(99, 102, 241, 0.4)',
                                cursor: 'pointer',
                                pointerEvents: 'auto',
                                borderRadius: '2px',
                                transition: 'all 0.2s ease',
                                zIndex: 10,
                            }}
                            title={highlight.text}
                        />
                    ))}
                </div>
            ))}
        </div>
    );
}
