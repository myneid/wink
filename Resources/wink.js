'use strict';

// Glue between hterm and the native side. Native -> JS calls go through
// `wink.*`; JS -> native goes through the `wink` script message handler.

hterm.defaultStorage = new lib.Storage.Memory();

// hterm does not support DEC mode 1003 (any-event mouse tracking); treat it as
// 1002, same as Blink does.
hterm.VT.prototype.setDECMode_original = hterm.VT.prototype.setDECMode;
hterm.VT.prototype.setDECMode = function(code, state) {
  if (code === '1003') code = '1002';
  hterm.VT.prototype.setDECMode_original.call(this, code, state);
};

// Mouse wheel reporting (tmux `set -g mouse on`, vim, htop, ...). hterm 1.75
// sends buttons 96/97 in SGR (1006) mode: it adds the legacy X10 +32 offset,
// which only belongs in the byte encoding, so apps read it as wheel+motion
// and ignore it. It also sends one report per wheel event, and a Mac trackpad
// fires dozens per swipe. Send 64/65 (+32 only in the byte encodings) and one
// report per line of accumulated scroll distance.
hterm.VT.prototype.onTerminalMouse_original = hterm.VT.prototype.onTerminalMouse_;
hterm.VT.prototype.onTerminalMouse_ = function(e) {
  if (e.type !== 'wheel' || this.mouseReport === this.MOUSE_REPORT_DISABLED) {
    return this.onTerminalMouse_original(e);
  }
  e.preventDefault(); // keep hterm's own scrollback from moving

  const lineHeight = this.terminal.scrollPort_.characterSize.height;
  let px = e.deltaY;
  if (e.deltaMode === WheelEvent.DOM_DELTA_LINE) px *= lineHeight;
  else if (e.deltaMode === WheelEvent.DOM_DELTA_PAGE) px *= lineHeight * this.terminal.screenSize.height;
  if (Math.sign(px) !== Math.sign(this.wheelPixels_ || 0)) this.wheelPixels_ = 0; // direction changed
  this.wheelPixels_ = (this.wheelPixels_ || 0) + px;
  const lines = Math.trunc(this.wheelPixels_ / lineHeight);
  if (!lines) return;
  this.wheelPixels_ -= lines * lineHeight;

  let button = lines < 0 ? 64 : 65; // wheel up : wheel down
  if (this.mouseReport !== this.MOUSE_REPORT_PRESS) {
    if (e.shiftKey) button |= 4;
    if (e.metaKey || (this.terminal.keyboard.altIsMeta && e.altKey)) button |= 8;
    if (e.ctrlKey) button |= 16;
  }

  let report;
  if (this.mouseCoordinates === this.MOUSE_COORDINATES_SGR) {
    report = `\x1b[<${button};${e.terminalColumn};${e.terminalRow}M`;
  } else {
    const limit = this.mouseCoordinates === this.MOUSE_COORDINATES_UTF8 ? 2047 : 255;
    const coord = (n) => String.fromCharCode(lib.f.clamp(n + 32, 32, limit));
    report = '\x1b[M' + String.fromCharCode(button + 32) + coord(e.terminalColumn) + coord(e.terminalRow);
  }
  this.terminal.io.sendString(report.repeat(Math.min(Math.abs(lines), 20)));
};

// Kitty graphics: hterm reads APC sequences (ESC _ ... ESC \) to the end and
// drops them. Hand "G" commands to WinkGraphics (kitty.js). If it needs time
// to decode, hold back the rest of the output until it's done (_pauseOutput).
hterm.VT.CC1['\x9f'] = hterm.VT.ESC['_'] = function(parseState) {
  parseState.resetArguments();
  const parseAPC = function(parseState) {
    if (!this.parseUntilStringTerminator_(parseState)) return; // too long, dropped
    if (parseState.func === parseAPC) return; // the rest is in a later chunk
    const body = parseState.args[0];
    const graphics = this.terminal.graphics;
    if (body[0] !== 'G' || !graphics) return;
    const wait = graphics.command(body.slice(1));
    if (wait) {
      const rest = parseState.peekRemainingBuf();
      parseState.advance(rest.length);
      _pauseOutput(rest, wait);
    }
  };
  parseState.func = parseAPC;
};

// XTWINOPS size reports (CSI 14/16/18 t), which image tools use to size
// pictures. Pixels are device pixels, the unit kitty images are sized in.
hterm.VT.CSI['t'] = function(parseState) {
  const graphics = this.terminal.graphics;
  if (!graphics) return;
  const px = graphics.pixelSizes(), size = this.terminal.screenSize;
  const reply = {
    14: `\x1b[4;${px.height};${px.width}t`,
    16: `\x1b[6;${px.cellH};${px.cellW}t`,
    18: `\x1b[8;${size.height};${size.width}t`,
  }[Number(parseState.args[0])];
  if (reply) this.terminal.io.sendString(reply);
};

// Clipboard: WebKit only lets a page copy during a click or key press, so
// hterm's execCommand('copy') silently fails for OSC 52 (tmux copy mode,
// vim/neovim over ssh). Copying goes through the native side instead. OSC 52
// can only write the clipboard, never read it.
hterm.Terminal.prototype.copyStringToClipboard = function(str) {
  if (str) _post('copy', {text: str});
};

