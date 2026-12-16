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
let capture = CommandLine.arguments.count > 2 ? try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])).base64EncodedString() : ""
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
    const batch = async body => {
      wink.moshGraphics(btoa(body));
      await g.moshQueue;
      await write('');
      g.render();
    };
    const color = () => Array.from(ph.getContext('2d').getImageData(ph.width>>1,ph.height>>1,1,1).data).join(',');
    await batch(['a=f,i=1193046,f=32,s=1,v=1,m=1;AAD/', 'a=f,m=0;/w==',
                 'a=a,i=1193046,r=1,z=30,s=3,v=2'].join('\\n'));
    if (color() !== '0,0,255,255') throw Error('animation did not reach blue: '+color());
    await batch('a=c,i=1193046,r=1,c=2,C=1');
    if (color() !== '255,0,0,255') throw Error('composition did not repaint');
    const rect = ph.getBoundingClientRect();
    if (!g.dragPNG(rect.left+1, rect.top+1)?.startsWith("iVBOR")) throw Error("missing drag PNG");
    ph.dispatchEvent(new MouseEvent("contextmenu", {bubbles:true, clientX:rect.left+1, clientY:rect.top+1}));
    await new Promise(resolve => setTimeout(resolve, 100));
    if (capture) {
      const deliver = async s => { wink.moshGraphics(s); await g.moshQueue; };
      const find = label => Array.from(g.t.document_.querySelectorAll('button')).find(b => b.textContent === label);
      const waitFor = async condition => {
        for (let n=0; n<100; n++) {
          if (condition()) return;
          await new Promise(r => setTimeout(r,50));
        }
        throw Error('Timeout: '+condition);
      };
      const packets = atob(capture).split(String.fromCharCode(27)+'_G').slice(1).map(p=>p.slice(0,-2));
      const asBatch = parts => btoa(parts.join(String.fromCharCode(10)));
      await deliver(asBatch(packets.slice(1)));
      if (find('▶ Play video')) throw Error('accepted missing first packet');
      await deliver(asBatch(packets));
      const button = find('▶ Play video');
      if (!button || g.t.document_.querySelector('video')) throw Error('missing offer or autoplay');
      button.click();
      const v = g.t.document_.querySelector('video');
      v.muted = true;
      await waitFor(() => v.error || v.currentTime > 0.1);
      if (v.error) throw Error('decoder: '+v.error.message);
      if (!v.controls || !v.videoWidth || !v.playsInline || !v.src.startsWith('blob:')) throw Error('missing controls or video');
      const audio = v.audioTracks ? v.audioTracks.length : Number(v.webkitAudioDecodedByteCount > 0);
      if (!audio) throw Error('no audio track');
      v.pause();
      v.currentTime = 2;
      await waitFor(() => !v.seeking && Math.abs(v.currentTime-2) < 0.1);
      v.parentNode.querySelector('button').click();
      if (v.isConnected || v.hasAttribute('src') || !v.paused) throw Error('failed cleanup');
      await deliver(asBatch(packets));
      if (find('▶ Play video')) throw Error('reopened on replay');
      const second = atob(capture).replace(/,i=[0-9]+,/g, ',i=3000000000,');
      t.interpret(second);
      await waitFor(() => find('▶ Play video'));
      g.dismissVideo();
    }
    return true;
    """, arguments: ["png": png, "capture": capture], in: nil, in: .page) { result in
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
