import AppKit
import Quartz
import UniformTypeIdentifiers

/// One immutable PNG snapshot per explicit menu request. No terminal file paths.
final class TerminalImageMenu: NSObject {
  private let png: Data
  private let image: NSImage
  private weak var view: NSView?
  private var preview: NSPanel?

  init?(payload: Any?, in view: NSView) {
    guard let body = payload as? [String: Any], let text = body["png"] as? String,
          text.utf8.count <= 96_000_000, let data = Data(base64Encoded: text),
          data.starts(with: [137,80,78,71,13,10,26,10]),
          let image = NSImage(data: data) else { return nil }
    self.png = data
    self.image = image
    self.view = view
  }

  func show() {
    guard let view, let window = view.window else { return }
    let menu = NSMenu()
    for (name, selector) in [("Quick Look", #selector(look)),
                             ("Copy Image", #selector(copyPNG)),
                             ("Save Image As…", #selector(save)),
                             ("Share…", #selector(share)),
                             ("Open in Preview", #selector(openPreview))] {
      menu.addItem(withTitle: name, action: selector, keyEquivalent: "").target = self
    }
    let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
    menu.popUp(positioning: nil, at: point, in: view)
  }

  @objc private func copyPNG() {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setData(png, forType: .png)
  }

  @objc private func save() {
    guard let window = view?.window else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.png]
    panel.nameFieldStringValue = "Terminal Image.png"
    panel.beginSheetModal(for: window) { [png] response in
      guard response == .OK, let url = panel.url else { return }
      do { try png.write(to: url, options: .atomic) }
      catch { NSApp.presentError(error) }
    }
  }

  @objc private func share() {
    guard let view else { return }
    NSSharingServicePicker(items: [image]).show(relativeTo: view.visibleRect, of: view, preferredEdge: .minY)
  }

  private func temporaryPNG() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
    try png.write(to: url, options: .withoutOverwriting)
    return url
  }

  @objc private func openPreview() {
    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") else {
      NSSound.beep()
      return
    }
    do {
      NSWorkspace.shared.open([try temporaryPNG()], withApplicationAt: app, configuration: .init()) { _, error in
        if let error { DispatchQueue.main.async { NSApp.presentError(error) } }
      }
    } catch { NSApp.presentError(error) }
  }

  @objc private func look() {
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
                        styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    panel.title = "Terminal Image"
    guard let content = QLPreviewView(frame: panel.contentView!.bounds, style: .normal) else { return }
    do { content.previewItem = try temporaryPNG() as NSURL }
    catch { NSApp.presentError(error); return }
    panel.contentView = content
    panel.isReleasedWhenClosed = false
    panel.center()
    panel.makeKeyAndOrderFront(nil)
    preview = panel
  }
}

/// Option-drag avoids stealing ordinary terminal selection and mouse reporting.
/// The destination asks for PNG bytes only after it accepts the drop.
final class TerminalImageDrag: NSObject, NSDraggingSource, NSFilePromiseProviderDelegate {
  private weak var view: NSView?
  private var monitor: Any?
  private var origin: NSPoint?
  private var gesture = 0

  init(view: NSView) {
    self.view = view
    super.init()
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) {
      [weak self] event in
      self?.track(event)
      return event
    }
  }

  deinit {
    if let monitor { NSEvent.removeMonitor(monitor) }
  }

  private func track(_ event: NSEvent) {
    guard let web = view as? TerminalWebView, let window = web.window, event.window === window else { return }
    let point = web.convert(event.locationInWindow, from: nil)
    if event.type != .leftMouseDragged {
      gesture &+= 1
      origin = event.type == .leftMouseDown && event.modifierFlags.contains(.option) &&
        web.visibleRect.contains(point) ? point : nil
      return
    }
    guard let start = origin, hypot(point.x-start.x, point.y-start.y) > 4 else { return }
    origin = nil
    let token = gesture
    let y = web.isFlipped ? start.y : web.bounds.height - start.y
    web.evaluateJavaScript("t.graphics?.dragPNG?.(\(start.x), \(y))") { [weak self, weak web] result, _ in
      guard let self, let web, self.gesture == token, NSEvent.pressedMouseButtons & 1 != 0,
            let text = result as? String, text.utf8.count <= 96_000_000,
            let data = Data(base64Encoded: text), let image = NSImage(data: data) else { return }
      let promise = NSFilePromiseProvider(fileType: UTType.png.identifier, delegate: self)
      promise.userInfo = data
      let item = NSDraggingItem(pasteboardWriter: promise)
      let scale = min(1, 128 / max(1, image.size.width, image.size.height))
      let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
      item.setDraggingFrame(NSRect(origin: point, size: size), contents: image)
      web.beginDraggingSession(with: [item], event: event, source: self)
    }
  }

  func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
    .copy
  }

  func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
    "Terminal Image.png"
  }

  func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                           completionHandler: @escaping (Error?) -> Void) {
    guard let data = provider.userInfo as? Data else { completionHandler(CocoaError(.fileWriteUnknown)); return }
    do { try data.write(to: url, options: .withoutOverwriting); completionHandler(nil) }
    catch { completionHandler(error) }
  }
}
