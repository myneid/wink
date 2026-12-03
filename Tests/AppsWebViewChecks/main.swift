import AppKit
import WebKit
// Return local fixtures through the actual URLSession path; no GitHub requests.
final class CatalogFixture: URLProtocol {
  override class func canInit(with request:URLRequest) -> Bool { true }
  override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
  override func startLoading() {
    let url = request.url!
    let path: String
    if url.lastPathComponent == "catalog.json" { path = "plugins/catalog.json" }
    else if url.lastPathComponent == "org.blink.browser-0.1.0.cms" { path = "plugins/packages/" + url.lastPathComponent }
    else { client?.urlProtocol(self,didFailWithError:URLError(.resourceUnavailable)); return }
    do {
      let data = try Data(contentsOf:URL(fileURLWithPath:path))
      client?.urlProtocol(self,didReceive:HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:["Content-Length":String(data.count)])!,cacheStoragePolicy:.notAllowed)
      client?.urlProtocol(self,didLoad:data); client?.urlProtocolDidFinishLoading(self)
    } catch { client?.urlProtocol(self,didFailWithError:error) }
  }
  override func stopLoading() {}
}
URLProtocol.registerClass(CatalogFixture.self)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let menu = PluginsMenuController()
menu.menuNeedsUpdate(menu.menu)
precondition(menu.menu.items.contains { $0.title == "Manage Apps…" })
precondition(!FileManager.default.fileExists(atPath:Bundle.main.resourceURL!.appendingPathComponent("Plugins").path))
// Exercise the actual Apps-menu launch path alongside a terminal-compatible host.
let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 560),
  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
host.tabbingIdentifier = "wink"
host.tabbingMode = .preferred
host.makeKeyAndOrderFront(nil)
let index = menu.menu.items.firstIndex { $0.title == "Manage Apps…" }!
menu.menu.performActionForItem(at: index)
guard let pluginTab = host.tabbedWindows?.first(where: { $0 !== host }),
      let controller = pluginTab.windowController as? PluginWindowController else {
  print("FAIL: Apps menu did not open the manager in the current tab group"); exit(1)
}
menu.menu.performActionForItem(at: index)
precondition(host.tabbedWindows?.count == 2, "Reopening a plugin must reuse its tab")
print("PASS: Apps-menu launch joins current tab group; reopening reuses tab")
let web = controller.window!.contentView as! WKWebView
var tries = 0
// Exercise both responses to the publisher/permissions review prompt in this test app.
var choices = [NSApplication.ModalResponse.alertSecondButtonReturn, .alertFirstButtonReturn]
let responder = Timer(timeInterval:0.1,repeats:true) { _ in
  guard NSApp.modalWindow != nil, !choices.isEmpty else { return }
  NSApp.stopModal(withCode:choices.removeFirst())
}
RunLoop.main.add(responder,forMode:.modalPanel)
func check() {
  tries += 1
  web.callAsyncJavaScript("""
    if (!document.querySelector('#apps')) return false;
    const apps = await blink.apps.list();
    if (apps.length !== 0) throw new Error('Fresh profile must have no installed plugins');
    if (typeof blink.apps.catalog !== 'function' || typeof blink.apps.installOfficial !== 'function') throw new Error('Missing catalog bridge');
    if (!document.querySelector('#official')?.textContent.includes('Browser Console')) return false;
    if (!document.querySelector('#official button')?.textContent.includes('Install')) throw new Error('Missing catalog Install');
    if (!document.querySelector('#check') || !document.querySelector('#install')) throw new Error('Missing management controls');
    const id='org.blink.browser';
    if (await blink.apps.installOfficial(id) !== false || (await blink.apps.list()).length !== 0)
      throw new Error('Cancel must leave no installed package');
    if (await blink.apps.installOfficial(id) !== true) throw new Error('Install refused');
    const installed = await blink.apps.list();
    if (installed.length !== 1 || installed[0].id !== id || !installed[0].official) throw new Error('Verified install not listed');
    await reloadInstalled();
    const projectLink = document.querySelector('#apps a');
    if (projectLink?.href !== 'https://github.com/myneid/wink/tree/main/Resources/Plugins/org.blink.browser') throw new Error('Missing Browser Console source link');
    if (!(await blink.apps.catalog()).some(e => e.id === 'org.blink.spotify' && e.repositoryURL === 'https://github.com/myneid/wink-spotify')) throw new Error('Missing Spotify source link');
    return true;
    """, arguments: [:], in: nil, in: .page) { result in
    if case .success(let value) = result, (value as? Bool) == true {
      menu.menuNeedsUpdate(menu.menu)
      precondition(menu.menu.items.contains { $0.title == "Browser Console" })
      print("PASS: fresh profile empty; catalog fetched, cancel respected, verified install appears in menu")
      controller.close()
      precondition(host.isVisible, "Closing a plugin must preserve its host tab")
      host.close(); exit(0)
    }
    if case .failure(let error) = result { print("FAIL: ",error); exit(1) }
    if tries < 20 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { check() } }
    else { print("FAIL: Apps WebView: \(result)"); exit(1) }
  }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { check() }
app.run()
