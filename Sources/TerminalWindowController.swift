import AppKit
import WebKit
import UserNotifications

// One terminal = one window (shown as a native tab) = one PTY + one hterm.
final class TerminalWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate {
  private let webView: TerminalWebView
  private var imageMenu: TerminalImageMenu?
  private var imageDrag: TerminalImageDrag?
  private let command: [String]?
  /// The Hosts-menu host this tab was opened for, if any (picks its bell).
  private let host: String?
  private var bellReplies: [Date] = [] // for the 5-per-minute limit
  private let initialTitle: String
  /// What the terminal titled itself, before the program status badge.
  private var terminalTitle: String
  private var programStatus: ProgramStatus?
  /// Names this tab in its program status notifications.
  let tabID = UUID().uuidString

  private var pid: pid_t = 0
  private var graphicsPipe: GraphicsPipe?
  private var graphicsBadge = ""
  private var masterFD: Int32 = -1
  private var readSource: DispatchSourceRead?
  private var exitSource: DispatchSourceProcess?
  private let inputQueue = DispatchQueue(label: "wink.input")
  private let ioQueue = DispatchQueue(label: "wink.pty")

  // Output coalescing and flow control (accessed on ioQueue).
  private var outBuffer = Data()
  private var flushScheduled = false
  private var inFlight = 0
  private var readPaused = false
  private static let maxInFlight = 4
  /// Most output handed to the web view at once; hterm parses it in one go.
  private static let maxChunk = 128 * 1024
  /// Stop reading the pty past this, so a fast program (`cat hugefile`,
  /// `yes`) waits for Wink instead of Wink queueing everything it prints.
  private static let maxBuffered = 512 * 1024

  private var titleObservation: NSKeyValueObservation?
  private var ready = false
  private var exited = false

  static var all: [TerminalWindowController] = []

  /// Called after the tab closes (e.g. to pick up an edited config).
  var onClose: (() -> Void)?

  /// `command` nil = user's login shell; otherwise run via `$SHELL -l -c`.
  init(command: [String]? = nil, title: String? = nil, host: String? = nil) {
    self.command = command
    self.host = host
    initialTitle = title ?? (Self.userShell as NSString).lastPathComponent
    terminalTitle = initialTitle

    let config = WKWebViewConfiguration()
    config.preferences.setValue(true, forKey: "developerExtrasEnabled")
    webView = TerminalWebView(frame: .zero, configuration: config)
    webView.setValue(false, forKey: "drawsBackground")

    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 460),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
    window.tabbingMode = .preferred
    window.tabbingIdentifier = "wink"
    window.title = initialTitle
    window.contentView = webView
    window.backgroundColor = NSColor(calibratedWhite: 0.063, alpha: 1)
    window.setFrameAutosaveName("WinkTerminal")
    super.init(window: window)

