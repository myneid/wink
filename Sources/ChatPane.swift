import Foundation

/// OSC data is untrusted. Never paste commands into a terminal, accept a
/// socket path from a report, or select a pane in a different session.
enum ChatPane {
  static func reveal(_ route: String, foreground: Int32) {
    guard let path = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux"].first(where: {
      FileManager.default.isExecutableFile(atPath: $0)
    }) else { return }
    select(route, foreground: foreground) { args in
      let process = Process(), output = Pipe()
      process.executableURL = URL(fileURLWithPath: path)
      process.arguments = ["-N"] + args
      process.standardInput = FileHandle.nullDevice
      process.standardOutput = output
      process.standardError = FileHandle.nullDevice
      do { try process.run() } catch { return nil }
      let data = output.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      return process.terminationStatus == 0 ? String(data: data, encoding: .utf8) : nil
    }
  }

  static func select(_ route: String, foreground: Int32, run: ([String]) -> String?) {
    let parts = route.components(separatedBy: "/")
    guard parts.count == 3, parts[0] == "clawchat", foreground > 0,
          let server = UInt32(parts[1]), let pane = UInt32(parts[2]),
          let clients = run(["list-clients", "-F", "#{pid} #{client_pid} #{session_id}"]) else { return }
    for line in clients.split(separator: "\n") {
      let fields = line.split(separator: " ")
      guard fields.count == 3, fields[0] == String(server), fields[1] == String(foreground),
            fields[2].first == "$", let session = UInt32(fields[2].dropFirst()) else { continue }
      let target = "$\(session)"
      guard let panes = run(["list-panes", "-s", "-t", target, "-F", "#{pane_id} #{window_id}"]) else { return }
      for pair in panes.split(separator: "\n") {
        let ids = pair.split(separator: " ")
        guard ids.count == 2, ids[0] == "%\(pane)", ids[1].first == "@",
              let window = UInt32(ids[1].dropFirst()) else { continue }
        _ = run(["select-window", "-t", "\(target):@\(window)", ";", "select-pane", "-t", "%\(pane)"])
        return
      }
    }
  }
}
