import React, { useState, useEffect, useRef } from 'react';
import { Search, ChevronUp, ChevronDown, X } from 'lucide-react';

export default function SearchBar({
    query,
    onQueryChange,
    onSearch,
    onClose,
    matchCount,
    currentMatchIndex,
    onNextMatch,
    onPrevMatch,
}) {
    const inputRef = useRef(null);

    // Auto-focus input when the SearchBar mounts
    useEffect(() => {
        if (inputRef.current) {
            inputRef.current.focus();
        }
    }, []);

    const handleKeyDown = (e) => {
        if (e.key === 'Escape') {
            onClose();
        } else if (e.key === 'Enter') {
            if (e.shiftKey) {
                onPrevMatch();
            } else {
                onNextMatch();
            }
        }
    };

    return (
        <div style={{
            position: 'absolute',
            top: '1rem',
            right: '1rem',
            zIndex: 100,
            display: 'flex',
            alignItems: 'center',
            gap: '0.5rem',
            background: 'var(--color-bg-primary)',
            border: '1px solid var(--color-border)',
            borderRadius: 'var(--radius-lg)',
            padding: '0.5rem',
            boxShadow: '0 4px 6px -1px rgba(0, 0, 0, 0.1), 0 2px 4px -1px rgba(0, 0, 0, 0.06)',
            width: '320px',
        }}>
            <Search size={16} style={{ color: 'var(--color-text-muted)', marginLeft: '0.25rem' }} />

            <input
                ref={inputRef}
                type="text"
                value={query}
                onChange={(e) => {
                    const val = e.target.value;
                    onQueryChange(val);
                    onSearch(val);
                }}
                onKeyDown={handleKeyDown}
                placeholder="Find in document..."
                style={{
                    flex: 1,
                    background: 'none',
                    border: 'none',
                    outline: 'none',
                    color: 'var(--color-text-primary)',
                    fontSize: '0.875rem',
                    minWidth: 0,
                }}
            />

            {query.length > 0 && (
                <span style={{ fontSize: '0.75rem', color: 'var(--color-text-muted)', minWidth: '3.5rem', textAlign: 'right' }}>
                    {matchCount > 0 ? `${currentMatchIndex + 1} of ${matchCount}` : '0 of 0'}
                </span>
            )}

            <div style={{ width: '1px', height: '16px', background: 'var(--color-border)', margin: '0 0.25rem' }} />

            <div style={{ display: 'flex', alignItems: 'center' }}>
                <button
                    onClick={onPrevMatch}
                    disabled={matchCount === 0}
                    className="btn btn-ghost btn-icon"
                    style={{ width: '24px', height: '24px', padding: 0 }}
                    title="Previous match (Shift+Enter)"
                >
                    <ChevronUp size={16} />
                </button>
                <button
                    onClick={onNextMatch}
                    disabled={matchCount === 0}
                    className="btn btn-ghost btn-icon"
                    style={{ width: '24px', height: '24px', padding: 0 }}
                    title="Next match (Enter)"
                >
                    <ChevronDown size={16} />
                </button>
            </div>

            <div style={{ width: '1px', height: '16px', background: 'var(--color-border)', margin: '0 0.25rem' }} />

            <button
                onClick={onClose}
                className="btn btn-ghost btn-icon"
                style={{ width: '24px', height: '24px', padding: 0 }}
                title="Close search (Escape)"
            >
                <X size={16} />
            </button>
        </div>
    );
}
