import React from 'react';
import ReactMarkdown from 'react-markdown';
import remarkGfm from 'remark-gfm';
import remarkMath from 'remark-math';
import rehypeKatex from 'rehype-katex';
import rehypeRaw from 'rehype-raw';
import 'katex/dist/katex.min.css';

export default function MarkdownViewer({
    content,
    onMouseUp,
    onMouseDown,
    fontSize = '1rem'
}) {
    const text = typeof content === 'string' ? content : content?.fullText || '';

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
            <div className="markdown-prose prose prose-slate max-w-none">
                <ReactMarkdown
                    remarkPlugins={[remarkGfm, remarkMath]}
                    rehypePlugins={[rehypeRaw, rehypeKatex]}
                    components={{
                        table: ({ node, ...props }) => (
                            <div className="overflow-x-auto my-6 rounded-lg bg-gray-50 border border-gray-200">
                                <table className="min-w-full divide-y divide-gray-200" {...props} />
                            </div>
                        ),
                        thead: ({ node, ...props }) => <thead className="bg-gray-100" {...props} />,
                        th: ({ node, ...props }) => <th className="px-4 py-3 text-left text-sm font-semibold text-gray-700 uppercase tracking-wider" {...props} />,
                        tbody: ({ node, ...props }) => <tbody className="divide-y divide-gray-200 bg-white" {...props} />,
                        td: ({ node, ...props }) => <td className="px-4 py-3 text-sm text-gray-700" {...props} />,
                    }}
                >
                    {text}
                </ReactMarkdown>
            </div>
        </div>
    );
}
