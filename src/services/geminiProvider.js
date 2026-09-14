/**
 * Gemini Provider - Google Gemini API client
 * Uses @google/genai SDK for streaming chat completions
 */
import { GoogleGenAI } from '@google/genai';

/**
 * Stream a chat completion from Gemini API
 * @param {Object} options
 * @param {string} options.apiKey - Gemini API key
 * @param {string} options.model - Gemini model name
 * @param {Array} options.systemMessages - System message objects [{role, content}]
 * @param {Array} options.messages - Chat messages [{role, content}]
 * @param {string} options.imageUrl - Optional base64 image URL
 * @param {AbortSignal} options.signal - Abort signal
 * @yields {string} Content chunks
 */
export async function* streamGeminiCompletion({
    apiKey,
    model = 'gemini-2.5-flash',
    systemMessages = [],
    messages = [],
    imageUrl = null,
    signal,
}) {
    if (!apiKey) {
        throw new Error('Gemini API key is required. Please configure it in Settings → LLM Configuration.');
    }

    const ai = new GoogleGenAI({ apiKey });

    // Combine system messages into a single system instruction
    const systemInstruction = systemMessages
        .map(m => m.content)
        .join('\n\n');

    // Convert messages to Gemini format
    // Gemini uses 'user'/'model' roles and parts array
    const contents = messages.map(m => ({
        role: m.role === 'assistant' ? 'model' : 'user',
        parts: buildParts(m.content, m.role === 'user' ? imageUrl : null),
    }));

    try {
        const payloadToLog = {
            model,
            contents,
            config: {
                systemInstruction: systemInstruction || undefined,
                temperature: 0.7,
                maxOutputTokens: 2048,
            }
        };
        if (import.meta.env.DEV) {
            fetch('/api/log', {
                method: 'POST',
                body: JSON.stringify(payloadToLog, null, 2),
            }).catch(e => console.error('Failed to log Gemini call', e));
        }

        const response = await ai.models.generateContentStream(payloadToLog);

        // Check for abort before and during streaming
        if (signal?.aborted) return;

        for await (const chunk of response) {
            if (signal?.aborted) return;
            const text = chunk.text;
            if (text) {
                yield text;
            }
        }
    } catch (error) {
        if (signal?.aborted || error.name === 'AbortError') {
            return;
        }

        // Provide helpful error messages
        if (error.message?.includes('API_KEY_INVALID') || error.status === 400) {
            throw new Error(
                'Invalid Gemini API key. Please check your API key in Settings → LLM Configuration.'
            );
        }
        if (error.message?.includes('PERMISSION_DENIED') || error.status === 403) {
            throw new Error(
                'Gemini API permission denied. Please ensure your API key has the correct permissions.'
            );
        }
        if (error.message?.includes('RESOURCE_EXHAUSTED') || error.status === 429) {
            throw new Error(
                'Gemini API rate limit reached. Please wait a moment and try again.'
            );
        }
        throw new Error(`Gemini API error: ${error.message}`);
    }
}

/**
 * Build parts array for a message
 * @param {string} text - Message text
 * @param {string|null} imageUrl - Optional base64 image data URL
 * @returns {Array} Parts array
 */
function buildParts(text, imageUrl) {
    const parts = [];

    if (imageUrl) {
        // Parse base64 data URL: data:image/png;base64,<data>
        const match = imageUrl.match(/^data:(.+?);base64,(.+)$/);
        if (match) {
            parts.push({
                inlineData: {
                    mimeType: match[1],
                    data: match[2],
                },
            });
        }
    }

    parts.push({ text });
    return parts;
}

/**
 * Test connection to Gemini API
 * @param {string} apiKey - Gemini API key
 * @param {string} model - Model to test
 * @returns {boolean} Whether connection is successful
 */
export async function testGeminiConnection(apiKey, model = 'gemini-2.5-flash') {
    if (!apiKey) return false;

    try {
        const ai = new GoogleGenAI({ apiKey });
        const response = await ai.models.generateContent({
            model,
            contents: 'Hi',
            config: { maxOutputTokens: 5 },
        });
        return !!response.text;
    } catch (error) {
        console.error('Gemini connection test failed:', error);
        return false;
    }
}
