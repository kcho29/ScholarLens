/**
 * TextBoxOverlay - Renders draggable, free-floating text boxes on top of the PDF page.
 */
import { useState, useRef, useEffect } from 'react';
import { X } from 'lucide-react';

export default function TextBoxOverlay({
    textboxes,
    onMoveTextBox,
    onUpdateTextBox,
    onDeleteTextBox
}) {
    if (!textboxes || textboxes.length === 0) return null;

    return (
        <div className="textbox-layer" style={{ position: 'absolute', top: 0, left: 0, width: '100%', height: '100%', pointerEvents: 'none', zIndex: 20 }}>
            {textboxes.map((box) => (
                <TextBox
                    key={box.id}
                    box={box}
                    onMove={(x, y) => onMoveTextBox(box.id, x, y)}
                    onUpdate={(note) => onUpdateTextBox(box.id, note)}
                    onDelete={() => onDeleteTextBox(box.id)}
                />
            ))}
        </div>
    );
}

function TextBox({ box, onMove, onUpdate, onDelete }) {
    const [isDragging, setIsDragging] = useState(false);
    const [note, setNote] = useState(box.note || '');
    const [isEditing, setIsEditing] = useState(!box.note); // Auto-focus if empty

    const boxRef = useRef(null);
    const startPos = useRef({ x: 0, y: 0 });
    const currentPos = useRef({ x: box.position.x, y: box.position.y });

    // Handle dragging
    const handleMouseDown = (e) => {
        // Only drag from the header area, not the textarea
        if (e.target.tagName.toLowerCase() === 'textarea' || e.target.closest('.textbox-actions')) return;

        e.stopPropagation();
        setIsDragging(true);
        startPos.current = {
            x: e.clientX,
            y: e.clientY
        };
    };

    useEffect(() => {
        const handleMouseMove = (e) => {
            if (!isDragging || !boxRef.current) return;

            const dx = e.clientX - startPos.current.x;
            const dy = e.clientY - startPos.current.y;

            // Update start pos for next move
            startPos.current = { x: e.clientX, y: e.clientY };

            // Calculate new position as percentages
            // We need the parent dimensions to convert pixels to percentages
            const parentRect = boxRef.current.parentElement.getBoundingClientRect();

            let newX = currentPos.current.x + (dx / parentRect.width) * 100;
            let newY = currentPos.current.y + (dy / parentRect.height) * 100;

            // Constrain
            newX = Math.max(0, Math.min(newX, 90)); // Assuming max width 10%
            newY = Math.max(0, Math.min(newY, 95));

            currentPos.current = { x: newX, y: newY };

            // Physically move the element for smooth dragging before react state updates
            boxRef.current.style.left = `${newX}%`;
            boxRef.current.style.top = `${newY}%`;
        };

        const handleMouseUp = () => {
            if (isDragging) {
                setIsDragging(false);
                // Commit the final position to state
                onMove(currentPos.current.x, currentPos.current.y);
            }
        };

        if (isDragging) {
            window.addEventListener('mousemove', handleMouseMove);
            window.addEventListener('mouseup', handleMouseUp);
        }

        return () => {
            window.removeEventListener('mousemove', handleMouseMove);
            window.removeEventListener('mouseup', handleMouseUp);
        };
    }, [isDragging, onMove]);

    // Focus input on edit
    useEffect(() => {
        if (isEditing && boxRef.current) {
            const textarea = boxRef.current.querySelector('textarea');
            if (textarea) textarea.focus();
        }
    }, [isEditing]);

    const handleSave = () => {
        if (!note.trim()) {
            onDelete(); // Delete if empty
        } else {
            onUpdate(note);
            setIsEditing(false);
        }
    };

    return (
        <div
            ref={boxRef}
            style={{
                position: 'absolute',
                top: `${box.position.y}%`,
                left: `${box.position.x}%`,
                width: '200px',
                minHeight: '60px',
                backgroundColor: 'var(--color-bg-secondary)',
                border: '1px solid var(--color-accent)',
                borderRadius: '6px',
                boxShadow: '0 4px 12px rgba(0,0,0,0.15)',
                pointerEvents: 'auto',
                display: 'flex',
                flexDirection: 'column',
                opacity: isDragging ? 0.8 : 1,
                transform: isDragging ? 'scale(1.02)' : 'scale(1)',
                transition: 'transform 0.1s ease, box-shadow 0.2s ease',
                zIndex: isDragging ? 21 : 20,
            }}
            onMouseDown={handleMouseDown}
        >
            {/* Draggable Header */}
            <div
                style={{
                    height: '16px',
                    background: 'var(--color-accent)',
                    borderTopLeftRadius: '5px',
                    borderTopRightRadius: '5px',
                    cursor: 'grab',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'flex-end',
                    padding: '0 4px',
                }}
            >
                <div
                    className="textbox-actions"
                    onClick={(e) => { e.stopPropagation(); onDelete(); }}
                    style={{ cursor: 'pointer', display: 'flex', alignItems: 'center' }}
                >
                    <X size={12} style={{ color: '#fff' }} />
                </div>
            </div>

            <div style={{ padding: '8px', flex: 1, display: 'flex', flexDirection: 'column' }}>
                {isEditing ? (
                    <textarea
                        value={note}
                        onChange={(e) => setNote(e.target.value)}
                        onBlur={handleSave}
                        onKeyDown={(e) => {
                            // Stop event propagation so it doesn't trigger global shortcuts
                            e.stopPropagation();
                            if (e.key === 'Escape') {
                                setNote(box.note || '');
                                setIsEditing(false);
                            } else if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) {
                                handleSave();
                            }
                        }}
                        style={{
                            width: '100%',
                            minHeight: '60px',
                            border: 'none',
                            background: 'transparent',
                            color: 'var(--color-text-primary)',
                            fontSize: '0.875rem',
                            resize: 'vertical',
                            outline: 'none',
                            fontFamily: 'inherit',
                            padding: 0,
                            lineHeight: 1.4,
                        }}
                        placeholder="Type note here..."
                    />
                ) : (
                    <div
                        onClick={(e) => { e.stopPropagation(); setIsEditing(true); }}
                        style={{
                            width: '100%',
                            color: 'var(--color-text-primary)',
                            fontSize: '0.875rem',
                            lineHeight: 1.4,
                            cursor: 'text',
                            whiteSpace: 'pre-wrap',
                            wordBreak: 'break-word',
                        }}
                    >
                        {note}
                    </div>
                )}
            </div>
        </div>
    );
}
