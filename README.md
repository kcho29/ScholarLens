# ScholarLens

A local-first reader for academic papers, slides, and web articles with an LLM assistant that knows where you are in the document. Files, annotations, and chat history live in your browser's IndexedDB; the model can be a local OpenAI-compatible server or the Gemini API.

<!-- TODO: add a screenshot at docs/screenshot.png and uncomment -->
<!-- ![ScholarLens reader view](docs/screenshot.png) -->

## Mac app

There is also a native Mac app, in [`native/`](native/README.md). It reads the same kinds of documents, has the same assistant and tutor, and can run a model on your Mac without another program. It keeps its own library as files on your Mac, and it can import the library you have in the web app.

```bash
native/scripts/bundle.sh release && open native/build/ScholarLens.app
```

It needs macOS 15 or later, and Xcode to build it. See [native/README.md](native/README.md) for models, shortcuts and tests, and for how to bring over a web library **before you start the web app again**.

The rest of this page is about the web app.

## Features

- **Multi-format reading.** PDF (single page, paired spreads, or book spreads with a margin-crop slider), PPTX slideshows with embedded images and speaker notes, Markdown with KaTeX, HTML, plain text, and web articles imported by URL.
- **Three tiers of LLM context.**
  - *Marginalia*: select a passage and ask for Define / Explain / Cross-reference. Each selection becomes its own persistent chat thread anchored to the highlight.
  - *Document chat*: ask about the whole open document, optionally restricted to sections picked from the PDF outline. For slides, the current slide is rasterized and sent to a vision model.
  - *Project chat*: ask across every document in a folder, with keyword retrieval to fill in documents that do not fit in the context budget.
- **Spoiler Guard.** Marginalia only ever sends the model text *up to* your selection and tells it how far through the paper you are, so it will not explain the conclusion while you are reading the introduction.
- **Socratic tutor.** Pick a page range and a depth (Recall / Comprehension / Mastery); the tutor runs a diagnostic, then quizzes you chunk by chunk, carrying its own evaluation state between turns.
- **Annotations.** Color highlights, comments, and draggable free-floating text boxes on PDF pages, stored as page-relative percentages so they survive zoom and resize.
- **Library.** Folders (projects), drag-and-drop upload, import an entire OS directory via the File System Access API, and re-scan it later to pick up added or removed files.
- **Reader niceties.** In-document search with match highlighting in the PDF text layer, fullscreen with auto-hiding controls, keyboard navigation, remembered reading position per document, light/dark/system theme.
- **Provider-agnostic LLM layer.** Switch between a local server (LM Studio, Ollama, vLLM, anything OpenAI-compatible) and Gemini from the settings page. In dev mode you can also open an SSH tunnel to a remote inference box from the UI.

## Architecture

```
                 +------------------------------------------------------+
                 |                    React 19 UI                       |
                 |  ReaderMain / SlideshowViewer / ArticleViewer        |
                 |  ReaderRail: Marginalia . Document . Project . Tutor |
                 +---------------+----------------------+---------------+
                                 | selection, page      | messages + context
                                 v                      v
   file/URL --> textExtractor --> per-page text --> context builders --> llm.js --> provider
   (pdf.js,     (+ pptxParser,    {pageNum,text}[]   extractPrecedingText  (prompt    |- OpenAI-compatible
    JSZip,       webArticle)       in-memory cache    searchRelevantPages   assembly,  |  fetch + SSE parser
    Readability)                                      ragSearch             role       '- @google/genai
                                                                            merging)      streaming
                                 ^
                                 | blobs, projects, chats, marginalia, positions
                       +---------+---------+   optional, dev only   +--------------------+
                       | IndexedDB         | <------------------->  | .scholarlens-data/ |
                       | (idb-keyval)      |   syncService          | via Vite middleware|
                       +-------------------+                        +--------------------+
```

### Three-tier context system

All three chat surfaces call the same `streamChatCompletion()` in `src/services/llm.js`; what differs is how the `context` string is built and whether `spoilerMode` is on.

| Tier | Component | Context builder | Spoiler-aware |
|---|---|---|---|
| Marginalia | `src/components/ContextRail/MarginaliaTab.jsx` | `extractPrecedingText()` in `src/services/textExtractor.js` | always |
| Document | `src/components/ContextRail/DocumentChatTab.jsx` | `searchRelevantPages()` or `extractSectionText()` in `textExtractor.js` | never |
| Project | `src/components/ContextRail/ProjectChatTab.jsx` | per-document budget + `searchDocuments()` in `src/services/ragSearch.js` | settings toggle |

