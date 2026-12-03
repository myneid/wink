import AppKit
import WebKit

// tools/check-browser-console.sh supplies an HTTP loopback fixture; never visits public sites.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let url = CommandLine.arguments[1]
let root = URL(fileURLWithPath:CommandLine.arguments[2])
let package = try PluginPackage(officialCMS:Data(contentsOf:root), expectedID:"org.blink.browser", root:root)
let controller = PluginWindowController(package:package)
let views = controller.window!.contentView!.subviews.compactMap { $0 as? WKWebView }
precondition(views.count == 2)
let controls = views[1]
controller.showWindow(nil)
var tries = 0
func poll() {
  tries += 1
  controls.callAsyncJavaScript("""
    if (!location.href.startsWith('blink-plugin://org.blink.browser/')) return false;
    const send = (action,value) => webkit.messageHandlers.browser.postMessage({action,value});
    if (!window.probe) {
      window.probe = {logged:false, evaluated:false, blocked:false};
      window.browserEvent = ({type,text}) => {
        if (type === 'log' && text.includes('guest-isolated=true')) {
          probe.logged=true; send('eval','document.title');
        } else if (type === 'result' && text === 'Local browser test') {
          probe.evaluated=true; send('go','file:///tmp/');
        } else if (type === 'error' && /HTTP/.test(text)) probe.blocked=true;
      };
      send('go',url);
    }
    return probe.logged && probe.evaluated && probe.blocked;
    """, arguments:["url":url], in:nil, in:.page) { result in
    if case .success(let value) = result, value as? Bool == true {
      print("PASS: real WebKit guest opened HTTP page, logged without native bridge, returned document.title, blocked file navigation")
      controller.close(); exit(0)
    }
    if tries >= 60 { print("FAIL: browser runtime check timed out: \(result)"); exit(1) }
    DispatchQueue.main.asyncAfter(deadline:.now()+0.3) { poll() }
  }
}
DispatchQueue.main.asyncAfter(deadline:.now()+0.4) { poll() }
app.run()
