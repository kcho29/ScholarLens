# ScholarLens for Mac

A reader for papers, slides and articles, with an assistant that knows where you are in the document. It opens PDF,
PowerPoint (`.pptx`), Markdown, HTML and plain text files, and web articles, arXiv and DOI pages from a link.

## Build and run

You need macOS 15 or later and Xcode. It was last checked with Xcode 26.6 on a Mac with Apple silicon. The release build
also contains code for Intel Macs, which has not been tried.

```sh
native/scripts/bundle.sh release
open native/build/ScholarLens.app
```

The first build fetches three Swift packages. To keep the app, move `ScholarLens.app` to your Applications folder.

The app is signed ad hoc, which means without an Apple developer account:

- **On the Mac that built it**, it opens normally.
- **On another Mac**, a downloaded copy is blocked by Gatekeeper at first. Try to open it once, then choose Open Anyway in System
  Settings › Privacy & Security. Building it there avoids this.
- **After a rebuild**, macOS sees a different app. If you saved a Gemini key, it can ask whether ScholarLens may use it.
  Enter your login password and choose Always Allow. If you refuse, only Gemini stops working.

## Your library

Everything is kept in `~/Library/Application Support/ScholarLens`: one small JSON file per record, the original files in
`files/`, and downloaded engines and models in `Engine/` and `Models/`. The Gemini key is in your login keychain instead.
Quit the app before you copy the folder as a backup.

To use another folder, for example to try something out, set `SCHOLARLENS_HOME`:

```sh
SCHOLARLENS_HOME=/tmp/trial native/build/ScholarLens.app/Contents/MacOS/ScholarLens
```

### Bring over a web library

1. **Stop the web app and leave it stopped.** Loading it when its `.scholarlens-data` copy is lost or incomplete can
   replace stored papers with empty ones.
2. Export the library as described in [scripts/web-export](scripts/web-export/README.md).
3. In Settings › Library, choose the exported folder. Projects, documents, notes and chats are added to what you have, and
   anything that could not be imported is listed.

## Models

Choose where answers come from in Settings › Models.

- **Built-in.** Runs a model on this Mac, and your documents stay on it. The app downloads the
  [llama.cpp](https://github.com/ggml-org/llama.cpp) engine (18 MB) and the model you pick (from 3.4 GB) and checks both
  against known checksums. Models you already have in LM Studio are listed too and used where they are. Needs Apple silicon.
- **Another server.** LM Studio (`http://127.0.0.1:1234/v1`), Ollama (`http://127.0.0.1:11434/v1`), or any server that
  speaks the OpenAI API. Start it first and load a model. A server on another computer can be reached through SSH, set up in
  the same place.
- **Gemini.** Needs a key from [Google AI Studio](https://aistudio.google.com/apikey). Your questions, and the parts of
  your documents they need, are sent to Google.

## Reading a paper

**Continue reading** opens a paper at its saved page. The name filter narrows the current library view. Quick Open
searches across the library, including passages and commands.

In a PDF, the strip under the paper shows the visible pages and the pages you marked. Point along the strip to preview a
heading or a note, then click to jump. The marked pages menu lists the individual passages. If you follow a note,
a page reference or a search result, **Back to p.** returns to your original place. Choose the × beside it to stay.
Turning a page normally does not start a new return point.

In **Contents**, open a heading’s context menu to ask about that section or study it. You can also choose **Source**
in document chat to pin the current page or choose several sections. A pinned page stays selected when you move to
another page. **Whole document** lets the app look for relevant pages again. Sections use the page ranges in the
outline, so sections that start on the same page can share text. Choosing a source does not send a question.

On smaller windows the outline and notes take turns sharing space with the paper. Widening the window restores the
panels you had open. Drag either divider to resize it, or double-click to reset it.

## Shortcuts

All of these except F and the plain arrows are also in the menu bar, dimmed when they do not apply.

| Library | | Reading | |
|---|---|---|---|
| Add files | ⌘O | Previous, next page or slide | ⌥⌘← ⌥⌘→, or ← → |
| Add from link | ⇧⌘L | Go to page | ⌥⌘G |
| Open folder as project | ⇧⌘O | Zoom in, zoom out, actual size | ⌘+ ⌘− ⌘0 |
| New project | ⇧⌘N | Fit width, fit page | ⌘9 ⌥⌘9 |
| Quick open | ⌘K | Single page, two pages, book | ⌘1 ⌘2 ⌘3 |
| Filter documents | ⌘F | Return to your place in a PDF | ⌃⌘B |
| Show or hide sidebar | ⌃⌘S | Show or hide notes and chat | ⌃⌘I |
| Open the selected document | ⌘↓ | Find, next, previous | ⌘F ⌘G ⇧⌘G |
| Quick Look | ⌘Y | Full screen | F, and Esc to leave |
| Rescan folder | ⌘R | Back to library | ⌘[ |
| Delete | ⌘⌫ | Export annotations | ⇧⌘E |

| Selected text and notes | | Side panel | |
|---|---|---|---|
| Highlight in yellow, green, blue, pink | ⌃⌘1 to ⌃⌘4 | Show or hide | ⌃⌘I |
| Comment | ⌃⌘N | Notes, document, project, tutor | ⌥⌘1 to ⌥⌘4 |
| Define | ⌃⌘L | Stop answering | ⌘. |
| Explain | ⌃⌘E | Clear chat | ⇧⌘K |
| Cross-reference | ⌃⌘R | Choose a page or sections | ⌥⌘L |
| Add a note to the page | ⌃⌘M | Quote in your reply | ⌘' |
| Show on page | ⌘J | Back to the list of notes | ⌥⌘[ |
| Delete annotation | ⌥⌘⌫ | End tutor session | ⌥⌘. |

## Tests

```sh
cd native
scripts/test.sh
```

These use temporary folders and no network. A few more run only when asked:

| What | Command |
|---|---|
| Clicks, keys and drops in the library. Run `scripts/bundle.sh` first. | `SCHOLAR_INTERACTION=1 scripts/test.sh "InteractionTests|ReaderDocumentTests|ReaderWindowTests"` |
| The login keychain, with an entry of its own | `SCHOLARLENS_KEYCHAIN_TESTS=1 swift test --filter FileLibraryStoreTests` |
| The real engine and a model. Uses the network. | `SCHOLARLENS_HOME=$(mktemp -d) SCHOLARLENS_LIVE_MODEL=/path/to/model.gguf swift test --filter LiveEngineTests` |
| Search over 500 documents | `SCHOLAR_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --filter SearchBenchmark` |
| Drawing an answer as it arrives | `SCHOLARLENS_PERF=1 swift test --filter StreamingCost` |
| Export from the web app | See [scripts/web-export](scripts/web-export/README.md#test-it) |

[DESIGN.md](DESIGN.md) has the rules for the look, and a test checks that screens take their colours from the theme. The theme
comes from Meta's Astryx, copied into [Vendor/Astryx](Vendor/Astryx/VENDOR.md) under its MIT license.

Set `SCHOLAR_SNAPSHOTS` and `SCHOLARLENS_SNAPSHOTS` to an existing folder to keep pictures of the screens the tests draw.

`swift scripts/make-icon.swift` draws the app icon again. [PARITY.md](PARITY.md) compares the app with the web app.
