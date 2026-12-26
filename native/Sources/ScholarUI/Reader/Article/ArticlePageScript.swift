import ScholarCore

/// Runs beside the page in a world of its own, which the page cannot reach. It puts a document into the page, and turns
/// places on screen into offsets in the document's text and back. Everything else is decided in Swift.
///
/// Offsets count UTF-16 units in the text that `show` returns, as `NSRange` does.
let articlePageScript = #"""
(() => {
let base;
"""# + articleSanitizer + #"""

const article = document.getElementById('article'), notes = document.getElementById('notes');
const post = message => window.webkit.messageHandlers.reader.postMessage(message);

// MARK: The document's text

let nodes = [], starts = [], length = 0, headings = [], positions = new Map(), formulaSources = new Map();
const BLOCKS = set('address article aside blockquote caption details dl div figcaption figure footer h1 h2 h3 h4 h5 h6 header hr main nav ol p pre section summary table ul');
const LINES = set('li tr dt dd');

function readText() {
    const pieces = [];
    let owed = '';
    const owe = space => { if (space && (space.length > owed.length || owed === ' ')) owed = space; };
    function add(node, text) {
        if (length && owed) { pieces.push(owed); length += owed.length; }
        owed = '';
        positions.set(node, length);
        nodes.push(node);
        starts.push(length);
        pieces.push(text);
        length += text.length;
    }
    function walk(parent) {
        for (const node of parent.childNodes) {
            if (node.nodeType === 3) {
                if (node.data && !(node.data === ' ' && (owed || !length))) add(node, node.data);
                continue;
            }
            const name = node.localName;
            if (node.classList.contains('skip')) continue;
            if (formulaSources.has(node)) { add(node, formulaSources.get(node)); continue; }
            if (name === 'br') { owed = owed.startsWith('\n') ? '\n\n' : '\n'; continue; }
            if (name === 'td' || name === 'th') owe(' ');
            // Parts of a text file end in line breaks of their own.
            const space = node.className === 'plain' ? '' : BLOCKS.has(name) ? '\n\n' : LINES.has(name) ? '\n' : '';
            owe(space);
            const first = nodes.length;
            walk(node);
            if (/^h[1-6]$/.test(name) && nodes.length > first) headings.push([Number(name[1]), starts[first], length]);
            owe(space);
        }
    }
    walk(article);
    return pieces.join('');
}

/// The last node that starts at or before an offset.
function segment(offset) {
    let low = 0, high = nodes.length - 1;
    while (low < high) {
        const middle = (low + high + 1) >> 1;
        if (starts[middle] <= offset) low = middle; else high = middle - 1;
    }
    return low;
}
const size = i => nodes[i].nodeType === 3 ? nodes[i].length : formulaSources.get(nodes[i]).length;

function rangeOf(start, end) {
    const range = new Range();
    if (!nodes.length) return range;
    let i = segment(start);
    // Offsets between blocks belong to no node.
    if (start >= starts[i] + size(i) && i + 1 < nodes.length) start = starts[++i];
    const j = Math.max(i, segment(Math.max(end - 1, 0)));
    if (nodes[i].nodeType === 3) range.setStart(nodes[i], Math.min(start - starts[i], nodes[i].length)); else range.setStartBefore(nodes[i]);
    if (nodes[j].nodeType === 3) range.setEnd(nodes[j], Math.max(0, Math.min(end - starts[j], nodes[j].length))); else range.setEndAfter(nodes[j]);
    return range;
}

function offsetOf(container, offset) {
    const formula = (container.nodeType === 1 ? container : container.parentElement)?.closest('.math');
    if (formula && positions.has(formula)) return positions.get(formula);
    if (container.nodeType === 3 && positions.has(container)) return positions.get(container) + offset;
    const point = new Range();
    point.setStart(container, offset);
    let low = 0, high = nodes.length;
    while (low < high) {
        const middle = (low + high) >> 1;
        const isBefore = nodes[middle].nodeType === 3 ? point.comparePoint(nodes[middle], 0) < 0
            : point.comparePoint(nodes[middle].parentNode, Array.prototype.indexOf.call(nodes[middle].parentNode.childNodes, nodes[middle])) < 0;
        if (isBefore) low = middle + 1; else high = middle;
    }
    if (low === nodes.length) return length;
    return starts[low];
}

// MARK: Places on screen

function rectAt(offset) {
    const rects = rangeOf(offset, offset + 1).getClientRects();
    return rects.length ? rects[rects.length - 1] : null;
}

/// The first offset whose line ends below `y`.
function offsetAt(y) {
    let low = 0, high = length;
    while (low < high) {
        const middle = (low + high) >> 1;
        let probe = middle, rect = null;
        while (probe < high && !(rect = rectAt(probe))) {
            // Spaces that are not drawn are few; hidden nodes are skipped whole.
            const i = segment(probe), end = starts[i] + size(i);
            probe = probe - middle < 32 || probe >= end ? probe + 1 : end;
        }
        if (rect && rect.bottom <= y) low = probe + 1; else high = middle;
    }
    if (!nodes.length) return 0;
    // Not between two blocks, so that the same line always gives the same offset.
    const i = segment(low);
    return low >= starts[i] + size(i) && i + 1 < nodes.length ? starts[i + 1] : low;
}

function visibleRects(start, end) {
    const from = Math.max(start, offsetAt(0)), to = Math.min(end, offsetAt(innerHeight) + 1);
    if (from >= to) return [];
    return Array.from(rangeOf(from, to).getClientRects()).filter(r => r.width > 0 && r.height > 0).slice(0, 400).map(r => [r.x, r.y, r.width, r.height]);
}

/// WebKit drops the selection when the keyboard goes elsewhere, for example to type a note about it. This stands in.
let picked = null;
function pick(range) {
    picked = range;
    tint('picked');
    if (range) {
        CSS.highlights.set('picked', new Highlight(rangeOf(...range)));
        tint('picked', 'picked', ...range);
    } else CSS.highlights.delete('picked');
}

function selected() {
    const selection = getSelection();
    if (!selection.rangeCount || selection.isCollapsed) return picked;
    const range = selection.getRangeAt(0);
    const start = offsetOf(range.startContainer, range.startOffset);
    let end = offsetOf(range.endContainer, range.endOffset);
    // A range that ends inside or just after a formula takes all of it in.
    const i = nodes.length ? segment(end) : 0;
    if (nodes[i]?.nodeType === 1 && starts[i] === end && range.intersectsNode(nodes[i]) && range.comparePoint(nodes[i], 0) === 0) end += size(i);
    return end > start ? [start, end] : null;
}

/// The text under a point, or null beside it.
function offsetUnder(x, y) {
    const formula = document.elementFromPoint(x, y)?.closest('.math');
    if (formula) return positions.get(formula) ?? null;
    const caret = document.caretRangeFromPoint(x, y);
    if (!caret) return null;
    const near = offsetOf(caret.startContainer, caret.startOffset);
    for (const offset of [near, near - 1]) {
        if (offset < 0 || offset >= length) continue;
        const rect = rectAt(offset);
        if (rect && x >= rect.left - 1 && x <= rect.right + 1 && y >= rect.top - 3 && y <= rect.bottom + 3) return offset;
    }
    return null;
}

// MARK: Staying in place

/// What to keep still when the layout changes, because a picture arrived or the text size or window changed.
let anchor = null, isFollowing = false, settledY = null;

function keepPlace() {
    const offset = scrollY > 0 ? offsetAt(0) : 0;
    anchor = scrollY > 0 && offset < length ? { offset, y: rectAt(offset)?.top ?? 0 } : null;
}
/// The heading the reader asked for, until they scroll away. Near the end it may not reach the top.
let kept = null;
function goBack() {
    if (!anchor) return;
    const rect = rectAt(anchor.offset);
    if (rect && Math.abs(rect.top - anchor.y) > 0.5) {
        scrollBy(0, rect.top - anchor.y);
        if (kept) kept.y = scrollY;
    }
    settledY = scrollY;
}
/// Goes to an offset and holds on to it while pictures above it are still loading.
function hold(offset, y) {
    anchor = { offset, y };
    isFollowing = true;
    setTimeout(() => { isFollowing = false; }, 5000);
    goBack();
}
for (const name of ['wheel', 'mousedown', 'keydown']) addEventListener(name, () => { isFollowing = false; }, { passive: true, capture: true });

function report() {
    const range = selected();
    if (kept && Math.abs(scrollY - kept.y) > 1) kept = null;
    // The current heading is the last one above a line just below where `reveal` puts one.
    post({ type: 'scroll', heading: kept ? kept.offset : offsetAt(30), top: scrollY > 0 ? offsetAt(0) : 0, bottom: offsetAt(innerHeight), rects: range ? visibleRects(...range) : [] });
}
addEventListener('scroll', () => {
    if (!isFollowing && scrollY !== settledY) keepPlace();
    settledY = null;
    report();
});
new ResizeObserver(() => { goBack(); placeNotes(); report(); }).observe(article);

// MARK: Clicks and selection

document.addEventListener('selectionchange', () => {
    const isEmpty = getSelection().isCollapsed;
    if (!isEmpty) pick(null);
    tint('selected');
    if (!isEmpty && selected()) tint('selected', 'selected', ...selected());
    post({ type: 'selection', isEmpty });
});
document.addEventListener('mousedown', () => {
    if (!picked) return;
    pick(null);
    post({ type: 'selection', isEmpty: getSelection().isCollapsed });
}, true);
document.addEventListener('click', event => {
    const link = event.target.closest?.('a[href]')?.getAttribute('href');
    if (link?.startsWith('#')) {
        event.preventDefault();
        const target = document.getElementById(link.slice(1));
        const i = target ? nodes.findIndex(node => target.contains(node) || target.compareDocumentPosition(node) & 4) : -1;
        if (i >= 0) reader.reveal(starts[i], starts[i] + 1, 24, true);
    } else if (!link) {
        const note = event.target.dataset?.note;
        if (note) post({ type: 'note', id: note });
        else if (getSelection().isCollapsed) {
            const offset = offsetUnder(event.clientX, event.clientY);
            if (offset !== null) post({ type: 'click', offset });
        }
    }
});
document.addEventListener('contextmenu', event => post({
    type: 'menu', offset: offsetUnder(event.clientX, event.clientY) ?? -1,
    link: event.target.closest?.('a[href]')?.getAttribute('href') ?? '', selection: selected() ?? [],
}));
// WebKit leaves formulas out of copied text, and plain text needs no styles.
document.addEventListener('copy', event => {
    const range = selected();
    if (!range) return;
    const isPlain = article.querySelector('pre.plain') !== null;
    if (!isPlain && ![...formulaSources.keys()].some(node => getSelection().containsNode(node, true))) return;
    event.clipboardData.setData('text/plain', text.slice(...range));
    event.preventDefault();
});

/// The browser's highlighting covers text only. Formulas are marked one by one, without a name to clear them.
function tint(layer, name, start, end) {
    if (!formulaSources.size) return;
    if (!name) return formulaSources.forEach((_, node) => delete node.dataset[layer]);
    for (let i = segment(start); i < nodes.length && starts[i] < end; i++) {
        if (nodes[i].nodeType === 1 && starts[i] + size(i) > start) nodes[i].dataset[layer] = name;
    }
}

// MARK: Showing a document

let text = '';

function element(name, className, content) {
    const result = document.createElement(name);
    if (className) result.className = className;
    if (content) result.textContent = content;
    return result;
}

function sourceHeader({ title, byline, link }) {
    const header = element('header', 'source');
    header.append(element('h1', '', title));
    if (byline) header.append(element('p', '', byline));
    if (link) {
        const anchor = element('a', 'skip', 'View original');
        anchor.href = link;
        header.append(anchor);
    }
    header.append(element('hr'));
    return header;
}

/// Splits after about fifty lines, so that a long file is not laid out as one block.
function plainText(source) {
    const result = document.createDocumentFragment();
    let start = 0, lines = 0;
    for (let i = source.indexOf('\n'); i >= 0; i = source.indexOf('\n', i + 1)) {
        if (++lines < 50) continue;
        result.append(element('pre', 'plain', source.slice(start, i + 1)));
        start = i + 1;
        lines = 0;
    }
    if (start < source.length) result.append(element('pre', 'plain', source.slice(start)));
    return result;
}

/// Links to a place in the same document become links to the copy of that place.
function localLinks(page) {
    const targets = new Map();
    for (const link of page.querySelectorAll('a[href^="#"]')) {
        let name = link.getAttribute('href').slice(1);
        try { name = decodeURIComponent(name); } catch { /* Used as written. */ }
        const target = name && (page.getElementById(name) ?? page.getElementsByName(name)[0]);
        if (!target) continue;
        const stand = page.createElement('span');
        stand.append(...link.childNodes);
        link.replaceWith(stand);
        targets.set(stand, target);
    }
    return targets;
}

function markup(source, formulas) {
    const page = new DOMParser().parseFromString(source, 'text/html');
    for (const node of page.querySelectorAll('[hidden], [style]')) {
        // Pages that hide everything until their script has run, which it never does here.
        if (node === page.body || node === page.documentElement) continue;
        const style = (node.getAttribute('style') ?? '').toLowerCase().replace(/\s/g, '');
        if (node.hasAttribute('hidden') || style.includes('display:none') || style.includes('visibility:hidden')) node.remove();
    }
    const declared = resolve(page.querySelector('base[href]')?.getAttribute('href') ?? '', undefined);
    base = isWeb(declared) ? declared.href : undefined;

    const links = localLinks(page), copies = new Map();
    onCopy = (node, copied) => {
        copies.set(node, copied);
        // Only Markdown written by this app comes with formulas; other documents have no say in classes.
        if (!formulas) return;
        if (node.className) copied.className = node.className;
        if (node.dataset.formula) typeset(copied, formulas[Number(node.dataset.formula)]);
    };
    const result = output.createElement('div');
    copy(page.body, result, false);

    let count = 0;
    for (const [stand, target] of links) {
        const from = copies.get(stand);
        let to = copies.get(target) ?? copies.get(target.nextElementSibling);
        for (let outer = target.parentElement; !to && outer; outer = outer.parentElement) to = copies.get(outer);
        if (!from || !to) continue;
        to.id ||= `place-${++count}`;
        const link = output.createElement('a');
        link.setAttribute('href', '#' + to.id);
        link.append(...from.childNodes);
        from.replaceWith(link);
    }

    // Written as it is drawn, so that text taken from the page has no stray line breaks.
    result.normalize();
    const walker = output.createTreeWalker(result, NodeFilter.SHOW_TEXT);
    while (walker.nextNode()) {
        if (!walker.currentNode.parentElement.closest('pre')) walker.currentNode.data = walker.currentNode.data.replace(/[ \t\n\r\f]+/g, ' ');
    }
    return result;
}

function typeset(target, formula) {
    if (!formula.picture) {
        const code = output.createElement('code');
        code.textContent = formula.source;
        target.append(code);
        return;
    }
    // A stencil rather than a picture, so that it takes the colour of the text around it and is not tinted itself.
    const ink = output.createElement('span'), box = output.createElement('span');
    ink.className = 'ink';
    ink.setAttribute('role', 'img');
    ink.setAttribute('aria-label', formula.latex);
    // Twice, because the picture is drawn in the slightly transparent colour of text.
    ink.style.maskImage = `url("${formula.picture}"), url("${formula.picture}")`;
    ink.style.width = box.style.width = formula.width + 'em';
    ink.style.height = formula.height + 'em';
    // It has padding for overhanging glyphs, which should not push lines apart.
    ink.style.top = -formula.inset + 'em';
    box.className = 'box';
    box.style.height = formula.height - 2 * formula.inset + 'em';
    box.style.verticalAlign = formula.shift + 'em';
    box.append(ink);
    target.append(box);
    formulaSources.set(target, formula.source);
}

/// A small mark at the end of the first line of a passage with a note.
let noted = [];
function placeNotes() {
    notes.replaceChildren(...noted.flatMap(({ id, start, end }) => {
        const rects = Array.from(rangeOf(start, end).getClientRects()).filter(r => r.width > 0);
        if (!rects.length) return [];
        const line = rects.filter(r => r.top < rects[0].bottom - 2 && r.bottom > rects[0].top + 2);
        const mark = element('i');
        mark.dataset.note = id;
        mark.style.left = Math.max(...line.map(r => r.right)) + scrollX - 4 + 'px';
        mark.style.top = Math.min(...line.map(r => r.top)) + scrollY - 5 + 'px';
        return [mark];
    }));
}

const reader = globalThis.reader = {
    show({ kind, source, header, formulas }) {
        if (header) article.append(sourceHeader(header));
        const before = article.childNodes.length;
        if (kind === 'text') article.append(plainText(source)); else article.append(markup(source, formulas));
        text = readText();
        const body = kind === 'text' ? source : article.childNodes[before].textContent;
        const isEmpty = !/\S/.test(body) && !article.querySelector('img') && !formulaSources.size;
        return { text, headings, isEmpty };
    },

    /// `groups` is a list of names, each with starts and ends in turn. Later groups are drawn on top.
    paint(layer, groups) {
        tint(layer);
        for (const [index, [name, offsets]] of groups.entries()) {
            const ranges = [];
            for (let i = 0; i < offsets.length; i += 2) {
                ranges.push(rangeOf(offsets[i], offsets[i + 1]));
                tint(layer, name, offsets[i], offsets[i + 1]);
            }
            if (!ranges.length) { CSS.highlights.delete(name); continue; }
            const highlight = new Highlight(...ranges);
            highlight.priority = index + (layer === 'find' ? 100 : 0);
            CSS.highlights.set(name, highlight);
        }
    },

    showNotes(list) { noted = list; placeNotes(); },

    /// Scrolls until the passage can be seen, or always when `isExact`.
    reveal(start, end, y, isExact, isHeading) {
        const range = rangeOf(start, end);
        for (let outer = range.startContainer.parentElement; outer && outer !== article; outer = outer.parentElement) {
            if (outer.localName === 'details') outer.open = true;
        }
        const rect = range.getClientRects()[0] ?? rectAt(offsetVisibleFrom(start));
        if (!rect) return;
        // Wide code and tables scroll by themselves.
        for (let outer = range.startContainer.parentElement; outer && outer !== article; outer = outer.parentElement) {
            if (outer.scrollWidth <= outer.clientWidth + 1 || getComputedStyle(outer).overflowX === 'visible') continue;
            const box = outer.getBoundingClientRect();
            if (rect.left < box.left || rect.right > box.right) outer.scrollLeft += rect.left - box.left - box.width / 3;
        }
        if (!isExact && rect.top >= 40 && rect.bottom <= innerHeight - 40) return;
        hold(start, y < 1 ? innerHeight * y : y);
        kept = isHeading ? { offset: start, y: scrollY } : null;
        report();
    },

    /// Puts the line at `offset` at the top.
    restore(offset) {
        if (offset > 0) hold(Math.min(offset, length - 1), 0);
        report();
    },

    setSize(value) {
        document.documentElement.style.setProperty('--size', value);
        goBack();
        placeNotes();
        report();
    },

    selection() {
        const range = selected();
        return range && { start: range[0], end: range[1], rects: visibleRects(...range) };
    },
    select(start, end) { getSelection().removeAllRanges(); getSelection().addRange(rangeOf(start, end)); },
    clearSelection() { pick(null); getSelection().removeAllRanges(); },
    pick(start, end) { if (getSelection().isCollapsed) { pick([start, end]); report(); } },
    unpick() { if (picked) reader.select(...picked); },
};

/// Something drawn at or after an offset.
function offsetVisibleFrom(offset) {
    for (let i = segment(offset); i < nodes.length; i++) if (rectAt(starts[i])) return starts[i];
    return offset;
}
})();
"""#
