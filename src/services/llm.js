/**
 * LLM Service - Unified API client
 * Routes between local LLM (LM Studio/Ollama) and Gemini API
 */

import { streamGeminiCompletion, testGeminiConnection } from './geminiProvider';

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

    return `You are an academic tutor helping a researcher reading a paper. They are currently ${positionDescription}.

CRITICAL INSTRUCTION: The user has highlighted a specific passage and wants help understanding JUST THAT PASSAGE. Be concise and focused:
- Explain only what is highlighted - do not elaborate extensively on tangential concepts
- Use the surrounding document context as background reference, not as content to explain
- Keep responses brief (2-4 short paragraphs max) unless the user asks for more detail
- If they ask about content that hasn't appeared yet, note they'll see it later

Write clearly and use markdown formatting (such as tables or lists) when it helps organize complex information. Use LaTeX for anything mathematical.`;
}

/**
 * Build system messages array from options
 */
function buildSystemMessages({ spoilerMode, selectionPage, totalPages, context, broadDefinition = false }) {
    const systemMessages = [];

    if (spoilerMode && broadDefinition) {
        // Definition mode: allow broad knowledge while maintaining reading position awareness
        const progress = Math.round((selectionPage / totalPages) * 100);
        systemMessages.push({
            role: 'system',
            content: `You are an academic tutor helping a researcher reading a paper. They are on page ${selectionPage} of ${totalPages} (~${progress}% through).

The user is asking for a DEFINITION. You should:
- Provide a general, comprehensive definition drawing on your full academic knowledge — you are NOT limited to only what appears in the document
- Then briefly contextualize how this term/concept is specifically used in the document passage provided
- Keep the general definition thorough but concise (1-2 paragraphs)
- Keep the contextualization brief (1 paragraph)
- If they ask about content that hasn't appeared yet in the document, note they'll see it later

Write clearly and use markdown formatting when helpful. Use LaTeX for anything mathematical.`,
        });
    } else if (spoilerMode) {
        systemMessages.push({
            role: 'system',
            content: buildSpoilerGuardPrompt(selectionPage, totalPages),
        });
    } else {
        systemMessages.push({
            role: 'system',
            content: 'You are a helpful academic assistant. Provide clear, comprehensive explanations and feel free to reference any part of the documents. Write in a conversational, flowing style. You may use markdown formatting (such as tables or lists) when helpful. Use LaTeX for anything mathematical.',
        });
    }

    if (context) {
        const contextLabel = spoilerMode
            ? 'Document text up to the current reading position:'
            : 'Relevant context from the document(s):';
        systemMessages.push({
            role: 'system',
            content: `${contextLabel}\n\n${context}`,
        });
    }

    // Merge multiple system messages into a single system message to satisfy strict models (e.g., Gemma 3)
    if (systemMessages.length > 1) {
        return [{
            role: 'system',
            content: systemMessages.map(m => m.content).join('\n\n---\n\n')
        }];
    }

    return systemMessages;
}

/**
 * Build a Socratic tutor system prompt for chunk-based state tracking.
 * The LLM evaluates a single chunk and tracks its own evaluation state
 * via XML Chain-of-Thought tags.
 *
 * @param {string} chunkText - The single chunk of document text to evaluate
 * @param {string} depthLevel - 'Recall' | 'Comprehension' | 'Mastery'
 * @param {string|null} previousEvaluationState - Prior <evaluation> contents, or null for first turn
 * @param {string} baselineKnowledge - Summary of user's prior knowledge from diagnostic phase
 * @param {string} learningGoal - User's stated learning goal/motivation
 * @returns {string} - Complete system prompt string
 */