Every document, regardless of format, is normalized to `{ fullText, pages: [{ pageNum, text }] }` by `extractTextFromDocument()` and cached in a module-level `Map`, so the context builders and the tutor never care whether a "page" is a PDF page or a slide.

Document chat caches the assembled context string in a ref for the life of the conversation (`contextRef` in `DocumentChatTab.jsx`) so consecutive turns send a byte-identical prefix, which lets local servers reuse their KV cache instead of re-prefilling the document on every message.

### Spoiler Guard

`extractPrecedingText()` (`src/services/textExtractor.js`) walks the page array up to the selection's page, includes earlier pages in full, and truncates the selection page at the end of the selected string. The result is capped at 4,000 characters measured from the *end* (closest to the selection), snapping to a `[Page N]` marker when one is nearby. `buildSpoilerGuardPrompt()` in `llm.js` then tells the model which page of how many the reader is on and instructs it to defer anything that has not appeared yet. The "Define" action uses a relaxed variant (`broadDefinition`) that allows general background knowledge while keeping position awareness.

Reading position itself is tracked per document in `readingPositions` (persisted through `AppContext` -> `storage.js`) and restored when a document is reopened.

### Retrieval

There are no embeddings; retrieval is deliberately keyword-based so it runs synchronously in the browser with no model or index to build.

- **Single document** (`searchRelevantPages()` in `textExtractor.js`): stop-word-filtered query terms are counted per page with whole-word regexes; page 1 is always included (abstract), then pages are added by score until an 8,000-character budget is hit, and finally re-sorted into reading order.
- **Cross-document** (`src/services/ragSearch.js`): an 800-character sliding window with 50% overlap over every page of every document. Score = 1 per keyword present in the window + 0.5 for a whole-word match; overlapping windows are deduplicated on their first 100 characters and the top 5 are formatted as `[Source n: doc, Page p]` blocks.
- **Project chat budgeting** (`ProjectChatTab.jsx`): a 20,000-character budget is split evenly across the folder's documents; any document that does not fit is truncated and supplemented with `ragSearch` hits for the current question.

PDF text extraction (`extractTextFromPDF()`) also strips the References/Bibliography section using a heading heuristic over the last 30% of pages so citations do not eat the budget.

### Provider abstraction and streaming

`streamChatCompletion()` is an async generator. It builds the system prompt, collapses consecutive same-role messages (some local models reject non-alternating histories), and then either:

- **Local / OpenAI-compatible**: `POST {endpoint}/chat/completions` with `stream: true`, reading the body with a `ReadableStream` reader and parsing `data:` SSE lines by hand. Because several local models refuse a `system` role, the merged system prompt is prepended into the first user message. Image parts (`image_url`) are attached to the last user message only.
- **Gemini** (`src/services/geminiProvider.js`): maps roles to `user`/`model`, converts data-URL images to `inlineData`, passes the system prompt as `systemInstruction`, and iterates `generateContentStream()`.

Both paths honor an `AbortSignal`, and every tab renders the accumulating string through `MarkdownRenderer.jsx` (react-markdown + remark-gfm + remark-math + rehype-katex, with `\( \)` / `\[ \]` rewritten to `$` delimiters because LLMs rarely emit the latter).

The tutor (`streamTutorChat()` in `llm.js`) wraps the same generator with a stateful parser: the model is asked to emit `<evaluation>`, `<response>`, and `<status>` blocks; only `<response>` is streamed to the UI, `<evaluation>` is fed back as hidden state on the next turn, and `<status>` drives a small state machine (`DIAGNOSTIC -> EVALUATING -> COMPLETED`) in `TutorTab.jsx` that advances through 800-word chunks with 100-word overlap produced by `extractAndChunk()`. Only the last four turns are sent each time.

### Persistence

`src/services/storage.js` wraps `idb-keyval` with seven top-level keys, each holding a plain object map:

| Key | Shape |
|---|---|
| `documents` | `{ [docId]: { id, name, type, projectId, blob, uploadedAt, meta? } }` (the `Blob` is stored directly in IndexedDB) |
| `projects` | `{ [projectId]: { id, name, createdAt, dirHandle?, isDirectory? } }` (`FileSystemDirectoryHandle` is structured-cloneable) |
| `chats` | `{ ['project-' + projectId]: Message[] }` |
| `marginalia` | `{ [docId]: [{ id, type, selection: { text, page, rects[] }, messages[], color?, note? }] }` |
| `tutorSessions` | `{ [docId]: { sessionPhase, depth, chunks[], currentChunkIndex, evaluationState, messages[] } }` |
| `readingPositions` | `{ [docId]: pageNum }` |
| `settings` | provider, endpoint, model, API key, spoiler toggle, theme, SSH fields |

