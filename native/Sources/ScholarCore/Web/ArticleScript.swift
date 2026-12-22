/// JavaScript that copies known elements and attributes into a new document instead of removing bad ones, so anything it
/// has not heard of is left behind. Import and display use the same list.
///
/// Call `copy(from, to, false)`. The script around it declares `base`, the address that relative links start from.
public let articleSanitizer = #"""
function resolve(value, base) {
    try { return new URL(value.trim(), base); } catch { return null; }
}
function isWeb(link) { return link !== null && (link.protocol === 'http:' || link.protocol === 'https:'); }

const set = names => new Set(names.split(' '));
const KEEP = set('a abbr address article aside b bdi bdo blockquote br caption cite code col colgroup dd del details dfn div dl dt em ' +
    'figcaption figure footer h1 h2 h3 h4 h5 h6 header hr i img ins kbd li main mark nav ol p pre q rp rt ruby s samp section small span ' +
    'strong sub summary sup table tbody td tfoot th thead time tr u ul var wbr');
const DROP = set('script style noscript template object applet frame frameset noframes noembed link meta base head title textarea select ' +
    'option optgroup datalist button input canvas map area param source track dialog portal');
const EMBED = set('iframe embed video audio');
const ATTRIBUTES = {
    abbr: ['title'], bdo: ['dir'], col: ['span'], colgroup: ['span'], details: ['open'], dfn: ['title'], img: ['alt', 'width', 'height', 'title'],
    li: ['value'], ol: ['start', 'reversed', 'type'], td: ['colspan', 'rowspan'], th: ['colspan', 'rowspan', 'scope'], time: ['datetime'],
};
const MATHML = 'http://www.w3.org/1998/Math/MathML';
const HTML = 'http://www.w3.org/1999/xhtml';
const KEEP_MATH = set('math annotation menclose merror mfenced mfrac mi mmultiscripts mn mo mover mpadded mphantom mprescripts mroot mrow ms ' +
    'mspace msqrt mstyle msub msubsup msup mtable mtd mtext mtr munder munderover none semantics');
const DROP_MATH = set('annotation-xml mglyph malignmark');
const MATH_ATTRIBUTES = ['display', 'mathvariant', 'stretchy', 'fence', 'separator', 'form', 'lspace', 'rspace', 'largeop', 'movablelimits',
    'accent', 'accentunder', 'linethickness', 'open', 'close', 'separators', 'notation', 'columnalign', 'rowalign', 'columnspan', 'rowspan',
    'columnspacing', 'rowspacing', 'columnlines', 'rowlines', 'frame', 'displaystyle', 'scriptlevel', 'minsize', 'maxsize', 'width', 'height',
    'depth', 'encoding', 'alttext'];

// Called with each kept element and its copy.
let onCopy = null;
const output = document.implementation.createHTMLDocument('');

function copyAttributes(from, to, names) {
    for (const name of names) if (from.hasAttribute(name)) to.setAttribute(name, from.getAttribute(name));
}

function imageSource(element) {
    const candidates = [element.getAttribute('src')];
    const sets = [element.getAttribute('srcset')];
    if (element.parentElement?.localName === 'picture') {
        for (const source of element.parentElement.querySelectorAll('source')) sets.push(source.getAttribute('srcset'));
    }
    for (const value of sets) {
        // Addresses may contain commas, so split only where one is followed by a space.
        if (value) candidates.push(value.trim().split(/,\s+/).pop().trim().split(/\s+/)[0]);
    }
    for (const candidate of candidates) {
        if (!candidate) continue;
        if (/^\s*data:image\/(png|jpe?g|gif|webp);base64,[a-z0-9+\/=\s]+$/i.test(candidate)) return candidate.trim();
        const link = resolve(candidate, base);
        if (isWeb(link)) return link.href;
    }
    return null;
}

function embedLink(element) {
    const source = element.getAttribute('src') || element.querySelector('source')?.getAttribute('src');
    const link = source ? resolve(source, base) : null;
    if (!isWeb(link)) return null;
    const anchor = output.createElement('a');
    anchor.setAttribute('href', link.href);
    anchor.textContent = 'Embedded media on ' + link.hostname;
    const paragraph = output.createElement('p');
    paragraph.append(anchor);
    return paragraph;
}

