# Export a web library

Copies a ScholarLens library out of the browser and into a folder the Mac app can import. It only reads: nothing in the
browser is changed or removed. It needs Node 20.12 or later and nothing else.

## Use it

1. **Stop the web app** (Control-C where `npm run dev` runs) and close its tabs. Do not start it again until the library
   is safely in the Mac app. [Why](#why-the-web-app-must-stay-stopped)
2. From the repository, run:

   ```sh
   node native/scripts/web-export/export.mjs
   ```

3. Open the address it prints **in the browser and profile where you used ScholarLens**.
4. Check that the numbers look right, then choose Export library.
5. Import the new folder in the Mac app. Compare its counts with the ones in Terminal.
6. Press Control-C in Terminal.

| Option | Meaning | Default |
|---|---|---|
| `--port` | The port the web app ran on. | `5173` |
| `--host` | The name in the web app's address: `localhost`, `127.0.0.1` or `::1`. | `localhost` |
| `--out` | Where to put the exported folder. Not inside this repository. | `~/Documents/ScholarLens Exports` |

### It says there is no library

A browser keeps a separate library for every address. `http://localhost:5173`, `http://127.0.0.1:5173` and
`http://localhost:4173` are three different ones, and so are two browsers or two profiles. Use exactly the address, browser
and profile you used before. Looking in the wrong place changes nothing.

## What you get

A new folder, `ScholarLens library <date> <time>`, never written over an older one:

- `documents.json`, `state.json` and `blobs/<id>.bin`: the shape `WebLibraryImporter` reads
- `manifest.json`: counts, the size and SHA-256 of every file, and what was unusual

The folder is called `….incomplete` until every file has been read back from disk and matches the browser's size and
SHA-256. A failed export is removed; only a crash can leave an `.incomplete` folder, which you can delete.

- **Documents without contents** are listed on the page, in Terminal and in the manifest. Their details are exported,
  but the Mac app cannot import a document without its file.
- **Older papers.** The first version kept papers under another name, and the web app never removed that copy. It is used
  for a paper that has lost its contents. Papers found only there are included unless you untick the box; you may have
  deleted some of them.
- **The Gemini key** is left out unless you tick the box, because it would be saved as plain text.
- **Changed on the way:** folder permissions are dropped (link folders again in the Mac app), ids that cannot be file names
  get a new one, and half an emoji left by a cut-off text becomes `�`, since Swift cannot read a file containing one.

The folder holds your papers and notes, readable only by your account. If iCloud Drive syncs your Documents folder, it will
upload it; use `--out` to avoid that.

## Why the web app must stay stopped

Under `npm run dev` the web app also keeps a copy in `.scholarlens-data/` on disk, and trusts that copy over the browser. The
copy gets a file only when a paper is added while it is running. So with a library older than the copy (made before the
copy existed, or after `.scholarlens-data/` was deleted or the repository was cloned again):

1. Open the web app. If there are notes or tutor sessions, this alone writes `state.json`; otherwise the next change
   to a project, chat or setting does. No click is needed, and nothing warns you.
2. Add or remove one paper. It writes `documents.json`, which lists every paper, and at most the new paper's file.
3. Reload. The app reads the list, finds no files for the older papers, and saves those empty records over the
   browser's copy.

The older papers' contents are then gone from the browser. This was reproduced in a throwaway browser. After step 1 alone, a
library with a project looks empty when reloaded, but its papers are still in the browser: stop there and export.

This script never loads the web app or Vite. It answers on both loopback addresses only, refuses to start if anything already
uses the port, sends an old tab to the export page, and stops if a service worker controls the address.

## Test it

```sh
NODE_MODULES=/path/to/node_modules node --test native/scripts/web-export/test/export.test.mjs
```

This runs the real web app from a scratch copy in a headless Chrome with a temporary profile, exports its library, checks
that the browser's data is identical before and after, and imports the result with the Mac app's own importer. It needs
Node 22 or later, the web app's `node_modules`, Google Chrome (or `CHROME`), Swift, and about 1 GB of free space.
