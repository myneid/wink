import Foundation
import UserNotifications

// EliteMail's local OSC 7501 extension. No response ever goes to a PTY.
enum MailActions {
  static let category = "elitemail.message"
  static let archive = "elitemail.archive"
  static let delete = "elitemail.delete"

  static func register() {
    let actions = [
      UNNotificationAction(identifier: archive, title: "Archive", options: [.authenticationRequired]),
      UNNotificationAction(identifier: delete, title: "Delete", options: [.destructive, .authenticationRequired])
    ]
    UNUserNotificationCenter.current().setNotificationCategories([
      UNNotificationCategory(identifier: category, actions: actions, intentIdentifiers: [], options: [])
    ])
  }

  static func socketPath(_ key: String) -> String? {
    guard key.utf8.count == 26, key.utf8.allSatisfy({ (65...90).contains($0) || (50...55).contains($0) }) else { return nil }
    let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".elitemail-alerts/alert-" + key).path
    var info = stat()
    guard lstat(path, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFSOCK else { return nil }
    return path
  }

  @discardableResult static func answer(_ key: String, _ action: String) -> Bool {
    guard let path = socketPath(key), action == archive || action == delete else { return false }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    let bytes = path.utf8CString
    guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { return false }
    withUnsafeMutableBytes(of: &addr.sun_path) { dst in bytes.withUnsafeBytes { dst.copyBytes(from: $0) } }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    var one: Int32 = 1
    guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)) == 0 else { return false }
    let result = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    var byte: UInt8 = action == archive ? 65 : 68
    return result == 0 && write(fd, &byte, 1) == 1
  }

  static func selection(_ data: Data) -> String? {
    guard let reply = try? JSONDecoder().decode([[String]].self, from: data) else { return nil }
    if reply == [["Archive"]] { return archive }
    if reply == [["Delete"]] { return delete }
    return nil
  }

  static func ask(_ key: String, preview: String, bell: Bell) -> Bool {
    let store = BellStore.shared
    guard let id = bell.bellID, let value = store.value(of: bell), BellStore.secret(of: value) != nil,
          socketPath(key) != nil else { return false }
    let form = ["questions": [["question": "EliteMail: " + preview,
        "options": [["label": "Archive"], ["label": "Delete", "description": "Move this message to Trash"]]]]] as [String: Any]
    guard let data = try? JSONSerialization.data(withJSONObject: form), data.count < 2048 else { return false }
    let proc = Process(), input = Pipe(), output = Pipe()
    proc.executableURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/ring")
    proc.arguments = ["ask", "--json", "--ttl", "300s"]
    proc.environment = ["BLINK_BELL": value, "BLINK_BELL_ID": id, "BLINK_BELL_RELAY": store.relayURL, "HOME": NSHomeDirectory()]
    proc.standardInput = input
    proc.standardOutput = output
    proc.standardError = FileHandle.nullDevice
    do { try proc.run() } catch { return false }
    DispatchQueue.global(qos: .utility).async {
      try? input.fileHandleForWriting.write(contentsOf: data)
      try? input.fileHandleForWriting.close()
      let bytes = output.fileHandleForReading.readDataToEndOfFile()
      proc.waitUntilExit()
      if proc.terminationStatus == 0, let action = selection(bytes) { answer(key, action) }
    }
    return true
  }
}