// Forward actual BEL controls, not BEL bytes terminating OSC strings.
const originalRingBell = hterm.Terminal.prototype.ringBell;
hterm.Terminal.prototype.ringBell = function() {
  originalRingBell.call(this);
  _post('terminalBell', {});
};

// Blink Bell: a shell integration asks "is there a bell for me?" with
// OSC 1337;BlinkBell=query;nonce=<16 hex> ST. The native side picks the bell
// for the host this tab is talking to and replies, quoting the nonce. Other
// OSC 1337 commands (iTerm2's) are ignored, as before.
hterm.VT.OSC['1337'] = function(parseState) {
  const m = /^BlinkBell=query;nonce=([0-9a-f]{16})$/.exec(parseState.args[0]);
  if (m) _post('bellQuery', {nonce: m[1]});
};

// ---- OSC 7501 Program Status (spec rev 0.4) ----------------------------
// https://www.superlogical.com/rex/docs/build/program-status
// A program reports what it is doing: ESC ] 7501 ; state=blocked:kind=
// permission:app=claude:msg=<base64> ST. This block is shared verbatim by
// Wink (Resources/wink.js) and Blink (Resources/term.js); only
// the install() call after it differs. It keeps one terminal's records and
// posts the most urgent one, plus whether this report should notify.
const ProgramStatus = (() => {
  const STATES = ['idle', 'working', 'done', 'blocked', 'error'];
  const KINDS = ['permission', 'question', 'auth'];
  const QUERY_REPLY = '\x1b]7501;?:states=' + STATES.join(',') +
      ':kinds=' + KINDS.join(',') + '\x1b\\';
  const VALUE = /^[A-Za-z0-9_.,+/=-]*$/;
  const SEGMENT = /^[A-Za-z0-9_.+-]{1,32}$/;
  const MAX_RECORDS = 256;
  const RANK = {blocked: 5, error: 4, working: 3, done: 2, idle: 1};
  const NOTIFY = ['blocked', 'done', 'error'];
  const CONTROL = /[\u0000-\u001f\u007f-\u009f]/;
  // Bidi overrides and isolates could disguise the text; drop them.
  const BIDI = /[؜‎‏‪-‮⁦-⁩]/g;

  // base64 UTF-8 (padding optional). Null if malformed, too long, or
  // carrying control characters: the spec discards the whole report then.
  function decodeText(value, maxEncoded, maxDecoded) {
    if (value.length > maxEncoded || !/^[A-Za-z0-9+/]*={0,2}$/.test(value)) return null;
    let s = value.replace(/=+$/, '');
    if (s.length % 4 === 1) return null;
    s += '='.repeat((4 - s.length % 4) % 4);
    let text;
    try {
      const bytes = Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
      if (bytes.length > maxDecoded) return null;
      text = new TextDecoder('utf-8', {fatal: true}).decode(bytes);
    } catch (e) {
      return null;
    }
    return CONTROL.test(text) ? null : text.replace(BIDI, '');
  }

  // One report, or null when the spec says to ignore it.
  function parse(s) {
    if (s.length > 4096) return null;
    const pairs = {};
    for (const part of s.split(':')) {
      const eq = part.indexOf('=');
      if (eq < 0) continue;
      const key = part.slice(0, eq).trim();
      const value = part.slice(eq + 1).trim();
      if (!key || key.length > 16 || !VALUE.test(value)) continue; // malformed pair
      pairs[key] = value; // the last repeat wins
    }
    const state = pairs.state;
    if (state !== 'clear' && !STATES.includes(state)) return null;
    let id = ''; // root
    if ('id' in pairs) {
      const segments = pairs.id.split('/');
      if (pairs.id.length > 128 || segments.length > 8 ||
          !segments.every((x) => SEGMENT.test(x))) return null;
      id = pairs.id;
    }
    const r = {id, state};
    if (state === 'clear') return r;
    if (state === 'blocked' && KINDS.includes(pairs.kind)) r.kind = pairs.kind;
    if ((state === 'working' || state === 'blocked') && /^\d{1,3}$/.test(pairs.progress || '')) {
      const p = Number(pairs.progress);
      if (p <= 100) r.progress = p;
    }
    if (pairs.app && SEGMENT.test(pairs.app)) r.app = pairs.app; // invalid = absent
    for (const [key, maxEncoded, maxDecoded] of [['title', 256, 192], ['msg', 2732, 2048]]) {
      if (!(key in pairs)) continue;
      const text = decodeText(pairs[key], maxEncoded, maxDecoded);
      if (text === null) return null;
      r[key] = text;
    }
    return r;
  }

  // One terminal's records. Map order is update order, oldest first, so
  // eviction drops the least recently updated record.
  class Records {
    constructor() { this.map = new Map(); }

    get size() { return this.map.size; }

    // Applies a report and says whether it should notify: a record entering
    // blocked, done or error, or blocked on something else.
    apply(r) {
      if (r.state === 'clear') {
        this.clear(r.id);
        return false;
      }
      const before = this.map.get(r.id);
      this.map.delete(r.id); // a report replaces its record completely
      this.map.set(r.id, r);
      if (this.map.size > MAX_RECORDS) this.map.delete(this.map.keys().next().value);
      return NOTIFY.includes(r.state) &&
          (!before || before.state !== r.state || before.kind !== r.kind);
    }

    // Removes a record and its children; no id removes everything.
    clear(id) {
      if (!id) return this.map.clear();
      for (const key of [...this.map.keys()]) {
        if (key === id || key.startsWith(id + '/')) this.map.delete(key);
      }
    }

    // A new shell prompt (OSC 133;A) ends working and blocked records.
    prompt() {
      let changed = false;
      for (const [key, r] of [...this.map]) {
        if (r.state === 'working' || r.state === 'blocked') {
          this.map.delete(key);
          changed = true;
        }
      }
      return changed;
    }

    // app is inherited from the nearest ancestor that has one.
    app(id) {
      for (let p = id; ;) {
        const r = this.map.get(p);
        if (r && r.app) return r.app;
        if (!p) return undefined;
        const slash = p.lastIndexOf('/');
        p = slash < 0 ? '' : p.slice(0, slash);
      }
    }

    // The most urgent record (most recently updated on ties), or null.
    summary() {
      let best = null;
      for (const r of this.map.values()) {
        if (!best || RANK[r.state] >= RANK[best.state]) best = r;
      }
      if (!best) return null;
      const out = Object.assign({}, best, {count: this.map.size});
      const app = this.app(best.id);
      if (app) out.app = app;
      return out;
    }
  }

  // Installs the handlers. post(summary, notify) gets the terminal's most
  // urgent record (null once there are none) after every change.
  function install(post, preview) {
    const records = (terminal) => terminal.programStatus_ ||
        (terminal.programStatus_ = new Records());

    hterm.VT.OSC['7501'] = function(parseState) {
      const s = parseState.args[0] || '';
      const terminal = this.terminal;
      const accept = /^BWAccept=([a-f0-9]{32})$/.exec(s);
      if (accept) {
        _post('imageAccept', {nonce: accept[1]});
        return;
      }
      const image = /^BWImage=([a-f0-9]{32})$/.exec(s);
      if (image) {
        _post('imageRequest', {nonce: image[1]});
        return;
      }
      if (s.trim() === '?') {
        // Answered synchronously, so it precedes any DA1 reply the program
        // asked for right after: that ordering is the feature test.
        terminal.io.sendString(QUERY_REPLY);
        return;
      }
      const r = parse(s);
      if (!r) return;
      // One-shot replies must not replace another app's status or collapse
      // consecutive done reports into one notification.
      if (preview && r.app === 'ClawChat' && r.state === 'done' && r.msg &&
          /^clawchat(?:\/[0-9]{1,10}\/[0-9]{1,10})?$/.test(r.id)) {
        preview(r);
        return;
      }
      const recs = records(terminal);
      const hadAny = recs.size > 0;
      const notify = recs.apply(r);
      if (hadAny || recs.size > 0) post(recs.summary(), notify);
    };

    // Shell integration prompt marks. Only 133;A matters here; hterm
    // ignored all of 133 before, so the rest stays ignored.
    const osc133 = hterm.VT.OSC['133'];
    hterm.VT.OSC['133'] = function(parseState) {
      if (osc133) osc133.call(this, parseState);
      const recs = this.terminal.programStatus_;
      if (/^A(;|$)/.test(parseState.args[0] || '') && recs && recs.prompt()) {
        post(recs.summary(), false);
      }
    };

    // RIS (ESC c) removes every record; DECSTR doesn't reset the terminal.
    const reset = hterm.Terminal.prototype.reset;
    hterm.Terminal.prototype.reset = function() {
      reset.apply(this, arguments);
      if (this.programStatus_ && this.programStatus_.size > 0) {
        this.programStatus_.clear('');
        post(null, false);
      }
    };
  }

  return {parse, Records, install, QUERY_REPLY};
})();
// ---- end OSC 7501 ---------------------------------------------------------