    window.delegate = self
    webView.terminal = self
    imageDrag = TerminalImageDrag(view: webView)
    config.userContentController.add(WeakScriptHandler(self), name: "wink")
    webView.navigationDelegate = self
    titleObservation = webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
      guard let self, let t = wv.title, !t.isEmpty else { return }
      self.terminalTitle = t
      self.applyTitle()
    }

    let res = Bundle.main.resourceURL!
    webView.loadFileURL(res.appendingPathComponent("term.html"), allowingReadAccessTo: res)
    Self.all.append(self)
  }

  required init?(coder: NSCoder) { fatalError() }

  // MARK: - JS bridge

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    let s = Settings.shared
    let opts: [String: Any] = [
      "fontFamily": s.fontFamily,
      "fontSize": s.fontSize,
      "optionIsMeta": s.optionIsMeta,
      "theme": s.themeSource,
    ]
    call("wink.init", opts)
  }

  private var offeredImage: (String, String)?
  private var imageRequest: (String, TimeInterval)?

  fileprivate var awaitingImage: Bool {
    guard let (_, deadline) = imageRequest else { return false }
    return ProcessInfo.processInfo.systemUptime < deadline
  }

  fileprivate func pasteImage(_ image: NSImage) {
    guard awaitingImage, let (nonce, _) = imageRequest else { return }
    imageRequest = nil
    let png = image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?
      .representation(using: .png, properties: [:])
    var body = "error"
    if let png, png.count <= 3_000_000 { body = png.base64EncodedString() }
    offeredImage = (nonce, body)
    write(Data("\u{1b}[200~BWOffer:\(nonce)\u{1b}[201~".utf8))
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
      if self?.offeredImage?.0 == nonce { self?.offeredImage = nil }
    }
  }

  fileprivate func handle(_ body: [String: Any]) {
    switch body["op"] as? String {
    case "imageAccept":
      guard let (nonce, encoded) = offeredImage, body["nonce"] as? String == nonce else { break }
      offeredImage = nil
      write(Data("\u{1b}[200~BWImage:\(nonce):\(encoded)\u{1b}[201~".utf8))
    case "imageRequest":
      offeredImage = nil
      if let token = body["nonce"] as? String,
         token.range(of: "^[a-f0-9]{32}$", options: .regularExpression) != nil {
        imageRequest = (token, ProcessInfo.processInfo.systemUptime + 15)
      }
    case "imageMenu":
      imageMenu = TerminalImageMenu(payload: body["data"], in: webView)
      imageMenu?.show()
    case "ready":
      let size = TermSize(body)
      if !ready {
        ready = true
        spawn(size)
      }
      if window?.isKeyWindow == true { focusTerminal() }
    case "input":
      if let s = body["data"] as? String { write(Data(s.utf8)) }
    case "resize":
      if masterFD >= 0 {
        let size = TermSize(body)
        wink_pty_resize(masterFD, size.cols, size.rows, size.xpixel, size.ypixel)
      }
    case "readImageFile":
      guard let id = body["id"] as? Int, let medium = body["medium"] as? String,
            let path = body["path"] as? String else { break }
      let offset = body["offset"] as? Int ?? 0, size = body["size"] as? Int ?? 0
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        let data = ImageFiles.read(medium: medium, path: path, offset: offset, size: size)
        DispatchQueue.main.async {
          // NSNull becomes null in JS: "failed to read".
          self?.call("wink.imageFileData", id, data?.base64EncodedString() ?? NSNull())
        }
      }
    case "terminalBell":
      NSSound.beep()
      ProgramStatusAlerts.shared.reportTerminalBell(tab: tabID, tabTitle: terminalTitle) { [weak self] in
        self?.tabBell()
      }
    case "mailPreview":
      guard let mail = ProgramStatus(body["reply"]), mail.app == "EliteMail", mail.route == "elitemail",
            mail.state == .done, mail.message != nil, mail.mailReply != nil else { break }
      ProgramStatusAlerts.shared.report(mail, tab: tabID, tabTitle: terminalTitle,
        focused: NSApp.isActive && window?.isKeyWindow == true) { [weak self] in self?.tabBell() }
    case "chatPreview":
      guard let reply = ProgramStatus(body["reply"]), reply.app == "ClawChat",
            reply.state == .done, reply.message != nil else { break }
      NSSound.beep()
      ProgramStatusAlerts.shared.reportTerminalBell(tab: tabID, tabTitle: terminalTitle,
                                                    preview: reply) { [weak self] in self?.tabBell() }
    case "programStatus":
      let status = ProgramStatus(body["summary"])
      programStatus = status
      applyTitle()
      if let status, body["notify"] as? Bool == true {
        ProgramStatusAlerts.shared.report(status, tab: tabID, tabTitle: terminalTitle,
                                          focused: NSApp.isActive && window?.isKeyWindow == true) { [weak self] in
          self?.tabBell()
        }
      }
    case "bellQuery":
      if let nonce = body["nonce"] as? String { answerBellQuery(nonce: nonce) }
    case "copy":
      if let text = body["text"] as? String, !text.isEmpty {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
      }
    case "openURL":
      // Only schemes a click on terminal text should reach; output is untrusted.
      if let s = body["url"] as? String, let url = URL(string: s),
         ["http", "https", "ftp", "mailto", "file"].contains(url.scheme?.lowercased() ?? "") {
        NSWorkspace.shared.open(url)
      }
    case "background":
      if let css = body["color"] as? String, let c = NSColor(css: css) {
        window?.backgroundColor = c
      }
    default:
      break
    }
  }

  func call(_ fn: String, _ args: Any..., completion: (() -> Void)? = nil) {
    let json = args.map { arg -> String in
      let data = try! JSONSerialization.data(withJSONObject: [arg], options: [.fragmentsAllowed])
      return String(String(data: data, encoding: .utf8)!.dropFirst().dropLast())
    }.joined(separator: ",")
    webView.evaluateJavaScript("\(fn)(\(json))") { _, err in
      if let err { NSLog("wink js error: \(err)") }
      completion?()
    }
  }

  // MARK: - Blink Bell

  /// Answers the shell integration's in-band query with this tab's bell:
  /// the one for the ssh/mosh host in the foreground, else this tab's host,
  /// else the default. Quiet when there's none: the shell gives up in ~50ms.
  private func answerBellQuery(nonce: String) {
    // 16 lowercase hex, quoted back so multiplexers' broadcast replies can't mix up.
    guard masterFD >= 0, nonce.count == 16, nonce.allSatisfy({ "0123456789abcdef".contains($0) }) else { return }
    let now = Date()
    bellReplies = bellReplies.filter { now.timeIntervalSince($0) < 60 }
    guard bellReplies.count < 5 else { return }

    guard let (bell, _) = tabBell(), let value = BellStore.shared.value(of: bell) else { return }
    bellReplies.append(now)
    write(Data("\u{1b}]1337;BlinkBell=reply;nonce=\(nonce);value=\(value)\u{1b}\\".utf8))
  }

  /// The bell for the host this tab is talking to: the ssh/mosh host in the
  /// foreground, else the tab's Hosts-menu host, else the default. Also
  /// returns the foreground ssh/mosh host, if any.
  private func tabBell() -> (Bell, String?)? {
    guard masterFD >= 0 else { return nil }
    let remote = BellHostDetection.remoteHost(foregroundPID: tcgetpgrp(masterFD))
    guard let bell = BellStore.shared.bell(forHost: remote ?? host) else { return nil }
    return (bell, remote ?? host)
  }

  // MARK: - Program status (OSC 7501)

  private func applyTitle() {
    window?.title = graphicsBadge + (programStatus?.badge.map { "\($0) \(terminalTitle)" } ?? terminalTitle)
  }

  // MARK: - Fit to tmux

  /// Resizes the window so the terminal is exactly as big as the tmux window
  /// shown in this tab (tmux shrinks windows to its smallest/latest client).
  func fitWindowToTmux() {
    guard masterFD >= 0, let ttyName = ptsname(masterFD) else { return }
    let tty = String(cString: ttyName)
    let foreground = tcgetpgrp(masterFD)
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let result = TmuxSize.query(foregroundPID: foreground, tty: tty)
      DispatchQueue.main.async {
        guard let self else { return }
        switch result {
        case .success(let size): self.resizeTerminal(to: size)
        case .failure(let failure): self.showFitFailure(failure)
        }
      }
    }
  }

  private func resizeTerminal(to size: TmuxSize.Size) {
    guard let window else { return }
    if window.styleMask.contains(.fullScreen) {
      showAlert("Can't resize a full-screen window",
                "Exit full screen, then choose Fit Window to tmux again.")
      return
    }
    let js = """
      JSON.stringify({cw: t.scrollPort_.characterSize.width, ch: t.scrollPort_.characterSize.height,
        cols: t.screenSize.width, rows: t.screenSize.height,
        width: t.scrollPort_.getScreenWidth(), height: t.scrollPort_.getScreenHeight()})
      """
    webView.evaluateJavaScript(js) { [weak self] result, _ in
      guard let self, let window = self.window,
            let json = (result as? String)?.data(using: .utf8),
            let m = try? JSONSerialization.jsonObject(with: json) as? [String: Double],
            let cw = m["cw"], let ch = m["ch"], let cols = m["cols"], let rows = m["rows"],
            let width = m["width"], let height = m["height"], cw > 0, ch > 0 else { return }
      // hterm uses floor(screen size / cell size): aim for the middle of the
      // target cell so rounding can't land one short.
      let dw = (Double(size.cols) - cols) * cw - (width - cols * cw) + cw / 2
      let dh = (Double(size.rows) - rows) * ch - (height - rows * ch) + ch / 2
      let content = window.contentRect(forFrameRect: window.frame)
      let newContent = NSRect(x: content.minX, y: content.maxY - (content.height + dh), // keep the top edge
                              width: content.width + dw, height: content.height + dh)
      window.setFrame(window.frameRect(forContentRect: newContent), display: true, animate: true)
    }
  }

  private func showFitFailure(_ failure: TmuxSize.Failure) {
    switch failure {
    case .noTmux(let program):
      showAlert("tmux isn't running in this tab",
                "The program in front is \(program). Fit Window to tmux works when tmux runs in this tab on this Mac. "
                + "For tmux on another machine, run `tmux resize-window -A` there, or reattach with `tmux attach -d` to detach the other clients.")
    case .query(let message):
      showAlert("Couldn't get the tmux window size", message)
    }
  }

  private func showAlert(_ title: String, _ text: String) {
    guard let window else { return }
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = text
    alert.beginSheetModal(for: window)
  }

  func focusTerminal() {
    window?.makeFirstResponder(webView)
    call("wink.focus")
  }

  // MARK: - PTY

  static var userShell: String {
    if let pw = getpwuid(getuid()), let sh = pw.pointee.pw_shell {
      return String(cString: sh)
    }
    return ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
  }

  private func spawn(_ size: TermSize) {
    let shell = Self.userShell
    let shellName = (shell as NSString).lastPathComponent
    var argv: [String]
    if let command {
      let line = command.map(shellQuote).joined(separator: " ")
      argv = [shellName, "-l", "-c", line]
    } else {
      argv = ["-" + shellName] // leading dash = login shell
    }

    var env = ProcessInfo.processInfo.environment
    env["TERM"] = "xterm-256color"
    env["COLORTERM"] = "truecolor"
    env["TERM_PROGRAM"] = "Wink"
    // Blink Bell: this tab's bell, for `ring`/curl in local shells.
    let bells = BellStore.shared
    if let bell = bells.bell(forHost: host), let value = bells.value(of: bell) {
      env["BLINK_BELL"] = value
      if let id = bell.bellID { env["BLINK_BELL_ID"] = id }  // lets `ring` encrypt
      if bells.isCustomRelay { env["BLINK_BELL_RELAY"] = bells.relayURL }
    }
    env.removeValue(forKey: "WINK_GRAPHICS_FD")
    let bin = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers").path
    env["PATH"] = bin + ":" + (env["PATH"] ?? "/usr/bin:/bin")
    graphicsPipe = GraphicsPipe { [weak self] state, batch in
      guard let self else { return }
      if let state {
        self.graphicsBadge = state
        self.applyTitle()
      }
      if let batch { self.call("wink.moshGraphics", batch) }
    }
    if let fd = graphicsPipe?.writer { env["WINK_GRAPHICS_FD"] = String(fd) }
    env["SHELL"] = shell
    if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
    env.removeValue(forKey: "__CFBundleIdentifier")
    let envp = env.map { "\($0.key)=\($0.value)" }

    let home = FileManager.default.homeDirectoryForCurrentUser.path
    var fd: Int32 = -1
    pid = withCStrings(argv) { cargv in
      withCStrings(envp) { cenv in
        wink_pty_spawn(shell, cargv, cenv, home, size.cols, size.rows, size.xpixel, size.ypixel, &fd, graphicsPipe?.writer ?? -1)
      }
    }
    graphicsPipe?.didSpawn()
    guard pid > 0 else {
      call("wink.write", Data("\r\nwink: failed to start \(shell): \(String(cString: strerror(errno)))\r\n".utf8).base64EncodedString())
      return
    }
    masterFD = fd
    _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

    let rs = DispatchSource.makeReadSource(fileDescriptor: fd, queue: ioQueue)
    rs.setEventHandler { [weak self] in self?.readAvailable(fd) }
    rs.setCancelHandler { Darwin.close(fd) }
    rs.resume()
    readSource = rs

    let es = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
    es.setEventHandler { [weak self] in self?.childExited() }
    es.resume()
    exitSource = es
  }

  private func readAvailable(_ fd: Int32) {
    var buf = [UInt8](repeating: 0, count: 65536)
    while outBuffer.count < Self.maxBuffered {
      let n = read(fd, &buf, buf.count)
      if n > 0 {
        outBuffer.append(buf, count: n)
      } else {
        if n == 0 || (errno != EAGAIN && errno != EINTR) { readSource?.cancel() }
        break
      }
    }
    scheduleFlush()
  }

  /// On ioQueue: sends the next chunk unless the web view is behind, and
  /// stops reading the pty while it is.
  private func scheduleFlush() {
    if inFlight >= Self.maxInFlight || outBuffer.count >= Self.maxBuffered {
      if !readPaused { readPaused = true; readSource?.suspend() }
    }
    guard !flushScheduled, !outBuffer.isEmpty, inFlight < Self.maxInFlight else { return }
    flushScheduled = true
    DispatchQueue.main.async { [weak self] in self?.flush() }
  }

  /// On ioQueue: reads again once the web view has caught up.
  private func resumeReadingIfRoom() {
    if readPaused, inFlight < Self.maxInFlight, outBuffer.count < Self.maxBuffered / 2 {
      readPaused = false
      readSource?.resume()
    }
  }

  private func flush() {
    let chunk: Data = ioQueue.sync {
      flushScheduled = false
      let d = Data(outBuffer.prefix(Self.maxChunk))
      outBuffer.removeFirst(d.count)
      if !d.isEmpty { inFlight += 1 }
      resumeReadingIfRoom()
      scheduleFlush()
      return d
    }
    guard !chunk.isEmpty else { return }
    call("wink.write", chunk.base64EncodedString()) { [weak self] in
      guard let self else { return }
      self.ioQueue.async {
        self.inFlight -= 1
        self.resumeReadingIfRoom()
        self.scheduleFlush()
      }
    }
  }

  private func write(_ data: Data) {
    guard masterFD >= 0 else { return }
    let fd = dup(masterFD)
    guard fd >= 0 else { return }
    inputQueue.async {
      defer { Darwin.close(fd) }
      let deadline = ProcessInfo.processInfo.systemUptime + 30
      data.withUnsafeBytes { raw in
        var off = 0
        while off < raw.count && ProcessInfo.processInfo.systemUptime < deadline {
          let n = Darwin.write(fd, raw.baseAddress! + off, raw.count - off)
          if n > 0 { off += n }
          else if errno == EAGAIN || errno == EINTR { usleep(1000) }
          else { break }
        }
      }
    }
  }

  private func childExited() {
    var status: Int32 = 0
    waitpid(pid, &status, 0)
    exited = true
    exitSource?.cancel()
    // Drain whatever the process printed last before deciding what to do.
    ioQueue.async { [weak self, fd = masterFD] in
      guard let self else { return }
      if fd >= 0, self.readSource?.isCancelled == false { self.readAvailable(fd) }
      DispatchQueue.main.async {
        let code = (status & 0x7f) == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
        if code == 0 {
          self.window?.close()
        } else {
          let msg = "\r\n\u{1b}[2m[process exited with code \(code) — ⌘W to close]\u{1b}[0m\r\n"
          self.call("wink.write", Data(msg.utf8).base64EncodedString())
        }
      }
    }
  }

  func revealChatPane(_ route: String) {
    guard masterFD >= 0, !exited else { return }
    let foreground = tcgetpgrp(masterFD)
    guard foreground > 0 else { return }
    DispatchQueue.global(qos: .userInitiated).async {
      ChatPane.reveal(route, foreground: foreground)
    }
  }

  /// True if something other than the shell itself is in the foreground.
  var hasRunningJob: Bool {
    guard masterFD >= 0, !exited else { return false }
    let fg = tcgetpgrp(masterFD)
    return fg > 0 && fg != pid && command == nil
  }

  private func terminate() {
    graphicsPipe = nil
    guard pid > 0 else { return }
    if !exited { kill(-pid, SIGHUP); kill(pid, SIGHUP) }
    ioQueue.sync {
      if readPaused { readPaused = false; readSource?.resume() }
      readSource?.cancel() // closes the master fd
    }
    masterFD = -1
    if !exited {
      let p = pid
      DispatchQueue.global().async { var s: Int32 = 0; waitpid(p, &s, 0) }
    }
    exitSource?.cancel()
  }

  // MARK: - NSWindowDelegate

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard hasRunningJob else { return true }
    let alert = NSAlert()
    alert.messageText = "Close this tab?"
    alert.informativeText = "A process is still running in this terminal and will be terminated."
    alert.addButton(withTitle: "Close")
    alert.addButton(withTitle: "Cancel")
    alert.beginSheetModal(for: sender) { resp in
      if resp == .alertFirstButtonReturn { sender.close() }
    }
    return false
  }

  func windowWillClose(_ notification: Notification) {
    terminate()
    titleObservation = nil
    ProgramStatusAlerts.shared.tabClosed(tabID)
    webView.configuration.userContentController.removeScriptMessageHandler(forName: "wink")
    Self.all.removeAll { $0 === self }
    onClose?()
  }

  func windowDidBecomeKey(_ notification: Notification) {
    if ready { focusTerminal() }
    ProgramStatusAlerts.shared.tabFocused(tabID)
  }

  func windowDidResignKey(_ notification: Notification) {
    if ready { call("wink.blur") }
  }
}

