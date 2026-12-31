import AppKit
import WebKit

// Kitty images placed at the cursor (not Unicode placeholders) must go away
// when the text under them is erased, as when tmux repaints another window
// over them line by line, but survive ordinary output after them.
// Usage: KittyEraseChecks <Resources dir>

final class Handler: NSObject, WKScriptMessageHandler {
  var ready = false
  var sizes: [Int] = []
  func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
    if let b = m.body as? [String: Any], b["op"] as? String == "imageMenu",
       let data = b["data"] as? [String:String], let encoded = data["png"],
       let bytes = Data(base64Encoded: encoded), let bitmap = NSBitmapImageRep(data: bytes) {
      sizes.append(bitmap.pixelsWide)
    }
    if let b = m.body as? [String: Any], b["op"] as? String == "ready" { ready = true }
  }
}

final class Nav: NSObject, WKNavigationDelegate {
  func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
    w.evaluateJavaScript("wink.init({fontFamily: 'Menlo, monospace', fontSize: 14, theme: ''})")
  }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let resources = URL(fileURLWithPath: CommandLine.arguments[1])

let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8,
                              samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                              colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let png = bitmap.representation(using: .png, properties: [:])!.base64EncodedString()

let config = WKWebViewConfiguration()
let handler = Handler()
config.userContentController.add(handler, name: "wink")
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 400), styleMask: [.titled],
                      backing: .buffered, defer: false)
let web = WKWebView(frame: window.contentView!.bounds, configuration: config)
window.contentView = web
window.orderFront(nil)
let nav = Nav()
web.navigationDelegate = nav
web.loadFileURL(resources.appendingPathComponent("term.html"), allowingReadAccessTo: resources)

func check() {
  web.callAsyncJavaScript("""
    const g = t.graphics;
    const write = async (s) => {
      const bytes = new TextEncoder().encode(s);
      let bin = '';
      for (const b of bytes) bin += String.fromCharCode(b);
      wink.write(btoa(bin));
      await new Promise((r) => setTimeout(r, 300));
    };
    const placements = () => [...g.allPlacements()].filter((p) => !p.virtual);
    const image = `\\x1b_Ga=T,f=100,q=2,c=4,r=2;${png}\\x1b\\\\`;

    await write(image + '\\r\\n$ \\x1b[K\\r\\noutput\\x1b[K\\r\\n\\x1b[J');
    if (placements().length !== 1) throw Error('image was dropped by output after it');

    g.render();
    if (g.imageButton.hidden) throw Error("missing gallery");
    g.imageButton.click();
    const tile = t.document_.querySelector("button img[alt^=Image]");
    if (!tile) throw Error("missing thumbnail");
    tile.click();
    g.closeGallery();
    const c = g.screenCells(placements()[0]);
    await write(`\\x1b[${c.row + 1};${c.col + 1}H\\x1b[2X\\x1b[${c.row + 2};${c.col + 3}H\\x1b[K`);
    if (placements().length !== 1) throw Error('image was dropped by a partial erase');

    // tmux switching windows: home, then erase and repaint every row.
    await write('\\x1b[?1049h' + image + '\\x1b[H' + '\\x1b[K\\r\\n'.repeat(t.screenSize.height - 1) + '\\x1b[K');
    const alt = placements().filter((p) => p.screen === t.alternateScreen_);
    if (alt.length) throw Error('image stayed after its rows were erased');
    if (placements().length !== 1) throw Error('erasing the alternate screen touched the primary one');
    // The Mosh screen and SSH image stream can arrive independently.
    await write('\\x1b[H\\x1b[38;2;18;52;86m\\u{10eeee}\\u0305\\u0305\\x1b[0m');
    wink.moshGraphics(btoa('a=T,U=1,i=1193046,f=24,s=1,v=1,c=1,r=1;/wAA\\n'));
    await g.moshQueue;
    await write('');
    g.render();
    const ph = g.phPool.find(el => el.style.display !== 'none');
    if (!ph) throw Error('no Mosh placeholder canvas');
    const pixel = ph.getContext('2d').getImageData(ph.width>>1,ph.height>>1,1,1).data;
    if (Array.from(pixel).join(',') !== '255,0,0,255') throw Error('wrong Mosh pixel: '+pixel);
    const rect = ph.getBoundingClientRect();
    if (!g.dragPNG(rect.left+1, rect.top+1)?.startsWith("iVBOR")) throw Error("missing drag PNG");
    ph.dispatchEvent(new MouseEvent("contextmenu", {bubbles:true, clientX:rect.left+1, clientY:rect.top+1}));
    await new Promise(resolve => setTimeout(resolve, 100));

    // tmux may repaint just the sidebar, leaving the divider untouched.
    const cell = '\\u{10eeee}\\u0305\\u0305\\u20d5';
    const row = () => t.screen_.rowsArray[0];
    for (let cut = 2; cut < cell.length; cut++) {
      t.interpret('\\x1b[H\\x1b[K\\x1b[31m' + cell.slice(0, cut));
      t.interpret(cell.slice(cut) + cell.repeat(17) + '\\x1b[0m│ TCP');
      const cells = row().querySelectorAll('.wink-placeholder');
      if (cells.length !== 18 || [...cells].some(el => el.textContent !== cell))
        throw Error('misplaced Kitty marks at split ' + cut);
      t.interpret('\\r\\x1b[18X');
      g.render();
      if (row().textContent !== ' '.repeat(18) + '│ TCP' ||
          g.phPool.some(el => el.style.display !== 'none'))
        throw Error('sidebar erase left an image or shifted the divider');
    }
    t.interpret('\\x1b[1;' + t.screenSize.width + 'H' + cell.slice(0, 2));
    t.interpret(cell.slice(2));
    if (!row().textContent.endsWith(cell) || t.screen_.cursorPosition.row !== 0)
      throw Error('last-column Kitty marks wrapped');
    return true;
    """, arguments: ["png": png], in: nil, in: .page) { result in
    switch result {
    case .success(let ok as Bool) where ok:
      precondition(handler.sizes == [8, 1], "Wrong PNGs: \(handler.sizes)")
      print("PASS: gallery and Mosh context PNG exports; cursor-placed kitty images go when their rows are erased and stay through other output; delayed Mosh image paints red")
      exit(0)
    default:
      print("FAIL: \(result)")
      exit(1)
    }
  }
}

func waitForReady(_ attempt: Int = 0) {
  if handler.ready { return check() }
  if attempt > 50 { print("FAIL: terminal never became ready"); exit(1) }
  DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { waitForReady(attempt + 1) }
}
waitForReady()
app.run()
