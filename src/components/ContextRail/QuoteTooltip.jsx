/**
 * QuoteTooltip - Floating button to quote selected text
 */
import { Quote } from 'lucide-react';

export default function QuoteTooltip({ position, onQuote }) {
    if (!position) return null;

    return (
        <div
            className="quote-tooltip"
            style={{
                top: position.top,
                left: position.left,
            }}
            onMouseDown={(e) => {
                e.preventDefault(); // Prevent losing selection before action
                onQuote();
            }}
        >
            <Quote size={14} />
            <span>Reply</span>
        </div>
    );
}