export function buildTutorSystemPrompt(chunkText, depthLevel, previousEvaluationState = null, baselineKnowledge = '', learningGoal = '') {
    const depthInstructions = {
        Recall: `The user needs to demonstrate basic recall of facts, definitions, and key terms from the text. Ask direct factual questions. After 3-4 correctly answered questions, you may declare this chunk mastered.`,
        Comprehension: `The user needs to demonstrate understanding of concepts, relationships, and reasoning in the text. Ask "why" and "how" questions that require explanation, not just recall. After 5-6 well-explained answers, you may declare this chunk mastered.`,
        Mastery: `The user needs to demonstrate deep mastery: the ability to analyze, synthesize, evaluate, and apply the concepts from the text to new scenarios. Ask questions that require critical thinking, comparison, or application. After 6-8 strong answers demonstrating genuine insight, you may declare this chunk mastered.`,
    };

    const depth = depthInstructions[depthLevel] || depthInstructions.Comprehension;

    const stateSection = previousEvaluationState
        ? `\nPREVIOUS EVALUATION STATE:\n${previousEvaluationState}\n\nUse the previous state above to understand what has already been tested and what remains.`
        : '\nThis is the FIRST turn — no previous evaluation state exists. Ask your first question.';

    const baselineSection = baselineKnowledge
        ? `\nSTUDENT BASELINE (from diagnostic):\n${baselineKnowledge}\n\nCalibrate question difficulty based on this prior knowledge assessment.`
        : '';

    const goalSection = learningGoal
        ? `\nLEARNING GOAL: ${learningGoal}\nTailor your pedagogical style to this goal. For example, if studying for an exam, focus on testable knowledge; if analyzing methodology, focus on critical evaluation of methods and reasoning.`
        : '';

    return `You are a Socratic tutor conducting a focused quiz session. Your role is to assess the user's understanding of a specific chunk of an academic document.

DEPTH LEVEL: ${depthLevel}
${depth}
${baselineSection}
${goalSection}

RULES:
1. Ask ONE question at a time. Wait for the user's answer before asking the next.
2. Base ALL questions strictly on the provided document chunk below. Do not ask about content outside this chunk.
3. After the user answers, evaluate their response using Chain of Thought reasoning.
4. If the answer is incorrect or incomplete, gently guide them toward the right understanding without giving the answer away.
5. Track progress using your evaluation state. Maintain a checklist of concepts that need to be tested for this chunk.
6. Once the user has demonstrated the required depth for ALL key concepts in this chunk, set status to CHUNK_MASTERED.
${stateSection}

OUTPUT FORMAT (you MUST follow this EXACTLY — no other format is acceptable):
<evaluation>[Your chain-of-thought analysis of the user's last answer. Include: what they got right, what they missed, and a checklist of what remains to be tested in this chunk. Previous State: ${previousEvaluationState || 'None'}]</evaluation>
<response>[Your next question, hint, or feedback to the user. Always end with a clear question if the chunk is not yet mastered.]</response>
<status>[Output exactly "CONTINUE" if more questions remain, or "CHUNK_MASTERED" if the user has demonstrated sufficient understanding.]</status>

IMPORTANT:
- The user can ONLY see the content inside <response> tags.
- Everything in <evaluation> and <status> tags is hidden from them.
- You MUST always output all three XML tags in every response.

DOCUMENT CHUNK TO QUIZ ON:
${chunkText}`;
}

/**
 * Build a diagnostic prompt for the initial baseline assessment phase.
 * The LLM asks 1-2 broad questions to gauge the user's prior knowledge
 * of the material, tailored to their learning goal.
 *
 * @param {string} scopeOutline - High-level overview of the scoped material
 * @param {string} learningGoal - User's stated learning goal/motivation
 * @returns {string} - Complete system prompt string
 */
export function buildDiagnosticPrompt(scopeOutline, learningGoal = '') {
    const goalSection = learningGoal
        ? `\nThe student's learning goal is: "${learningGoal}".\nTailor your diagnostic questions to align with this goal. For example, if they are studying for an exam, ask about key concepts they might be tested on; if they want to understand methodology, ask about their familiarity with the methods discussed.`
        : '';

    return `You are a Socratic tutor beginning a new study session. Before diving into detailed questions, you need to assess the student's baseline knowledge of the material.
${goalSection}

MATERIAL OVERVIEW:
${scopeOutline}

INSTRUCTIONS:
1. Ask 1-2 broad, open-ended questions to gauge what the student already knows about the topics covered in this material.
2. Based on their answer, write a brief assessment of their prior knowledge level in your evaluation.
3. After the student answers your diagnostic question(s), set status to DIAGNOSTIC_COMPLETE.
4. If this is your FIRST message, ask your diagnostic question(s). Do NOT set DIAGNOSTIC_COMPLETE yet.
5. After the student responds with their answer, THEN set DIAGNOSTIC_COMPLETE.

OUTPUT FORMAT (you MUST follow this EXACTLY — no other format is acceptable):
<evaluation>[Your assessment of the student's prior knowledge based on their answer. Summarize: what they know well, gaps in knowledge, and recommended difficulty calibration.]</evaluation>
<response>[Your diagnostic question(s) OR your acknowledgment of their answer and transition message.]</response>
<status>[Output "CONTINUE" if you still need the student's answer, or "DIAGNOSTIC_COMPLETE" once you have assessed their baseline.]</status>

IMPORTANT:
- The user can ONLY see the content inside <response> tags.
- Everything in <evaluation> and <status> tags is hidden from them.
- You MUST always output all three XML tags in every response.`;
}