`getDocuments()` migrates the older `pdfs` key in place, and `getTutorSessions()` backfills fields added since the first tutor version. Writes from React go through a debounced `saveState()` in `src/contexts/AppContext.jsx` (a single `useReducer` store with 32 action types). Highlight rectangles are stored as percentages of the page box, so `HighlightOverlay.jsx` can redraw them at any zoom level.

Optionally, under `npm run dev`, `syncService.js` mirrors the same state plus raw blobs to `.scholarlens-data/` on disk through a Vite middleware plugin (`dataSyncPlugin` in `vite.config.js`), so a second browser on the same machine sees the same library. On load, `AppContext` prefers the sync server and backfills IndexedDB; every call in `syncService.js` fails silently so the app degrades to IndexedDB-only.

### PPTX rendering

`src/services/pptxParser.js` opens the `.pptx` with JSZip, sorts `ppt/slides/slideN.xml` numerically, and for each slide collects `<a:t>` runs grouped by `<a:p>` paragraph, resolves `<a:blip r:embed>` ids through the slide's `_rels` file to `ppt/media/*`, turns each media entry into an object URL, and pulls speaker notes from `ppt/notesSlides/`. `SlideshowViewer.jsx` renders the result and can rasterize the current slide with `html2canvas` so document chat can send it to a vision-capable model. Object URLs are revoked on unmount.

### Dev-server plugins

`vite.config.js` registers four middleware plugins that exist only under `npm run dev`:

- `urlFetchProxy` (`/api/fetch-url`): server-side fetch to avoid CORS when importing an article; returns HTML, or base64 PDF bytes if the URL was a PDF. The client (`webArticleService.js`) then runs Mozilla Readability and DOMPurify.
- `sshTunnelPlugin` (`/api/ssh-tunnel/*`): spawns `ssh -N -L local:localhost:remote` so a remote GPU box's inference server appears on localhost. Managed from the settings page, which switches the endpoint to the tunneled port on connect.
- `dataSyncPlugin` (`/api/sync/*`): the filesystem mirror described above.
- `debugLogger` (`/api/log`): appends every outgoing LLM payload to `llm_debug.log` (gitignored) for prompt debugging. The client only posts to it under `import.meta.env.DEV`.

A class-based `ReaderErrorBoundary.jsx` wraps the reader so a rendering failure in one viewer shows the stack trace instead of blanking the app.

## Design decisions

