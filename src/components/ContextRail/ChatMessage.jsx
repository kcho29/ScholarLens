/**
 * ChatMessage - Individual message component
 * Supports basic markdown: **bold** and *italic*
 */

/**
 * Parse basic markdown (bold and italic) into React elements
 * @param {string} text - Raw text with markdown
 * @returns {Array} - Array of React elements and strings
 */
function parseMarkdown(text) {
    if (!text) return [];

    const parts = [];
    // Match **bold** or *italic* (non-greedy)
    const regex = /(\*\*(.+?)\*\*|\*(.+?)\*)/g;
    let lastIndex = 0;
    let match;

    while ((match = regex.exec(text)) !== null) {
        // Add text before the match
        if (match.index > lastIndex) {
            parts.push(text.slice(lastIndex, match.index));
        }

        if (match[2]) {
            // Bold: **text**
            parts.push(<strong key={match.index}>{match[2]}</strong>);
        } else if (match[3]) {
            // Italic: *text*
            parts.push(<em key={match.index}>{match[3]}</em>);
        }

        lastIndex = regex.lastIndex;
    }

    // Add remaining text
    if (lastIndex < text.length) {
        parts.push(text.slice(lastIndex));
    }

    return parts.length > 0 ? parts : [text];
}

export default function ChatMessage({ message, isStreaming }) {
    const isUser = message.role === 'user';

    return (
        <div className={`chat-message ${isUser ? 'user' : 'assistant'}`}>
            <div className="whitespace-pre-wrap break-words">
                {parseMarkdown(message.content)}
                {isStreaming && (
                    <span className="inline-block w-2 h-4 bg-current animate-pulse ml-0.5" />
                )}
            </div>
        </div>
    );
}
