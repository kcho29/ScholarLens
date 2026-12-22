// Runs the web app's llm.js under Node with a fake fetch and writes what it sends, and how it reads tutor
// replies, to a Swift file that the native tests compare against. Run again if the web prompts change:
//   NODE_MODULES=/path/to/node_modules node native/scripts/capture-prompts.mjs
import { readFileSync, writeFileSync } from 'node:fs';
import { createRequire, registerHooks } from 'node:module';
import { pathToFileURL } from 'node:url';

const root = new URL('../../', import.meta.url);
const modules = process.env.NODE_MODULES ? pathToFileURL(process.env.NODE_MODULES + '/') : new URL('node_modules/', root);
const genai = pathToFileURL(createRequire(new URL('x.js', modules)).resolve('@google/genai')).href;
registerHooks({
    resolve(specifier, context, next) {
        if (specifier === './geminiProvider') return next('./geminiProvider.js', context);
        if (specifier === '@google/genai') return next(genai, context);
        return next(specifier, context);
    },
    load(url, context, next) {
        if (!url.startsWith(new URL('src/services/', root).href)) return next(url, context);
        const source = readFileSync(new URL(url), 'utf8').replaceAll('import.meta.env.DEV', 'false');
        return { format: 'module', source, shortCircuit: true };
    },
});

let sent, reply;
globalThis.fetch = async (url, init) => {
    sent = JSON.parse(init.body);
    return new Response(reply, { headers: { 'Content-Type': 'text/event-stream' } });
};
const { streamChatCompletion, streamTutorChat } = await import(new URL('src/services/llm.js', root));

const u = content => ({ role: 'user', content });
const a = content => ({ role: 'assistant', content });
const image = 'data:image/png;base64,iVBORw0KGgo=';
const conversation = [u('What is attention?'), a('A weighting.'), u('Why "softmax"?\nBriefly.')];

const requests = [
    ['open', { messages: conversation, spoilerMode: false }],
    ['open with context', { messages: conversation, spoilerMode: false, context: 'Full document text:\n\nÉtude — 注意力 👩‍🔬' }],
    ...[[1, 1], [3, 10], [4, 10], [7, 10], [8, 10], [1, 8], [5, 8], [33, 97]].flatMap(([selectionPage, totalPages]) => [
        [`guarded ${selectionPage}/${totalPages}`, { messages: conversation, context: 'Selected text: "x"', selectionPage, totalPages }],
        [`definition ${selectionPage}/${totalPages}`, { messages: conversation, context: 'c', selectionPage, totalPages, broadDefinition: true }],
    ]),
    ['guarded without context', { messages: [u('Hi')], selectionPage: 2, totalPages: 9 }],
    ['same role merging', { messages: [u('one'), u('two'), a('three'), a('four'), u('five'), u('six')], spoilerMode: false }],
    ['starts with assistant', { messages: [a('Welcome'), u('Hi')], spoilerMode: false, context: 'c' }],
    ['image on the only message', { messages: [u('What is this slide?')], spoilerMode: false, context: 'c', imageUrl: image }],
    ['image on the last message', { messages: conversation, spoilerMode: false, imageUrl: image, endpointOnly: true }],
];

const chats = [];
for (const [name, { endpointOnly, ...input }] of requests) {
    reply = 'data: {"choices":[{"delta":{"content":"ok"}}],"candidates":[{"content":{"parts":[{"text":"ok"}]}}]}\n\n';
    for await (const _ of streamChatCompletion({ ...input, model: 'm' }));
    const endpoint = sent;
    let gemini = null;
    if (!endpointOnly) {
        for await (const _ of streamChatCompletion({ ...input, provider: 'gemini', apiKey: 'test-key', model: 'gemini-2.5-flash' }));
        gemini = sent;
    }
    const { messages, spoilerMode = true, broadDefinition = false, selectionPage = 1, totalPages = 1, context = '' } = input;
    chats.push({ name, messages, spoilerMode, broadDefinition, selectionPage, totalPages, context, hasImage: !!input.imageUrl, endpoint, gemini });
}

const answered = [u('I know "a bit".'), a('<evaluation>e</evaluation>\n<response>Q1?</response>\n<status>CONTINUE</status>'), u('A1'), a('raw 2'), u('A2')];
const tutorTurns = [
    { name: 'diagnostic opening', isDiagnostic: true, scopeOutline: 'Pages 1–3\n- Intro', opening: 'Begin the diagnostic assessment. Ask your baseline questions.' },
    { name: 'diagnostic with goal', isDiagnostic: true, scopeOutline: 'Outline', learningGoal: 'Pass "the" exam', conversationMessages: answered },
    { name: 'first question', chunkText: 'Chunk one', opening: 'Begin the quiz session. Ask your first question.', baselineKnowledge: 'Knows a little', learningGoal: 'Methods' },
    { name: 'next section', chunkText: 'Chunk two', chunk: 1, opening: 'I am ready for the next section. Ask your first question.' },
    ...['Recall', 'Comprehension', 'Mastery'].map(depth => ({
        name: `answer at ${depth}`, depth, chunkText: 'Text with <b>tags</b> & \\alpha', conversationMessages: answered, previousEvaluationState: 'Tested: a. Left: b.', baselineKnowledge: 'B',
    })),
];
const turns = [];
for (const { name, opening, chunk = 0, ...input } of tutorTurns) {
    reply = 'data: [DONE]\n\n';
    await streamTutorChat({ ...input, conversationMessages: opening ? [u(opening)] : input.conversationMessages, settings: { llmModel: 'm' } });
    turns.push({
        name, isOpening: !!opening, chunk, isDiagnostic: !!input.isDiagnostic, scopeOutline: input.scopeOutline ?? '', chunkText: input.chunkText ?? '',
        depth: input.depth ?? 'Comprehension', messages: input.conversationMessages ?? [], evaluation: input.previousEvaluationState ?? '',
        baseline: input.baselineKnowledge ?? '', goal: input.learningGoal ?? '', body: sent,
    });
}

const raws = [
    '<evaluation>Good.\nLeft: b</evaluation>\n<response>What is b?</response>\n<status>CONTINUE</status>',
    '<evaluation>All done</evaluation><response> Well done! 🎉 </response><status> chunk_mastered </status>',
    '<evaluation>Knows a</evaluation><response>Thanks.</response><status>DIAGNOSTIC_COMPLETE</status>',
    '<response>Is x < y, or x<sub>1</sub>?</response>',
    '<evaluation>e</evaluation>\nWhat is c?\n<status>CONTINUE</status>',
    'Just a question?',
    '<evaluation>e</evaluation><response>Q?</response><status>WAITING</status>',
];
const replies = [];
for (const raw of raws) {
    reply = `data: ${JSON.stringify({ choices: [{ delta: { content: raw } }] })}\n\n`;
    const { content, evaluationState, status } = await streamTutorChat({ conversationMessages: [u('x')] });
    replies.push({ raw, content, evaluation: evaluationState, status });
}

const json = JSON.stringify({ chats, turns, replies }, null, 1);
if (json.includes('"""#')) throw new Error('Needs more #s');
writeFileSync(new URL('../Tests/ScholarCoreTests/Chat/WebCapture.swift', import.meta.url),
    `// Generated by scripts/capture-prompts.mjs from src/services/llm.js. Do not edit.\nlet webCaptureJSON = #"""\n${json}\n"""#\n`);
