/**
 * HighlightOverlay - Renders visual highlights on top of PDF page
 * Supports color-coded highlights (yellow, green, blue, pink) and comment indicators
 */
import { MessageSquare } from 'lucide-react';

const HIGHLIGHT_COLOR_MAP = {
    yellow: 'rgb(255, 235, 59)',
    green: 'rgb(129, 199, 132)',
    blue: 'rgb(100, 181, 246)',
    pink: 'rgb(244, 143, 177)',
};

const ACTIVE_COLOR_MAP = {
    yellow: 'rgb(255, 215, 0)',
    green: 'rgb(76, 175, 80)',
    blue: 'rgb(66, 165, 245)',
    pink: 'rgb(233, 30, 99)',
};

// Default colors for AI-driven marginalia (backward compat)
const DEFAULT_COLOR = 'rgb(255, 215, 150)';
const DEFAULT_ACTIVE_COLOR = 'rgb(255, 200, 120)';

/**
 * Merge adjacent rectangles on the same line into continuous highlights.
 */
function mergeRects(rects) {
    if (!rects || rects.length === 0) return [];

    const sorted = [...rects].sort((a, b) => {
        const rowDiff = a.top - b.top;
        if (Math.abs(rowDiff) > 0.5) return rowDiff;
        return a.left - b.left;
    });

    const merged = [];
    let current = { ...sorted[0] };

    for (let i = 1; i < sorted.length; i++) {
        const rect = sorted[i];
        const sameLine = Math.abs((current.top + current.height / 2) - (rect.top + rect.height / 2)) < 0.5;
        const adjacent = rect.left <= current.left + current.width + 0.3;

        if (sameLine && adjacent) {
            const newRight = Math.max(current.left + current.width, rect.left + rect.width);
            const newBottom = Math.max(current.top + current.height, rect.top + rect.height);
            current.top = Math.min(current.top, rect.top);
            current.left = Math.min(current.left, rect.left);
            current.width = newRight - current.left;
            current.height = newBottom - current.top;
        } else {
            merged.push(current);
            current = { ...rect };
        }
    }
    merged.push(current);

    return merged;
}

export default function HighlightOverlay({ highlights, onHighlightClick, activeId }) {
    if (!highlights || highlights.length === 0) return null;

    return (
        <div className="highlight-layer" style={{ position: 'absolute', top: 0, left: 0, width: '100%', height: '100%', pointerEvents: 'none' }}>
            {highlights.map((highlight) => {
                const smoothRects = mergeRects(highlight.rects);
                const isActive = activeId === highlight.id;
                const highlightColor = highlight.color;
                const hasNote = highlight.hasNote;

                // Determine the render color
                let bgColor, activeBgColor;
                if (highlightColor && HIGHLIGHT_COLOR_MAP[highlightColor]) {
                    bgColor = HIGHLIGHT_COLOR_MAP[highlightColor];
                    activeBgColor = ACTIVE_COLOR_MAP[highlightColor];
                } else {
                    bgColor = DEFAULT_COLOR;
                    activeBgColor = DEFAULT_ACTIVE_COLOR;
                }

                return (
                    <div key={highlight.id}>
                        {smoothRects.map((rect, i) => (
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
                                    backgroundColor: isActive ? activeBgColor : bgColor,
                                    mixBlendMode: 'multiply',
                                    cursor: 'pointer',
                                    pointerEvents: 'auto',
                                    borderRadius: '3px',
                                    transition: 'all 0.15s ease',
                                    zIndex: 10,
                                }}
                                title={highlight.text}
                            />
                        ))}
                        {/* Comment indicator — small icon at the end of the first rect */}
                        {hasNote && smoothRects.length > 0 && (
                            <div
                                onClick={(e) => {
                                    e.stopPropagation();
                                    onHighlightClick(highlight.id);
                                }}
                                style={{
                                    position: 'absolute',
                                    top: `${smoothRects[0].top - 1.5}%`,
                                    left: `${smoothRects[0].left + smoothRects[0].width}%`,
                                    width: '16px',
                                    height: '16px',
                                    background: activeBgColor,
                                    borderRadius: '50%',
                                    display: 'flex',
                                    alignItems: 'center',
                                    justifyContent: 'center',
                                    cursor: 'pointer',
                                    pointerEvents: 'auto',
                                    zIndex: 11,
                                    boxShadow: '0 1px 3px rgba(0,0,0,0.3)',
                                }}
                            >
                                <MessageSquare size={9} style={{ color: '#fff' }} />
                            </div>
                        )}
                    </div>
                );
            })}
        </div>
    );
}