// Wink shows the most urgent record on the tab and notifies (or rings the
// tab's bell) from the native side.
ProgramStatus.install((summary, notify) => _post('programStatus', {summary, notify}),
  reply => _post('chatPreview', {reply}));

// Native draws its own resize feedback (none), so hide hterm's overlay.
hterm.Terminal.prototype.overlaySize = function() {};

// This hterm keeps every line that scrolls off the top, so very long output
// (a big `cat`, a chatty build) grows memory without end until the tab
// freezes. Keep the last SCROLLBACK_LIMIT lines, dropping old ones in batches
// so the renumbering below stays cheap.
const SCROLLBACK_LIMIT = 50000;
const SCROLLBACK_BATCH = 5000;
const _appendRows = hterm.Terminal.prototype.appendRows_;
hterm.Terminal.prototype.appendRows_ = function(count) {
  _appendRows.call(this, count);
  const extra = this.scrollbackRows_.length - SCROLLBACK_LIMIT;
  if (extra >= SCROLLBACK_BATCH) this.trimScrollback_(extra);
};

hterm.Terminal.prototype.trimScrollback_ = function(count) {
  const sp = this.scrollPort_;
  const atEnd = sp.isScrolledEnd;
  const top = sp.getTopRowIndex();
  const sb = this.scrollbackRows_;
  sb.splice(0, count);
  // Row nodes carry their absolute index; hterm and the scroll port rely on it.
  for (let i = 0; i < sb.length; i++) sb[i].rowIndex = i;
  const rows = this.screen_.rowsArray;
  for (let i = 0; i < rows.length; i++) rows[i].rowIndex = sb.length + i;
  // The other screen gets renumbered when it's switched back to.
  // Drop drawn rows and cached nodes, which still have the old indexes.
  let node = sp.topFold_.nextSibling;
  while (node && node !== sp.bottomFold_) {
    const next = node.nextSibling;
    node.remove();
    node = next;
  }
  sp.resetCache();
  if (atEnd) {
    this.scheduleScrollDown_();
  } else {
    // Keep what you're reading in place, unless it was among the dropped lines.
    sp.scrollRowToTop(Math.max(0, top - count));
  }
  sp.scheduleRedraw();
};