- **Local-first.** Papers and notes are personal and often unpublished; keeping blobs in the browser means there is no upload step, no account, and the app works offline once a local model is running. The tradeoff is that data is per browser profile, which is what the optional dev-mode filesystem sync exists to soften.
- **IndexedDB via idb-keyval, not a schema'd DB.** Seven keys holding whole maps is simple and fast enough at personal-library scale (tens to low hundreds of documents). Every write rewrites the whole map, so it would not scale to thousands of chats; a per-record store (Dexie or raw object stores) is the obvious next step.
- **Provider-agnostic from day one.** The interesting behavior (spoiler guard, tutor state machine, retrieval) lives above the provider line so it works the same against a small local model and against Gemini. Supporting strict local models forced defensive choices such as merging multiple system prompts into one (Gemma 3 rejects several) and collapsing same-role messages.
- **Keyword retrieval instead of embeddings.** Zero setup and no index to keep consistent when documents change. It is weaker on paraphrase; embeddings with a small in-browser model (or the provider's embedding endpoint) are on the roadmap.
- **Per-page as the universal unit.** Normalizing every format to `pages[]` made spoiler guard, section scoping, search, and the tutor's chunking format-independent, at the cost of coarser granularity for single-page formats (Markdown, articles), which currently count as one page.

## Tech stack

React 19, Vite 7, Tailwind CSS 4, react-router 7, react-pdf / pdf.js, JSZip, @mozilla/readability, DOMPurify, react-markdown + remark-gfm + remark-math + rehype-katex, html2canvas, idb-keyval, @google/genai, lucide-react.

## Getting started

```bash
npm install
npm run dev        # http://localhost:5173
npm run build      # production bundle in dist/
npm run lint
```

> [!WARNING]
> **Starting the web app can cost you papers if `.scholarlens-data/` has been lost or is incomplete.** Under `npm run dev` the app keeps a copy of the library in that folder and trusts the copy over the browser. If the folder was deleted, or the repository was cloned again, or some papers are older than the folder, the copy lists those papers without their files. The app then saves the empty records over the good ones in the browser, with no message. Do not delete the folder. If it is missing or you are not sure, do not run `npm run dev`: [export the library](native/scripts/web-export/README.md) first, which never loads the web app. That page also explains [how it happens](native/scripts/web-export/README.md#why-the-web-app-must-stay-stopped).

Node 18+ is required. Directory import uses the File System Access API, which is currently Chromium-only.

### LLM setup

Open **Settings -> LLM Configuration** and pick a provider.

**Local LLM (Ollama, LM Studio, vLLM, llama.cpp server)**

1. Start an OpenAI-compatible server. Examples:
   - Ollama: `ollama serve`, then `ollama pull qwen2.5:7b`; endpoint `http://127.0.0.1:11434/v1`, model `qwen2.5:7b`.
   - LM Studio: load a model, start the local server on port 1234, and enable CORS in the server settings; endpoint `http://127.0.0.1:1234/v1` (the default).
2. Select **Local LLM**, enter the endpoint and the model name the server expects, and click **Test** (it calls `GET {endpoint}/models`).
3. Slide-image chat needs a vision-capable model.

**Gemini API**

1. Create a key at [Google AI Studio](https://aistudio.google.com/apikey).
2. Select **Gemini API**, paste the key, and choose a model (default `gemini-2.5-flash`). The key is stored in IndexedDB on your machine and sent only to Google's API.

**Remote GPU over SSH (dev mode only)**

Under the local provider, expand **Remote SSH Tunnel**, enter host, user, key path, and the remote port your inference server listens on, then click **Connect**. The dev server spawns `ssh -L` and the endpoint field is switched to `http://localhost:<localPort>/v1`.

## Project structure

```
src/
  App.jsx                     routes: / , /library , /reader , /settings
  contexts/AppContext.jsx     single useReducer store, debounced persistence, theme
  services/
    llm.js                    prompt builders, provider router, SSE parser, tutor stream parser
    geminiProvider.js         @google/genai streaming adapter
    textExtractor.js          per-format extraction, page cache, outline detection, spoiler/context builders, chunking
    ragSearch.js              cross-document sliding-window keyword retrieval
    pptxParser.js             PPTX -> slides/text/images/notes via JSZip
    webArticleService.js      URL fetch via dev proxy, Readability + DOMPurify
    storage.js                idb-keyval schema, migrations, sync hooks
    syncService.js            HTTP client for the dev-mode filesystem mirror
    sshTunnel.js              HTTP client for the dev-mode SSH tunnel
    documentTypes.js          format registry (mime, extension, viewer, extractor)
  components/
    Reader/                   ReaderMain (PDF), SlideshowViewer, ArticleViewer, SearchBar, sidebar, error boundary
    PDFViewer/                SelectionTooltip, HighlightOverlay, TextBoxOverlay
    ContextRail/              MarginaliaTab, DocumentChatTab, ProjectChatTab, TutorTab, MarkdownRenderer
  pages/                      HomePage, LibraryPage, ReaderPage (resizable panels), SettingsPage
vite.config.js                dev-only middleware: URL proxy, SSH tunnel, data sync, LLM log
```

## Roadmap and known limitations

- No automated tests yet; `npm run lint` currently reports unused-variable and hook-dependency findings that need a cleanup pass.
- Retrieval is keyword-only. Embedding-based retrieval is the next planned step.
- Markdown, HTML, text, and web articles are treated as a single page, so Spoiler Guard and section scoping only add value for PDFs and slide decks.
- Document chat history is kept in memory only; marginalia threads, project chats, and tutor sessions are persisted.
- URL import, SSH tunnel, and filesystem sync depend on Vite dev-server middleware and are not available in a static production build.
- LLM markdown is rendered with `rehype-raw` enabled and no sanitizer; output from an untrusted model could inject HTML.
- Several components from an earlier layout (`components/Layout/`, `components/Sidebar/`, `components/Viewers/`, `PDFViewer/PDFReader.jsx`, `ContextRail/ContextRail.jsx`) are no longer mounted and should be removed.
- Directory import is Chromium-only; Firefox and Safari can still upload files individually.

## License

MIT. See [LICENSE](LICENSE).
