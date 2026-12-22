# Parity checklist

What the Mac app must do to match the web app. Every row was read out of the web source at commit `32e614b`, not out of the README.
The Mac app is done when every row in sections 1 to 21, every bug row and every addition row is `pass`, or `changed` with a reason, and has evidence.

## How to use it

- **Status** is one of `untested`, `pass`, `fail`, `changed` (the Mac deliberately differs; say why in Evidence).
- **Evidence** names the thing that proves it: a test name, a screenshot in the PR, or what was typed and what happened. "Looks right" is not evidence.
- Quoted text, numbers and colours are the web app's exact values. Mac wording may follow Mac conventions, but the information shown must be the same. Numbers may not drift.
- **BUG-nn** in a row means the web app gets that behaviour wrong. Test the correct behaviour from [section 22](#22-web-app-bugs-the-mac-app-must-not-copy), not the web behaviour.
- "Browser only" rows have no Mac equivalent to build; the test says what replaces them.
- IDs are stable. Add new rows at the end of a group and never renumber.
- When reading a prompt, budget or payload, test against a local stub server that records the request body.

## What was read

Source files are given by name. All of these are mounted, starting from `src/App.jsx`:

| Folder | Files |
|---|---|
| `src/` | `main.jsx`, `App.jsx`, `index.css` |
| `src/contexts/` | `AppContext.jsx` |
| `src/pages/` | `HomePage.jsx`, `LibraryPage.jsx`, `ReaderPage.jsx`, `SettingsPage.jsx` |
| `src/components/` | `Navigation.jsx` |
| `src/components/Reader/` | `ReaderMain.jsx`, `ReaderSidebar.jsx`, `ReaderRail.jsx`, `SearchBar.jsx`, `SlideshowViewer.jsx`, `ArticleViewer.jsx`, `ReaderErrorBoundary.jsx` |
| `src/components/PDFViewer/` | `SelectionTooltip.jsx`, `HighlightOverlay.jsx`, `TextBoxOverlay.jsx` |
| `src/components/ContextRail/` | `MarginaliaTab.jsx`, `DocumentChatTab.jsx`, `ProjectChatTab.jsx`, `TutorTab.jsx`, `ChatMessage.jsx`, `MarkdownRenderer.jsx`, `QuoteTooltip.jsx` |
| `src/services/` | `documentTypes.js`, `geminiProvider.js`, `llm.js`, `pptxParser.js`, `ragSearch.js`, `sshTunnel.js`, `storage.js`, `syncService.js`, `textExtractor.js`, `webArticleService.js` |
| repo root | `vite.config.js` |

Not mounted by anything, so out of scope: `Layout/WorkspaceLayout.jsx`, `Sidebar/FileExplorer.jsx`, `Sidebar/SettingsModal.jsx`, `PDFViewer/PDFReader.jsx`, `ContextRail/ContextRail.jsx`, `ContextRail/SpoilerToggle.jsx`, `Viewers/PDFViewer.jsx`, `Viewers/SlideshowViewer.jsx`, `Viewers/MarkdownViewer.jsx`, `Viewers/HTMLViewer.jsx`, `Viewers/TextViewer.jsx`. Where a name exists twice (`SlideshowViewer.jsx`), references mean the one in `Reader/`.

Defined in mounted files but never called, so also not behaviours to port: `chatCompletion`, `fetchArticle`, `extractSurroundingContext`, `clearCachedText`, `clearAllCachedText`, `pushStateNow`, `pushDocuments`, `setProjectChat`, and `extractTextFromPPTX` (reachable only through a path no viewer takes).


## 1. App shell, home and navigation

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| NAV-01 | Four destinations: Home, Library, Reader, Settings. The app always starts on Home when opened at the root address, with no document open. | `App.jsx:21`, `Navigation.jsx:28`, `AppContext.jsx:468` | Launch with a saved library. Every destination is reachable from the menu bar and the window; no document opens by itself. | untested | |
| NAV-02 | The document you had open stays open when you visit Library or Settings and return to Reader. Choosing a folder in Library closes it. | `AppContext.jsx:153`, `AppContext.jsx:192` | Open a PDF, open Settings, return: same document. Then select another folder in Library: no document is open. | untested | |
| NAV-03 | Home shows three counts: Documents (all), Annotations (all documents) and Conversations. The last one is really the number of messages in the current folder's project chat. | `HomePage.jsx:13`, `HomePage.jsx:41` | BUG-41. If the Mac shows counts, compare them with the stored data. | untested | |
| NAV-04 | Home shows "Recent Documents" when there is at least one: the 4 newest by added date across all folders, with name and date. Clicking opens the reader. | `HomePage.jsx:136` | Add 5 documents in two folders. Recents (or File > Open Recent) lists the newest 4 or more, newest first, and opens them. | untested | |
| NAV-05 | Home has "Open Folder", which only goes to the Library page, and "Start Reading", which goes to the Reader. | `HomePage.jsx:30` | Open Folder is available from the first screen and opens the folder panel directly. | untested | |
| NAV-06 | Home explains the features in six blurbs. Marketing copy, no behaviour. | `HomePage.jsx:66` | Not required. Check the first-run screen instead (MAC-08). | untested | |
| NAV-07 | Reader layout is sidebar, document, rail. Default widths are 280 and 380 points; both clamp to 200 to 500 while dragging the divider. | `ReaderPage.jsx:13`, `ReaderPage.jsx:46` | Drag both dividers to their limits. Record the limits used if they differ on purpose. | untested | |
| NAV-08 | Sidebar and rail collapse independently. Tooltips: "Hide sidebar" / "Show sidebar", "Hide chat panel" / "Show chat panel". | `ReaderPage.jsx:137`, `ReaderPage.jsx:151` | Toggle each from its button and its menu item. The document keeps its page and zoom. | untested | |
| NAV-09 | Panel widths and collapsed state are not saved; every launch starts at the defaults with both panels open. | `ReaderPage.jsx:24` | Improvement allowed: the Mac may restore them. Resize, quit, relaunch and note which. | untested | |
| NAV-10 | The reader without a document shows "Select a Document" and "Choose a document from the sidebar to start reading". | `ReaderMain.jsx:555` | Delete the open document. The empty state appears and nothing crashes. | untested | |
| NAV-11 | The reader with an empty library shows "No Documents Found", "Upload some documents to get started." and a link to the library. | `ReaderPage.jsx:92` | Start with an empty library. A clear way to add documents is on screen. | untested | |
| NAV-12 | While the library loads the reader shows "Loading your library...". | `ReaderPage.jsx:83` | Launch with a large library. No false "empty" state appears first (BUG-42). | untested | |
| NAV-13 | The rail has four tabs: Marginalia (default), Document, Project, Tutor. The chosen tab survives switching documents but not relaunching. | `ReaderRail.jsx:16`, `AppContext.jsx:29` | Choose Tutor, switch documents: still Tutor. Relaunch: Marginalia. | untested | |

## 2. Library

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| LIB-01 | Supported types and extensions: PDF `.pdf`; text `.txt`; Markdown `.md`, `.markdown`; HTML `.html`, `.htm`; PowerPoint `.pptx`. Extension matching ignores case. | `documentTypes.js:7`, `documentTypes.js:100` | Add one file of each extension, including `A.PDF` and `B.HTM`. All get the right type and viewer. | untested | |
| LIB-02 | For picked or dropped files the MIME type decides first, then the extension. | `documentTypes.js:75` | BUG-39. Extension or UTType must agree with LIB-01. | untested | |
| LIB-03 | The file picker allows several files and filters to the supported extensions. | `LibraryPage.jsx:255` | Select three files at once. All three appear. Unsupported files cannot be chosen. | untested | |
| LIB-04 | Dropping files on the library adds every supported file and ignores the rest without a message. The drop area highlights while dragging. | `LibraryPage.jsx:56`, `LibraryPage.jsx:68` | Drop a PDF, a PNG and a `.docx` together. The PDF is added, the others are not, and nothing crashes. A dropped folder is imported (MAC-24). | untested | |
| LIB-05 | An added file goes into the folder you are looking at, or is uncategorised at the top level. | `LibraryPage.jsx:79`, `AppContext.jsx:761` | Add a file inside a folder and one at the top level. Each appears only in its own place. | untested | |
| LIB-06 | Adding a file copies its bytes. The original can be moved or deleted afterwards. | `AppContext.jsx:747` | Add a PDF, delete the original, relaunch, open it. | untested | |
| LIB-07 | Nothing is deduplicated: adding the same file twice gives two entries with their own ids. | `AppContext.jsx:748` | Add the same PDF twice. Two independent entries exist; annotating one leaves the other alone. | untested | |
| LIB-08 | The last file added becomes the active document. The library page stays where it is. | `AppContext.jsx:163` | Add a file in the library: the library stays. Add one from the reader sidebar: it opens (BUG-60). | untested | |
| LIB-09 | Top level lists folders first, newest created first, then uncategorised documents, newest first. | `LibraryPage.jsx:116`, `LibraryPage.jsx:121` | Create folders and documents in a known order and compare. | untested | |
| LIB-10 | Documents inside a folder do not appear at the top level. There is only one level of folders. | `LibraryPage.jsx:127` | Import a folder. Its documents are listed only inside it. | untested | |
| LIB-11 | A document row shows name, date, and size: "Unknown size" when missing, otherwise KB or MB with one decimal, 1024-based (1023 KB still reads as KB). | `LibraryPage.jsx:136`, `LibraryPage.jsx:331` | Check a 500 KB, a 1.5 MB and an unreadable file. Mac decimal units are fine if noted. | untested | |
| LIB-12 | Each document type has its own icon; a web article falls back to the generic icon in the library but has a globe in the reader sidebar. | `LibraryPage.jsx:144`, `ReaderSidebar.jsx:36` | Each type is distinguishable in both lists. | untested | |
| LIB-13 | A folder row shows its name and "Created" date, with a different icon for imported disk folders. | `LibraryPage.jsx:291` | Compare with a known creation date. | untested | |
| LIB-14 | The header shows the folder name (or "Document Library") with a "Library" breadcrumb back to the top, and counts such as "2 folders • 1 document". | `LibraryPage.jsx:158` | Check counts of 0, 1 and 2 of each (BUG-42 for "1 folders"). | untested | |
| LIB-15 | Empty states: "No Documents Yet" at the top, "Empty Folder" inside a folder, both with "Upload documents to start reading". | `LibraryPage.jsx:275` | View both with no content. | untested | |
| LIB-16 | Deleting a document from the library happens at once, without asking. | `LibraryPage.jsx:346` | BUG-36. Delete, then recover it by undo or refuse in the confirmation. | untested | |
| LIB-17 | Deleting a folder asks "Delete this folder and its contents?" first. | `LibraryPage.jsx:309` | Cancel keeps everything. Confirm removes the folder and its documents (BUG-05). Files on disk are untouched. | untested | |
| LIB-18 | Opening a document sets it active and goes to the reader. | `LibraryPage.jsx:338` | Double-click and press Return on a row. Both open it. | untested | |
| LIB-19 | The reader sidebar lists the documents of the current folder (or uncategorised ones), newest first, with icon, name and date, and marks the open one. | `ReaderSidebar.jsx:26`, `ReaderSidebar.jsx:217` | Open a document from a folder. Its siblings are listed and it is highlighted (BUG-35 when opened from recents). | untested | |
| LIB-20 | The sidebar can add files (same types, several at once) to the current folder. | `ReaderSidebar.jsx:48`, `ReaderSidebar.jsx:114` | Add two files while reading inside a folder. Both land in that folder. | untested | |
| LIB-21 | Deleting from the sidebar takes two clicks on the same row: trash, then "Delete", with an X to cancel. Only one row can be armed. | `ReaderSidebar.jsx:58`, `ReaderSidebar.jsx:232` | Cancel keeps the document. Confirm deletes it. Asking about another row disarms the first. | untested | |
| LIB-22 | An empty sidebar list reads "No documents in this folder", or "in this view" at the top level. | `ReaderSidebar.jsx:212` | Open an empty folder. | untested | |
| LIB-23 | The sidebar header shows "Documents" or the folder name, and "Back" returns to the library at the same folder. | `ReaderSidebar.jsx:101`, `ReaderSidebar.jsx:133` | Go back from a folder document. The library still shows that folder. | untested | |
| LIB-24 | A folder can be created only by importing a directory. There is no "new empty folder", rename, or move between folders. | `LibraryPage.jsx:187` | Confirm import works. Extra commands on the Mac are additions, not parity. | untested | |

## 3. Folder import

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| FOLD-01 | "Open Folder" appears only at the top level. It asks for a directory and creates a folder with the directory's name. | `LibraryPage.jsx:188`, `AppContext.jsx:584` | Import a folder called `Papers`. A folder named `Papers` appears. | untested | |
| FOLD-02 | Only files directly inside are read. Subfolders are skipped. | `AppContext.jsx:609` | Import a folder with a nested PDF. The nested one is not imported. | untested | |
| FOLD-03 | Only supported extensions are imported, decided by file name alone. | `AppContext.jsx:611` | Include `.png`, `.docx`, `.DS_Store` and `._paper.pdf`. None is imported. | untested | |
| FOLD-04 | Imported documents use the file's modification date, not the import date, so sorting follows file dates. | `AppContext.jsx:626` | Import files with known modification dates and check the order. | untested | |
| FOLD-05 | A file that cannot be read is skipped and the rest continue. Nothing is shown. | `AppContext.jsx:614`, `AppContext.jsx:632` | Remove read permission from one file. The others import and the Mac names the one that failed. | untested | |
| FOLD-06 | After import the new folder is selected and no document is open. | `AppContext.jsx:637` | Import and look: folder contents, no reader. | untested | |
| FOLD-07 | Cancelling the picker changes nothing. | `AppContext.jsx:645` | Cancel. No folder is created and no error appears. | untested | |
| FOLD-08 | Importing the same directory twice creates two separate folders. | `AppContext.jsx:594` | Import twice. Either two folders or a rescan of the first is fine; record which. No document is lost. | untested | |
| FOLD-09 | "Refresh" appears only inside a folder that still has its directory handle. It reads "Scanning..." and is disabled while running. | `LibraryPage.jsx:197` | Refresh is offered for an imported folder, also after relaunch (BUG-07), and not for others. | untested | |
| FOLD-10 | Refresh adds files whose names are new. | `AppContext.jsx:681`, `AppContext.jsx:697` | Add a file on disk, refresh twice. It is added exactly once (BUG-06). | untested | |
| FOLD-11 | Refresh removes documents whose names are no longer on disk, with their annotations. | `AppContext.jsx:723` | Remove a file on disk, refresh. Its entry goes. Documents that never came from the directory stay (BUG-08). | untested | |
| FOLD-12 | A renamed file is seen as one removed and one added, so its annotations are lost. | `AppContext.jsx:684` | Rename an annotated file and refresh. Matching web behaviour is acceptable; keeping the annotations is better. Record which. | untested | |
| FOLD-13 | A file whose contents changed but not its name is not re-read. | `AppContext.jsx:697` | BUG-09. | untested | |
| FOLD-14 | Refresh asks for permission again when needed and says "Permission to read this folder was denied." on refusal. | `AppContext.jsx:666` | Remove access to the folder, or unplug its volume, then refresh. A clear message appears and no documents are deleted. | untested | |
| FOLD-15 | An unsupported browser gets a message to use Chromium. Browser only. | `AppContext.jsx:585` | Not applicable. Mark `pass` when FOLD-01 passes. | untested | |

## 4. URL import

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| URL-01 | The library has a "Paste article URL..." field with an Import button. Return submits. The button is disabled when the field is blank or a fetch is running. | `LibraryPage.jsx:212` | Import with Return and with the button. A blank field cannot be submitted. | untested | |
| URL-02 | The reader sidebar has the same field behind a link button ("Paste URL...", "Add"). It focuses itself, Escape closes it, and success clears and closes it. | `ReaderSidebar.jsx:107`, `ReaderSidebar.jsx:176`, `ReaderSidebar.jsx:85` | URL import works while reading, by keyboard alone. | untested | |
| URL-03 | Surrounding spaces are trimmed. Text that is not a full URL gives "Please enter a valid URL" (library) or "Invalid URL" (sidebar). `example.com` without a scheme is rejected. | `LibraryPage.jsx:23`, `ReaderSidebar.jsx:68` | Try spaces around a valid URL, plain words, and no scheme. Assuming `https://` is a fine improvement. | untested | |
| URL-04 | Editing the field clears the error. A failed import keeps the typed URL; a successful one clears it. | `LibraryPage.jsx:223`, `LibraryPage.jsx:48` | Fail once, check the text is still there, fix it, succeed. | untested | |
| URL-05 | The request is a GET with a desktop browser User-Agent and HTML Accept headers. Redirects are followed and the final URL is what gets stored. | `vite.config.js:58`, `vite.config.js:71` | Import a shortened link. "View original" opens the final address. | untested | |
| URL-06 | The request is given up after 10 seconds with "Request timed out (10s)". | `vite.config.js:59`, `vite.config.js:94` | Point it at a stub that never answers. The message appears after about 10 s and the app stays responsive (BUG-37 for slow bodies). | untested | |
| URL-07 | A PDF response is stored as a PDF named after the last part of the final URL path, or `document.pdf`. | `LibraryPage.jsx:37`, `vite.config.js:73` | Import a direct PDF link and one whose path ends in `/`. Type is PDF, names as described. | untested | |
| URL-08 | HTML and XHTML responses become a web article. Anything else gives "Unsupported content type: X. Only HTML pages and PDFs are supported." | `vite.config.js:82` | Import an image URL and a JSON URL. Nothing is added and the type is named. | untested | |
| URL-09 | Readability picks the article body. If it finds none: "Could not extract article content. The page may not contain a readable article." | `webArticleService.js:49` | Import a normal article, an empty page, and one that is not UTF-8 (BUG-71). | untested | |
| URL-10 | The stored article is the cleaned HTML plus title, byline, site name, excerpt, plain text and URL. The document is named by the title, or the host name when the title is empty. | `webArticleService.js:71`, `AppContext.jsx:932` | Import a page with and without `<title>`. Compare all fields. | untested | |
| URL-11 | Relative links and images resolve against the final URL. | `webArticleService.js:53` | Import a page with relative images. They load and links point to the right site. | untested | |
| URL-12 | Article HTML is sanitised: no scripts or event handlers. `iframe`, `target` and `rel` are kept. | `webArticleService.js:65` | Import a page with `<script>`, `onerror=` and `javascript:` links. None runs or survives. | untested | |
| URL-13 | The import goes into the current folder and becomes the active document. | `LibraryPage.jsx:42`, `AppContext.jsx:940` | Import inside a folder. It is listed there. | untested | |
| URL-14 | Network failures show the underlying message under the field. | `vite.config.js:91`, `LibraryPage.jsx:242` | Import with networking off, from an unknown host, and a 404 page (BUG-70). The message says what to do. | untested | |

## 5. PDF reader

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| PDF-01 | A PDF opens in two-page view, paired spread, at 120% zoom. | `ReaderMain.jsx:31`, `ReaderMain.jsx:34` | Open a PDF in a fresh profile. Two pages show side by side. | untested | |
| PDF-02 | Opening a document returns to its saved page. The web reads the saved page, then resets to 1 once the file has loaded. | `ReaderMain.jsx:28`, `ReaderMain.jsx:90`, `ReaderMain.jsx:314` | BUG-02. Read to page 7, open another document, come back, relaunch: page 7 each time. | untested | |
| PDF-03 | The page position is saved for each document on every page change. | `ReaderMain.jsx:322` | Read three documents to different pages, relaunch. All three are right (BUG-03). | untested | |
| PDF-04 | Paired spread shows the current page and the next. Spreads start from whatever page you are on, so jumping to page 4 shows 4-5. | `ReaderMain.jsx:70` | From page 1: 1-2, then 3-4. Jump to 4. Fixed pairs (3-4) are acceptable if recorded; page 4 must be visible. | untested | |
| PDF-05 | Book spread shows page 1 alone on the right, then 2-3, 4-5 and so on. A blank space fills the left of the cover. | `ReaderMain.jsx:59`, `ReaderMain.jsx:768` | Check the cover, the middle, and the last page of an even and an odd length PDF. | untested | |
| PDF-06 | Switching to book spread on an odd page above 1 moves back one page, so the pair containing it shows. | `ReaderMain.jsx:307` | On page 5 switch to book: 4-5 shows. | untested | |
| PDF-07 | Single-page view shows one page. The spread button is only offered in two-page view. | `ReaderMain.jsx:637`, `ReaderMain.jsx:646` | Switch views on page 6. Page 6 stays visible. | untested | |
| PDF-08 | Next and Previous move 2 pages in two-page view, 1 in single. In book view the cover goes to 2, and 2 or 3 go back to 1. Movement clamps to 1 and the last page. | `ReaderMain.jsx:275`, `ReaderMain.jsx:287` | Walk a 1, 2, 9 and 10 page PDF end to end and back in all three modes. | untested | |
| PDF-09 | Previous is disabled on page 1. Next is disabled when the current page is the last. | `ReaderMain.jsx:304` | BUG-31. Next is disabled whenever the last page is already visible. | untested | |
| PDF-10 | Page label: "Pages 3-4 of 10", "Page 1 of 10" for a lone page, "Page ... of ..." while loading. | `ReaderMain.jsx:80` | Compare in each mode, including the cover and a lone last page. | untested | |
| PDF-11 | Zoom goes in steps of 20 points from 50% to 1000%. The label is the rounded zoom. | `ReaderMain.jsx:607` | Zoom to both limits. No blank or crashed page at the top end; steps are even on the way back. | untested | |
| PDF-12 | In two-page view pages are drawn at 0.8 of the shown zoom, so 120% is really 96%. | `ReaderMain.jsx:731`, `ReaderMain.jsx:786` | The Mac should show the true scale. Record the choice. | untested | |
| PDF-13 | View mode, spread and zoom are not saved. They carry over between PDFs while the reader stays open and reset when you leave it. | `ReaderMain.jsx:31` | Zoom to 160%, switch PDFs: still 160%. | untested | |
| PDF-14 | Margin crop is a slider from 0 to 15, step 1, default 0, tooltip "Crop margins: N%". It is saved and shared by all documents. | `ReaderMain.jsx:37`, `ReaderMain.jsx:617`, `ReaderMain.jsx:328` | Set 8, relaunch: still 8. A damaged saved value falls back to 0. | untested | |
| PDF-15 | Crop in single-page view trims N% off top and bottom and N/2% off each side. | `ReaderMain.jsx:725` | Set 10 on a page with a known grid: 10% top and bottom, 5% left and right. | untested | |
| PDF-16 | Crop in two-page view trims only the inner edges by N% and slides the pages together. The 2-point gap goes. | `ReaderMain.jsx:714`, `ReaderMain.jsx:722`, `ReaderMain.jsx:779` | Set 15. The gutter closes, outer margins stay, and highlights stay on their text. | untested | |
| PDF-17 | The text on a page can be selected and copied. | `ReaderMain.jsx:733` | Select across two lines and across two pages, copy, paste. The words are right (BUG-61). | untested | |
| PDF-18 | Links inside the PDF go to their page. | `ReaderMain.jsx:694` | Click a contents link and a citation link. | untested | |
| PDF-19 | Web links in the PDF open. | `ReaderMain.jsx:734` | BUG-28. They open in the default browser and the reader stays. | untested | |
| PDF-20 | A spinner shows while a PDF loads. A broken file shows "Failed to load PDF". | `ReaderMain.jsx:697` | Open a 0-byte `.pdf` and a text file renamed `.pdf`. A message appears and other documents still open. | untested | |
| PDF-21 | A password-protected PDF asks for the password, and asks again if it is wrong. Comes from the PDF library's default. | `ReaderMain.jsx:691` | Open an encrypted PDF. Wrong password asks again, right one opens it, cancel leaves a usable state. | untested | |
| PDF-22 | The Contents tab in the sidebar lists the PDF outline with nested levels indented and page numbers as "p.N". Clicking goes to the page. | `ReaderSidebar.jsx:267`, `ReaderSidebar.jsx:94` | Open a PDF with a three-level outline. Titles, indents and targets match Preview. | untested | |
| PDF-23 | Outline entries without a title read "Untitled". Entries whose target cannot be found point to page 1. | `textExtractor.js:256` | Test a PDF with a broken outline target. The Mac should leave it without a page rather than claim page 1; record it. | untested | |
| PDF-24 | A PDF without an outline falls back to headings guessed from the text, marked "Sections detected from headings (approximate)". | `textExtractor.js:294`, `ReaderSidebar.jsx:318` | BUG-16. Open a paper without an outline; headings appear with the note. | untested | |
| PDF-25 | Contents states: "Select a document to view its contents", or "No table of contents detected" with "This document may not have structured headings". | `ReaderSidebar.jsx:268` | View both. | untested | |
| PDF-26 | Fullscreen hides the navigation bar, sidebar and toolbar but keeps the rail and its toggle. It is an in-window mode, not macOS full screen. | `ReaderPage.jsx:105`, `App.jsx:19`, `ReaderMain.jsx:582` | Enter and leave. Page, zoom and rail state are kept. Go to the library from fullscreen (BUG-63). | untested | |
| PDF-27 | In fullscreen a floating bar offers page, zoom, crop, note, search, view, spread and exit. | `ReaderMain.jsx:859` | Every one of those commands is reachable in full screen. | untested | |
| PDF-28 | The bar hides after 2.5 s at first, and 10 s after the last mouse movement. Moving the mouse shows it; hovering keeps it. | `ReaderMain.jsx:522` | Time it. Using the system's own auto-hide is acceptable if recorded. | untested | |
| PDF-29 | PDF text is read page by page with runs of whitespace turned into one space. | `textExtractor.js:118` | Compare extracted page text with the web on three papers. | untested | |
| PDF-30 | "References" or "Bibliography" and everything after it is left out of the text given to the assistant. Only pages from 70% onwards are searched, the earliest such page wins, and the first match on it is the cut. | `textExtractor.js:134` | Use papers with references in the last 30%, earlier than that, on page 1 of a one-page PDF, and with an appendix after them. Compare with the web. | untested | |
| PDF-31 | A page left empty by that cut is dropped from the list of pages. | `textExtractor.js:189` | References heading first on its page: the text ends at the page before. | untested | |
| PDF-32 | A PDF without text (a scan) opens and reads normally. Search finds nothing and chats get no document text. | `textExtractor.js:122`, `SearchBar.jsx:77` | Open a scanned PDF. No crash; the assistant panel says there is no text. | untested | |

## 6. Search in document

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| SRCH-01 | Command-F (or Control-F) opens the search bar and focuses it. The toolbar button toggles it, tooltip "Search in Document (Cmd/Ctrl+F)". | `ReaderMain.jsx:399`, `ReaderMain.jsx:671`, `SearchBar.jsx:16` | Command-F from the page and from the rail. Pressing it again selects the text in the field. | untested | |
| SRCH-02 | Results update with every keystroke. The first match becomes current and its page is shown. | `ReaderMain.jsx:344`, `ReaderMain.jsx:375` | Type a word slowly in a 300-page PDF. No typing lag and the page follows. | untested | |
| SRCH-03 | Matching ignores case, finds text inside words, and does not overlap: "aa" in "aaaa" is 2. | `ReaderMain.jsx:353`, `ReaderMain.jsx:364` | Check the three rules with a prepared PDF. | untested | |
| SRCH-04 | The query is used as typed, including a trailing space, but a query of only spaces finds nothing. | `ReaderMain.jsx:346` | Search `the ` and three spaces. | untested | |
| SRCH-05 | The counter reads "3 of 17", "0 of 0" with no match, and is hidden when the field is empty. | `SearchBar.jsx:75` | Check all three. | untested | |
| SRCH-06 | Return and Shift-Return go to the next and previous match and wrap around. The buttons do the same and are disabled without matches. | `SearchBar.jsx:23`, `ReaderMain.jsx:385` | Step past the last and before the first match. | untested | |
| SRCH-07 | Escape and the X close the bar, clear the query and remove the highlighting. | `SearchBar.jsx:24`, `ReaderMain.jsx:846` | Close and reopen: the field is empty and nothing is highlighted. | untested | |
| SRCH-08 | Matches on visible pages are highlighted in yellow (`rgba(255, 213, 0, 0.4)`) shortly after the page draws (200 ms). | `ReaderMain.jsx:411`, `ReaderMain.jsx:455` | BUG-18. All matches show, the current one stands out. | untested | |
| SRCH-09 | A search with matches in two-page view shows the matched page as the left page. | `ReaderMain.jsx:378` | The current match is always visible, also at high zoom. | untested | |
| SRCH-10 | The query and open bar carry over to the next PDF and search it at once. | `ReaderMain.jsx:314`, `ReaderMain.jsx:383` | Leave a query open and switch. Either carrying over or clearing is acceptable; no stale count or stale highlight. | untested | |
| SRCH-11 | The search covers the text given to the assistant, so nothing after the references heading is found. | `ReaderMain.jsx:352` | BUG-17. Search for an author who appears only in the bibliography. | untested | |

## 7. Annotations

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| ANN-01 | Selecting text on a page shows a small panel 10 points under the selection, centred on it. | `ReaderMain.jsx:114`, `ReaderMain.jsx:173` | Select a word, a line and a paragraph. The panel is always fully on screen (BUG-29). | untested | |
| ANN-02 | The panel offers four highlight colours, Note, Define, Explain and Cross-Ref. | `SelectionTooltip.jsx:21`, `SelectionTooltip.jsx:185` | All eight actions are present and labelled for VoiceOver. | untested | |
| ANN-03 | Highlight colours: yellow `rgb(255,235,59)`, green `rgb(129,199,132)`, blue `rgb(100,181,246)`, pink `rgb(244,143,177)`. | `SelectionTooltip.jsx:8`, `HighlightOverlay.jsx:7` | Create one of each. Text under them stays readable in light and dark. | untested | |
| ANN-04 | Choosing a colour saves a highlight at once, with no assistant call. | `ReaderMain.jsx:230` | Watch the stub server: no request. | untested | |
| ANN-05 | Note opens a field ("Write your note..."). Return saves, Shift-Return adds a line, Escape or X goes back without saving. An empty note cannot be saved. The note is trimmed. | `SelectionTooltip.jsx:42`, `SelectionTooltip.jsx:126` | Try each key. The result is a yellow comment holding the note. | untested | |
| ANN-06 | Explain opens "How should this be explained?" with an optional prompt, e.g. "in simple terms, for a beginner...". Return submits; empty is allowed. | `SelectionTooltip.jsx:72`, `SelectionTooltip.jsx:36` | Submit empty and with text. Compare the two questions sent (MARG-07). | untested | |
| ANN-07 | Define and Cross-Ref start at once. | `SelectionTooltip.jsx:27` | One click creates the thread and sends the question. | untested | |
| ANN-08 | Clicking elsewhere closes the panel and drops the selection. Clicking inside keeps the selection. | `ReaderMain.jsx:183`, `SelectionTooltip.jsx:64` | Click the panel's empty area, then the page. | untested | |
| ANN-09 | The selection stays visibly marked (`rgba(100,149,237,0.35)`) while the panel is open, also while typing in it. | `ReaderMain.jsx:744` | Open Note and type. The passage is still marked. | untested | |
| ANN-10 | Every new annotation opens in the rail and switches the rail to Marginalia. | `AppContext.jsx:254` | Start on the Tutor tab and highlight. Marginalia shows the new item (BUG-27 when the rail is hidden). | untested | |
| ANN-11 | Positions are stored as percentages of the page box from the top left, with several rectangles per annotation. | `ReaderMain.jsx:154` | Annotate at 100%, check at 50% and 400%, in single, paired and book view, and with crop on. Edges stay within a point. | untested | |
| ANN-12 | Rectangles on one line that touch (within 0.3%) or overlap are merged when drawn, so no dark seams show. Lines match when their centres are within 0.5%. | `HighlightOverlay.jsx:28` | Highlight a line made of many text runs. One even band shows. | untested | |
| ANN-13 | Assistant annotations are drawn in a separate tan `rgb(255,215,150)`, active `rgb(255,200,120)`. | `HighlightOverlay.jsx:21` | An assistant passage is distinguishable from a yellow highlight. | untested | |
| ANN-14 | The active annotation is drawn stronger: yellow `rgb(255,215,0)`, green `rgb(76,175,80)`, blue `rgb(66,165,245)`, pink `rgb(233,30,99)`. | `HighlightOverlay.jsx:14` | Click between two highlights. The emphasis moves. | untested | |
| ANN-15 | Clicking a highlight opens it in the rail. Hovering shows its full text. | `HighlightOverlay.jsx:88`, `ReaderMain.jsx:739` | Click and hover. Where two overlap, both can be reached. | untested | |
| ANN-16 | A highlight with a note has a small round marker at the end of its first line. Clicking it opens the note. | `HighlightOverlay.jsx:109` | Add a note to a highlight: marker appears. Clear the note: it goes. Edit a note box in both places (BUG-59). | untested | |
| ANN-17 | "Add Note Box" turns on placing: crosshair pointer, next click on a page puts a note there, then the mode ends. Clicking the button again cancels. | `ReaderMain.jsx:194`, `ReaderMain.jsx:659` | Place one on the left and one on the right page. Only one per activation. | untested | |
| ANN-18 | A new note box is 200 points wide with its top left corner at the click, and is ready for typing ("Type note here..."). | `TextBoxOverlay.jsx:33`, `TextBoxOverlay.jsx:117` | Place and type without another click. Near an edge the whole box stays reachable (BUG-32). | untested | |
| ANN-19 | Leaving the note or Command-Return saves it. Saving an empty note deletes the box. Escape restores the last saved text. | `TextBoxOverlay.jsx:107`, `TextBoxOverlay.jsx:167` | Try all three on new and existing boxes (BUG-32 for Escape on a new box). | untested | |
| ANN-20 | Typing in a note never triggers page or fullscreen shortcuts. | `TextBoxOverlay.jsx:168` | Type "f" and use the arrow keys. Page and window stay. | untested | |
| ANN-21 | Clicking a saved note edits it. Dragging its header moves it, limited to 0 to 90% across and 0 to 95% down. The X deletes it without asking. | `TextBoxOverlay.jsx:40`, `TextBoxOverlay.jsx:69`, `TextBoxOverlay.jsx:195`, `TextBoxOverlay.jsx:153` | Drag past every edge. The position survives relaunch. Delete can be undone. | untested | |
| ANN-22 | Note text keeps line breaks and wraps long words. | `TextBoxOverlay.jsx:202` | Enter three lines and one 80-letter word. | untested | |
| ANN-23 | With each annotation the web also stores up to 300 characters before and after the passage. Nothing reads it back. | `ReaderMain.jsx:219` | Not required. Imported libraries with this field still load. | untested | |
| ANN-24 | Slides have no annotations: no selection panel and no note boxes. | `ReaderMain.jsx:572`, `SlideshowViewer.jsx:181` | Confirm nothing half-works on slides, or treat support as an addition. | untested | |

## 8. Slides

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| SLD-01 | A `.pptx` opens as one slide at a time from slide 1, with "Slide 1 of N", Previous and Next, disabled at the ends. | `SlideshowViewer.jsx:183` | Walk a deck both ways. | untested | |
| SLD-02 | Left and Right arrows change slide and stop at the ends. They do nothing while typing in a text field. | `SlideshowViewer.jsx:93` | Arrow through, then arrow inside the chat field. | untested | |
| SLD-03 | Each slide shows its pictures above its text on a 16:9 card at most 900 points wide (1200 in fullscreen). It is a text and image summary, not the real slide layout. | `SlideshowViewer.jsx:219` | Compare text and pictures with Keynote. Nothing is missing or duplicated. | untested | |
| SLD-04 | One picture may use 80% of the width, several 45% each, at most 300 points high, never cropped. | `SlideshowViewer.jsx:258` | Check slides with one, two and five pictures. | untested | |
| SLD-05 | Slides are ordered by file number (`slide2` before `slide10`). | `pptxParser.js:31` | BUG-21. A deck of 12 plays in PowerPoint's order, also after reordering. | untested | |
| SLD-06 | Text is collected from every text run in the slide XML, including tables and groups. | `pptxParser.js:112` | Use a slide with a table and a grouped text box. Paragraphs stay apart (BUG-22). | untested | |
| SLD-07 | Only pictures used by the slide itself are shown, not those of the layout or master. | `pptxParser.js:51` | A deck with a logo on the master: no logo in the picture list. | untested | |
| SLD-08 | Speaker notes show under the slide, titled "SPEAKER NOTES", only when there are any and not in fullscreen. | `SlideshowViewer.jsx:311`, `pptxParser.js:71` | Check one slide with and one without notes, in a deck where only slides 2 and 5 have them (BUG-21). | untested | |
| SLD-09 | A thumbnail strip shows every slide, 80 by 50, with its number and first picture. The current one is outlined and clicking jumps. Hidden in fullscreen. | `SlideshowViewer.jsx:333` | Click the first, a middle and the last in a 100-slide deck. | untested | |
| SLD-10 | A slide with neither text nor pictures reads "(Empty slide)". A deck with no slides reads "No slide content". | `SlideshowViewer.jsx:285`, `SlideshowViewer.jsx:304` | Open one of each. | untested | |
| SLD-11 | One damaged slide reads "Error loading slide N"; the others still show. | `pptxParser.js:90` | Damage one slide's XML. | untested | |
| SLD-12 | A file that is not a real `.pptx` shows "Error" and "Failed to load presentation". | `SlideshowViewer.jsx:56`, `SlideshowViewer.jsx:167` | Open a renamed text file and a password-protected deck. | untested | |
| SLD-13 | A spinner shows while the deck is read. | `SlideshowViewer.jsx:157` | Open a 100 MB deck. The window stays responsive. | untested | |
| SLD-14 | The assistant's text is `[Slide N]` with the slide text, then `[Notes]` when there are notes. Each slide counts as one page. | `pptxParser.js:86`, `SlideshowViewer.jsx:47` | Compare the text sent for a two-slide deck with notes. | untested | |
| SLD-15 | Fullscreen hides the toolbar, notes and strip. Escape, F or the arrows still work. No exit button is shown. | `SlideshowViewer.jsx:207`, `SlideshowViewer.jsx:102`, `ReaderMain.jsx:509` | Enter and leave by keyboard and by mouse. | untested | |
| SLD-16 | The slide position is not remembered; a deck always opens at slide 1. | `SlideshowViewer.jsx:30` | BUG-43. Reopen a deck: same slide as before. | untested | |
| SLD-17 | Document chat gets a picture of the current slide (see DCHAT-13). | `SlideshowViewer.jsx:111`, `SlideshowViewer.jsx:127` | Tested there. | untested | |

## 9. Articles, Markdown, HTML and text

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| ART-01 | Web articles, HTML, Markdown and text open in one reading view, at most 720 points wide, with line height 1.7. | `ReaderMain.jsx:575`, `index.css:1560` | Open one of each in a wide and a narrow window. | untested | |
| ART-02 | Text size runs from 88% to 125% in steps of 6.25 points and starts at 100%. The label rounds: 88, 94, 100, 106, 113, 119, 125. Not saved. | `ArticleViewer.jsx:40`, `ArticleViewer.jsx:338` | Step to both ends. Carries over between articles until a PDF or deck is opened. | untested | |
| ART-03 | A web article starts with its title, "byline · site", a "View original" link and a rule. Missing parts leave no stray dot. | `ArticleViewer.jsx:383` | Check articles with both, one and neither. | untested | |
| ART-04 | The toolbar shows the site name (or host) for web articles and a button "Open original article". Both open the browser. | `ArticleViewer.jsx:310` | Click it. | untested | |
| ART-05 | HTML files are sanitised before display. Scripts never run. `iframe` is allowed. | `ArticleViewer.jsx:97` | Open an HTML file with a script, an `onclick` and a form. Nothing runs and local files cannot be read. | untested | |
| ART-06 | Markdown shows headings 1 to 3, bold, italic, quotes, code, links and bullet lists. | `ArticleViewer.jsx:17` | BUG-20. Open a file with every common feature. | untested | |
| ART-07 | Text files show exactly as written, wrapped, in the reading font. `<b>` in a text file is shown, not interpreted. | `ArticleViewer.jsx:432` | Open a file with tags, tabs, long lines, and a non-UTF-8 encoding. | untested | |
| ART-08 | Selecting text gives the same panel and actions as in a PDF. The page is always 1 of 1 and no rectangles are stored. | `ArticleViewer.jsx:177`, `ArticleViewer.jsx:236` | Run all actions of ANN-02 on an article. | untested | |
| ART-09 | The selection stays visible while the panel is open. | `ArticleViewer.jsx:212` | Open Note and type. | untested | |
| ART-10 | Saved highlights are drawn by finding the text again: first occurrence, only within one run of text, in the colour at 40% strength. Assistant passages show in yellow. | `ArticleViewer.jsx:119`, `index.css:1647` | BUG-19. Highlight a sentence with a link in it and a word that occurs twice. | untested | |
| ART-11 | Clicking a highlight opens it in the rail. | `ArticleViewer.jsx:162` | Click each kind. | untested | |
| ART-12 | Highlights in articles have no note marker. | `ArticleViewer.jsx:155` | Optional; a marker as in ANN-16 is better. | untested | |
| ART-13 | The toolbar stays visible in fullscreen, with a button to leave. | `ArticleViewer.jsx:365` | Enter and leave by button and key. | untested | |
| ART-14 | An article has no contents tab entries and counts as one page for every assistant feature. | `textExtractor.js:67`, `textExtractor.js:427`, `ReaderMain.jsx:99` | Contents shows the "none detected" state. A contents list built from headings is an addition. | untested | |
| ART-15 | The assistant's text for a web article is the plain article text saved at import. | `textExtractor.js:428` | Compare with the stored text. | untested | |
| ART-16 | For HTML files the assistant is given the file's source, tags included; for Markdown the raw file. | `textExtractor.js:38`, `textExtractor.js:67` | BUG-15. | untested | |
| ART-17 | A file that cannot be read shows "Error loading document content." | `ArticleViewer.jsx:61` | Remove the stored file behind a document and open it. | untested | |
| ART-18 | There is no find in these documents: Command-F is swallowed and nothing appears. | `ReaderMain.jsx:402` | BUG-26. Find works here too. | untested | |

## 10. Marginalia

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| MARG-01 | The tab lists every annotation of the open document in the order they were made, headed "3 Annotations" or "1 Annotation". | `MarginaliaTab.jsx:380`, `MarginaliaTab.jsx:406` | Create five on mixed pages. Sorting by page is fine if recorded. | untested | |
| MARG-02 | With none: "No Annotations Yet" and "Select text in the PDF to create a context-aware note". | `MarginaliaTab.jsx:242` | View it. | untested | |
| MARG-03 | Each entry shows its kind (Highlight, Note, Margin Note, or the action name), "p.N", the quoted text and the note, each cut to two lines, and for threads "N messages". | `MarginaliaTab.jsx:446` | Check one of each kind, with long text. | untested | |
| MARG-04 | Clicking an entry goes to its page and opens it. | `MarginaliaTab.jsx:423` | Click an entry 50 pages away. The passage is on screen, also in articles (BUG-30). | untested | |
| MARG-05 | The detail shows the kind and page, "Back to list", "Jump to Page", "Delete", and the passage behind "Show selection", hidden by default. | `MarginaliaTab.jsx:255` | Use each control. | untested | |
| MARG-06 | Opening an assistant annotation that has no messages yet sends its first question by itself. | `MarginaliaTab.jsx:57` | Create a Define: exactly one request (BUG-14), also while another thread is answering (BUG-72). Reopen it: no new request. | untested | |
| MARG-07 | The first question is fixed per action. Define: `Define "X". Provide a general definition drawing on broad academic knowledge, then explain how it is used in this specific context.` Explain and Cross-Ref have their own text, and Explain adds `Focus: ...` when a prompt was given. | `MarginaliaTab.jsx:64` | Compare the four strings with the source, byte for byte. | untested | |
| MARG-08 | The question is shown in the thread as the reader's own message. | `MarginaliaTab.jsx:90`, `MarginaliaTab.jsx:344` | Visible, or shown as the action name if recorded. | untested | |
| MARG-09 | Follow-ups use the same thread ("Ask a follow-up question..."). The whole thread is sent every time. | `MarginaliaTab.jsx:87`, `MarginaliaTab.jsx:132` | Ask three follow-ups. The third request holds all earlier messages in order. | untested | |
| MARG-10 | The assistant gets `Selected text: "X"`, then the document only up to the end of the selection, at most 4,000 characters counted back from the selection. | `MarginaliaTab.jsx:112`, `textExtractor.js:519` | Select on pages 1 and 9. Nothing after the selection is in the request (BUG-01), also for a word that occurs twice on the page (BUG-68). | untested | |
| MARG-11 | A cut text starts with `...`, unless a `[Page N]` marker is within its first 100 characters; then it starts at the marker. Pages are labelled `[Page N]`. | `textExtractor.js:551` | Unit test both cases, including exactly 4,000 characters. | untested | |
| MARG-12 | Spoiler Guard is always on here, whatever the setting says. | `MarginaliaTab.jsx:133` | Turn the setting off. The request is unchanged. | untested | |
| MARG-13 | The guard prompt says where the reader is: early up to 30% of the pages (rounded up), middle up to 70%, later after that, with page, total and percent. It asks for 2 to 4 short paragraphs. | `llm.js:16` | Check pages 3, 4, 7 and 8 of 10 against the source text. | untested | |
| MARG-14 | Define uses a wider prompt that allows general knowledge, one or two paragraphs plus one on this use. | `llm.js:47` | Compare the prompt. | untested | |
| MARG-15 | Cross-Ref asks how the passage is used "in other papers in this project". | `MarginaliaTab.jsx:75` | BUG-24. The request holds text from the other papers. | untested | |
| MARG-16 | A new thread is sent without document text when extraction has not finished. | `MarginaliaTab.jsx:112` | Select within a second of opening a 500-page PDF. The Mac waits for the text. | untested | |
| MARG-17 | Highlights, comments and note boxes show their note instead of a chat. "Click to add a note" when empty. | `MarginaliaTab.jsx:256`, `MarginaliaTab.jsx:332`, `MarginaliaTab.jsx:578` | Add a note to a plain highlight. | untested | |
| MARG-18 | Clicking the note edits it. Command-Return or Save saves, Cancel restores. An empty note is allowed. | `MarginaliaTab.jsx:503` | Edit, cancel, save, clear. Then open another annotation while editing (BUG-10). | untested | |
| MARG-19 | Deleting one annotation, in the list or the detail, happens at once and returns to the list. | `MarginaliaTab.jsx:225`, `AppContext.jsx:282` | Delete the open one. The page mark goes too, and undo brings both back. | untested | |
| MARG-20 | "Clean up" asks "Clear all?" with Yes and No, then removes every annotation of this document only. | `MarginaliaTab.jsx:387`, `MarginaliaTab.jsx:233` | No keeps all. Yes clears this document and leaves others. Still gone after relaunch (BUG-04). | untested | |
| MARG-21 | Threads, notes and highlights are saved and return after relaunch. | `AppContext.jsx:965` | Create all kinds, relaunch, compare. | untested | |

## 11. Document chat

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| DCHAT-01 | Without a document: "No Document Selected" and "Open a document to chat about its contents". | `DocumentChatTab.jsx:194` | View it. | untested | |
| DCHAT-02 | An empty chat reads "Ask questions about this document" and "AI has access to the full text". The document name is shown above. | `DocumentChatTab.jsx:206`, `DocumentChatTab.jsx:240` | The Mac must not claim the full text is used (BUG-13). | untested | |
| DCHAT-03 | Asking is disabled until the document's text is ready. | `DocumentChatTab.jsx:330` | Open a large PDF and look at once. The field explains the wait. | untested | |
| DCHAT-04 | Every document has its own chat. Switching documents and back keeps both. | `DocumentChatTab.jsx:24`, `AppContext.jsx:231` | Chat in two documents alternately, switching while an answer arrives (BUG-62). | untested | |
| DCHAT-05 | Document chat is lost on reload. | `AppContext.jsx:21`, `AppContext.jsx:808` | The Mac saves it; test as MAC-14. | untested | |
| DCHAT-06 | "Clear chat" appears once there are messages and clears without asking. | `DocumentChatTab.jsx:222` | Clear. It stays empty after relaunch and can be undone or is confirmed first. | untested | |
| DCHAT-07 | Without chosen sections, the pages that best match the question are sent, at most 8,000 characters. Page 1 is included when it fits. Pages without a match are left out. | `DocumentChatTab.jsx:138`, `textExtractor.js:360` | Compare the chosen pages with the web on three papers and five questions (BUG-12). | changed | The best page is always sent. When all of page 1 does not fit beside it, only the start of page 1 is. The web dropped the best page instead. `theBestPageIsNeverLeftOut` |
| DCHAT-08 | Page score is the number of whole-word matches of the question's words, ignoring case, words of 1 or 2 letters and a fixed stop-word list. Each page costs its length plus 20. A page that does not fit is skipped and smaller ones are still tried. Pages are sent in reading order, labelled `[Page N]`. | `textExtractor.js:377`, `textExtractor.js:401` | Unit test with crafted pages, including ties. | untested | |
| DCHAT-09 | A question of only stop words sends the first 8,000 characters. | `textExtractor.js:381` | Ask "what is this about". | untested | |
| DCHAT-10 | The text chosen for the first question is reused word for word for later ones, so a local server can reuse its cache. It is rebuilt when the sections change, the document changes or the tab is left. | `DocumentChatTab.jsx:125`, `DocumentChatTab.jsx:110` | Ask two questions. The start of both requests is identical (BUG-13 for the second question's own pages). | untested | |
| DCHAT-11 | Section filter: shown only when the document has sections. "Filter by section" becomes "2 sections selected", with a checklist, page ranges and "Clear selection". Guessed sections say "(detected)". | `DocumentChatTab.jsx:262` | Select, clear, switch documents and return: the choice is kept for the session. | untested | |
| DCHAT-12 | With sections chosen, only their pages are sent, at most 10,000 characters, then `[Section text truncated...]`. The question does not affect the choice. | `DocumentChatTab.jsx:131`, `textExtractor.js:337` | Choose two distant sections, then one of 40 pages (BUG-33 for parent sections). | untested | |
| DCHAT-13 | For slides, a PNG of the current slide is sent with the question and the text starts `Currently viewing Slide N.` | `DocumentChatTab.jsx:149`, `SlideshowViewer.jsx:112` | Ask on slide 3. The recorded image shows slide 3. | untested | |
| DCHAT-14 | If the slide picture cannot be made, the question is sent without it. | `SlideshowViewer.jsx:121` | Force a failure. The answer still arrives. | untested | |
| DCHAT-15 | Spoiler Guard is never used here. The general academic assistant prompt is used and the text is labelled `Full document text:`. | `DocumentChatTab.jsx:168`, `llm.js:69` | Compare the request. | untested | |
| DCHAT-16 | The whole chat history is sent with every question. | `DocumentChatTab.jsx:167` | Ask three questions and count the messages in the last request. | untested | |

## 12. Project chat

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| PCHAT-01 | The header reads `Searching in "Papers" (12)`, or `across all documents (40)` at the top level. | `ProjectChatTab.jsx:193` | Check inside a folder and at the top level. | untested | |
| PCHAT-02 | An empty chat reads "Ask questions about your documents" and "AI will search across all papers". | `ProjectChatTab.jsx:206` | View it. | untested | |
| PCHAT-03 | Scope is the current folder, or every document in every folder at the top level. | `ProjectChatTab.jsx:73` | Ask in both places. Compare the documents in the request (BUG-11). | untested | |
| PCHAT-04 | 20,000 characters are shared evenly between the documents that have text. A document that fits goes in whole; a longer one is cut at its share and marked `(truncated)` and `[...document truncated...]`. Unused share is not passed on. | `ProjectChatTab.jsx:82` | Test 1, 3 and 7 documents of known length, one never opened. Share is the rounded-down quotient. | changed | Pages carry `[Page N]` labels, because models guessed page numbers without them, and space that short documents leave goes to longer ones. `pagesOfProjectDocumentsAreNumbered`, `shortDocumentsLeaveTheirSpaceToLongOnes` |
| PCHAT-05 | Documents that were cut are searched for the question, and the 5 best excerpts of 800 characters are added. | `ProjectChatTab.jsx:110` | Ask about something late in a long paper. The excerpt is in the request. | untested | |
| PCHAT-06 | Excerpts come from windows of 800 characters every 400, per page. Score is 1 for each question word found plus 0.5 when it is a whole word. Windows with the same first 100 characters count once. | `ragSearch.js:17`, `ragSearch.js:93`, `ragSearch.js:151` | Unit test scores, order and duplicates, and a Korean question (BUG-64). | untested | |
| PCHAT-07 | Excerpts are labelled `[Source 1: Name, Page 4]`, separated by `---`, with `...` where cut. | `ragSearch.js:120`, `ragSearch.js:179` | Compare the text. | untested | |
| PCHAT-08 | A question of only short or common words adds no excerpts. | `ragSearch.js:23`, `ragSearch.js:58` | Ask "what is it". | untested | |
| PCHAT-09 | This is the only chat that follows the Spoiler Guard setting (on by default). | `ProjectChatTab.jsx:133`, `storage.js:285` | Compare the prompt with the setting on and off (BUG-25). | untested | |
| PCHAT-10 | Each folder has its own chat, saved and reloaded when you return to the folder. | `AppContext.jsx:510`, `AppContext.jsx:973` | Chat in two folders, relaunch, compare. | untested | |
| PCHAT-11 | The top-level chat is not saved and is cleared when you enter a folder. | `AppContext.jsx:158`, `AppContext.jsx:974` | BUG-38. | untested | |
| PCHAT-12 | There is no way to clear a project chat. | `ProjectChatTab.jsx:191` | A clear command is an addition; it must ask first or be undoable. | untested | |
| PCHAT-13 | With no text available at all the question is still sent, without context. | `ProjectChatTab.jsx:117` | Ask in an empty folder. The Mac says there is nothing to search. | untested | |

## 13. Messages and composer (all chats)

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| MSG-01 | Return sends, Shift-Return adds a line. Blank messages cannot be sent. Text is trimmed. | `DocumentChatTab.jsx:326`, `ProjectChatTab.jsx:233`, `MarginaliaTab.jsx:362`, `TutorTab.jsx:478` | In all four chats. Also type Korean or Japanese: Return that ends a composition does not send (BUG-40). | untested | |
| MSG-02 | While an answer arrives, the field and the button are disabled. | `DocumentChatTab.jsx:330` | The Mac may allow typing ahead, but never two answers at once in one chat. | untested | |
| MSG-03 | The answer appears piece by piece with a blinking cursor. | `ChatMessage.jsx:13`, `DocumentChatTab.jsx:173` | Stream 4,000 words. No flicker and no lag. | untested | |
| MSG-04 | The chat jumps to its end when opened. While an answer arrives it follows only if you are within 150 points of the end. | `DocumentChatTab.jsx:40`, `DocumentChatTab.jsx:94`, `DocumentChatTab.jsx:102` | Scroll up during an answer: it stays put. Scroll to the end: it follows again. | untested | |
| MSG-05 | When an answer starts, the view should move to its first line. Works only in the tutor. | `DocumentChatTab.jsx:85`, `TutorTab.jsx:64` | BUG-34. | untested | |
| MSG-06 | Both sides are drawn as Markdown: headings, lists, tables, task lists, strikethrough, links, code and quotes. | `MarkdownRenderer.jsx:21` | Send a sample with all of them. Wide tables and code scroll sideways within the message. | untested | |
| MSG-07 | Maths works with `$..$`, `$$..$$`, `\(..\)` and `\[..\]`. | `MarkdownRenderer.jsx:12` | Show inline and block maths, a matrix, prices in dollars (BUG-69), and a half-finished formula while it streams. | untested | |
| MSG-08 | Broken maths shows as an error in place and does not break the message. | `MarkdownRenderer.jsx:25` | Send `$\frac{1$`. | untested | |
| MSG-09 | Raw HTML in answers is interpreted. | `MarkdownRenderer.jsx:25` | BUG-45. | untested | |
| MSG-10 | Selecting text in a message shows a "Reply" button above it. It puts the text as a quote at the start of the field and focuses it. Not in the tutor. | `QuoteTooltip.jsx:6`, `DocumentChatTab.jsx:52`, `ProjectChatTab.jsx:158`, `MarginaliaTab.jsx:166` | Quote one line and three lines, with a draft already typed: the draft follows the quote. All three lines are quoted. | untested | |
| MSG-11 | Scrolling hides the "Reply" button. | `DocumentChatTab.jsx:40` | Select, then scroll. | untested | |
| MSG-12 | Text in messages can be selected and copied. | `ChatMessage.jsx:10` | Copy a paragraph with maths and a table. | untested | |
| MSG-13 | A failed request adds a message "Error: ..." to the chat. | `DocumentChatTab.jsx:180`, `MarginaliaTab.jsx:150`, `ProjectChatTab.jsx:144`, `TutorTab.jsx:195` | Stop the server and ask. The reason and a retry are shown (BUG-23). | untested | |
| MSG-14 | A half-typed message is lost when you change rail tabs. | `ReaderRail.jsx:48`, `DocumentChatTab.jsx:14` | The Mac should keep the draft. Record which. | untested | |

## 14. Tutor

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| TUT-01 | Without a document: "No Document Selected" and "Open a document to start a tutor session". | `TutorTab.jsx:286` | View it. | untested | |
| TUT-02 | The setup form has Target Scope, sections, Depth Level and an optional Learning Goal. | `TutorTab.jsx:493` | All four are present and usable by keyboard. | untested | |
| TUT-03 | Start is disabled until the text is ready, with "Waiting for document text to load...". | `TutorTab.jsx:599` | Open a large PDF and look at once. | untested | |
| TUT-04 | A blank scope means the whole document. The hint shows its real page count. | `TutorTab.jsx:209`, `TutorTab.jsx:514` | Start blank on a 10-page PDF: scope "Pages 1-10". | untested | |
| TUT-05 | Scope accepts "Pages 5-10", "pages 5 to 10", "Slides 2-4", "Page 3", in any case, with hyphen or en dash. | `textExtractor.js:577` | Unit test each form. | untested | |
| TUT-06 | A scope it cannot read, such as "5-10" or "p. 3", silently means the whole document. | `textExtractor.js:606` | BUG-44. | untested | |
| TUT-07 | Choosing sections overrides the typed scope with the range from their first to their last page. | `TutorTab.jsx:211` | Choose sections and start (BUG-46). Pages between distant sections are not quizzed unless recorded. | untested | |
| TUT-08 | Depth is Recall, Comprehension (default) or Mastery, each with a one-line explanation. | `TutorTab.jsx:14`, `TutorTab.jsx:557` | Switch between them. | untested | |
| TUT-09 | The scope is cut into chunks of 800 words that overlap by 100. Up to 800 words is one chunk. | `textExtractor.js:621` | 800, 801 and 1,600 words give 1, 2 and 3 chunks (the last of 1,600 has 200 words). | untested | |
| TUT-10 | A session starts with a diagnostic: the model gets the first 200 words of the scope, then `...` if cut, and the learning goal, and asks one or two broad questions. | `TutorTab.jsx:224`, `textExtractor.js:677`, `llm.js:168` | Compare the first request with the source prompt. | untested | |
| TUT-11 | During the diagnostic the header shows "Establishing Baseline…". | `TutorTab.jsx:384` | Seen in the first phase only. | untested | |
| TUT-12 | Phases go diagnostic, evaluating, completed. The tags `<evaluation>`, `<response>` and `<status>` drive them; status is CONTINUE, DIAGNOSTIC_COMPLETE or CHUNK_MASTERED, and anything else counts as CONTINUE. | `llm.js:445`, `llm.js:506`, `TutorTab.jsx:109` | Feed canned answers for each status, in lower case, and with none. | changed | The diagnostic also ends after the second answer, because models kept asking. The prompt shows an example status in place of a description that small models copied. `TutorTurnTests`, `PromptParityTests` |
| TUT-13 | Only the text inside `<response>` is ever shown, also while streaming. | `llm.js:434`, `llm.js:477` | Split the tags across chunks of one character. No tag or evaluation text flashes. | untested | |
| TUT-14 | An answer without any tags is shown whole, after it has finished. | `llm.js:450` | Feed plain text, and an answer cut before `</response>` (BUG-65). | untested | |
| TUT-15 | "Thinking..." shows until the first visible words. | `TutorTab.jsx:461` | Delay the stub by 5 s. | untested | |
| TUT-16 | After the diagnostic, the assessment becomes the student baseline and the first question on chunk 1 follows without asking. | `TutorTab.jsx:110` | Feed DIAGNOSTIC_COMPLETE. The second request holds the baseline and chunk 1. | untested | |
| TUT-17 | Every quiz request holds the chunk, depth rules, the previous evaluation, baseline and goal, and only the last 4 messages. Earlier tutor messages are sent with their tags. | `llm.js:108`, `llm.js:411`, `TutorTab.jsx:255` | Record turn 6. Compare with the source prompt. Repeat with Gemini (BUG-58). | untested | |
| TUT-18 | Depth sets how much is needed: 3 to 4 correct answers for Recall, 5 to 6 for Comprehension, 6 to 8 for Mastery. | `llm.js:109` | Compare the three texts. | untested | |
| TUT-19 | When a chunk is mastered, "Section Mastered! Moving to next..." shows for 2.5 s and the first question on the next chunk follows. The new chunk starts without the old evaluation. | `TutorTab.jsx:145` | Feed CHUNK_MASTERED on chunk 1 of 3. | untested | |
| TUT-20 | With more than one chunk the header shows "Section 2/3" and a progress bar of finished chunks. | `TutorTab.jsx:396`, `TutorTab.jsx:417` | 0%, 33% and 67% for three chunks. | untested | |
| TUT-21 | Mastering the last chunk ends the session: "Mastery Achieved!" with depth, scope and number of sections, and "New Session". | `TutorTab.jsx:297` | Finish a one-chunk and a three-chunk session. The conversation can still be read. | untested | |
| TUT-22 | "End session" stops at once without asking and returns to the setup form. The conversation is no longer reachable. | `TutorTab.jsx:269`, `TutorTab.jsx:405` | End while idle and while an answer arrives (BUG-47). | untested | |
| TUT-23 | "New Session" clears the scope, depth and goal. | `TutorTab.jsx:275` | The form is at its defaults, sections included (BUG-46). | untested | |
| TUT-24 | Each document has its own session. An unfinished one continues after relaunch at the same question. | `TutorTab.jsx:22`, `AppContext.jsx:980` | Quit in the diagnostic and in chunk 2, relaunch and answer (BUG-48). | untested | |
| TUT-25 | Older saved sessions without chunks or phases still load. | `storage.js:231` | Import a library with such a session. | untested | |
| TUT-26 | A failed request adds "Error: ..." and the session goes on; answering again retries. | `TutorTab.jsx:195` | Stop the server mid-session, restart it, answer. | untested | |
| TUT-27 | Hidden messages that keep the session moving are never shown. | `TutorTab.jsx:115`, `TutorTab.jsx:161`, `TutorTab.jsx:232` | Look for "[Session started]", "Let's begin the specific section evaluations." and "I am ready for the next section." None appears. | untested | |

## 15. Settings

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| SET-01 | Four sections: LLM Configuration, Spoiler Guard, Appearance, Data & Storage. | `SettingsPage.jsx:139` | The Settings window (Command-comma) covers the same ground. | untested | |
| SET-02 | The provider is Local LLM (default) or Gemini API, and only the chosen one's fields show. | `SettingsPage.jsx:175`, `AppContext.jsx:34` | Switch. The Mac adds the built-in engine and may make it the default. | untested | |
| SET-03 | Local fields: API Endpoint, default `http://127.0.0.1:1234/v1`, and Model Name, default `local-model`. | `SettingsPage.jsx:245`, `storage.js:281` | Check the defaults in a fresh profile. | untested | |
| SET-04 | Gemini fields: API key, hidden with a show button and a link to Google AI Studio, and a model: `gemini-2.5-flash` (default), `gemini-2.5-flash-lite` or `gemini-2.5-pro`. | `SettingsPage.jsx:15`, `SettingsPage.jsx:508` | Paste a key, show and hide it. The link opens the browser. | untested | |
| SET-05 | Provider changes take effect only after "Save Changes", which reads "Saving..." for half a second. Leaving without saving drops them silently. | `SettingsPage.jsx:100`, `SettingsPage.jsx:589` | A Mac settings window may apply at once. Nothing typed is lost silently. | untested | |
| SET-06 | "Test" shows "Testing connection...", then "Connected" or "Connection failed". It tests what is typed, not what is saved. | `SettingsPage.jsx:89`, `SettingsPage.jsx:769` | Test good, wrong and unreachable settings. The Mac also says why it failed. | untested | |
| SET-07 | Opening Settings tests the local endpoint by itself. Gemini is not tested by itself. | `SettingsPage.jsx:127` | Open with the server up and down. Opening Settings never sends a Gemini request. | untested | |
| SET-08 | Changing the provider clears the last test result. | `SettingsPage.jsx:134` | Test, then switch. A late result for the old provider is not shown. | untested | |
| SET-09 | Spoiler Guard is a switch, on by default, that applies at once. | `SettingsPage.jsx:600`, `storage.js:285` | Toggle and relaunch. The text must say it affects project chat only. | untested | |
| SET-10 | Theme applies at once (see THEME). | `SettingsPage.jsx:636` | Set an endpoint, model and key, relaunch, change only the theme, relaunch: all are kept (BUG-57). | untested | |
| SET-11 | Data shows the number of documents and a "Chat History" count, which is messages in the current folder's chat plus all annotations. | `SettingsPage.jsx:671`, `SettingsPage.jsx:704` | BUG-41. | untested | |
| SET-12 | Data shows whether the disk mirror is on: "Checking sync server...", "Synced to disk" or "Browser-only". Browser only. | `SettingsPage.jsx:708` | Not applicable. The Mac shows where the library is kept. | untested | |
| SET-13 | "Clear All Data" asks "Are you sure you want to clear all data? This cannot be undone.", then removes documents, folders, chats, annotations, tutor sessions and positions, and keeps settings. | `SettingsPage.jsx:120`, `storage.js:311` | Cancel, then confirm. Relaunch: library empty, settings and key kept (BUG-49). | untested | |
| SET-14 | "Missing" fields never crash Settings: an older saved profile without newer fields gets their defaults. | `SettingsPage.jsx:26`, `storage.js:277` | Load a settings file with only a theme in it. | untested | |

## 16. Model providers

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| PROV-01 | Local requests are `POST {endpoint}/chat/completions` with `stream: true`, `temperature: 0.7`, `max_tokens: 2048`. No key is sent. | `llm.js:297` | Record a request (BUG-50 for the token limit). | untested | |
| PROV-02 | System text is not sent as a system message. It goes in front of the first user message as `[System Instructions / Context]`, the text, `[End System]`. | `llm.js:275` | Compare byte for byte. If history starts with an assistant message, a user message is added in front. | untested | |
| PROV-03 | The prompt and the document text are joined into one block with `---` between them. The label is `Document text up to the current reading position:` with the guard on, otherwise `Relevant context from the document(s):`. | `llm.js:75`, `llm.js:85` | Compare both. | untested | |
| PROV-04 | Neighbouring messages of the same role are joined with a blank line, so roles always alternate. | `llm.js:231` | Send a history with two user messages in a row. | untested | |
| PROV-05 | A picture is attached only to the last user message, before its text. | `llm.js:256` | Check the payload of a slide question with history. Same for Gemini (BUG-67). The first message still carries the system text. | untested | |
| PROV-06 | Streaming reads `data:` lines, joins split lines and split UTF-8 characters, ignores blank and damaged lines and `[DONE]`. | `llm.js:326` | Replay a stream cut at every byte, with Korean text and emoji. | untested | |
| PROV-07 | Works with LM Studio, Ollama (`http://127.0.0.1:11434/v1`), vLLM and llama.cpp. | `SettingsPage.jsx:252`, `llm.js:312` | One real answer from each that is available. Record which were not tried. | untested | |
| PROV-08 | An HTTP error shows "LLM API error: 500 - body". | `llm.js:321` | Return 400 and 500. The message is readable, not a page of JSON. | untested | |
| PROV-09 | An unreachable server explains itself: the address, start LM Studio or Ollama, check the address, enable CORS. | `llm.js:360` | Stop the server and ask. CORS does not apply on the Mac and must not be mentioned. | untested | |
| PROV-10 | The local test is `GET {endpoint}/models` and passes on any 2xx answer. | `llm.js:535` | Check with an empty model list and with a trailing slash (BUG-66). | untested | |
| PROV-11 | Gemini uses the streaming API with system instruction, roles user and model, temperature 0.7 and at most 2,048 tokens. | `geminiProvider.js:18` | Compare with a stub. A real call needs the user's key. | untested | |
| PROV-12 | Gemini without a key says to set one in Settings. | `geminiProvider.js:26` | Ask with no key. No request is sent. | untested | |
| PROV-13 | Gemini errors are translated: bad key, no permission (403), rate limit (429), otherwise "Gemini API error: ...". | `geminiProvider.js:78` | Feed each (BUG-51 for 400). | untested | |
| PROV-14 | The Gemini test sends "Hi" with 5 tokens and passes when text comes back. No key fails without a request. | `geminiProvider.js:130` | With 5 tokens a thinking model may return no text; the Mac test must not report a good key as bad. | untested | |
| PROV-15 | A cancelled request ends quietly: no error, and the text so far would be kept as the answer. But no button cancels anything in the web app. | `llm.js:356`, `geminiProvider.js:74`, `MarginaliaTab.jsx:125` | Test with the Mac's Stop button (MAC-15). | untested | |
| PROV-16 | In development only, every prompt is written to `llm_debug.log`. | `llm.js:305`, `geminiProvider.js:54`, `vite.config.js:9` | The Mac app writes no prompt or document text to any log. Check Console and the support folder. | untested | |
| PROV-17 | Slow answers have no time limit. | `llm.js:312` | Delay the first word by 3 minutes. The answer still arrives. Then break a stream half way (BUG-73). | untested | |

## 17. SSH tunnel

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| TUN-01 | The tunnel form is under the local provider, folded unless it was enabled or a tunnel is running. | `SettingsPage.jsx:293`, `SettingsPage.jsx:37`, `SettingsPage.jsx:56` | Find it for the endpoint provider. | untested | |
| TUN-02 | Fields and defaults: host, user, SSH port 22, key `~/.ssh/id_ed25519`, remote port 8000, local port 8000. | `SettingsPage.jsx:36`, `AppContext.jsx:41` | Check in a fresh profile. Ports outside 1 to 65535 are refused. | untested | |
| TUN-03 | Connect is disabled without host and user, and while connecting. | `SettingsPage.jsx:455` | Try each. | untested | |
| TUN-04 | It runs `ssh -N -L local:localhost:remote -p port` with `ServerAliveInterval=30`, `ServerAliveCountMax=3`, `StrictHostKeyChecking=accept-new`, `ExitOnForwardFailure=yes`, and `-i key` when a key is given. | `vite.config.js:150` | Read the process list. A host starting with `-` cannot add options. | untested | |
| TUN-05 | It counts as connected if `ssh` is still running after 1.5 s. | `vite.config.js:182` | Test a good host, a wrong port, a host that never answers. The last must not be reported as connected. | untested | |
| TUN-06 | On success the endpoint field changes to `http://localhost:<local port>/v1`. It is used only after Save. | `SettingsPage.jsx:74` | Connect and ask a question at once. It goes through the tunnel. | untested | |
| TUN-07 | Success reads "Tunnel active on localhost:8000" and offers Disconnect. | `SettingsPage.jsx:445` | Connect and disconnect. The process ends. | untested | |
| TUN-08 | Failure shows what `ssh` printed, or "SSH exited with code N". | `vite.config.js:176`, `SettingsPage.jsx:477` | Wrong key, busy local port, unknown host. Each message is readable. | untested | |
| TUN-09 | Opening Settings shows a tunnel that is already running. | `SettingsPage.jsx:56` | Connect, close and reopen Settings. | untested | |
| TUN-10 | Connecting again replaces the running tunnel. | `vite.config.js:147` | BUG-52. Change the remote port and connect again. | untested | |
| TUN-11 | The tunnel closes with the server process. | `vite.config.js:131` | Quit the app, and separately kill it. No `ssh` of ours is left after quitting. | untested | |
| TUN-12 | A tunnel that drops later is not noticed until Settings is reopened. It never reconnects or starts by itself. | `SettingsPage.jsx:56`, `AppContext.jsx:41` | Kill `ssh`. The Mac shows it as disconnected at once. | untested | |
| TUN-13 | Keys with a passphrase and password logins cannot prompt; they fail. | `vite.config.js:165` | Try a key that is not in the agent. It fails with a clear message and does not hang. | untested | |
| TUN-14 | In a production build the form is replaced by advice to enter the remote address. Browser only. | `SettingsPage.jsx:493` | Not applicable. | untested | |

## 18. Persistence

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| PERS-01 | Saved between launches: documents with their bytes, folders, project chats, annotations with threads, tutor sessions, reading positions, settings. | `storage.js:9`, `AppContext.jsx:476` | Create one of each, relaunch, compare all. | untested | |
| PERS-02 | Saved elsewhere: the crop value only. | `ReaderMain.jsx:38`, `ReaderMain.jsx:329` | See PDF-14. | untested | |
| PERS-03 | Never saved: open document, folder and tab, view mode, zoom, text size, panel sizes, document chat, chosen sections, drafts, extracted text. | `AppContext.jsx:458`, `AppContext.jsx:51`, `ReaderPage.jsx:24` | Relaunch does not depend on any of them. Restoring more is an addition. | untested | |
| PERS-04 | Annotations, project chat, positions and settings are written half a second after the last change. Tutor sessions and documents are written at once. | `AppContext.jsx:522`, `AppContext.jsx:980` | BUG-53. Make a change and quit within 100 ms. It is there on relaunch. | untested | |
| PERS-05 | Deleting a document also deletes its annotations and its bytes. | `storage.js:119`, `AppContext.jsx:173` | Look in the library folder. Also its chat, tutor session and position (BUG-54). | untested | |
| PERS-06 | A failed write is only logged. | `AppContext.jsx:551` | Make the library folder read-only and add a note. The Mac says so. | untested | |
| PERS-07 | If loading fails the app starts empty and says nothing. | `AppContext.jsx:500` | Damage one file. The rest loads, the user is told, and the damaged file is not overwritten. | untested | |
| PERS-08 | A library from before documents had types is upgraded: old PDFs get type `pdf`. | `storage.js:83` | Only relevant to MAC-25: a document without a type imports as PDF. | untested | |
| PERS-09 | Extracted text is kept in memory for the session and read once per document. | `textExtractor.js:9` | Open the same document twice. The second time is instant. | untested | |
| PERS-10 | In development, everything except directory handles is mirrored to `.scholarlens-data/` (`state.json`, `documents.json`, `blobs/<id>.bin`), a second after the last change. On load the mirror wins over the browser. | `vite.config.js:227`, `syncService.js:39`, `storage.js:356`, `AppContext.jsx:451` | Not built on the Mac. The folder is the source for MAC-25. | untested | |
| PERS-11 | If the mirror is not available the app works without it and says nothing. | `syncService.js:11` | Not applicable. | untested | |

## 19. Theme

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| THEME-01 | Three choices: System (default), Light, Dark. The change shows at once and is saved. | `SettingsPage.jsx:648`, `AppContext.jsx:987` | Try all three in every window, relaunch. | untested | |
| THEME-02 | System follows macOS while the app runs. | `AppContext.jsx:1001` | Change the macOS appearance with the app open. | untested | |
| THEME-03 | The navigation bar has a button that switches between light and dark: "Switch to Light Mode" / "Switch to Dark Mode". From System it fixes the opposite of what is showing. | `Navigation.jsx:8`, `Navigation.jsx:46` | If the Mac has such a command it always changes what is seen (BUG-55). Otherwise the setting is enough. | untested | |
| THEME-04 | PDF pages stay white in dark mode. | `index.css:1234` | Look at a PDF in dark mode. Highlights keep their colours. | untested | |
| THEME-05 | Articles and text follow the theme. | `index.css:1560` | Read an article in both. Text with its own dark colours stays legible. | untested | |
| THEME-06 | No flash of the wrong theme at launch. The web applies it only after loading. | `AppContext.jsx:988` | Launch with Light chosen on a dark Mac. | untested | |

## 20. Keyboard

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| KEY-01 | Left and Right arrows: previous and next page, or slide. Not while typing. | `ReaderMain.jsx:496`, `SlideshowViewer.jsx:94` | On a page, in a field, and with a popup menu focused. | untested | |
| KEY-02 | F enters and leaves fullscreen in every viewer, not with Command, Control or Option, and not while typing. | `ReaderMain.jsx:509` | Also check the standard Control-Command-F. | untested | |
| KEY-03 | Escape leaves fullscreen. In a search field it closes the search and stays in fullscreen. | `ReaderMain.jsx:511`, `SearchBar.jsx:24` | Open search in fullscreen, press Escape twice. | untested | |
| KEY-04 | Command-F opens search (SRCH-01); Return and Shift-Return step through matches. | `ReaderMain.jsx:399`, `SearchBar.jsx:26` | Command-G and Shift-Command-G should also work. | untested | |
| KEY-05 | Return sends or saves; Shift-Return adds a line in chats and in the selection note. | `SelectionTooltip.jsx:48`, `DocumentChatTab.jsx:326` | Check every text field. | untested | |
| KEY-06 | Command-Return saves in the note editor and in a note box. | `MarginaliaTab.jsx:538`, `TextBoxOverlay.jsx:174` | Check both. | untested | |
| KEY-07 | Escape in the selection panel goes back to the actions; in the sidebar URL field it closes the field. | `SelectionTooltip.jsx:53`, `ReaderSidebar.jsx:183` | Check both. | untested | |
| KEY-08 | No other shortcuts exist: none for zoom, tabs, panels, adding files or highlighting. | `ReaderMain.jsx:496` | Every main command on the Mac has a menu item and shortcut. List them in Evidence. | untested | |

## 21. Error states

| ID | Behaviour | Web source | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| ERR-01 | A crash in a viewer is caught. The reader area shows "Reader Crashed!" with the technical details; the sidebar and rail keep working. | `ReaderErrorBoundary.jsx:3`, `ReaderMain.jsx:984` | BUG-56. Open damaged files of every type in a row, then a good one. | untested | |
| ERR-02 | A document whose bytes are missing never finishes loading (slides and articles) or shows "No PDF file specified." (PDF). | `SlideshowViewer.jsx:26`, `ArticleViewer.jsx:54`, `storage.js:377` | Remove the stored file. A message appears with a way to remove or relocate the document. | untested | |
| ERR-03 | If text extraction fails, the document still opens. For articles the assistant is given the words "Error extracting text." | `textExtractor.js:54`, `ReaderMain.jsx:108` | The Mac never sends an error text to a model as if it were the document. | untested | |
| ERR-04 | Adding a file that fails to save shows nothing. | `AppContext.jsx:765` | Fill the disk image holding the library and add a file. The user is told and no half entry remains. | untested | |
| ERR-05 | An address without a matching page shows an empty window. Browser only. | `App.jsx:20` | Not applicable. | untested | |
| ERR-06 | The reader ignores a `?doc=` id that does not exist and shows whatever was open. | `ReaderPage.jsx:34` | Open a recent item whose document was deleted. No crash. | untested | |
| ERR-07 | Empty files: an empty text file shows a blank page; an empty Markdown or HTML file shows a spinner for ever. | `ArticleViewer.jsx:432`, `ArticleViewer.jsx:92` | Open empty files of all types. Each says it is empty. | untested | |

## 22. Web app bugs the Mac app must not copy

Checked is `ran` when the bug's main symptom was reproduced: in the web app running in a headless browser against a stub model server, or by running the function itself. Side effects listed with it may still be from reading. `read` means it follows from the code but was not reproduced.
High means lost or misplaced data, a spoiler, or an answer based on the wrong text.

| ID | Severity | Checked | Web source | What goes wrong in the web app | What the Mac app does | Status | Evidence |
|---|---|---|---|---|---|---|---|
| BUG-01 | High | ran | `textExtractor.js:539`, `MarginaliaTab.jsx:112` | Spoiler leak. A selection over more than one line contains line breaks that the extracted text does not have, so it is not found and the **whole page** is sent, including what follows the selection. | Compare with whitespace normalised, or use the selection's real position. If the passage still cannot be placed, send only the earlier pages and the passage itself. | untested | |
| BUG-02 | High | ran | `ReaderMain.jsx:92` | Opening a PDF always lands on page 1 and then saves page 1 over the remembered page. | Open at the saved page, limited to the page count. Loading never writes a position. | untested | |
| BUG-03 | High | ran | `AppContext.jsx:867`, `AppContext.jsx:961` | Saving one position writes a map built from old state and erases the positions of other documents. | Save each document's position on its own. | untested | |
| BUG-04 | High | ran | `AppContext.jsx:295`, `AppContext.jsx:539` | "Clean up" is not saved. All annotations are back after a reload. | The deletion is saved at once. | untested | |
| BUG-05 | High | ran | `AppContext.jsx:736`, `AppContext.jsx:140`, `LibraryPage.jsx:313` | Deleting a folder "and its contents" leaves its documents stored and invisible, still counted and still part of top-level project chat. Its chat stays too. | Delete the documents, their files and data, and the folder chat. Or keep them visibly as uncategorised, and say so in the question. | untested | |
| BUG-06 | High | ran | `AppContext.jsx:657`, `AppContext.jsx:961` | Refresh compares with an old list. Right after importing a folder it adds every file a second time. | Compare with the current library. Refreshing an unchanged folder changes nothing. | untested | |
| BUG-07 | Medium | ran | `storage.js:339`, `storage.js:395`, `LibraryPage.jsx:197` | With the disk mirror on, reloading loses the link to the directory and the Refresh button. | The link survives relaunch. If the directory moved, offer to find it. | untested | |
| BUG-08 | High | ran | `AppContext.jsx:725` | Refresh deletes documents that were added to the folder by hand or by URL, with their annotations, because they are not on disk. | Only remove documents that came from that directory. | untested | |
| BUG-09 | Medium | read | `AppContext.jsx:697` | A changed file keeps its old contents for ever. | Re-read files whose size or date changed, keeping annotations. | untested | |
| BUG-10 | High | ran | `MarginaliaTab.jsx:334`, `MarginaliaTab.jsx:503` | The note editor keeps its text when you click another annotation. The first note is shown on the second one and saving writes it there. | Each annotation has its own editor state. An unsaved edit is saved to the right one, or asked about. | untested | |
| BUG-11 | High | read | `ProjectChatTab.jsx:89`, `SlideshowViewer.jsx:47`, `textExtractor.js:449` | Project chat only knows documents opened since the page loaded, and never slides, while the header claims all of them. | Extract text for every document in scope before answering, with progress. Name documents that have no text. | untested | |
| BUG-12 | High | ran | `textExtractor.js:405` | A page longer than the 8,000-character budget is skipped. Articles, Markdown and text files are one page, so document chat on any long one sends **nothing**. | Take the best part of a page that does not fit. The request is never empty when text exists. | untested | |
| BUG-13 | High | read | `DocumentChatTab.jsx:127`, `DocumentChatTab.jsx:169`, `DocumentChatTab.jsx:243` | The pages chosen for the first question are reused for all later ones, so a question about another part has no access to it, while both the prompt and the panel claim "full text". | Keep the first block unchanged and add pages for the new question that were not sent yet. Say "relevant pages" when the text is not complete. | untested | |
| BUG-14 | Medium | ran | `MarginaliaTab.jsx:57` | In development, starting an assistant action from another rail tab sends the question twice. | Exactly one request per action. | untested | |
| BUG-15 | Medium | read | `textExtractor.js:39`, `textExtractor.js:67` | HTML files are given to the assistant as source code. Tags eat the budget, and selections across tags are not found. Markdown is given with its markup. | Use the text as it is read on screen. | untested | |
| BUG-16 | Medium | ran | `textExtractor.js:125`, `textExtractor.js:305` | Heading detection looks for line breaks that extraction has already removed, so it almost never finds anything. Its patterns also need a dot after the number. | Detect headings from lines and font size, and accept "1 Introduction", "2.1 Methods", "IX. Results" and capitals. | untested | |
| BUG-17 | Medium | read | `ReaderMain.jsx:352`, `textExtractor.js:134` | Search in the document cannot find anything in or after the references. | Search the whole PDF. The cut applies only to text for the assistant. | untested | |
| BUG-18 | Medium | read | `ReaderMain.jsx:432` | Only the first match in each run of text is marked, matches that span two runs are not marked, the current match looks like the rest, and the page does not scroll to it. | Mark all, make the current one distinct and scroll to it. | untested | |
| BUG-19 | Medium | ran | `ArticleViewer.jsx:119` | In articles, highlights vanish when the page redraws (changing text size is enough), selections that cross bold text, links or paragraphs are never drawn, a repeated phrase is marked at its first occurrence, and in text files the last deleted highlight stays painted. | Highlights match the annotations at all times, at the place selected, across any formatting. | untested | |
| BUG-20 | Medium | ran | `ArticleViewer.jsx:17` | Markdown files: line breaks in code blocks are lost, `snake_case_name` turns italic, and headings 4 to 6, numbered lists, tables, pictures and maths are not drawn. Raw HTML is inserted without cleaning, so a file can run scripts. | Use the same full Markdown and maths rendering as chat, without raw HTML. | untested | |
| BUG-21 | Medium | read | `pptxParser.js:32`, `pptxParser.js:52`, `pptxParser.js:72` | Slides are ordered by file name instead of the deck's own order, and pictures and notes are looked up by position. Reordered decks, decks with a deleted slide, or with notes on only some slides show the wrong ones. | Take the order from `presentation.xml` and notes and pictures from each slide's relationships. | untested | |
| BUG-22 | Low | read | `pptxParser.js:151` | All line breaks between paragraphs are removed, so a slide is one long line. Notes may end with the slide number. | Keep one line per paragraph. Leave out slide number fields. | untested | |
| BUG-23 | Medium | read | `MarginaliaTab.jsx:153`, `DocumentChatTab.jsx:181`, `ProjectChatTab.jsx:145`, `TutorTab.jsx:196` | "Error: ..." is stored as an answer and sent back to the model as part of the conversation. An empty answer is stored as an empty bubble. | Show errors outside the conversation with a retry. Never send them. Explain an empty answer. | untested | |
| BUG-24 | Medium | read | `MarginaliaTab.jsx:75`, `MarginaliaTab.jsx:112` | Cross-reference asks about other papers but sends only this one, so the model can only guess. | Add the best excerpts from the other documents in the folder, with names and pages. Say so when there are none. This document stays limited to the text before the selection. | untested | |
| BUG-25 | High | read | `ProjectChatTab.jsx:127`, `llm.js:76`, `llm.js:221` | With Spoiler Guard on, project chat still sends the full text, labels it "up to the current reading position", says the reader is on page 1 of 1, and speaks of a highlighted passage that does not exist. | Proposed: with the guard on, send each document only up to its saved page, documents without a position in full, and use a prompt written for this chat. | untested | |
| BUG-26 | Medium | read | `ReaderMain.jsx:402`, `ReaderMain.jsx:571` | Command-F does nothing in articles, Markdown, HTML, text and slides, and the search bar then pops up in the next PDF. | Find works in every viewer. | untested | |
| BUG-27 | Medium | ran | `ReaderPage.jsx:173`, `AppContext.jsx:254` | With the rail hidden, Define, Explain and Cross-Ref appear to do nothing. The question is sent only once the rail is opened. | Open the rail and start at once. | untested | |
| BUG-28 | Medium | read | `ReaderMain.jsx:691`, `ArticleViewer.jsx:444` | Links in PDFs and in articles replace the app in the same window. | Open in the default browser. Only `http`, `https` and `mailto` are followed. | untested | |
| BUG-29 | Medium | read | `ReaderMain.jsx:173`, `ArticleViewer.jsx:201` | The selection panel can be partly or fully off screen for selections near an edge, and it stays behind when the page scrolls. | It stays on screen and with its selection. | untested | |
| BUG-30 | Medium | read | `MarginaliaTab.jsx:423`, `ArticleViewer.jsx:37` | Opening an annotation goes to its page but does not scroll to the passage. In articles nothing moves at all. | Scroll the passage into view and mark it. | untested | |
| BUG-31 | Low | ran | `ReaderMain.jsx:287`, `ReaderMain.jsx:305` | In paired view on pages 9-10 of 10, Next is still active and shows page 10 alone. In book view it can be active and do nothing. | Next is disabled when the last page is visible. | untested | |
| BUG-32 | Low | read | `TextBoxOverlay.jsx:171`, `ReaderMain.jsx:200` | Escape in a new note box leaves an empty box on the page. A box placed near the right or bottom edge is cut off. | Escape removes a box that was never filled. Boxes are kept on the page. | untested | |
| BUG-33 | Medium | read | `textExtractor.js:237` | A section ends where the next entry starts, even if that is its own subsection. Choosing "3 Methods" leaves out 3.1 and 3.2. | A section runs until the next entry of the same or a higher level. | untested | |
| BUG-34 | Low | read | `DocumentChatTab.jsx:86`, `MarginaliaTab.jsx:32`, `ProjectChatTab.jsx:40` | In three of the chats nothing shows between sending and the first word, and the view does not move to the new message. | Show a waiting state at once and scroll to the new question. | untested | |
| BUG-35 | Low | read | `HomePage.jsx:146`, `ReaderPage.jsx:34` | Opening a recent document that lives in a folder does not select the folder: the sidebar lists other documents and project chat covers the whole library. | The document's folder is the context. | untested | |
| BUG-36 | Medium | read | `LibraryPage.jsx:349` | One click in the library deletes a document and all its notes, with no question and no undo. | Ask first, or offer undo that restores notes, chat and position. | untested | |
| BUG-37 | Low | read | `vite.config.js:60`, `vite.config.js:69` | The 10-second limit ends when the headers arrive. A stalled body hangs the import for ever, and there is no cancel. | A limit on inactivity for the whole transfer, a size limit, and cancel. | untested | |
| BUG-38 | Low | read | `AppContext.jsx:974` | The project chat at the top level is never saved. | Save it like any other. | untested | |
| BUG-39 | Low | read | `documentTypes.js:78` | A `.md` file that the system reports as `text/plain` opens as plain text. | The extension decides. | untested | |
| BUG-40 | Medium | read | `DocumentChatTab.jsx:326`, `TutorTab.jsx:478` | Return that confirms a Korean, Japanese or Chinese composition also sends the message. | Composition is finished first. | untested | |
| BUG-41 | Low | read | `HomePage.jsx:14`, `SettingsPage.jsx:704` | "Conversations" and "Chat History" count messages of the current folder, and one of them adds highlights. | Count what the label says, over the whole library. | untested | |
| BUG-42 | Low | read | `LibraryPage.jsx:182`, `LibraryPage.jsx:275` | The library shows "No Documents Yet" while it is still loading, and "1 folders". | Show loading until it is done; correct plurals. | untested | |
| BUG-43 | Low | read | `SlideshowViewer.jsx:30`, `ReaderMain.jsx:322` | The slide position is never saved; the stored value is always 1. | Remember the slide. | untested | |
| BUG-44 | Medium | ran | `textExtractor.js:577` | Scopes such as "3-5" or "p. 3" silently quiz the whole document, "Page 3, 5" drops page 5, and "Pages 7-3" or "Pages 50-60" of 8 start a session with no text. | Accept the plain forms, swap reversed ranges, and refuse anything else before starting. | untested | |
| BUG-45 | Medium | read | `MarkdownRenderer.jsx:25` | HTML in an answer is put into the page unfiltered. A document can make the model produce it. | Show it as text. Remote pictures are not loaded without asking. | untested | |
| BUG-46 | High | ran | `TutorTab.jsx:245`, `TutorTab.jsx:31` | Sections ticked in the tutor form are ignored unless another field is changed afterwards; the whole document is quizzed. The ticks also stay when another document opens and point to its sections. | The ticked sections are used. They are cleared with the document and by New Session. | untested | |
| BUG-47 | Medium | ran | `AppContext.jsx:366`, `TutorTab.jsx:269` | Ending a session while an answer is on its way brings the session back when the answer arrives. | Ending cancels the request for good. | untested | |
| BUG-48 | Medium | read | `TutorTab.jsx:45`, `TutorTab.jsx:98` | The overview for the diagnostic is kept only while the tab is open. After changing tabs or relaunching, the next diagnostic turn has an empty overview. | Save it with the session. | untested | |
| BUG-49 | High | ran | `storage.js:311`, `AppContext.jsx:451` | With the disk mirror on, "Clear All Data" clears nothing: everything is loaded again from the mirror. | Everything named in the question is gone, now and after relaunch. | untested | |
| BUG-50 | Medium | read | `llm.js:303`, `geminiProvider.js:51` | Answers stop at 2,048 tokens without a word about it. Reasoning models can use all of them before the first visible word, which gives an empty answer. | Raise or remove the limit, show reasoning as "thinking", and say when an answer was cut. | untested | |
| BUG-51 | Low | read | `geminiProvider.js:79` | Every Gemini error 400 is reported as an invalid key, also a wrong model name or a request that is too long. | Use the error's own reason. | untested | |
| BUG-52 | Medium | read | `vite.config.js:147`, `vite.config.js:176` | Replacing a running tunnel: the old process's exit is taken for the new one's, so a working tunnel is reported as failed and its `ssh` is left running. A normal disconnect also records an error. | Each process is tracked on its own. | untested | |
| BUG-53 | High | read | `AppContext.jsx:528`, `syncService.js:42` | Changes made in the last half second before closing are lost. | Quitting waits until everything is written. | untested | |
| BUG-54 | Low | read | `storage.js:119`, `AppContext.jsx:173` | A deleted document's tutor session, position and chat stay in storage. | Remove them too. | untested | |
| BUG-55 | Low | read | `storage.js:277`, `AppContext.jsx:123`, `Navigation.jsx:9` | On a dark system where the theme was never set, the button claims light mode is showing and the first click changes nothing. | The command always changes what is seen. | untested | |
| BUG-56 | Medium | read | `ReaderErrorBoundary.jsx:18` | After one viewer crash the reader stays broken for every document until reload, and shows a stack trace. | The error belongs to that document. Another one opens normally. Details are available but not the headline. | untested | |
| BUG-57 | High | ran | `AppContext.jsx:881`, `AppContext.jsx:961` | Changing the theme or Spoiler Guard after a reload saves the **default** endpoint, model and an empty Gemini key over the real ones. They are gone at the next reload. | Saving one setting never touches another. | untested | |
| BUG-58 | High | ran | `llm.js:403` | With Gemini chosen, the tutor asks Gemini for the *local* model name, so every tutor session fails. | The tutor uses the same provider and model as the chats. | untested | |
| BUG-59 | Medium | read | `MarginaliaTab.jsx:508`, `TextBoxOverlay.jsx:32`, `ReaderMain.jsx:763` | A note box edited in the rail keeps its old text on the page, and later edits on the page are not shown in the rail. The note is kept in two places. | One note, the same everywhere at once. | untested | |
| BUG-60 | Medium | ran | `ReaderPage.jsx:34` | After opening a document from the library and switching to another in the sidebar, adding or deleting any file jumps back to the first. | Only an explicit choice changes the open document. | untested | |
| BUG-61 | Medium | read | `ReaderMain.jsx:125`, `ReaderMain.jsx:154` | A selection across two pages is stored as if it were all on the first, with rectangles outside the page. | Draw it on both pages, or keep the part on each page. | untested | |
| BUG-62 | High | ran | `ProjectChatTab.jsx:143`, `DocumentChatTab.jsx:248`, `MarginaliaTab.jsx:345` | An answer in progress belongs to the panel, not to its chat. Its text shows under another document or thread, the other chat is blocked, and a project answer is saved into whichever folder is open when it ends. Changing tabs hides it and allows a second request, which can overwrite the first. | Each chat owns its request. Switching away keeps it running, and it ends in the chat it started in. | untested | |
| BUG-63 | Medium | ran | `App.jsx:19`, `ReaderMain.jsx:496` | Leaving the reader while in fullscreen leaves the app without navigation, and Escape no longer works. | Fullscreen can always be left. | untested | |
| BUG-64 | Medium | ran | `ragSearch.js:77`, `textExtractor.js:378` | Questions in Korean, Chinese, Russian and other scripts lose all their words, so nothing is retrieved. Accented words break apart. | Split words by Unicode rules and rank any language. | untested | |
| BUG-65 | Medium | ran | `llm.js:445`, `llm.js:496` | A tutor answer cut before `</response>` or `</evaluation>` falls back to the raw text, which can show the hidden evaluation. | Show the part of the response that arrived. Never show the evaluation. | untested | |
| BUG-66 | Low | read | `llm.js:312`, `llm.js:541` | An endpoint ending in `/` or without `/v1` fails with an unclear error. | Clean up the address and suggest the fix. | untested | |
| BUG-67 | Low | read | `geminiProvider.js:41` | With Gemini the slide picture is attached to every earlier question too. | Only to the last one. | untested | |
| BUG-68 | High | read | `textExtractor.js:539`, `ReaderMain.jsx:222` | When the selected words occur earlier on the page, the text is cut at the first occurrence, so the assistant may not see the passage's own surroundings. | Use the occurrence that was selected. | untested | |
| BUG-69 | Low | read | `MarkdownRenderer.jsx:24` | "costs $5 and $10" is drawn as maths. | Follow Pandoc's rule: no space after the opening `$`, none before the closing one, and no digit after it. | untested | |
| BUG-70 | Medium | ran | `vite.config.js:61` | The importer ignores the HTTP status, so a "404 not found" or "access denied" page is saved as an article. | Report the status and import nothing. | untested | |
| BUG-71 | Low | ran | `vite.config.js:88` | Pages that are not UTF-8 are imported as garbage. | Use the declared encoding. | untested | |
| BUG-72 | Medium | read | `MarginaliaTab.jsx:59` | An assistant action started while another thread is answering is never sent until the thread is closed and opened again. | Send it at once or queue it, and show that it is waiting. | untested | |
| BUG-73 | Low | read | `llm.js:343` | An error sent in the middle of a stream, a `data:` line without a space, and a last line without a line break are dropped silently. | Handle all three and report the error. | untested | |

## 23. Additions in the Mac app

Not in the web app. Issue numbers say where each is planned.

| ID | Behaviour | From | Test on the Mac | Status | Evidence |
|---|---|---|---|---|---|
| MAC-01 | The app can run its own model engine, with a pinned build whose checksum is checked at first use. | [#6](https://github.com/kcho29/ScholarLens/issues/6) | Install on a clean profile. A changed byte in the download is refused. | untested | |
| MAC-02 | Models already on disk, such as LM Studio's folder, are used in place and not copied or changed. | [#6](https://github.com/kcho29/ScholarLens/issues/6) | Compare disk use and file dates before and after. | untested | |
| MAC-03 | Models can be downloaded with progress, pause and resume, and a check for free space. | [#6](https://github.com/kcho29/ScholarLens/issues/6) | Cut the network at half way and resume. Try with too little space. | untested | |
| MAC-04 | The engine starts when first needed and listens only on this Mac. | [#6](https://github.com/kcho29/ScholarLens/issues/6) | Ask a question from cold. Check the listening address and try it from another machine. | untested | |
| MAC-05 | The engine stops when idle and on quit. | [#6](https://github.com/kcho29/ScholarLens/issues/6) | Watch the process list, also after a crash or force quit of the app. | untested | |
| MAC-06 | If the engine crashes, the next question starts it again. Memory shortage gives a clear message. | [#6](https://github.com/kcho29/ScholarLens/issues/6) | Kill it while it answers. | untested | |
| MAC-07 | Every assistant feature works with LM Studio and Ollama closed. | [#6](https://github.com/kcho29/ScholarLens/issues/6) | Run all four chats with only the built-in engine. | untested | |
| MAC-08 | The first launch leads to a working assistant without another app, and can be skipped. | [#8](https://github.com/kcho29/ScholarLens/issues/8) | Fresh profile to first answer. Then again, skipping. | untested | |
| MAC-09 | Command-K opens a panel to find documents by name, by keyboard alone. | [#15](https://github.com/kcho29/ScholarLens/issues/15) | Open a document in a library of 300 by typing part of its name. | untested | |
| MAC-10 | The panel also runs commands. | [#15](https://github.com/kcho29/ScholarLens/issues/15) | Try each listed command. Unavailable ones are not offered. | untested | |
| MAC-11 | Search covers the text of every document and opens the match on its page. | [#15](https://github.com/kcho29/ScholarLens/issues/15) | Search a phrase from an unopened document. Try Korean and accented words. | untested | |
| MAC-12 | The search index follows changes: added, refreshed and deleted documents. | [#15](https://github.com/kcho29/ScholarLens/issues/15) | Add, change and delete, searching after each. Text after the references heading is found. | untested | |
| MAC-13 | Clicking a citation shows the bibliography entry without leaving the page. | [#9](https://github.com/kcho29/ScholarLens/issues/9) | Numeric, range and author-year citations; one with no entry; linked and plain text. | untested | |
| MAC-14 | Document chat is saved and returns after relaunch. | [#12](https://github.com/kcho29/ScholarLens/issues/12) | Chat, relaunch, continue. Clear, relaunch: still empty. Delete the document: chat gone. | untested | |
| MAC-15 | An answer can be stopped. | [#5](https://github.com/kcho29/ScholarLens/issues/5) | Stop early and late, in all four chats. The server stops working and the text so far is kept or removed as documented. | untested | |
| MAC-16 | Page references in answers are links that go to the page. | [#11](https://github.com/kcho29/ScholarLens/issues/11) | "page 4", "p. 4", "pages 4-6", `[Page 4]`, and in project chat the right document. Pages that do not exist are not links. | untested | |
| MAC-17 | Annotations can be exported as Markdown. | [#10](https://github.com/kcho29/ScholarLens/issues/10) | Export all kinds with notes and threads. Order is by page; special characters survive. | untested | |
| MAC-18 | Annotation changes can be undone and redone. | [#10](https://github.com/kcho29/ScholarLens/issues/10) | Undo a highlight, a note edit, a move, a delete and "Clean up". | untested | |
| MAC-19 | Page thumbnails. | [#9](https://github.com/kcho29/ScholarLens/issues/9) | Open a 500-page PDF. They load without slowing scrolling, and clicking goes to the page. | untested | |
| MAC-20 | The Gemini key is kept in the Keychain. | [#2](https://github.com/kcho29/ScholarLens/issues/2) | Search the library folder and settings for the key. Clearing the field removes it. | untested | |
| MAC-21 | Model manager: installed models, downloads and engine state. | [#8](https://github.com/kcho29/ScholarLens/issues/8) | Switch models during a chat. Delete one that is not in use. | untested | |
| MAC-22 | arXiv and DOI links import the paper. | [#4](https://github.com/kcho29/ScholarLens/issues/4) | An arXiv abstract page, an arXiv PDF and a DOI link. | untested | |
| MAC-23 | Everything works with VoiceOver and with the keyboard only. | [#16](https://github.com/kcho29/ScholarLens/issues/16) | Go through open, highlight, ask and settings both ways. | untested | |
| MAC-24 | Dropping a folder on the library imports it. Suggested here, not yet in an issue. | LIB-04 | Drop a folder. Same result as FOLD-01 to FOLD-06. | untested | |
| MAC-25 | An existing web library is imported from `.scholarlens-data/`: documents, folders, annotations, project chats, tutor sessions, positions and settings, with old forms accepted. | [#2](https://github.com/kcho29/ScholarLens/issues/2) | Import a real one and compare every count. Importing twice makes no duplicates. The source is unchanged. Folders ask to be linked to their directory again. | untested | |
| MAC-26 | Launch, open, page turn, scrolling, search and streaming are measured and recorded. | [#16](https://github.com/kcho29/ScholarLens/issues/16) | Write the numbers in Evidence, with the Mac and the document used. | untested | |

## 24. Where the README and the code disagree

The code wins. The rows above already follow it.

| README says | The code does |
|---|---|
| Markdown documents are shown with KaTeX | A small home-made converter without maths, tables or numbered lists. The KaTeX viewer is not mounted (ART-06, BUG-20). |
| Reading position is remembered and restored | Saved, then overwritten with page 1 on opening; other documents' positions are erased (BUG-02, BUG-03). Slides never save theirs (BUG-43). |
| Spoiler Guard only ever sends text up to your selection | True for selections on one line only (BUG-01). In project chat it limits nothing (BUG-25). |
| Cross-reference is one of the passage actions | It asks about other papers but sends only this one (BUG-24). |
| Project chat covers every document in a folder | Only documents opened since loading, never slides (BUG-11). |
| Project chats are saved | Only inside a folder; the top-level chat is not (BUG-38). |
| Every format goes through `extractTextFromDocument()` and one cache | Slides bypass both. HTML is passed on as source (BUG-15). |
| Document retrieval always includes page 1 | Only if it fits in 8,000 characters (BUG-12). |
| Outline falls back to detected headings | The fallback almost never finds any (BUG-16). |
| Re-scan picks up added and removed files | It can duplicate every file and delete documents that were never on disk (BUG-06, BUG-08). |
| The tutor sends the last four turns | The last four messages, which is two turns (TUT-17). |
| Requests can be cancelled through an `AbortSignal` | The plumbing exists, but nothing in the interface cancels (PROV-15). |
| Pictures go with the last user message only | True for local servers. Gemini gets one with every user message (BUG-67). |
| Connecting the tunnel switches the endpoint | Only in the form. It is used after "Save Changes" (TUN-06). |
| Fullscreen has auto-hiding controls | Only for PDFs. Slides show none, articles keep the toolbar. It is not macOS full screen (PDF-28, SLD-15, ART-13). |
| Paired spreads | Pairs start at the current page, not at fixed odd pages (PDF-04). |

## 25. Sign-off

| Check | Result |
|---|---|
| Total | 336 behaviours, 73 bugs, 26 additions |
| Rows `pass` | |
| Rows `changed`, each with a reason | |
| Rows `fail` or `untested` (must be 0) | |
| Commit tested | |
| macOS version and Mac | |