let t = null;
let _ready = false;
let _prefs = null; // the terminal's own PreferenceManager, set in init()
const _decoder = new TextDecoder('utf-8');
const _pending = [];
// Output held back while an image decodes, in order; see _pauseOutput.
const _held = [];
let _paused = false;

function _post(op, data) {
  const handler = window.webkit && window.webkit.messageHandlers.wink;
  if (handler) handler.postMessage(Object.assign({op}, data || {}));
}

// Blink theme files call these two globals, so they work unmodified.
function term_set(key, value) { _prefs.set(key, value); }
function term_applySexyTheme(theme) {
  term_set('color-palette-overrides', theme.color);
  term_set('foreground-color', theme.foreground);
  term_set('background-color', theme.background);
}

/**
 * Holds back `rest` (the unparsed tail of the current chunk) and everything
 * after it until `wait` settles, so text after an image lands below it and
 * replies stay in order. Never longer than 5s, so a stuck decode can't hang
 * the terminal.
 */
function _pauseOutput(rest, wait) {
  if (rest) _held.unshift(rest);
  _paused = true;
  const timeout = new Promise((resolve) => setTimeout(resolve, 5000));
  Promise.race([wait, timeout]).catch(() => {}).then(() => {
    _paused = false;
    _writeHeld();
  });
}

function _writeHeld() {
  while (!_paused && _held.length) t.io.writeUTF8(_held.shift());
  _scheduleWideSymbols();
  if (t.graphics && t.graphics.images.size) t.graphics.scheduleRender();
}

/** Window and cell size in device pixels, for TIOCGWINSZ. */
function _resizeMessage(cols, rows) {
  const px = t.graphics ? t.graphics.pixelSizes() : {width: 0, height: 0};
  return {cols, rows, xpixel: px.width, ypixel: px.height};
}

// Image files (kitty t=f/t/s) are read by the native side.
const _fileReads = new Map();
let _fileReadSeq = 0;
function _readImageFile(medium, path, offset, size) {
  return new Promise((resolve) => {
    const id = ++_fileReadSeq;
    _fileReads.set(id, resolve);
    _post('readImageFile', {id, medium, path, offset, size});
  });
}

// Nerd Font / codicon icons live in the Private Use Area, which most fonts
// leave empty. Like kitty, Wink bundles Symbols Nerd Font Mono and lists it
// last in the font-family chain (Settings.swift), so it only fills glyphs the
// main font lacks. Its glyphs are a full em wide, though, and hterm cells are
// ~0.6em: size-adjust shrinks the font to one cell, and each PUA character gets
// its own one-cell box (as kitty.js does for image placeholders) so a font with
// a different advance can never push the rest of the row out of line.
const SYMBOLS_FONT = 'Symbols Nerd Font Mono';
const _isSymbol = (c) => (c >= 0xe000 && c <= 0xf8ff) || (c >= 0xf0000 && c <= 0xffffd);
const _hasSymbol = (s) => /[-]|[\udb80-\udbbf][\udc00-\udfff]/.test(s);

(() => {
  const split = hterm.TextAttributes.splitWidecharString;
  hterm.TextAttributes.splitWidecharString = function(str) {
    const tokens = split.apply(this, arguments);
    if (!_hasSymbol(str)) return tokens;
    const out = [];
    const plain = (text) => ({
      str: text, asciiNode: !/[^\x00-\x7f]/.test(text), wcStrWidth: lib.wc.strWidth(text),
    });
    for (const token of tokens) {
      if (token.wcNode || !_hasSymbol(token.str)) {
        out.push(token);
        continue;
      }
      const s = token.str;
      let start = 0;
      for (let i = 0; i < s.length;) {
        const c = s.codePointAt(i);
        const n = c > 0xffff ? 2 : 1;
        if (!_isSymbol(c)) { i += n; continue; }
        if (i > start) out.push(plain(s.slice(start, i)));
        let j = i + n; // take combining marks along
        while (j < s.length && lib.wc.charWidth(s.codePointAt(j)) === 0) {
          j += s.codePointAt(j) > 0xffff ? 2 : 1;
        }
        out.push({str: s.slice(i, j), wcNode: true, asciiNode: false, wcStrWidth: 1});
        start = i = j;
      }
      if (start < s.length) out.push(plain(s.slice(start)));
    }
    return out;
  };

  const create = hterm.TextAttributes.prototype.createContainer;
  hterm.TextAttributes.prototype.createContainer = function(text) {
    const node = create.apply(this, arguments);
    if (node.nodeType === Node.ELEMENT_NODE && node.wcNode &&
        typeof text === 'string' && _isSymbol(text.codePointAt(0))) {
      node.classList.add('wink-symbol');
      node.dataset.sym = text; // drawn by ::before when wide, see _syncCellStyle
    }
    return node;
  };
})();

