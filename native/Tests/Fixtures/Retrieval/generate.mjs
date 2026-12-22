// Runs the web app's own retrieval code on made-up documents and saves what it returns.
// The Swift tests compare against the result. Run again after changing the web app:
//   node native/Tests/Fixtures/Retrieval/generate.mjs
import { readFileSync, writeFileSync } from 'node:fs';
import { registerHooks } from 'node:module';
import { createHash } from 'node:crypto';

const web = new URL('../../../../src/', import.meta.url);
registerHooks({
    resolve(specifier, context, next) {
        if (specifier === 'lucide-react') return { url: 'data:text/javascript,export const FileText=0,FileCode=0,Presentation=0,FileType=0', shortCircuit: true };
        if (specifier.startsWith('./') && !/\.\w+$/.test(specifier)) return next(specifier + '.js', context);
        return next(specifier, context);
    },
});
const extractor = await import(new URL('services/textExtractor.js', web));
const rag = await import(new URL('services/ragSearch.js', web));

// Budget code that lives inside components is cut out of the source and run unchanged.
function fromComponent(file, start, end, parameters, result) {
    const source = readFileSync(new URL(`components/ContextRail/${file}`, web), 'utf8');
    const from = source.indexOf(start), to = source.indexOf(end, from);
    if (from < 0 || to < 0) throw new Error(`${file} changed; update the markers`);
    return new Function(...parameters, `${source.slice(from, to)}; return ${result};`);
}
const projectContext = fromComponent('ProjectChatTab.jsx', 'const MAX_TOTAL_CHARS', 'try {',
    ['docIds', 'docNames', 'input', 'getCachedText', 'searchDocuments', 'formatSearchResultsAsContext'], 'combinedContext');
const documentContext = fromComponent('DocumentChatTab.jsx', "let context = '';", '// For PPTX',
    ['textContent', 'contextRef', 'contextDocIdRef', 'activeDocId', 'activeSections', 'documentSections', 'extractSectionText', 'searchRelevantPages', 'input'], 'context');
const marginaliaContext = fromComponent('MarginaliaTab.jsx', "let context = '';", 'try {',
    ['textContent', 'selection', 'extractPrecedingText'], 'context');

// Repeatable random numbers (mulberry32).
let seed = 20260101;
const random = () => {
    seed = (seed + 0x6D2B79F5) | 0;
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
};
const int = (low, high) => low + Math.floor(random() * (high - low + 1));
const pick = list => list[int(0, list.length - 1)];

const vocabulary = `attention transformer encoder decoder gradient descent the of and with network layer softmax
    embedding token sequence training loss optimiser residual normalisation dropout positional recurrent convolution
    benchmark accuracy corpus translation parallel hidden state query key value matrix self-attention pre-training
    don't state_of_the_art BLEU Adam GPU naïve café 模型 注意力 어텐션 😀 👩‍🔬 e\u0301tude ﬁnal x² α≤β 3.14 [12] (see)`.split(/\s+/);
const sentence = () => Array.from({ length: int(4, 18) }, () => pick(vocabulary)).join(' ') + pick(['.', '.', '?', ';', ',']);
const prose = (length, gap = ' ') => {
    let text = sentence();
    while (text.length < length) text += gap + sentence();
    return text;
};
const pagesOf = (count, low, high) => Array.from({ length: count }, (_, i) => ({ pageNum: i + 1, text: prose(int(low, high)) }));
const documentOf = pages => ({ fullText: pages.map(p => p.text).join('\n\n').trim(), pages });

// A cut through an emoji leaves half of it in JavaScript. Swift strings cannot hold that, and drop it.
const whole = value => typeof value === 'string'
    ? value.replace(/[\ud800-\udbff](?![\udc00-\udfff])|(?<![\ud800-\udbff])[\udc00-\udfff]/g, '')
    : Array.isArray(value) ? value.map(whole)
    : value && typeof value === 'object' ? Object.fromEntries(Object.entries(value).map(([k, v]) => [k, whole(v)]))
    : value;

