import Foundation
import Darwin

/// One unidirectional pipe per tab. No listening socket, no session token
/// in the terminal data, and no remote bytes interpreted by the shell.
final class GraphicsPipe {
  private(set) var writer: Int32 = -1
  private let source: DispatchSourceRead
  private var partial = Data()
  private var dropping = false
  private let deliver: (String?, String?) -> Void

  init?(_ deliver: @escaping (String?, String?) -> Void) {
    var fds = [Int32](repeating: -1, count: 2)
    guard pipe(&fds) == 0 else { return nil }
    let reader = fds[0]
    // Leave shell redirections 3...9 alone.
    let output = fcntl(fds[1], F_DUPFD_CLOEXEC, 20)
    close(fds[1])
    guard output >= 0 else { close(reader); return nil }
    writer = output
    _ = fcntl(reader, F_SETFD, FD_CLOEXEC)
    self.deliver = deliver
    source = DispatchSource.makeReadSource(fileDescriptor: reader, queue: .main)
    source.setEventHandler { [weak self] in self?.receive(reader) }
    source.setCancelHandler { close(reader) }
    source.resume()
  }

  func didSpawn() {
    if writer >= 0 { close(writer); writer = -1 }
  }

  private func receive(_ fd: Int32) {
    var buf = [UInt8](repeating: 0, count: 65536)
    let n = read(fd, &buf, buf.count)
    if n < 0 && (errno == EINTR || errno == EAGAIN) { return }
    guard n > 0 else { source.cancel(); deliver("", nil); return }
    partial.append(contentsOf: buf.prefix(n))
    var batch = Data()
    while let newline = partial.firstIndex(of: 10) {
      let line = partial[..<newline]
      defer { partial.removeSubrange(...newline) }
      if dropping || line.count > 16384 { dropping = false; continue }
      if line.first == 33 {
        switch String(decoding: line, as: UTF8.self) {
        case "!start": deliver("[IMG …] ", nil)
        case "!live": deliver("[IMG ✓] ", nil)
        case "!retry": deliver("[IMG retry] ", nil)
        case "!end": deliver("", nil)
        default: break
        }
      } else {
        batch.append(contentsOf: line)
        batch.append(10)
      }
    }
    if partial.count > 16384 { partial.removeAll(); dropping = true }
    if !batch.isEmpty { deliver(nil, batch.base64EncodedString()) }
  }
  deinit { didSpawn(); source.cancel() }
}