let _cellStyle = null;
let _symbolScale = 0;
let _wideScheduled = false;

/**
 * Like kitty, a symbol followed by a plain space is drawn over both cells, so
 * icons are full size. Only drawing changes: the symbol is still one column
 * and the space its own cell. Which symbols qualify depends on the cell after
 * them, so re-check the visible rows after output (before the next paint).
 */
function _scheduleWideSymbols() {
  if (_wideScheduled || !t) return;
  _wideScheduled = true;
  requestAnimationFrame(() => {
    _wideScheduled = false;
    for (const node of t.document_.querySelectorAll('x-row > .wink-symbol')) {
      let next = node.nextSibling;
      while (next && next.textContent === '') next = next.nextSibling;
      const wide = !!next && next.textContent[0] === ' ';
      if (node.classList.contains('wink-symbol-wide') !== wide) {
        node.classList.toggle('wink-symbol-wide', wide);
      }
    }
  });
}

/** CSS for the terminal document: symbol font and full-height cell backgrounds. */
function _installCellStyle() {
  const doc = t.document_;
  _cellStyle = doc.createElement('style');
  doc.head.appendChild(_cellStyle);
  _syncCellStyle();
  t.scrollPort_.subscribe('resize', _syncCellStyle);
  // Rows scrolled into view were laid out while elsewhere; check them too.
  const redraw = t.scrollPort_.redraw_;
  t.scrollPort_.redraw_ = function() {
    redraw.apply(this, arguments);
    _scheduleWideSymbols();
  };
}

function _syncCellStyle() {
  const fontPx = parseFloat(_prefs.get('font-size')) || 14;
  const cell = t.scrollPort_.characterSize.width;
  const scale = cell > 0 ? Math.round(cell / fontPx * 10000) / 100 : 60;
  if (scale === _symbolScale) return;
  _symbolScale = scale;
  const url = new URL('SymbolsNerdFontMono-Regular.ttf', document.baseURI).href;
  _cellStyle.textContent =
      `@font-face { font-family: "${SYMBOLS_FONT}"; src: url("${url}") format("truetype");` +
      ` size-adjust: ${scale}%; }` +
      // Spans are inline, so their background only covers the glyph box and
      // the row's leading shows through as a strip between rows of colored
      // lines. As one-row-tall inline blocks they fill the whole row; the
      // text sits on the same baseline, so spacing doesn't change.
      'x-row > span { display: inline-block; vertical-align: top;' +
      ' height: var(--hterm-charsize-height); }' +
      // Shrunk icons sit on the baseline, below the middle of the text; a
      // shorter line box raises them 0.15em while the box keeps its height.
      '.wc-node.wink-symbol { width: var(--hterm-charsize-width);' +
      ' line-height: calc(var(--hterm-charsize-height) - 0.3em); }' +
      // Wide symbols: the cell keeps its text (for selection and copy) but
      // hides it, and ::before draws the glyph centred over this cell and the
      // next: 85% of what two cells and the row height allow, so icons don't
      // touch the rows above and below or the text after them. The face below
      // has no size-adjust, and its ascent/descent are set so the line box is
      // centred on the icons (they span about -0.2em to 0.8em).
      `@font-face { font-family: "Wink Symbols Wide"; src: url("${url}") format("truetype");` +
      ' ascent-override: 80%; descent-override: 20%; line-gap-override: 0%; }' +
      '.wc-node.wink-symbol-wide { position: relative; z-index: 1;' +
      ' -webkit-text-fill-color: transparent; }' +
      '.wc-node.wink-symbol-wide::before { content: attr(data-sym);' +
      ' position: absolute; left: 0; top: 0;' +
      ' width: calc(var(--hterm-charsize-width) * 2); height: var(--hterm-charsize-height);' +
      ' display: flex; align-items: center; justify-content: center;' +
      ' font-family: "Wink Symbols Wide";' +
      ' font-size: calc(min(var(--hterm-charsize-width) * 2, var(--hterm-charsize-height)) * 0.85);' +
      ' line-height: 1; -webkit-text-fill-color: currentColor; pointer-events: none; }' +
      // The cursor stays on top of a symbol drawn into its cell.
      '.cursor-node { z-index: 2; }';
}

