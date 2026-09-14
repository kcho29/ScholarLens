/**
 * SlideshowViewer - Displays PPTX slides with images
 */
import { useState, useEffect, useCallback, useRef } from 'react';
import { ChevronLeft, ChevronRight, Presentation, Maximize2 } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';
import { parsePPTX, cleanupPPTXMedia } from '../../services/pptxParser';
import html2canvas from 'html2canvas';

export default function SlideshowViewer() {
    const { state, actions } = useApp();
    const [slides, setSlides] = useState([]);
    const [currentSlide, setCurrentSlide] = useState(1);
    const [loading, setLoading] = useState(true);
    const [error, setError] = useState(null);
    const [mediaFiles, setMediaFiles] = useState(null);
    const slideRef = useRef(null);

    const activeDoc = state.activeDocId ? state.documents[state.activeDocId] : null;

    // Parse PPTX when document changes
    useEffect(() => {
        let isMounted = true;

        async function loadSlides() {
            if (!activeDoc?.blob) return;

            setLoading(true);
            setError(null);
            setCurrentSlide(1);

            // Cleanup previous media
            if (mediaFiles) {
                cleanupPPTXMedia(mediaFiles);
            }

            try {
                const result = await parsePPTX(activeDoc.blob);

                if (!isMounted) return;

                setSlides(result.slides);
                setMediaFiles(result.mediaFiles);

                // Store text content for chat
                if (state.activeDocId) {
                    actions.setTextContent(state.activeDocId, {
                        fullText: result.fullText,
                        pages: result.slides.map(s => ({
                            pageNum: s.slideNum,
                            text: s.text,
                            images: s.images, // Store image refs for LLM
                        })),
                    });
                }
            } catch (err) {
                console.error('Failed to parse PPTX:', err);
                if (isMounted) {
                    setError('Failed to load presentation');
                }
            } finally {
                if (isMounted) {
                    setLoading(false);
                }
            }
        }

        loadSlides();

        return () => {
            isMounted = false;
        };
    }, [activeDoc?.id, activeDoc?.blob, state.activeDocId, actions]);

    // Cleanup media on unmount
    useEffect(() => {
        return () => {
            if (mediaFiles) {
                cleanupPPTXMedia(mediaFiles);
            }
        };
    }, [mediaFiles]);

    // Navigation
    const goToPreviousSlide = useCallback(() => {
        setCurrentSlide(s => Math.max(1, s - 1));
    }, []);

    const goToNextSlide = useCallback(() => {
        setCurrentSlide(s => Math.min(slides.length, s + 1));
    }, [slides.length]);

    // Keyboard navigation
    useEffect(() => {
        const handleKeyDown = (e) => {
            if (['INPUT', 'TEXTAREA'].includes(e.target.tagName)) return;

            if (e.key === 'ArrowLeft') {
                goToPreviousSlide();
            } else if (e.key === 'ArrowRight') {
                goToNextSlide();
            } else if (e.key === 'Escape' && state.isFullscreen) {
                actions.toggleFullscreen(false);
            }
        };

        window.addEventListener('keydown', handleKeyDown);
        return () => window.removeEventListener('keydown', handleKeyDown);
    }, [goToPreviousSlide, goToNextSlide, state.isFullscreen, actions]);

    // Capture slide as image for LLM context
    const captureSlideAsImage = useCallback(async () => {
        if (!slideRef.current) return null;

        try {
            const canvas = await html2canvas(slideRef.current, {
                backgroundColor: '#1a1a2e',
                scale: 1,
            });
            return canvas.toDataURL('image/png');
        } catch (err) {
            console.error('Failed to capture slide:', err);
            return null;
        }
    }, []);

    // Expose capture function via context or store
    useEffect(() => {
        if (state.activeDocId && slides.length > 0) {
            // Store the capture function reference for the chat components to use
            window.__captureCurrentSlide = captureSlideAsImage;
            window.__currentSlideNum = currentSlide;
        }

        return () => {
            delete window.__captureCurrentSlide;
            delete window.__currentSlideNum;
        };
    }, [captureSlideAsImage, currentSlide, state.activeDocId, slides.length]);

    const currentSlideData = slides[currentSlide - 1];

    if (!activeDoc) {
        return (
            <main className="reader-main">
                <div className="empty-state">
                    <div className="empty-state-icon">
                        <Presentation size={28} />
                    </div>
                    <h3 className="empty-state-title">Select a Presentation</h3>
                    <p className="empty-state-text">Choose a PPTX file from the sidebar</p>
                </div>
            </main>
        );
    }

    if (loading) {
        return (
            <main className="reader-main">
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'center', height: '100%' }}>
                    <div className="loading-spinner" />
                </div>
            </main>
        );
    }

    if (error) {
        return (
            <main className="reader-main">
                <div className="empty-state">
                    <div className="empty-state-icon" style={{ color: 'var(--color-error)' }}>
                        <Presentation size={28} />
                    </div>
                    <h3 className="empty-state-title">Error</h3>
                    <p className="empty-state-text">{error}</p>
                </div>
            </main>
        );
    }

    return (
        <main className="reader-main">
            {!state.isFullscreen && (
                <div className="reader-toolbar">
                    <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                        <button
                            onClick={goToPreviousSlide}
                            disabled={currentSlide <= 1}
                            className="btn btn-ghost btn-icon"
                            title="Previous slide (Left Arrow)"
                        >
                            <ChevronLeft size={18} />
                        </button>
                        <span style={{ fontSize: '0.875rem', color: 'var(--color-text-secondary)', minWidth: '8rem', textAlign: 'center' }}>
                            Slide {currentSlide} of {slides.length}
                        </span>
                        <button
                            onClick={goToNextSlide}
                            disabled={currentSlide >= slides.length}
                            className="btn btn-ghost btn-icon"
                            title="Next slide (Right Arrow)"
                        >
                            <ChevronRight size={18} />
                        </button>
                    </div>

                    <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
                        <button
                            onClick={() => actions.toggleFullscreen(true)}
                            className="btn btn-ghost btn-icon"
                            title="Enter Fullscreen"
                        >
                            <Maximize2 size={18} />
                        </button>
                    </div>
                </div>
            )}

            <div className="reader-content" style={{ padding: state.isFullscreen ? '1rem' : '2rem', display: 'flex', flexDirection: 'column', alignItems: 'center' }}>
                {/* Slide Container */}
                <div
                    ref={slideRef}
                    className="slide-container"
                    style={{
                        background: 'linear-gradient(135deg, #1e1e3f 0%, #2d2d5a 100%)',
                        borderRadius: 'var(--radius-lg)',
                        border: '1px solid var(--color-border)',
                        padding: '2.5rem',
                        width: '100%',
                        maxWidth: state.isFullscreen ? '1200px' : '900px',
                        aspectRatio: '16 / 9',
                        boxShadow: 'var(--shadow-lg)',
                        display: 'flex',
                        flexDirection: 'column',
                        overflow: 'hidden',
                        position: 'relative',
                    }}
                >
                    {currentSlideData ? (
                        <>
                            {/* Slide Images */}
                            {currentSlideData.images && currentSlideData.images.length > 0 && (
                                <div
                                    className="slide-images"
                                    style={{
                                        display: 'flex',
                                        gap: '1rem',
                                        marginBottom: '1.5rem',
                                        flexWrap: 'wrap',
                                        justifyContent: 'center',
                                    }}
                                >
                                    {currentSlideData.images.map((img, idx) => (
                                        <img
                                            key={img.id || idx}
                                            src={img.url}
                                            alt={`Slide ${currentSlide} image ${idx + 1}`}
                                            style={{
                                                maxWidth: currentSlideData.images.length === 1 ? '80%' : '45%',
                                                maxHeight: '300px',
                                                objectFit: 'contain',
                                                borderRadius: 'var(--radius-sm)',
                                                boxShadow: '0 4px 12px rgba(0,0,0,0.3)',
                                            }}
                                        />
                                    ))}
                                </div>
                            )}

                            {/* Slide Text */}
                            <div
                                className="slide-content"
                                style={{
                                    flex: 1,
                                    fontSize: state.isFullscreen ? '1.5rem' : '1.25rem',
                                    lineHeight: '1.8',
                                    color: 'var(--color-text-primary)',
                                    whiteSpace: 'pre-wrap',
                                    textAlign: 'center',
                                    display: 'flex',
                                    flexDirection: 'column',
                                    justifyContent: 'center',
                                }}
                            >
                                {currentSlideData.text || (currentSlideData.images?.length > 0 ? '' : '(Empty slide)')}
                            </div>

                            {/* Slide Number Badge */}
                            <div
                                style={{
                                    position: 'absolute',
                                    bottom: '1rem',
                                    right: '1rem',
                                    background: 'rgba(0,0,0,0.5)',
                                    padding: '0.25rem 0.75rem',
                                    borderRadius: '9999px',
                                    fontSize: '0.75rem',
                                    color: 'var(--color-text-muted)',
                                }}
                            >
                                {currentSlide} / {slides.length}
                            </div>
                        </>
                    ) : (
                        <div style={{ color: 'var(--color-text-muted)', textAlign: 'center', flex: 1, display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
                            No slide content
                        </div>
                    )}
                </div>

                {/* Speaker Notes (if any) */}
                {currentSlideData?.notes && !state.isFullscreen && (
                    <div
                        style={{
                            marginTop: '1rem',
                            padding: '1rem',
                            background: 'var(--color-bg-tertiary)',
                            borderRadius: 'var(--radius-md)',
                            border: '1px solid var(--color-border)',
                            maxWidth: '900px',
                            width: '100%',
                        }}
                    >
                        <div style={{ fontSize: '0.75rem', color: 'var(--color-text-muted)', marginBottom: '0.5rem', fontWeight: 600 }}>
                            SPEAKER NOTES
                        </div>
                        <div style={{ fontSize: '0.875rem', color: 'var(--color-text-secondary)', lineHeight: 1.6 }}>
                            {currentSlideData.notes}
                        </div>
                    </div>
                )}

                {/* Slide Thumbnail Strip */}
                {!state.isFullscreen && (
                    <div
                        className="slide-strip"
                        style={{
                            display: 'flex',
                            gap: '0.5rem',
                            marginTop: '1.5rem',
                            justifyContent: 'center',
                            flexWrap: 'wrap',
                            maxWidth: '100%',
                            padding: '0.5rem',
                        }}
                    >
                        {slides.map((slide) => (
                            <button
                                key={slide.slideNum}
                                onClick={() => setCurrentSlide(slide.slideNum)}
                                style={{
                                    width: '80px',
                                    height: '50px',
                                    borderRadius: 'var(--radius-sm)',
                                    border: currentSlide === slide.slideNum
                                        ? '2px solid var(--color-accent)'
                                        : '1px solid var(--color-border)',
                                    background: currentSlide === slide.slideNum
                                        ? 'rgba(99, 102, 241, 0.15)'
                                        : 'linear-gradient(135deg, #1e1e3f 0%, #2d2d5a 100%)',
                                    cursor: 'pointer',
                                    display: 'flex',
                                    alignItems: 'center',
                                    justifyContent: 'center',
                                    fontSize: '0.75rem',
                                    color: 'var(--color-text-secondary)',
                                    transition: 'all 0.2s ease',
                                    overflow: 'hidden',
                                    position: 'relative',
                                }}
                            >
                                {/* Show thumbnail image if available */}
                                {slide.images?.[0] ? (
                                    <img
                                        src={slide.images[0].url}
                                        alt=""
                                        style={{
                                            width: '100%',
                                            height: '100%',
                                            objectFit: 'cover',
                                            opacity: 0.7,
                                        }}
                                    />
                                ) : null}
                                <span style={{
                                    position: 'absolute',
                                    background: 'rgba(0,0,0,0.6)',
                                    padding: '0.1rem 0.3rem',
                                    borderRadius: '2px',
                                    fontSize: '0.625rem',
                                }}>
                                    {slide.slideNum}
                                </span>
                            </button>
                        ))}
                    </div>
                )}
            </div>
        </main>
    );
}