function copy(from, to, inMath) {
    for (const node of from.childNodes) {
        if (node.nodeType === 3) {
            to.append(output.createTextNode(node.data));
            continue;
        }
        if (node.nodeType !== 1) continue;
        const name = node.localName;
        if (node.namespaceURI === MATHML) {
            if (DROP_MATH.has(name) || !(inMath || name === 'math')) continue;
            if (!KEEP_MATH.has(name)) { copy(node, to, true); continue; }
            const element = output.createElementNS(MATHML, name);
            copyAttributes(node, element, MATH_ATTRIBUTES);
            copy(node, element, true);
            to.append(element);
            continue;
        }
        if (node.namespaceURI !== HTML || DROP.has(name)) continue;
        if (EMBED.has(name)) {
            const link = inMath ? null : embedLink(node);
            if (link) to.append(link);
            continue;
        }
        // HTML inside an equation could change meaning when the text is parsed again.
        if (inMath || !KEEP.has(name)) { copy(node, to, inMath); continue; }

        const element = output.createElement(name);
        copyAttributes(node, element, ['lang', 'dir', ...(ATTRIBUTES[name] || [])]);
        if (name === 'img') {
            const source = imageSource(node);
            if (!source) continue;
            element.setAttribute('src', source);
        } else if (name === 'a') {
            const link = node.hasAttribute('href') ? resolve(node.getAttribute('href'), base) : null;
            if (!isWeb(link) && link?.protocol !== 'mailto:') { copy(node, to, false); continue; }
            element.setAttribute('href', link.href);
        }
        copy(node, element, false);
        onCopy?.(node, element);
        to.append(element);
    }
}
"""#

/// Follows Readability's source in the same function body. Takes `data` (base64), `charset`, `url` and `metadataOnly`,
/// and returns JSON for `ReadPage`.
let articleScript = #"""

;
const binary = atob(data);
const bytes = new Uint8Array(binary.length);
for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);

function decode() {
    if (bytes[0] === 0xEF && bytes[1] === 0xBB && bytes[2] === 0xBF) return new TextDecoder('utf-8').decode(bytes);
    if (bytes[0] === 0xFE && bytes[1] === 0xFF) return new TextDecoder('utf-16be').decode(bytes);
    if (bytes[0] === 0xFF && bytes[1] === 0xFE) return new TextDecoder('utf-16le').decode(bytes);
    let label = charset;
    if (!label) {
        const head = binary.slice(0, 4096);
        label = (head.match(/<meta[^>]+charset\s*=\s*["']?\s*([\w-]+)/i) || head.match(/^\s*<\?xml[^>]+encoding\s*=\s*["']([\w-]+)/i) || [])[1] || '';
        // A tag that could be read as ASCII cannot be in UTF-16.
        if (/^utf-?16/i.test(label)) label = 'utf-8';
    }
    if (label) {
        try { return new TextDecoder(label).decode(bytes); } catch { /* Unknown name. */ }
    }
    try { return new TextDecoder('utf-8', { fatal: true }).decode(bytes); } catch { return new TextDecoder('windows-1252').decode(bytes); }
}

const page = new DOMParser().parseFromString(decode(), 'text/html');

// The page's own <base> wins, resolved against the address it came from.
let base = url;
const declared = page.querySelector('base[href]');
if (declared) {
    const link = resolve(declared.getAttribute('href'), url);
    if (isWeb(link)) base = link.href;
}
page.querySelectorAll('base').forEach(element => element.remove());
const baseElement = page.createElement('base');
baseElement.href = base;
page.head.prepend(baseElement);

function meta(name) {
    for (const element of page.querySelectorAll('meta')) {
        const key = element.getAttribute('name') || element.getAttribute('property') || '';
        const content = (element.getAttribute('content') || '').trim();
        if (key.toLowerCase() === name && content) return content;
    }
    return null;
}
const paperPDF = resolve(meta('citation_pdf_url') || '', base);
const result = {
    paperTitle: meta('citation_title'),
    paperPDF: meta('citation_pdf_url') && isWeb(paperPDF) ? paperPDF.href : null,
    article: null,
};
if (metadataOnly) return JSON.stringify(result);

"""# + articleSanitizer + #"""
let article = null;
try { article = new Readability(page, { serializer: element => element }).parse(); } catch { /* Nothing readable. */ }
if (article && article.content) {
    copy(article.content, output.body, false);
    const text = output.body.textContent.trim();
    const isScriptWall = text.length < 300 && /(enable|requires?|turn on) (javascript|js)\b|javascript (is|must be|to be) (disabled|required|enabled)/i.test(text);
    if (!isScriptWall && (text || output.body.querySelector('img'))) {
        result.article = {
            title: article.title || null, byline: article.byline || null, siteName: article.siteName || null,
            excerpt: article.excerpt || null, html: output.body.innerHTML,
        };
    }
}
return JSON.stringify(result);
"""#