const documents = [
    documentOf(pagesOf(12, 300, 2500)),
    documentOf(pagesOf(4, 1500, 7000)),
    documentOf([{ pageNum: 1, text: 'Only a short abstract about attention.' }]),
    documentOf([{ pageNum: 1, text: '' }, { pageNum: 2, text: prose(900) }, { pageNum: 3, text: '' }]),
    documentOf([{ pageNum: 1, text: prose(5000, '\r\n\r\n') }]),
    documentOf([{ pageNum: 1, text: prose(3000, '\n\n') }]),
    documentOf(pagesOf(40, 100, 900)),
];
const queries = ['How does attention work?', 'transformer transformer encoder', 'what is the', 'GPU, BLEU & Adam!', 'state_of_the_art loss',
    "don't pre-training", 'unmentionedword', 'a softmax', '', 'normalisation of the hidden state in 3.14 networks'];
const cases = { documents, relevantPages: [], sectionText: [], preceding: [], surrounding: [], scopes: [], chunks: [], search: [], project: [], documentChat: [], marginalia: [], references: [], headings: [], outlines: [] };

documents.forEach((text, document) => {
    for (const query of queries) for (const limit of [8000, 9500]) {
        cases.relevantPages.push({ document, query, limit, output: extractor.searchRelevantPages(text, query, limit) });
    }
    const last = text.pages.length;
    for (const ranges of [[], [[1, 1]], [[1, 3], [2, 4]], [[last, last + 5]]]) {
        const sections = ranges.map(([startPage, endPage]) => ({ startPage, endPage }));
        cases.sectionText.push({ document, ranges, output: extractor.extractSectionText(text, sections) });
        cases.documentChat.push({ document, ranges, query: queries[0], output: documentContext(text, {}, {}, 'id', sections.map((_, i) => i), sections, extractor.extractSectionText, extractor.searchRelevantPages, queries[0]) });
    }
    for (let i = 0; i < 40; i++) {
        const page = pick(text.pages);
        const start = int(0, page.text.length), length = pick([3, 8, 20, 60, 300]);
        const selection = whole(page.text.slice(start, start + length)).trim();
        if (!selection || !page.text.includes(selection)) continue;
        const limit = pick([4000, 4000, 500]);
        cases.preceding.push({ document, page: page.pageNum, selection, limit, output: extractor.extractPrecedingText(text, selection, page.pageNum, limit).precedingText });
        cases.marginalia.push({ document, page: page.pageNum, selection, output: marginaliaContext(text, { text: selection, page: page.pageNum }, extractor.extractPrecedingText) });
        const radius = pick([500, 120, 2000]);
        cases.surrounding.push({ document, selection, radius, output: extractor.extractSurroundingContext(text.fullText, selection, radius) });
    }
    for (const scope of [`Pages 1-${last}`, 'Page 1', 'slide 2', 'PAGES 2 to 3', 'pages 2–4', 'Slides 1 - 2', 'the introduction', 'read page 3 please', '']) {
        const { startPage, endPage } = extractor.extractScopeText(text, scope);
        cases.scopes.push({ document, scope, startPage, endPage });
    }
    for (const [start, end] of [[1, last], [2, 3], [last, last], [last + 1, last + 2]]) for (const [size, overlap] of [[800, 100], [50, 10], [7, 0]]) {
        cases.chunks.push({ document, start, end, size, overlap, output: extractor.extractAndChunk(text, start, end, size, overlap), outline: extractor.getScopeOutline(text, start, end, size) });
    }
});

const readyText = text => ({ numPages: text.pages.length, getPage: async n => ({ getTextContent: async () => ({ items: [{ str: text.pages[n - 1].text }] }) }) });
await Promise.all(documents.map((text, id) => text.pages.length > 1
    ? extractor.extractTextFromPDF(readyText(text), `${id}`)
    : extractor.extractTextFromDocument({ text: async () => text.pages[0].text }, `${id}`)));