// MARK: - helpers

/// The web view's own Copy/Paste go through WebKit's clipboard, which doesn't
/// see hterm's selection (it lives in an inner frame). Use the native
/// pasteboard via hterm instead.
final class TerminalWebView: WKWebView {
  weak var terminal: TerminalWindowController?

  @objc func copy(_ sender: Any?) { terminal?.call("wink.copySelection") }

  @objc func paste(_ sender: Any?) {
    if let terminal, terminal.awaitingImage, let image = NSImage(pasteboard: .general) {
      terminal.pasteImage(image)
      return
    }
    if let text = NSPasteboard.general.string(forType: .string) { terminal?.call("wink.paste", text) }
  }

  override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
    switch item.action {
    case #selector(copy(_:)): return true
    case #selector(paste(_:)): return terminal?.awaitingImage == true || NSPasteboard.general.string(forType: .string) != nil
    default: return super.validateUserInterfaceItem(item)
    }
  }
}

/// Terminal size from the web side, in cells and device pixels.
private struct TermSize {
  var cols: UInt16, rows: UInt16, xpixel: UInt16, ypixel: UInt16

  init(_ body: [String: Any]) {
    func u16(_ key: String, _ fallback: Int) -> UInt16 {
      UInt16(clamping: body[key] as? Int ?? fallback)
    }
    cols = u16("cols", 80); rows = u16("rows", 24)
    xpixel = u16("xpixel", 0); ypixel = u16("ypixel", 0)
  }
}

