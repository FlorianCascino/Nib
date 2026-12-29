import Foundation

/// The small plugin with which Nib works in Figma: three files Nib writes itself, imported
/// once in the Figma app. It has no network but Nib, on this Mac.
nonisolated enum FigmaPlugin {
    static let version = 1
    /// Higher than the well-known ones, and not one that common apps use.
    static let port: UInt16 = 47821

    static var manifest: String {
        """
        {
          "name": "Nib",
          "id": "nib-on-this-mac",
          "api": "1.0.0",
          "main": "code.js",
          "ui": "ui.html",
          "editorType": ["figma", "figjam"],
          "documentAccess": "dynamic-page",
          "networkAccess": {
            "allowedDomains": ["none"],
            "devAllowedDomains": ["http://localhost:\(port)", "ws://localhost:\(port)"]
          }
        }
        """
    }

    /// - Parameter token: only the plugin on this Mac knows it, so no web page can pose as it.
    static func ui(token: String) -> String {
        page.replacingOccurrences(of: "__PORT__", with: String(port)).replacingOccurrences(of: "__TOKEN__", with: token).replacingOccurrences(of: "__VERSION__", with: String(version))
    }

    private static let page = #"""
    <!doctype html>
    <meta charset="utf-8">
    <style>body{margin:0;padding:12px 16px;font:13px Inter,system-ui,sans-serif;color:var(--figma-color-text,#333)}i{display:inline-block;width:8px;height:8px;border-radius:4px;margin-right:8px;background:#c4c4c4}i.on{background:#3ecf8e}p{margin:0 0 4px}small{color:var(--figma-color-text-secondary,#777)}</style>
    <p><i id="dot"></i><span id="line">Waiting for Nib…</span></p><small id="more">Leave this open while you work with Nib.</small>
    <script>
    const address = 'ws://localhost:__PORT__/', token = '__TOKEN__';
    let socket = null, wait = 300;
    function show(isOn, text) { document.getElementById('dot').className = isOn ? 'on' : ''; document.getElementById('line').textContent = text; }
    function connect() {
      socket = new WebSocket(address);
      socket.onopen = function () { wait = 300; socket.send(JSON.stringify({ hello: token, version: __VERSION__ })); show(true, 'Connected to Nib'); };
      socket.onmessage = function (event) { parent.postMessage({ pluginMessage: JSON.parse(event.data) }, '*'); };
      socket.onclose = function () { socket = null; show(false, 'Waiting for Nib…'); setTimeout(connect, wait); wait = Math.min(wait * 1.6, 3000); };
    }
    window.onmessage = function (event) { const message = event.data && event.data.pluginMessage; if (message && socket && socket.readyState === 1) socket.send(JSON.stringify(message)); };
    connect();
    </script>
    """#

    static let code = #"""
    // Nib's hands in Figma and FigJam. Nib writes this file itself; it talks only to Nib, on this Mac.
    figma.showUI(__html__, { width: 240, height: 64, themeColors: true, title: 'Nib' });

    const PAINTS = { yellow: [1, 0.85, 0.4], green: [0.52, 0.88, 0.64], blue: [0.5, 0.79, 1], pink: [1, 0.74, 0.95], red: [1, 0.61, 0.58], orange: [1, 0.76, 0.44], violet: [0.85, 0.72, 1], gray: [0.85, 0.85, 0.85] };
    const GAP = 24;
    const isBoard = figma.editorType === 'figjam';
    /** The things Nib was told about last, by their number. */
    let known = [];
    /** What was selected when the work began, and what was made since. What Nib makes gets
        selected too, and that isn't what the work is about. */
    let scope = null, fresh = [];
    /** Where the things of one piece of work go. */
    let work = null;

    figma.ui.onmessage = async function (message) {
      const reply = { id: message.id };
      try {
        if (message.kind === 'read') {
          reply.page = await read();
        } else if (message.kind === 'begin') {
          work = null;
          scope = figma.currentPage.selection.slice();
          fresh = [];
          reply.results = [];
        } else if (message.kind === 'end') {
          // All of it together is one step to take back.
          figma.commitUndo();
          scope = null;
        } else {
          reply.results = [];
          const made = [];
          for (const order of message.orders || []) {
            try {
              reply.results.push({ ok: true, text: await perform(order, made) });
            } catch (error) {
              reply.results.push({ ok: false, text: String((error && error.message) || error) });
            }
          }
          for (const node of made) fresh.push(node);
          const shown = made.filter(function (node) { return !node.removed; });
          if (shown.length) {
            const tops = shown.filter(function (node) { return node.parent === figma.currentPage; });
            figma.currentPage.selection = tops;
            if (!inSight(shown)) figma.viewport.scrollAndZoomIntoView(work ? [work.section || shown[0]].concat(shown) : shown);
          }
        }
      } catch (error) {
        reply.error = String((error && error.message) || error);
      }
      figma.ui.postMessage(reply);
    };

    // Reading

    function hasText(node) { return node.type === 'STICKY' || node.type === 'SHAPE_WITH_TEXT' || node.type === 'TEXT' || node.type === 'CODE_BLOCK' || (node.type === 'CONNECTOR' && textOf(node) !== ''); }
    function textOf(node) {
      if (node.type === 'TEXT') return node.characters;
      if (node.type === 'CODE_BLOCK') return node.code;
      if (node.type === 'STICKY' || node.type === 'SHAPE_WITH_TEXT' || node.type === 'CONNECTOR') return node.text.characters;
      return node.name;
    }
    function kindOf(node) {
      if (node.type === 'STICKY' || whole(node) !== node) return 'sticky';
      if (node.type === 'SHAPE_WITH_TEXT') return 'shape';
      if (node.type === 'CONNECTOR') return 'arrow';
      return 'text';
    }
    function groupOf(node) {
      let up = node.parent;
      while (up && up.type !== 'PAGE' && up.type !== 'DOCUMENT') {
        if (up.type === 'SECTION' || (up.type === 'FRAME' && up.name !== 'Sticky' && up.parent && (up.parent.type === 'PAGE' || up.parent.type === 'SECTION'))) return up.name;
        up = up.parent;
      }
      return '';
    }
    /** In a design file a sticky is a card with a text on it: the card is what moves. */
    function whole(node) { return node.type === 'TEXT' && node.parent && node.parent.type === 'FRAME' && node.parent.name === 'Sticky' ? node.parent : node; }
    function colourOf(one) {
      const node = whole(one);
      if (node.type !== 'STICKY' && node.name !== 'Sticky') return '';
      const paint = node.fills !== figma.mixed && node.fills[0];
      if (!paint || paint.type !== 'SOLID') return '';
      let best = '', least = 0.12;
      for (const name of Object.keys(PAINTS)) {
        const [r, g, b] = PAINTS[name];
        const far = Math.abs(paint.color.r - r) + Math.abs(paint.color.g - g) + Math.abs(paint.color.b - b);
        if (far < least * 3) { best = name; least = far / 3; }
      }
      return best;
    }
    /** The things with text in what is given, from top to bottom and left to right. */
    function collect(roots) {
      const found = [];
      for (const root of roots) {
        if (hasText(root)) found.push(root);
        else if ('findAll' in root) for (const node of root.findAll(function (one) { return one.visible !== false && hasText(one); })) found.push(node);
      }
      const place = new Map();
      for (const node of found) { const box = node.absoluteBoundingBox; place.set(node, box ? [Math.round(box.y / 80), box.x] : [0, 0]); }
      found.sort(function (a, b) { const p = place.get(a), q = place.get(b); return p[0] - q[0] || p[1] - q[1]; });
      return found;
    }
    async function read() {
      const chosen = scope && scope.length ? scope.concat(fresh).filter(function (node) { return !node.removed; }) : scope ? [] : figma.currentPage.selection;
      const nodes = collect(chosen.length ? chosen : figma.currentPage.children).slice(0, 400);
      known = nodes;
      return {
        editor: figma.editorType, file: figma.root.name, page: figma.currentPage.name, selected: chosen.length,
        items: nodes.map(function (node, index) { return { number: index + 1, kind: kindOf(node), text: textOf(node).slice(0, 1200), colour: colourOf(node), group: groupOf(node) }; }),
      };
    }

    // Places

    function boundsOf(nodes) {
      let left = Infinity, top = Infinity, right = -Infinity, bottom = -Infinity;
      for (const node of nodes) {
        const box = node.absoluteBoundingBox;
        if (!box) continue;
        left = Math.min(left, box.x); top = Math.min(top, box.y); right = Math.max(right, box.x + box.width); bottom = Math.max(bottom, box.y + box.height);
      }
      return left === Infinity ? null : { left: left, top: top, right: right, bottom: bottom };
    }
    function inSight(nodes) {
      const box = boundsOf(nodes), view = figma.viewport.bounds;
      return !box || (box.left >= view.x && box.top >= view.y && box.right <= view.x + view.width && box.bottom <= view.y + view.height);
    }
    /** An empty place of this size: in the middle of what you see, else beside everything. */
    function freeSpot(width, height) {
      const middle = figma.viewport.center, others = figma.currentPage.children;
      const x = Math.round(middle.x - width / 2), y = Math.round(middle.y - height / 2);
      const isFree = function (left, top) {
        return others.every(function (node) {
          const box = node.absoluteBoundingBox;
          return !box || left >= box.x + box.width + GAP || left + width + GAP <= box.x || top >= box.y + box.height + GAP || top + height + GAP <= box.y;
        });
      };
      const far = [0, 1, -1, 2, -2, 3, -3];
      for (const down of far) for (const aside of far) {
        const left = x + aside * (width + GAP), top = y + down * (height + GAP);
        if (isFree(left, top)) return { x: left, y: top };
      }
      const all = boundsOf(others);
      return { x: all.right + 200, y: all.top };
    }
    function begun() {
      if (!work) work = { section: null, next: null, x: 0, y: 0 };
      return work;
    }
    function columns(count) { return Math.min(5, Math.max(1, Math.ceil(Math.sqrt(count)))); }
    function fit(section) {
      let width = 320, height = 160;
      for (const node of section.children) { width = Math.max(width, node.x + node.width + 40); height = Math.max(height, node.y + node.height + 40); }
      section.resizeWithoutConstraints(width, height);
    }
    function newSection(name) {
      const now = begun(), section = figma.createSection();
      section.name = name;
      if (!now.next) {
        const all = boundsOf(figma.currentPage.children.filter(function (node) { return node !== section; }));
        now.next = all && figma.currentPage.children.length > 1 ? { x: all.right + 200, y: all.top } : { x: figma.viewport.center.x - 400, y: figma.viewport.center.y - 300 };
      } else if (now.section) {
        now.next = { x: now.section.x + now.section.width + 80, y: now.section.y };
      }
      section.x = now.next.x; section.y = now.next.y;
      section.resizeWithoutConstraints(320, 160);
      now.section = section;
      now.count = 0;
      return section;
    }

    // Text

    async function write(node, text) {
      if (node.type === 'CODE_BLOCK') { node.code = text; return; }
      const target = node.type === 'TEXT' ? node : node.text;
      if (!target) throw new Error('There is no text in this');
      if (node.type === 'TEXT') {
        if (node.characters.length) for (const font of node.getRangeAllFontNames(0, node.characters.length)) await figma.loadFontAsync(font);
        if (node.fontName === figma.mixed) node.fontName = node.getRangeFontName(0, 1);
      } else if (target.fontName === figma.mixed) {
        target.fontName = { family: 'Inter', style: 'Medium' };
      }
      await figma.loadFontAsync(target.fontName);
      target.characters = text;
    }
    /** @returns {Paint[]} */
    function solid(name) { const paint = PAINTS[name] || PAINTS.yellow; return [{ type: 'SOLID', color: { r: paint[0], g: paint[1], b: paint[2] } }]; }
    /** @returns {Paint[]} */
    function rgb(hex) { return [{ type: 'SOLID', color: { r: parseInt(hex.slice(0, 2), 16) / 255, g: parseInt(hex.slice(2, 4), 16) / 255, b: parseInt(hex.slice(4, 6), 16) / 255 } }]; }

    /** A sticky; in a design file, which has none, a coloured card. */
    async function sticky(text, colour) {
      if (isBoard) {
        const node = figma.createSticky();
        if (colour) node.fills = solid(colour);
        await write(node, text);
        return node;
      }
      const card = figma.createFrame();
      card.name = 'Sticky';
      card.resize(240, 240);
      card.layoutMode = 'VERTICAL';
      card.paddingLeft = card.paddingRight = card.paddingTop = card.paddingBottom = 20;
      card.primaryAxisSizingMode = 'FIXED';
      card.counterAxisSizingMode = 'FIXED';
      card.fills = solid(colour || 'yellow');
      card.cornerRadius = 4;
      await label(card, text || ' ', 18, 'Medium', '1e1e1e');
      return card;
    }
    async function label(parent, text, size, style, colour) {
      const font = { family: 'Inter', style: style };
      await figma.loadFontAsync(font);
      const node = figma.createText();
      node.fontName = font;
      node.fontSize = size;
      node.fills = rgb(colour);
      node.characters = text;
      parent.appendChild(node);
      node.layoutAlign = 'STRETCH';
      node.textAutoResize = 'HEIGHT';
      return node;
    }

    // Orders

    function chosen(place) {
      if (/^selection/.test(place)) {
        const nodes = figma.currentPage.selection.slice();
        if (!nodes.length) throw new Error('Nothing is selected');
        return nodes;
      }
      const numbers = (place.match(/\d+/g) || []).map(Number);
      return numbers.map(function (number) {
        const node = known[number - 1];
        if (!node || node.removed) throw new Error('There is no number ' + number);
        return node;
      });
    }
    function rowsOf(texts) { return texts.map(function (row) { return row.split('|').map(function (cell) { return cell.trim(); }); }); }
    function onlyBoard(what) { if (!isBoard) throw new Error(what + ' only exist in FigJam'); }

    async function perform(order, made) {
      const texts = order.texts || [], place = order.place || '';
      switch (order.verb) {
        case 'section': {
          const section = newSection(texts[0]);
          made.push(section);
          return 'Section';
        }
        case 'sticky': {
          const now = begun(), notes = [];
          for (const text of texts) notes.push(await sticky(text, place));
          if (now.section && !now.section.removed) {
            let last = now.count || 0;
            const wide = 3, first = now.section.children[0];
            for (const note of notes) {
              now.section.appendChild(note);
              const size = first ? Math.max(first.width, note.width) : note.width;
              note.x = 40 + (last % wide) * (size + GAP);
              note.y = 40 + Math.floor(last / wide) * (note.height + GAP);
              last += 1;
            }
            now.count = last;
            fit(now.section);
          } else {
            const wide = columns(notes.length), size = notes[0].width, tall = notes[0].height;
            const spot = freeSpot(wide * (size + GAP) - GAP, Math.ceil(notes.length / wide) * (tall + GAP) - GAP);
            notes.forEach(function (note, index) { note.x = spot.x + (index % wide) * (size + GAP); note.y = spot.y + Math.floor(index / wide) * (tall + GAP); });
          }
          for (const note of notes) made.push(note);
          return notes.length === 1 ? '1 sticky' : notes.length + ' stickies';
        }
        case 'flow': {
          onlyBoard('Arrows');
          const spot = freeSpot(texts.length * 300 - 100, 160), boxes = [];
          for (let index = 0; index < texts.length; index += 1) {
            const box = figma.createShapeWithText(), asks = /\?\s*$/.test(texts[index]);
            box.shapeType = asks ? 'DIAMOND' : 'ROUNDED_RECTANGLE';
            box.resize(asks ? 220 : 200, asks ? 160 : 100);
            await write(box, texts[index]);
            box.x = spot.x + index * 300 + (asks ? -10 : 0);
            box.y = spot.y + (asks ? 0 : 30);
            boxes.push(box); made.push(box);
            if (index) made.push(connect(boxes[index - 1], box));
          }
          return 'A flow of ' + texts.length + ' steps';
        }
        case 'link': {
          onlyBoard('Arrows');
          const ends = chosen(place);
          if (ends.length < 2) throw new Error('An arrow needs two things');
          const line = connect(ends[0], ends[1]);
          if (texts[0]) await write(line, texts[0]);
          return 'An arrow';
        }
        case 'table': {
          onlyBoard('Tables');
          const rows = rowsOf(texts), wide = Math.max.apply(null, rows.map(function (row) { return row.length; }));
          const table = figma.createTable(rows.length, wide);
          for (let r = 0; r < rows.length; r += 1) for (let c = 0; c < rows[r].length; c += 1) if (rows[r][c]) await write(table.cellAt(r, c), rows[r][c]);
          const spot = freeSpot(table.width, table.height);
          table.x = spot.x; table.y = spot.y;
          made.push(table);
          return 'A table of ' + rows.length + ' rows';
        }
        case 'screen': return sketch(texts[0], texts.slice(1), made);
        case 'text': {
          for (const node of chosen(place)) await write(node, texts[0]);
          return 'Text changed';
        }
        case 'colour': {
          const name = (place.match(/[a-z]+$/) || ['yellow'])[0], nodes = chosen(place).map(whole).filter(function (node) { return 'fills' in node && node.type !== 'TEXT'; });
          for (const node of nodes) node.fills = solid(name);
          return nodes.length + ' coloured';
        }
        case 'group': {
          const nodes = chosen(place).map(whole).filter(function (node) { return node.type !== 'CONNECTOR' && node.type !== 'SECTION'; });
          // It may have been made just before, still empty.
          const section = fresh.concat(made).find(function (node) { return node.type === 'SECTION' && !node.removed && node.name === texts[0] && !node.children.length; }) || newSection(texts[0]), wide = columns(nodes.length);
          const width = Math.max.apply(null, nodes.map(function (node) { return node.width; })), height = Math.max.apply(null, nodes.map(function (node) { return node.height; }));
          nodes.forEach(function (node, index) {
            section.appendChild(node);
            node.x = 40 + (index % wide) * (width + GAP);
            node.y = 40 + Math.floor(index / wide) * (height + GAP);
          });
          fit(section);
          made.push(section);
          return nodes.length + ' in “' + texts[0] + '”';
        }
        case 'tidy': {
          let nodes = figma.currentPage.selection.slice();
          if (!nodes.length) nodes = figma.currentPage.children.filter(function (node) { return node.type === 'STICKY'; });
          nodes = nodes.filter(function (node) { return node.type !== 'CONNECTOR'; });
          if (nodes.length < 2) throw new Error('There are no stickies to arrange');
          const row = 120;
          nodes.sort(function (a, b) { return Math.round(a.y / row) - Math.round(b.y / row) || a.x - b.x; });
          const left = Math.min.apply(null, nodes.map(function (node) { return node.x; })), top = Math.min.apply(null, nodes.map(function (node) { return node.y; }));
          const width = Math.max.apply(null, nodes.map(function (node) { return node.width; })), height = Math.max.apply(null, nodes.map(function (node) { return node.height; })), wide = columns(nodes.length);
          nodes.forEach(function (node, index) { node.x = left + (index % wide) * (width + GAP); node.y = top + Math.floor(index / wide) * (height + GAP); });
          return nodes.length + ' arranged';
        }
        case 'delete': {
          const nodes = chosen(place).map(whole);
          for (const node of nodes) node.remove();
          return nodes.length + ' deleted';
        }
        case 'replace': {
          let count = 0;
          for (const node of collect(figma.currentPage.children)) {
            const text = textOf(node), next = text.split(texts[0]).join(texts[1]);
            if (next !== text) { await write(node, next); count += 1; }
          }
          if (!count) throw new Error('“' + texts[0] + '” isn’t on this page');
          return 'Changed in ' + count + (count === 1 ? ' place' : ' places');
        }
        case 'count': return String(collect(figma.currentPage.selection.length ? figma.currentPage.selection : figma.currentPage.children).filter(function (node) { return kindOf(node) === 'sticky'; }).length);
        default: throw new Error('Nib can’t do “' + order.verb + '” in Figma');
      }
    }
    function connect(from, to) {
      const line = figma.createConnector();
      line.connectorStart = { endpointNodeId: from.id, magnet: 'AUTO' };
      line.connectorEnd = { endpointNodeId: to.id, magnet: 'AUTO' };
      line.connectorEndStrokeCap = 'ARROW_LINES';
      return line;
    }

    /** A plain sketch of an app screen, to talk about or to hand to Figma Make. */
    async function sketch(name, parts, made) {
      const now = begun(), width = 390, height = 844;
      const all = boundsOf(figma.currentPage.children);
      const spot = now.screen && !now.screen.removed ? { x: now.screen.x + width + 80, y: now.screen.y } : all ? { x: all.right + 200, y: all.top } : { x: figma.viewport.center.x - width / 2, y: figma.viewport.center.y - height / 2 };
      const split = function (part) { const match = part.match(/^\s*(heading|text|field|button|image|list|tabs)\b\s*:?\s*([\s\S]*)$/i); return match ? [match[1].toLowerCase(), match[2].trim()] : ['text', part]; };
      if (isBoard) {
        const section = figma.createSection();
        section.name = name;
        section.resizeWithoutConstraints(width, height);
        section.x = spot.x; section.y = spot.y;
        let y = 40;
        // Tabs are at the bottom, whatever comes after them.
        const isTabs = function (part) { return split(part)[0] === 'tabs'; };
        for (const part of parts.filter(function (part) { return !isTabs(part); }).concat(parts.filter(isTabs))) {
          const [kind, text] = split(part), tall = { heading: 60, text: 60, field: 56, button: 56, image: 180, list: 160, tabs: 64 }[kind];
          const box = figma.createShapeWithText();
          box.shapeType = kind === 'button' ? 'ROUNDED_RECTANGLE' : 'SQUARE';
          box.resize(width - 48, tall);
          box.fills = kind === 'button' ? solid('blue') : kind === 'image' ? solid('gray') : rgb('ffffff');
          if (kind === 'heading' || kind === 'text') box.strokes = [];
          await write(box, kind === 'image' ? '▲ ' + text : text);
          section.appendChild(box);
          box.x = 24; box.y = kind === 'tabs' ? Math.max(y, height - tall - 24) : y;
          y += tall + 16;
        }
        fit(section);
        now.screen = section;
        made.push(section);
        return 'A sketch of “' + name + '”';
      }
      const frame = figma.createFrame();
      frame.name = name;
      frame.resize(width, height);
      frame.x = spot.x; frame.y = spot.y;
      frame.fills = rgb('ffffff');
      frame.layoutMode = 'VERTICAL';
      frame.primaryAxisSizingMode = 'FIXED';
      frame.counterAxisSizingMode = 'FIXED';
      frame.paddingLeft = frame.paddingRight = 24;
      frame.paddingTop = 64; frame.paddingBottom = 24;
      frame.itemSpacing = 16;
      const box = function (kind, tall, fill, line) {
        const node = figma.createFrame();
        node.name = kind;
        node.resize(width - 48, tall);
        node.layoutMode = 'HORIZONTAL';
        node.counterAxisAlignItems = 'CENTER';
        node.primaryAxisSizingMode = 'FIXED';
        node.counterAxisSizingMode = 'FIXED';
        node.paddingLeft = node.paddingRight = 16;
        node.cornerRadius = 12;
        node.fills = fill ? rgb(fill) : [];
        if (line) node.strokes = rgb(line);
        frame.appendChild(node);
        node.layoutAlign = 'STRETCH';
        return node;
      };
      const centred = async function (node, text, size, colour) {
        const one = await label(node, text, size, 'Medium', colour);
        one.layoutAlign = 'INHERIT'; one.layoutGrow = 1; one.textAlignHorizontal = 'CENTER';
      };
      for (const part of parts) {
        const [kind, text] = split(part);
        if (kind === 'heading') await label(frame, text || ' ', 28, 'Bold', '1e1e1e');
        else if (kind === 'text') await label(frame, text || ' ', 16, 'Regular', '444444');
        else if (kind === 'field') await label(box('Field', 52, 'ffffff', 'c4c4c4'), text || ' ', 16, 'Regular', '8a8a8a').then(function (one) { one.layoutAlign = 'INHERIT'; one.layoutGrow = 1; });
        else if (kind === 'button') await centred(box('Button', 52, '1e1e1e'), text || ' ', 16, 'ffffff');
        else if (kind === 'image') await centred(box('Image', 180, 'e6e6e6'), text || 'Image', 14, '8a8a8a');
        else if (kind === 'list') for (const item of text.split(/\s*[,;]\s*/).slice(0, 6)) await label(box('Item', 56, 'f5f5f5'), item || ' ', 16, 'Regular', '1e1e1e').then(function (one) { one.layoutAlign = 'INHERIT'; one.layoutGrow = 1; });
        else { const bar = box('Tabs', 56, 'f5f5f5'); for (const item of text.split(/\s*[,;]\s*/).slice(0, 5)) await centred(bar, item || ' ', 13, '444444'); }
      }
      now.screen = frame;
      made.push(frame);
      return 'A sketch of “' + name + '”';
    }
    """#
}