documents.forEach((text, id) => {
    if (JSON.stringify(extractor.getCachedText(`${id}`)) !== JSON.stringify(text)) throw new Error(`document ${id} did not survive the cache`);
});
const names = Object.fromEntries(documents.map((_, id) => [`${id}`, `Paper ${id}.pdf`]));
for (const query of queries) for (const ids of [[0], [0, 1, 6], [2, 3], [4, 5], [0, 1, 2, 3, 4, 5, 6], []]) {
    const keys = ids.map(String);
    for (const [maxResults, windowSize] of [[5, 800], [20, 301]]) {
        // Half an emoji also stops JavaScript from trimming the space beside it.
        const results = rag.searchDocuments(query, keys, { maxResults, windowSize }).map(r => ({ ...r, text: r.text
            .replace(/^\.\.\.[\udc00-\udfff]\s+/, '...').replace(/\s+[\ud800-\udbff]\.\.\.$/, '...') }));
        cases.search.push({ query, ids, maxResults, windowSize, results, formatted: rag.formatSearchResultsAsContext(results, names) });
    }
    cases.project.push({ query, ids, output: projectContext(keys, names, query, extractor.getCachedText, rag.searchDocuments, rag.formatSearchResultsAsContext) });
}

const plain = i => `Body text for page ${i} about networks.`;
const referenceCases = [
    [10, { 9: 'Closing remarks. References [1] A. Author. [2] B. Author.' }],
    [10, { 8: 'More work. REFERENCES 1. First', 9: 'References continue', 10: 'Appendix' }],
    [10, { 7: 'Early Bibliography here' }], [10, { 6: 'Too early References here' }],
    [10, { 9: 'References [1] starts the page' }], [10, { 10: 'myReferences References_ references PREFERENCES' }],
    [1, { 1: 'One page. References [1] A.' }], [2, { 1: 'Opening. References A' }], [90, { 62: 'x References y' }], [3, { 2: '', 3: 'a  Bibliography\n b' }], [5, {}],
];
for (const [index, [count, special]] of referenceCases.entries()) {
    const pages = Array.from({ length: count }, (_, i) => ({ pageNum: i + 1, text: special[i + 1] ?? plain(i + 1) }));
    const output = await extractor.extractTextFromPDF(readyText({ pages }), `references-${index}`);
    cases.references.push({ pages: pages.map(p => p.text), output });
}

const headingPages = [
    { pageNum: 1, text: 'A Paper Title\nABSTRACT\nWe study things.\n1. Introduction\nSome body text that goes on.\nI. BACKGROUND' },
    { pageNum: 2, text: '2. Related Work: A Survey\n2.1. Early Models\nIV. Methods, Data\nabc\nEQ\n1. Introduction\n3. has lowercase' },
    { pageNum: 3, text: 'RELATED WORK  VII. Results\n\nCONCLUSION\nThis Is Not A Heading.' },
];
cases.headings.push({ pages: headingPages, output: await extractor.extractDocumentOutline({ getOutline: async () => null }, documentOf(headingPages)) });
for (const starts of [[1, 2, 5, 9], [1, 1, 3, 3], [4, 2, 8], [12]]) {
    const pdf = { getOutline: async () => starts.map(s => ({ title: `S${s}`, dest: [s] })), getPageIndex: async s => s - 1 };
    cases.outlines.push({ starts, pageCount: 12, output: await extractor.extractDocumentOutline(pdf, documents[0]) });
}

// Long results are stored as a length and a hash to keep the file small.
const short = value => typeof value === 'string'
    ? value.length <= 320 ? value : `sha256:${value.length}:${createHash('sha256').update(value).digest('hex')}`
    : Array.isArray(value) ? value.map(short)
    : value && typeof value === 'object' ? Object.fromEntries(Object.entries(value).map(([k, v]) => [k, short(v)]))
    : value;
const { documents: inputs, ...outputs } = whole(cases);
writeFileSync(new URL('expected.json', import.meta.url), JSON.stringify({ documents: inputs, ...short(outputs) }, null, 1) + '\n');
