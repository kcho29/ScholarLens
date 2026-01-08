/**
 * LLM Service - OpenAI-compatible API client
 * Connects to local LLM (LM Studio/Ollama)
 */

const DEFAULT_ENDPOINT = 'http://127.0.0.1:1234/v1';

/**
 * Build a context-aware spoiler guard system prompt
 * @param {number} selectionPage - Current page number
 * @param {number} totalPages - Total pages in document
 * @returns {string} - System prompt
 */
function buildSpoilerGuardPrompt(selectionPage = 1, totalPages = 1) {
    const progress = Math.round((selectionPage / totalPages) * 100);
    const isEarly = selectionPage <= Math.ceil(totalPages * 0.3);
    const isMid = selectionPage > Math.ceil(totalPages * 0.3) && selectionPage <= Math.ceil(totalPages * 0.7);

    let positionDescription;
    if (isEarly) {
        positionDescription = `early in the document (page ${selectionPage} of ${totalPages}, ~${progress}% through)`;
    } else if (isMid) {
        positionDescription = `in the middle of the document (page ${selectionPage} of ${totalPages}, ~${progress}% through)`;
    } else {
        positionDescription = `later in the document (page ${selectionPage} of ${totalPages}, ~${progress}% through)`;
    }

    return `You are an academic tutor helping a researcher who is reading a paper linearly. They are currently ${positionDescription}.

You have access to the document text from the beginning up to the user's current reading position. Explain concepts, definitions, and methodology based on what has been presented so far. If they ask about results or conclusions that haven't appeared yet, let them know they'll encounter that information as they continue reading.

Write in a conversational, flowing style. Use plain prose and avoid tables, bullet points, or heavy markdown formatting. You may use bold or italics sparingly for emphasis when it helps clarity.`;
}

/**
 * Create a chat completion request
 * @param {Object} options - Request options
 * @param {string} options.endpoint - LLM API endpoint
 * @param {string} options.model - Model name
 * @param {Array} options.messages - Chat messages
 * @param {boolean} options.spoilerMode - Whether to enable spoiler protection
 * @param {string} options.context - Additional context to inject
 * @param {number} options.selectionPage - Page number of the selection (for spoiler mode)
 * @param {number} options.totalPages - Total pages in document (for spoiler mode)
 * @param {AbortSignal} options.signal - Abort signal for cancellation
 * @returns {AsyncGenerator} - Yields content chunks
 */
export async function* streamChatCompletion({
    endpoint = DEFAULT_ENDPOINT,
    model = 'local-model',
    messages,
    spoilerMode = true,
    context = '',
    selectionPage = 1,
    totalPages = 1,
    signal,
}) {
    const systemMessages = [];

    // Add spoiler guard if enabled
    if (spoilerMode) {
        systemMessages.push({
            role: 'system',
            content: buildSpoilerGuardPrompt(selectionPage, totalPages),
        });
    } else {
        systemMessages.push({
            role: 'system',
            content: 'You are a helpful academic assistant. Provide clear, comprehensive explanations and feel free to reference any part of the documents. Write in a conversational, flowing style. Use plain prose and avoid tables, bullet points, or heavy markdown formatting. You may use bold or italics sparingly for emphasis.',
        });
    }

    // Add context if provided
    if (context) {
        const contextLabel = spoilerMode
            ? 'Document text up to the current reading position:'
            : 'Relevant context from the document(s):';
        systemMessages.push({
            role: 'system',
            content: `${contextLabel}\n\n${context}`,
        });
    }

    const allMessages = [...systemMessages, ...messages];

    try {
        const response = await fetch(`${endpoint}/chat/completions`, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
            },
            body: JSON.stringify({
                model,
                messages: allMessages,
                stream: true,
                temperature: 0.7,
                max_tokens: 2048,
            }),
            signal,
        });

        if (!response.ok) {
            const error = await response.text();
            throw new Error(`LLM API error: ${response.status} - ${error}`);
        }

        const reader = response.body.getReader();
        const decoder = new TextDecoder();
        let buffer = '';

        while (true) {
            const { done, value } = await reader.read();

            if (done) break;

            buffer += decoder.decode(value, { stream: true });
            const lines = buffer.split('\n');
            buffer = lines.pop() || '';

            for (const line of lines) {
                const trimmedLine = line.trim();
                if (!trimmedLine || trimmedLine === 'data: [DONE]') continue;

                if (trimmedLine.startsWith('data: ')) {
                    try {
                        const json = JSON.parse(trimmedLine.slice(6));
                        const content = json.choices?.[0]?.delta?.content;
                        if (content) {
                            yield content;
                        }
                    } catch (e) {
                        // Skip malformed JSON
                    }
                }
            }
        }
    } catch (error) {
        if (error.name === 'AbortError') {
            return;
        }
        // Provide more descriptive error messages
        if (error.message === 'Failed to fetch' || error.name === 'TypeError') {
            throw new Error(
                `Cannot connect to LLM server at ${endpoint}. ` +
                `Please ensure:\n` +
                `• LM Studio or Ollama is running\n` +
                `• The server is listening on the configured endpoint\n` +
                `• CORS is enabled (for LM Studio: Settings → Enable CORS)`
            );
        }
        throw error;
    }
}

/**
 * Non-streaming chat completion
 * @param {Object} options - Same as streamChatCompletion
 * @returns {string} - Complete response
 */
export async function chatCompletion(options) {
    let result = '';
    for await (const chunk of streamChatCompletion(options)) {
        result += chunk;
    }
    return result;
}

/**
 * Test connection to LLM endpoint
 * @param {string} endpoint - LLM API endpoint
 * @returns {boolean} - Whether connection is successful
 */
export async function testConnection(endpoint = DEFAULT_ENDPOINT) {
    try {
        const response = await fetch(`${endpoint}/models`, {
            method: 'GET',
            headers: {
                'Content-Type': 'application/json',
            },
        });
        return response.ok;
    } catch (error) {
        return false;
    }
}