// Blink's bundled fonts (Resources/Fonts). hterm measures the cell size as
// soon as font-family changes, and a web font that hasn't loaded yet measures
// as the fallback, so _syncFont waits for the faces and then measures again.
let _bundledFonts = null;
function _installBundledFonts() {
  const doc = t.document_;
  const link = doc.createElement('link');
  link.rel = 'stylesheet';
  link.href = new URL('Fonts/fonts.css', document.baseURI).href;
  _bundledFonts = new Promise((resolve) => { link.onload = link.onerror = resolve; });
  doc.head.appendChild(link);
}

async function _syncFont() {
  await _bundledFonts;
  const px = parseFloat(_prefs.get('font-size')) || 14;
  const spec = `${px}px ${_prefs.get('font-family')}`;
  try {
    await Promise.race([
      Promise.all([t.document_.fonts.load(spec), t.document_.fonts.load('bold ' + spec)]),
      new Promise((resolve) => setTimeout(resolve, 1500)),
    ]);
  } catch (e) {
    console.error(e);
  }
  t.syncFontFamily();
  // hterm only refreshes these on a font-size change; the cursor and the
  // symbol/placeholder cells are sized from them.
  const size = t.scrollPort_.characterSize;
  t.setCssVar('charsize-width', size.width + 'px');
  t.setCssVar('charsize-height', size.height + 'px');
}

function _syncBackground() {
  const bg = _prefs.get('background-color');
  document.documentElement.style.backgroundColor = bg;
  document.body.style.backgroundColor = bg;
  _post('background', {color: bg});
}

function _b64ToBytes(b64) {
  const bin = atob(b64);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
  return bytes;
}

// --- Clickable URLs: hold ⌘ to underline a URL, ⌘-click to open it. ---

// hterm's own ⌘-click opener uses window.open, which does nothing in a
// WKWebView. Links go through the native side instead.
hterm.Terminal.prototype.openSelectedUrl_ = function() {};
hterm.Terminal.prototype.openUrl = function(url) { _post('openURL', {url}); };

const _urlPattern =
  /\b(?:https?|ftp|file):\/\/[^\s<>"'`{}|\\^]+|\bmailto:[^\s<>"'`]+|\bwww\.[^\s<>"'`{}|\\^]+\.[^\s<>"'`{}|\\^]+/g;

