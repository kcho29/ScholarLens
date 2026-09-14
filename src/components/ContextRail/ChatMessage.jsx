/**
 * ChatMessage - Individual message component
 * Supports markdown and LaTeX rendering via MarkdownRenderer
 */
import MarkdownRenderer from './MarkdownRenderer';

export default function ChatMessage({ message, isStreaming }) {
    const isUser = message.role === 'user';

    return (
        <div className={`chat-message ${isUser ? 'user' : 'assistant'}`}>
            <div className="whitespace-pre-wrap break-words">
                <MarkdownRenderer content={message.content} />
                {isStreaming && (
                    <span className="inline-block w-2 h-4 bg-current animate-pulse ml-0.5" />
                )}
            </div>
        </div>
    );
}
