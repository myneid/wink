import AppKit
import WebKit

// Kitty images placed at the cursor (not Unicode placeholders) must go away
// when the text under them is erased, as when tmux repaints another window
// over them line by line, but survive ordinary output after them.
// Usage: KittyEraseChecks <Resources dir>

final class Handler: NSObject, WKScriptMessageHandler {
  var ready = false
  func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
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

    const c = g.screenCells(placements()[0]);
    await write(`\\x1b[${c.row + 1};${c.col + 1}H\\x1b[2X\\x1b[${c.row + 2};${c.col + 3}H\\x1b[K`);
    if (placements().length !== 1) throw Error('image was dropped by a partial erase');

    // tmux switching windows: home, then erase and repaint every row.
    await write('\\x1b[?1049h' + image + '\\x1b[H' + '\\x1b[K\\r\\n'.repeat(t.screenSize.height - 1) + '\\x1b[K');
    const alt = placements().filter((p) => p.screen === t.alternateScreen_);
    if (alt.length) throw Error('image stayed after its rows were erased');
    if (placements().length !== 1) throw Error('erasing the alternate screen touched the primary one');
    return true;
    """, arguments: ["png": png], in: nil, in: .page) { result in
    switch result {
    case .success(let ok as Bool) where ok:
      print("PASS: cursor-placed kitty images go when their rows are erased and stay through other output")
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
