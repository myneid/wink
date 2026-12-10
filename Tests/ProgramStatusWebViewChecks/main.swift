import AppKit
import WebKit
// Build: swiftc Tests/ProgramStatusWebViewChecks/main.swift -o /tmp/ps-check
// Run:   /tmp/ps-check Resources

// Feeds OSC 7501 bytes through Wink's real hterm + wink.js and checks what
// reaches the native side (programStatus posts, input replies).
final class Sink: NSObject, WKScriptMessageHandler {
  var messages: [[String: Any]] = []
  func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
    if let d = m.body as? [String: Any] { messages.append(d) }
  }
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let sink = Sink()
let config = WKWebViewConfiguration()
config.userContentController.add(sink, name: "wink")
let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), configuration: config)
let window = NSWindow(contentRect: web.frame, styleMask: [.titled], backing: .buffered, defer: false)
window.contentView = web
let res = URL(fileURLWithPath: CommandLine.arguments[1])
web.loadFileURL(res.appendingPathComponent("term.html"), allowingReadAccessTo: res)

func js(_ s: String, _ done: @escaping () -> Void) {
  web.evaluateJavaScript(s) { _, e in if let e { print("JS error: \(e)") }; done() }
}
func write(_ s: String, _ done: @escaping () -> Void) {
  js("wink.write('\(Data(s.utf8).base64EncodedString())')", done)
}
func fail(_ s: String) -> Never { print("FAIL: \(s)"); for m in sink.messages { print("  \(m)") }; exit(1) }

func run() {
  let msg = Data("Run rm -rf build?".utf8).base64EncodedString()
  let seq = "hello\u{1b}]7501;?\u{1b}\\"
    + "\u{1b}]7501;state=working:app=claude:progress=40\u{07}"
    + "\u{1b}]7501;state=blocked:kind=permission:msg=\(msg)\u{1b}\\"
    + "\u{1b}]133;A\u{07}"
    + "\u{1b}]7501;state=done:app=make\u{1b}\\"
    + "\u{1b}c"
  write(seq) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
      let ps = sink.messages.filter { $0["op"] as? String == "programStatus" }
      let inputs = sink.messages.filter { $0["op"] as? String == "input" }.compactMap { $0["data"] as? String }
      let states = ps.map { (($0["summary"] as? [String: Any])?["state"] as? String ?? "nil") + ($0["notify"] as? Bool == true ? "!" : "") }
      guard inputs.contains("\u{1b}]7501;?:states=idle,working,done,blocked,error:kinds=permission,question,auth\u{1b}\\") else { fail("no query reply; inputs=\(inputs)") }
      guard states == ["working", "blocked!", "nil", "done!", "nil"] else { fail("states \(states)") }
      let blocked = ps[1]["summary"] as? [String: Any]
      guard blocked?["msg"] as? String == "Run rm -rf build?", blocked?["kind"] as? String == "permission",
            blocked?["app"] == nil /* a report replaces its record */ else { fail("blocked summary \(String(describing: blocked))") }
      print("PASS: hterm dispatches OSC 7501 (ST and BEL), answers the query, clears on prompt and RIS")
      exit(0)
    }
  }
}
func waitReady(_ n: Int) {
  if sink.messages.contains(where: { $0["op"] as? String == "ready" }) { return run() }
  if n > 50 { fail("terminal never became ready") }
  if n == 1 { js("wink.init({fontFamily: 'Menlo', fontSize: 13, optionIsMeta: false, theme: ''})") {} }
  DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { waitReady(n + 1) }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { waitReady(1) }
app.run()