private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
  weak var target: TerminalWindowController?
  init(_ target: TerminalWindowController) { self.target = target }
  func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
    if let body = message.body as? [String: Any] { target?.handle(body) }
  }
}

private func shellQuote(_ s: String) -> String {
  if !s.isEmpty, s.allSatisfy({ $0.isLetter || $0.isNumber || "-_./=:@,+".contains($0) }) { return s }
  return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

private func withCStrings<R>(_ strings: [String], _ body: (UnsafePointer<UnsafeMutablePointer<CChar>?>) -> R) -> R {
  var ptrs: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
  ptrs.append(nil)
  defer { ptrs.forEach { free($0) } }
  return ptrs.withUnsafeBufferPointer { body($0.baseAddress!) }
}

extension NSColor {
  /// Parses the CSS colors hterm reports: #rgb, #rrggbb, rgb(), rgba().
  convenience init?(css: String) {
    let s = css.trimmingCharacters(in: .whitespaces).lowercased()
    if s.hasPrefix("#") {
      var hex = String(s.dropFirst())
      if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
      guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return nil }
      self.init(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                blue: CGFloat(v & 0xff) / 255, alpha: 1)
      return
    }
    guard let open = s.firstIndex(of: "("), let close = s.lastIndex(of: ")") else { return nil }
    let parts = s[s.index(after: open)..<close].split(separator: ",")
      .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
    guard parts.count >= 3 else { return nil }
    self.init(srgbRed: parts[0] / 255, green: parts[1] / 255, blue: parts[2] / 255,
              alpha: parts.count > 3 ? parts[3] : 1)
  }
}
