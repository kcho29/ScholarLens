import React from 'react';
import ReactMarkdown from 'react-markdown';
import remarkGfm from 'remark-gfm';
import remarkMath from 'remark-math';
import rehypeKatex from 'rehype-katex';
import rehypeRaw from 'rehype-raw';
import 'katex/dist/katex.min.css';

export default function MarkdownRenderer({ content }) {
    if (!content) return null;

    // Pre-process LaTeX delimiters: convert \(...\) → $...$ and \[...\] → $$...$$
    // remark-math v6 only supports dollar-sign delimiters, but LLMs commonly output
    // backslash-paren and backslash-bracket notation.
    let text = content;
    // Display math: \[...\] → $$...$$
    text = text.replace(/\\\[([\s\S]*?)\\\]/g, (_, inner) => `$$${inner}$$`);
    // Inline math: \(...\) → $...$
    text = text.replace(/\\\(([\s\S]*?)\\\)/g, (_, inner) => `$${inner}$`);

    return (
        <div className="markdown-prose prose prose-sm max-w-none dark:prose-invert">
            <ReactMarkdown
                remarkPlugins={[remarkGfm, remarkMath]}
                rehypePlugins={[rehypeRaw, rehypeKatex]}
                components={{
                    // --- Tables: compact for narrow chat rail ---
                    table: ({ node, ...props }) => (
                        <div className="overflow-x-auto my-2 rounded-lg bg-gray-50 dark:bg-gray-800/50 ring-1 ring-gray-200 dark:ring-gray-700">
                            <table className="min-w-full divide-y divide-gray-200 dark:divide-gray-700" {...props} />
                        </div>
                    ),
                    thead: ({ node, ...props }) => <thead className="bg-gray-100 dark:bg-gray-800" {...props} />,
                    th: ({ node, ...props }) => (
                        <th className="px-2 py-1.5 text-left text-xs font-semibold text-gray-700 dark:text-gray-300 uppercase tracking-wider" {...props} />
                    ),
                    tbody: ({ node, ...props }) => <tbody className="divide-y divide-gray-200 dark:divide-gray-700" {...props} />,
                    td: ({ node, ...props }) => (
                        <td className="px-2 py-1.5 text-xs text-gray-700 dark:text-gray-300" {...props} />
                    ),
                    // --- Lists: tighter spacing ---
                    ul: ({ node, ...props }) => <ul className="pl-4 my-1 space-y-0.5 list-disc" {...props} />,
                    ol: ({ node, ...props }) => <ol className="pl-4 my-1 space-y-0.5 list-decimal" {...props} />,
                    li: ({ node, ...props }) => <li className="text-sm leading-snug" {...props} />,
                    // --- Paragraphs: reduce vertical spacing ---
                    p: ({ node, ...props }) => <p className="my-1" {...props} />,
                }}
            >
                {text}
            </ReactMarkdown>
        </div>
    );
}