/** Drops trailing punctuation that's almost never part of the URL. */
function _trimUrl(url) {
  const count = (s, ch) => s.split(ch).length - 1;
  for (let changed = true; changed;) {
    changed = false;
    if (/[.,;:!?'"*]$/.test(url)) { url = url.slice(0, -1); changed = true; }
    for (const [open, close] of [['(', ')'], ['[', ']']]) {
      // Keep "wiki/Foo_(bar)", drop the ")" in "(see https://x.com)".
      if (url.endsWith(close) && count(url, open) < count(url, close)) {
        url = url.slice(0, -1);
        changed = true;
      }
    }
  }
  return url;
}

/** A row plus the rows it wraps into (hterm marks wrapped rows line-overflow). */
function _logicalLine(row) {
  const isRow = (n) => n && n.nodeName === 'X-ROW';
  // NNW and EliteMail repaint independent rows. Paired gutter marks
  // distinguish a split URL from adjacent prose, padding and sidebars.
  function boundary(a, b) {
    if (!isRow(a) || !isRow(b)) return null;
    const end = a.textContent.lastIndexOf('↩');
    const start = b.textContent.lastIndexOf('↪');
    if (end > 0 && start >= 0 && !a.textContent.slice(end+1).trim() &&
        /\S/.test(a.textContent[end-1]) && /^\S/.test(b.textContent.slice(start+1))) {
      return [end, start+1];
    }
    return a.hasAttribute('line-overflow') ? [a.textContent.length, 0] : null;
  }
  const parts = [{row, start: 0, end: row.textContent.length}];
  for (;;) {
    const first = parts[0], prev = first.row.previousSibling;
    const edge = boundary(prev, first.row);
    if (!edge) break;
    first.start = edge[1];
    parts.unshift({row: prev, start: 0, end: edge[0]});
  }
  for (;;) {
    const last = parts[parts.length-1], next = last.row.nextSibling;
    const edge = boundary(last.row, next);
    if (!edge) break;
    last.end = edge[0];
    parts.push({row: next, start: edge[1], end: next.textContent.length});
  }
  return parts;
}

/** DOM position of character `offset` within a row's text. */
function _rowPosition(row, offset) {
  const walker = row.ownerDocument.createTreeWalker(row, NodeFilter.SHOW_TEXT);
  let node;
  while ((node = walker.nextNode())) {
    if (offset <= node.length) return [node, offset];
    offset -= node.length;
  }
  return null;
}

/** The URL under a point in the terminal, with its on-screen rectangles. */
function _urlAt(doc, x, y) {
  const el = doc.elementFromPoint(x, y);
  const row = el && el.closest && el.closest('x-row');
  const caret = row && doc.caretRangeFromPoint && doc.caretRangeFromPoint(x, y);
  if (!caret || !row.contains(caret.startContainer)) return null;

  // Character offset of the point within the whole (possibly wrapped) line.
  const parts = _logicalLine(row);
  const rows = parts.map(p => p.row);
  const texts = parts.map(p => p.row.textContent.slice(p.start, p.end));
  let offset = -parts[rows.indexOf(row)].start;
  for (let i = 0; i < rows.indexOf(row); i++) offset += texts[i].length;
  const walker = doc.createTreeWalker(row, NodeFilter.SHOW_TEXT);
  for (let node; (node = walker.nextNode()) && node !== caret.startContainer;) offset += node.length;
  offset += caret.startOffset;

  const line = texts.join('');
  for (const m of line.matchAll(_urlPattern)) {
    if (m[0].endsWith("↩")) continue; // Missing continuation row.
    const text = _trimUrl(m[0]);
    const start = m.index, end = m.index + text.length;
    if (offset < start || offset > end) continue;

    // Screen rectangles of the match, one Range per row it spans.
    const rects = [];
    let rowStart = 0;
    rows.forEach((r, i) => {
      const s = Math.max(start, rowStart) - rowStart;
      const e = Math.min(end, rowStart + texts[i].length) - rowStart;
      rowStart += texts[i].length;
      if (s >= e) return;
      const base = parts[i].start;
      const a = _rowPosition(r, base+s), b = _rowPosition(r, base+e);
      if (!a || !b) return;
      const range = doc.createRange();
      range.setStart(a[0], a[1]);
      range.setEnd(b[0], b[1]);
      rects.push(...range.getClientRects());
    });
    // The caret snaps to the nearest gap, so confirm the point is on the text.
    if (!rects.some((r) => x >= r.left && x <= r.right && y >= r.top && y <= r.bottom)) return null;
    return {url: text.startsWith('www.') ? 'https://' + text : text, rects};
  }
  return null;
}

function _installLinks() {
  const doc = t.document_;
  const screen = t.scrollPort_.screen_;
  const overlay = doc.createElement('div');
  overlay.style.cssText = 'position: fixed; inset: 0; pointer-events: none; z-index: 10;';
  doc.body.appendChild(overlay);

  let mouse = null;      // last pointer position
  let hovered = null;    // {url, rects} under the pointer while ⌘ is held
  let pressed = null;    // URL from a ⌘-mousedown, opened on mouseup
  let swallowClick = false;

  function show(hit) {
    hovered = hit;
    overlay.textContent = '';
    screen.style.cursor = hit ? 'pointer' : '';
    if (!hit) return;
    const color = _prefs.get('foreground-color');
    for (const r of hit.rects) {
      const line = doc.createElement('div');
      line.style.cssText = `position: fixed; left: ${r.left}px; top: ${r.bottom - 2}px;` +
        ` width: ${r.width}px; height: 0; border-bottom: 1px solid ${color};`;
      overlay.appendChild(line);
    }
  }
  function update(metaKey) {
    const hit = metaKey && mouse ? _urlAt(doc, mouse.x, mouse.y) : null;
    if ((hit && hit.url) !== (hovered && hovered.url)) show(hit);
    else if (hit) show(hit); // same URL, but the text may have moved
  }

  doc.addEventListener('mousemove', (e) => {
    mouse = {x: e.clientX, y: e.clientY};
    update(e.metaKey);
  }, true);
  doc.addEventListener('mouseleave', () => { mouse = null; show(null); }, true);
  for (const type of ['keydown', 'keyup']) {
    doc.addEventListener(type, (e) => { if (e.key === 'Meta') update(type === 'keydown'); }, true);
  }
  window.addEventListener('blur', () => show(null));
  screen.addEventListener('scroll', () => show(null));

  // Handle ⌘-click ourselves, before hterm's selection and mouse reporting
  // (e.g. tmux with `mouse on`) see it.
  doc.addEventListener('mousedown', (e) => {
    if (!e.metaKey || e.button !== 0) return;
    const hit = _urlAt(doc, e.clientX, e.clientY);
    if (!hit) return;
    pressed = hit.url;
    e.preventDefault();
    e.stopImmediatePropagation();
  }, true);
  doc.addEventListener('mouseup', (e) => {
    if (!pressed) return;
    e.preventDefault();
    e.stopImmediatePropagation();
    const hit = _urlAt(doc, e.clientX, e.clientY);
    if (hit && hit.url === pressed) _post('openURL', {url: pressed});
    pressed = null;
    swallowClick = true;
  }, true);
  doc.addEventListener('click', (e) => {
    if (!swallowClick) return;
    swallowClick = false;
    e.preventDefault();
    e.stopImmediatePropagation();
  }, true);

  // Output can move or replace the text under an underline.
  return () => { if (hovered) show(null); };
}
let _clearLinkHover = () => {};

window.wink = {
  init(opts) {
    t = new hterm.Terminal('wink');
    _prefs = t.getPrefs();
    term_set('font-family', opts.fontFamily);
    term_set('font-size', opts.fontSize);
    term_set('receive-encoding', 'raw'); // native side hands us decoded text
    term_set('scrollbar-visible', false);
    term_set('enable-clipboard-notice', false);
    term_set('audible-bell-sound', '');
    term_set('copy-on-select', false);
    term_set('pass-meta-v', true);
    term_set('pass-meta-number', true); // let Cmd+1..9 switch tabs
    term_set('alt-is-meta', !!opts.optionIsMeta);
    term_set('scroll-on-output', false);
    term_set('scroll-on-keystroke', true);
    term_set('cursor-blink', false);
    if (opts.theme) {
      try { (0, eval)(opts.theme); } catch (e) { console.error(e); }
    }

    t.onTerminalReady = function() {
      // Native side sends/receives real strings; don't UTF-8 (de|en)code again.
      t.vt.characterEncoding = 'raw';
      t.keyboard.characterEncoding = 'raw';
      const io = t.io.push();
      io.onVTKeystroke = io.sendString = (data) => _post('input', {data});
      io.onTerminalResize = (cols, rows) => _post('resize', _resizeMessage(cols, rows));
      // Kitty sends images in APC chunks of up to 4096 bytes; hterm's default
      // cap of 1024 would silently drop them.
      t.vt.maxStringSequence = 1 << 20;
      t.graphics = new WinkGraphics(t, {
        send: (data) => _post('input', {data}),
        readFile: _readImageFile,
      });
      t.installKeyboard();
      _installCellStyle();
      _clearLinkHover = _installLinks();
      // ⌘ belongs to macOS: keep hterm from treating it as Meta so WebKit hands
      // the event back to the app's menu bar (⌘T, ⌘W, ⌘C, ⌘V, ...).
      for (const type of ['keydown', 'keypress', 'keyup']) {
        t.document_.addEventListener(type, (e) => {
          if (e.metaKey) e.stopImmediatePropagation();
        }, true);
      }
      t.setCursorVisible(true);
      _syncBackground();
      _installBundledFonts();
      // Start the shell at the size the chosen font gives, not the fallback's.
      _syncFont().then(() => {
        for (const chunk of _pending) t.io.writeUTF8(chunk);
        _pending.length = 0;
        _ready = true;
        _post('ready', _resizeMessage(t.screenSize.width, t.screenSize.height));
        t.focus();
      });
    };
    t.decorate(document.getElementById('terminal'));
  },

  // With the VT in raw mode, writeUTF8 interprets the (already decoded) string
  // as-is; io.print would UTF-8 encode it first.
  write(b64) {
    const text = _decoder.decode(_b64ToBytes(b64), {stream: true});
    if (!text) return;
    if (!_ready) {
      _pending.push(text);
      return;
    }
    _clearLinkHover();
    if (_paused) {
      _held.push(text);
      return;
    }
    t.io.writeUTF8(text);
    _scheduleWideSymbols();
    if (t.graphics.images.size) t.graphics.scheduleRender();
  },

  // Independent of the PTY parser: never evaluate a frame as shell input,
  // a terminal escape, a local-file request or a capability response.
  moshGraphics(b64) {
    if (!_ready || !t.graphics) return;
    const g = t.graphics;
    const frames = atob(b64).split('\n');
    g.moshQueue = (g.moshQueue || Promise.resolve()).then(async () => {
      for (const body of frames) {
        if (!body || body.length > 16384 ||
            !/^[a-zA-Z0-9,=+-]+(;[A-Za-z0-9+/=]*)?$/.test(body)) continue;
        const i = body.indexOf(';');
        const keys = (i < 0 ? body : body.slice(0, i)).split(',');
        if (!keys.every(k => /^[A-Za-z]=[a-zA-Z0-9+-]+$/.test(k)) ||
            keys.some(k => k.startsWith('t=') && k !== 't=d') ||
            keys.some(k => k.startsWith('a=') && !/^a=[tTpdfacV]$/.test(k))) continue;
        const header = keys.filter(k => !k.startsWith('q=')).concat('q=2').join(',');
        await g.command(header + (i < 0 ? '' : body.slice(i)));
      }
    }).catch(() => {});
  },

  imageFileData(id, b64) {
    const resolve = _fileReads.get(id);
    _fileReads.delete(id);
    if (resolve) resolve(b64 == null ? null : _b64ToBytes(b64));
  },

  setFontSize(size) {
    term_set('font-size', size);
    setTimeout(() => {
      _post('resize', _resizeMessage(t.screenSize.width, t.screenSize.height));
      if (t.graphics) t.graphics.scheduleRender();
    }, 100);
  },
  async setFontFamily(family) {
    term_set('font-family', family);
    await _syncFont();
    // hterm updates screenSize after the re-measure settles (see setFontSize).
    setTimeout(() => {
      _post('resize', _resizeMessage(t.screenSize.width, t.screenSize.height));
      if (t.graphics) t.graphics.scheduleRender();
    }, 100);
  },
  setOptionIsMeta(on) { term_set('alt-is-meta', !!on); },

  applyTheme(source) {
    (0, eval)(source);
    _syncBackground();
  },

  focus() { if (t) t.focus(); },
  blur() { if (t) t.onFocusChange_(false); },

  clear() { if (t) { t.clearHome(); t.clearScrollback(); } },

  /** Edit ▸ Copy: the terminal's selection (wrapped lines joined), or nothing. */
  copySelection() {
    const text = t && t.getSelectionText();
    if (text) _post('copy', {text});
    return !!text;
  },

  /** Edit ▸ Paste, with newlines as Return and bracketed paste when enabled. */
  paste(text) {
    if (t && text) t.onPaste_({text});
  },
};