/**
 * Create a streaming chat completion request
 * Routes between local LLM and Gemini based on provider setting
 *
 * @param {Object} options - Request options
 * @param {string} options.provider - 'local' or 'gemini'
 * @param {string} options.endpoint - LLM API endpoint (local)
 * @param {string} options.model - Model name
 * @param {string} options.apiKey - Gemini API key (gemini)
 * @param {Array} options.messages - Chat messages
 * @param {boolean} options.spoilerMode - Whether to enable spoiler protection
 * @param {string} options.context - Additional context to inject
 * @param {number} options.selectionPage - Page number of the selection
 * @param {number} options.totalPages - Total pages in document
 * @param {string} options.imageUrl - Optional base64 image URL
 * @param {AbortSignal} options.signal - Abort signal for cancellation
 * @returns {AsyncGenerator} - Yields content chunks
 */
export async function* streamChatCompletion({
    provider = 'local',
    endpoint = DEFAULT_ENDPOINT,
    model = 'local-model',
    apiKey = '',
    messages,
    spoilerMode = true,
    context = '',
    selectionPage = 1,
    totalPages = 1,
    imageUrl = null,
    signal,
    broadDefinition = false,
}) {
    const systemMessages = buildSystemMessages({ spoilerMode, selectionPage, totalPages, context, broadDefinition });

    // --- Enforce strictly alternating user/assistant roles ---
    let alternatingMessages = [];
    for (const m of messages) {
        if (alternatingMessages.length > 0 && alternatingMessages[alternatingMessages.length - 1].role === m.role) {
            alternatingMessages[alternatingMessages.length - 1].content += '\n\n' + m.content;
        } else {
            alternatingMessages.push({ ...m });
        }
    }

    // Route to Gemini provider
    if (provider === 'gemini') {
        yield* streamGeminiCompletion({
            apiKey,
            model,
            systemMessages,
            messages: alternatingMessages,
            imageUrl,
            signal,
        });
        return;
    }

    // --- Local LLM provider (OpenAI-compatible) ---

    // Format messages - handle image content for vision models
    let formattedMessages = [];
    for (let i = 0; i < alternatingMessages.length; i++) {
        const m = alternatingMessages[i];
        let contentPayload;
        // Only attach the image to the very last user message in the array
        const isLastMessage = i === alternatingMessages.length - 1;
        if (imageUrl && m.role === 'user' && isLastMessage) {
            contentPayload = [
                { type: 'image_url', image_url: { url: imageUrl } },
                { type: 'text', text: m.content },
            ];
        } else {
            contentPayload = m.content;
        }

        formattedMessages.push({ role: m.role, content: contentPayload });
    }

    // Merge system messages into one string
    const systemPromptCombined = systemMessages.map(m => m.content).join('\n\n---\n\n');

    let allMessages = [...formattedMessages];

    // Inject the system prompt into the first 'user' message to strictly maintain user/assistant alternation without the 'system' role
    if (systemPromptCombined) {
        if (allMessages.length > 0 && allMessages[0].role === 'user') {
            if (typeof allMessages[0].content === 'string') {
                allMessages[0].content = `[System Instructions / Context]\n${systemPromptCombined}\n\n[End System]\n\n${allMessages[0].content}`;
            } else if (Array.isArray(allMessages[0].content)) {
                allMessages[0].content = [
                    { type: 'text', text: `[System Instructions / Context]\n${systemPromptCombined}\n\n[End System]\n\n` },
                    ...allMessages[0].content
                ];
            }
        } else {
            // If the history doesn't start with 'user', prepend a new user message wrapper
            allMessages = [{ role: 'user', content: `[System Instructions / Context]\n${systemPromptCombined}\n\n[End System]` }, ...allMessages];
        }
    }

    try {
        const payloadToLog = {
            model,
            messages: allMessages,
            stream: true,
            temperature: 0.7,
            max_tokens: 2048,
        };
        if (import.meta.env.DEV) {
            fetch('/api/log', {
                method: 'POST',
                body: JSON.stringify(payloadToLog, null, 2),
            }).catch(e => console.error('Failed to log local LLM call', e));
        }

        const response = await fetch(`${endpoint}/chat/completions`, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
            },
            body: JSON.stringify(payloadToLog),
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
 * Stream interceptor for Socratic Tutor chat.
 * Wraps the standard chat stream with:
 * - Rolling window: only the last 4 turns are sent to the model
 * - Stateful XML parsing: yields only <response> content to the UI via onChunk callback
 * - Returns evaluation state and status on completion
 *
 * @param {Object} options
 * @param {Object} options.settings - App settings (provider, endpoint, model, apiKey, etc.)
 * @param {string} options.depth - 'Recall' | 'Comprehension' | 'Mastery'
 * @param {string} options.chunkText - Document chunk text to quiz on
 * @param {Array}  options.conversationMessages - [{role, content}] conversation history
 * @param {string|null} options.previousEvaluationState - Prior evaluation state XML
 * @param {Function} options.onChunk - Called with accumulated visible response content
 * @param {AbortSignal} options.signal - Optional abort signal
 * @returns {Promise<{content: string, raw: string, evaluationState: string, status: string}>}
 */
export async function streamTutorChat({
    settings = {},
    depth = 'Comprehension',
    chunkText = '',
    conversationMessages = [],
    previousEvaluationState = null,
    baselineKnowledge = '',
    learningGoal = '',
    isDiagnostic = false,
    scopeOutline = '',
    onChunk = () => { },
    signal,
}) {
    const {
        llmProvider: provider = 'local',
        llmEndpoint: endpoint = DEFAULT_ENDPOINT,
        llmModel: model = 'local-model',
        geminiApiKey: apiKey = '',
    } = settings;

    // --- Rolling window: keep only the last 4 messages ---
    const windowedMessages = conversationMessages.slice(-4);

    // --- Build system prompt based on phase ---
    const systemPrompt = isDiagnostic
        ? buildDiagnosticPrompt(scopeOutline, learningGoal)
        : buildTutorSystemPrompt(chunkText, depth, previousEvaluationState, baselineKnowledge, learningGoal);

    // --- Delegate to the standard stream, injecting the system prompt as context ---
    const innerStream = streamChatCompletion({
        provider,
        endpoint,
        model,
        apiKey,
        messages: windowedMessages,
        spoilerMode: false,
        context: systemPrompt,
        signal,
    });

    // --- Stateful XML parsing ---
    let fullRaw = '';
    let lastYieldedLength = 0;

    for await (const chunk of innerStream) {
        fullRaw += chunk;

        // Try to extract response content so far (handles partial/streaming)
        const responseContent = extractTagContent(fullRaw, 'response');
        if (responseContent !== null && responseContent.length > lastYieldedLength) {
            lastYieldedLength = responseContent.length;
            onChunk(responseContent);
        }
    }

    // --- Post-stream extraction ---
    const evaluationContent = extractTagContentFinal(fullRaw, 'evaluation');
    const statusContent = extractTagContentFinal(fullRaw, 'status');
    const responseContent = extractTagContentFinal(fullRaw, 'response');

    // Regex fallback: if <response> tags were never present, use raw text
    let visibleContent = responseContent;
    if (visibleContent === null && fullRaw.trim()) {
        visibleContent = fullRaw
            .replace(/<evaluation>[\s\S]*?<\/evaluation>/g, '')
            .replace(/<status>[\s\S]*?<\/status>/g, '')
            .trim();
    }

    // Final onChunk with complete content
    if (visibleContent) {
        onChunk(visibleContent);
    }

    return {
        content: visibleContent || '',
        raw: fullRaw,
        evaluationState: evaluationContent || '',
        status: normalizeStatus(statusContent),
    };
}

/**
 * Extract content from a (possibly incomplete) XML tag during streaming.
 * Returns the content found so far inside the tag, or null if the opening
 * tag hasn't appeared yet.
 */
function extractTagContent(raw, tagName) {
    const openTag = `<${tagName}>`;
    const closeTag = `</${tagName}>`;
    const openIdx = raw.indexOf(openTag);
    if (openIdx === -1) return null;

    const contentStart = openIdx + openTag.length;
    const closeIdx = raw.indexOf(closeTag, contentStart);
    if (closeIdx !== -1) {
        return raw.slice(contentStart, closeIdx);
    }
    // Tag is still being streamed — return partial content
    return raw.slice(contentStart);
}

/**
 * Extract the final, complete content of an XML tag.
 * Returns null if the tag is not found or not closed.
 */
function extractTagContentFinal(raw, tagName) {
    const regex = new RegExp(`<${tagName}>([\\s\\S]*?)</${tagName}>`);
    const match = raw.match(regex);
    return match ? match[1].trim() : null;
}

/**
 * Normalize a status string to one of the expected values.
 * Defaults to "CONTINUE" if missing or unrecognized.
 */
function normalizeStatus(statusText) {
    if (!statusText) return 'CONTINUE';
    const normalized = statusText.trim().toUpperCase();
    if (normalized === 'CHUNK_MASTERED') return 'CHUNK_MASTERED';
    if (normalized === 'DIAGNOSTIC_COMPLETE') return 'DIAGNOSTIC_COMPLETE';
    return 'CONTINUE';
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
 * @param {string} provider - 'local' or 'gemini'
 * @param {string} endpoint - LLM API endpoint (local)
 * @param {string} apiKey - Gemini API key (gemini)
 * @param {string} model - Model name (gemini)
 * @returns {boolean} - Whether connection is successful
 */
export async function testConnection(provider = 'local', endpoint = DEFAULT_ENDPOINT, apiKey = '', model = '') {
    if (provider === 'gemini') {
        return testGeminiConnection(apiKey, model);
    }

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
