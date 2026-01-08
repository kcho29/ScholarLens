# ScholarLens

A local-first academic PDF reader with context-aware AI assistance.

![ScholarLens](/Users/kangheecho/.gemini/antigravity/brain/951a5204-d9e4-4ba2-bd34-f4b1c3516f01/home_page.png)

## Features

- **📄 PDF Viewer** - High-fidelity rendering with native text selection
- **💬 Context-Aware Chat** - Highlight text and get instant explanations
- **🛡️ Spoiler Guard** - AI won't reveal conclusions before you read them
- **🔍 Cross-Reference** - Search concepts across all your documents
- **💾 Local-First** - Your data stays on your machine

## Quick Start

```bash
# Install dependencies
npm install

# Start development server
npm run dev
```

Then open **http://localhost:5173**

## LLM Setup

ScholarLens connects to a local LLM via OpenAI-compatible API:

1. Install [LM Studio](https://lmstudio.ai/) or [Ollama](https://ollama.ai/)
2. Start a local server at `http://localhost:1234/v1`
3. Configure the endpoint in Settings if needed

## Tech Stack

- **React 19** with Vite
- **Tailwind CSS 4** for styling
- **react-pdf** for PDF rendering
- **idb-keyval** for IndexedDB persistence
- **lucide-react** for icons

## License

MIT
