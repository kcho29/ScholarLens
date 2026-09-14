/**
 * PPTX Parser Service
 * Extracts slides, text content, and images from .pptx files
 * PPTX files are ZIP archives containing XML and media
 */
import JSZip from 'jszip';

/**
 * Parse a PPTX blob and extract slide content including images
 * @param {Blob} blob - The PPTX file blob
 * @returns {Promise<{ slides: Array, fullText: string, numSlides: number }>}
 */
export async function parsePPTX(blob) {
    const zip = await JSZip.loadAsync(blob);

    // Extract all media files first (images, etc.)
    const mediaFiles = {};
    const mediaEntries = Object.keys(zip.files).filter(name => name.startsWith('ppt/media/'));

    for (const mediaPath of mediaEntries) {
        try {
            const mediaBlob = await zip.file(mediaPath).async('blob');
            const mediaName = mediaPath.split('/').pop();
            // Create object URL for the image
            mediaFiles[mediaName] = URL.createObjectURL(mediaBlob);
        } catch (e) {
            console.warn('Failed to extract media:', mediaPath, e);
        }
    }

    // Find all slide files
    const slideFiles = Object.keys(zip.files)
        .filter(name => name.match(/^ppt\/slides\/slide\d+\.xml$/))
        .sort((a, b) => {
            const numA = parseInt(a.match(/slide(\d+)/)[1], 10);
            const numB = parseInt(b.match(/slide(\d+)/)[1], 10);
            return numA - numB;
        });

    const slides = [];
    let fullText = '';

    for (let i = 0; i < slideFiles.length; i++) {
        const slideFile = slideFiles[i];
        const slideNum = i + 1;

        try {
            const xmlContent = await zip.file(slideFile).async('string');
            const { text, imageRefs } = extractContentFromSlideXML(xmlContent);

            // Parse slide relationships to get actual image paths
            const relsFile = `ppt/slides/_rels/slide${slideNum}.xml.rels`;
            const slideImages = [];

            if (zip.file(relsFile)) {
                const relsXml = await zip.file(relsFile).async('string');
                const imageRelations = parseSlideRelationships(relsXml, imageRefs);

                for (const imgRef of imageRelations) {
                    const mediaName = imgRef.target.split('/').pop();
                    if (mediaFiles[mediaName]) {
                        slideImages.push({
                            id: imgRef.id,
                            url: mediaFiles[mediaName],
                            name: mediaName,
                        });
                    }
                }
            }

            // Try to get slide notes
            const notesFile = `ppt/notesSlides/notesSlide${slideNum}.xml`;
            let notes = '';
            if (zip.file(notesFile)) {
                const notesXml = await zip.file(notesFile).async('string');
                notes = extractTextFromSlideXML(notesXml);
            }

            slides.push({
                slideNum,
                text,
                notes,
                images: slideImages,
            });

            fullText += `[Slide ${slideNum}]\n${text}\n\n`;
            if (notes) {
                fullText += `[Notes]\n${notes}\n\n`;
            }
        } catch (error) {
            console.error(`Error parsing slide ${slideNum}:`, error);
            slides.push({
                slideNum,
                text: `Error loading slide ${slideNum}`,
                notes: '',
                images: [],
            });
        }
    }

    return {
        slides,
        fullText: fullText.trim(),
        numSlides: slides.length,
        mediaFiles, // Return for cleanup later
    };
}

/**
 * Extract text and image references from slide XML
 */
function extractContentFromSlideXML(xml) {
    const parser = new DOMParser();
    const doc = parser.parseFromString(xml, 'application/xml');

    // Extract text
    const textElements = doc.getElementsByTagName('a:t');
    const textParts = [];
    let lastParagraph = null;

    for (let i = 0; i < textElements.length; i++) {
        const el = textElements[i];
        const text = el.textContent;

        let currentParagraph = el.parentElement;
        while (currentParagraph && currentParagraph.localName !== 'p') {
            currentParagraph = currentParagraph.parentElement;
        }

        if (currentParagraph !== lastParagraph && textParts.length > 0) {
            textParts.push('\n');
        }
        lastParagraph = currentParagraph;

        if (text && text.trim()) {
            textParts.push(text);
        }
    }

    // Extract image references (r:embed attributes in blip elements)
    const imageRefs = [];
    const blipElements = doc.getElementsByTagName('a:blip');
    for (let i = 0; i < blipElements.length; i++) {
        const embed = blipElements[i].getAttribute('r:embed');
        if (embed) {
            imageRefs.push(embed);
        }
    }

    return {
        text: textParts.join(' ').replace(/\s+/g, ' ').trim(),
        imageRefs,
    };
}

/**
 * Extract just text from slide XML (for notes)
 */
function extractTextFromSlideXML(xml) {
    const { text } = extractContentFromSlideXML(xml);
    return text;
}

/**
 * Parse slide relationships to resolve image references
 */
function parseSlideRelationships(xml, imageRefs) {
    const parser = new DOMParser();
    const doc = parser.parseFromString(xml, 'application/xml');

    const relationships = doc.getElementsByTagName('Relationship');
    const imageRelations = [];

    for (let i = 0; i < relationships.length; i++) {
        const rel = relationships[i];
        const id = rel.getAttribute('Id');
        const target = rel.getAttribute('Target');
        const type = rel.getAttribute('Type');

        if (imageRefs.includes(id) && type?.includes('image')) {
            imageRelations.push({ id, target });
        }
    }

    return imageRelations;
}

/**
 * Clean up media object URLs when done
 */
export function cleanupPPTXMedia(mediaFiles) {
    if (mediaFiles) {
        Object.values(mediaFiles).forEach(url => {
            try {
                URL.revokeObjectURL(url);
            } catch (e) {
                // Ignore
            }
        });
    }
}
