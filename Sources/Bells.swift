import CryptoKit
import Foundation
import Security

// Blink Bell, as a sender only.
//
// Bells are made in Blink (iOS, or Blink on this Mac), which holds their keys
// and receives their rings. Wink never talks to the relay's management API:
// it keeps the `BLINK_BELL` values you paste in, puts the right one into each
// tab, and answers the shell integration's in-band query with it. Anything
// holding that value can ring the bell; that's the protocol's sender model.
//
// The value is `<token>` or `<token>.<content secret>` (standard base64, 32
// bytes). It's kept in the Keychain; the bell's name, hosts, default flag and
// Bell ID live in UserDefaults.
//
// With the Bell ID (Blink's "Copy ring Setup" adds a BLINK_BELL_ID line) and
// the content secret, rings are end-to-end encrypted the way `ring` does it;
// Bells that require encryption refuse anything else.

struct Bell: Codable, Equatable {
  var id: String
  var name: String
  var hosts: [String]
  var isDefault: Bool
  /// The relay's 32-hex Bell ID, needed to encrypt. Nil for bells added from
  /// a BLINK_BELL line alone.
  var bellID: String? = nil
  var chatPreviews: Bool? = nil

  // Pass only as private fields: BellStore.send drops these for plaintext rings.
  func privateRingFields(title: String?, message: String?, tab: String, place: String) -> [String: Any] {
    guard chatPreviews == true, bellID != nil, let message, !message.isEmpty else {
      return ["body": "\(tab)\nOn \(place), via Wink"]
    }
    let heading = title.flatMap { $0.isEmpty ? nil : "ClawChat — " + $0 } ?? "ClawChat"
    return ["title": heading, "body": message]
  }
}

final class BellStore {
  static let shared = BellStore()
  private let defaultsKey = "bells"
  private let keychainService = "sh.wink.Wink.bells"

  private(set) var bells: [Bell] = []
  /// Values read once at launch: the shell integration gives up after ~50ms,
  /// and a first Keychain read alone can take most of that.
  private var values: [String: String] = [:]

  init() {
    if let data = UserDefaults.standard.data(forKey: defaultsKey),
       let saved = try? JSONDecoder().decode([Bell].self, from: data) {
      bells = saved
    }
    for bell in bells { values[bell.id] = readKeychain(bell.id) }
  }

  /// Relay for test rings; `defaults write sh.wink.Wink BellRelay URL` for a
  /// staging or local relay. Also exported to tabs as BLINK_BELL_RELAY.
  var relayURL: String {
    UserDefaults.standard.string(forKey: "BellRelay") ?? "https://bell.blink.sh"
  }
  var isCustomRelay: Bool { UserDefaults.standard.string(forKey: "BellRelay") != nil }

  // MARK: - Values

  /// Extracts a BLINK_BELL value from what people paste: `export BLINK_BELL='…'`,
  /// `BLINK_BELL=…`, or the bare value. Nil if it isn't one.
  static func parseValue(_ text: String) -> String? {
    var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if let line = s.split(whereSeparator: \.isNewline).first(where: { $0.contains("BLINK_BELL=") }) {
      s = String(line)
    }
    if s.hasPrefix("export ") { s = String(s.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
    if s.hasPrefix("BLINK_BELL=") { s = String(s.dropFirst("BLINK_BELL=".count)) }
    s = s.trimmingCharacters(in: CharacterSet(charactersIn: "'\" "))
    return isValidValue(s) ? s : nil
  }

  /// The Bell ID from a pasted `BLINK_BELL_ID=<32 hex>` line, if any.
  static func parseBellID(_ text: String) -> String? {
    for line in text.split(whereSeparator: \.isNewline) {
      var s = line.trimmingCharacters(in: .whitespaces)
      if s.hasPrefix("export ") { s = String(s.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
      guard s.hasPrefix("BLINK_BELL_ID=") else { continue }
      let id = s.dropFirst("BLINK_BELL_ID=".count).trimmingCharacters(in: CharacterSet(charactersIn: "'\" ")).lowercased()
      return isValidBellID(id) ? id : nil
    }
    return nil
  }

  static func isValidBellID(_ id: String) -> Bool {
    id.count == 32 && id.allSatisfy { $0.isHexDigit && $0.isASCII }
  }

  /// The content secret part of a value, if it has one.
  static func secret(of value: String) -> Data? {
    let parts = value.split(separator: ".", maxSplits: 1)
    guard parts.count == 2, let key = Data(base64Encoded: String(parts[1])), key.count == 32 else { return nil }
    return key
  }

  /// Whether rings to this bell go out encrypted.
  func encrypts(_ bell: Bell) -> Bool {
    bell.bellID != nil && value(of: bell).flatMap(Self.secret(of:)) != nil
  }

  static func isValidValue(_ value: String) -> Bool {
    let parts = value.split(separator: ".", maxSplits: 1).map(String.init)
    guard let token = parts.first, token.hasPrefix("bell_"), token.count >= 20,
          token.dropFirst(5).allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return false }
    if parts.count == 2 { return Data(base64Encoded: parts[1])?.count == 32 }
    return true
  }

  static func token(of value: String) -> String {
    String(value.split(separator: ".", maxSplits: 1).first ?? "")
  }

  func value(of bell: Bell) -> String? {
    if let value = values[bell.id] { return value }
    let value = readKeychain(bell.id)
    values[bell.id] = value
    return value
  }

  private func readKeychain(_ id: String) -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService,
      kSecAttrAccount as String: id, kSecReturnData as String: true,
    ]
    var out: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
    return String(data: data, encoding: .utf8)
  }

  // MARK: - Editing

  @discardableResult
  func add(name: String, value: String, hosts: [String], isDefault: Bool, bellID: String? = nil) -> Bool {
    let bell = Bell(id: UUID().uuidString, name: name, hosts: hosts, isDefault: isDefault, bellID: bellID)
    let item: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService,
      kSecAttrAccount as String: bell.id, kSecAttrLabel as String: "Wink bell: \(name)",
      kSecValueData as String: Data(value.utf8),
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { return false }
    if isDefault { for i in bells.indices { bells[i].isDefault = false } }
    bells.append(bell)
    values[bell.id] = value
    save()
    return true
  }

  func update(_ bell: Bell) {
    guard let i = bells.firstIndex(where: { $0.id == bell.id }) else { return }
    if bell.isDefault { for j in bells.indices { bells[j].isDefault = false } }
    bells[i] = bell
    save()
  }

  func remove(_ bell: Bell) {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService,
      kSecAttrAccount as String: bell.id,
    ]
    SecItemDelete(query as CFDictionary)
    values[bell.id] = nil
    bells.removeAll { $0.id == bell.id }
    save()
  }

  private func save() {
    if let data = try? JSONEncoder().encode(bells) { UserDefaults.standard.set(data, forKey: defaultsKey) }
  }

  // MARK: - Choosing

  /// The bell for a host alias, else the default bell.
  func bell(forHost host: String?) -> Bell? {
    if let host = host?.lowercased(), !host.isEmpty,
       let match = bells.first(where: { $0.hosts.contains { $0.lowercased() == host } }) {
      return match
    }
    return bells.first(where: \.isDefault)
  }

  // MARK: - Sending

  /// Sends a message. With the bell's ID and content secret, title, body and
  /// meta are sealed (bellproto's ChaCha20-Poly1305 envelope) and only state,
  /// ring and progress travel in the clear. Otherwise it's plain JSON, the way
  /// `curl` does it, which a bell set to require encryption refuses (422).
  /// `private` holds fields to include only when encrypted, such as text a
  /// program wrote. Completes on the main queue with the HTTP status (0: no
  /// answer, -1: no value, -2: couldn't encrypt).
  func send(_ bell: Bell, message: [String: Any], private extra: [String: Any] = [:],
            completion: @escaping (Int, (reply: [String: Any]?, error: Error?)) -> Void) {
    guard let value = value(of: bell), let url = URL(string: relayURL + "/r") else {
      completion(-1, (nil, nil))
      return
    }
    var message = message
    if let id = bell.bellID, let secret = Self.secret(of: value) {
      var sealed = message.filter { ["title", "body", "meta"].contains($0.key) }
      for (k, v) in extra {
        if k == "meta", let m = v as? [String: Any] {
          sealed["meta"] = (sealed["meta"] as? [String: Any] ?? [:]).merging(m) { _, new in new }
        } else {
          sealed[k] = v
        }
      }
      guard let envelope = Self.seal(sealed, bellID: id, secret: secret) else {
        completion(-2, (nil, nil))
        return
      }
      message = message.filter { !["title", "body", "meta"].contains($0.key) }.merging(envelope) { _, new in new }
    }
    var request = URLRequest(url: url, timeoutInterval: 10)
    request.httpMethod = "POST"
    request.setValue("Bearer \(Self.token(of: value))", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try? JSONSerialization.data(withJSONObject: message)
    URLSession.shared.dataTask(with: request) { data, response, error in
      let status = (response as? HTTPURLResponse)?.statusCode ?? 0
      let reply = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
      DispatchQueue.main.async { completion(status, (reply, error)) }
    }.resume()
  }

  /// bellproto's envelope: ct = base64url(nonce ‖ ChaChaPoly(secret, fields,
  /// aad: "blinkbell/v1" ‖ bell_id ‖ message id ‖ ts big-endian)).
  static func seal(_ fields: [String: Any], bellID: String, secret: Data,
                   messageID: Data? = nil, ts: Int64? = nil) -> [String: Any]? {
    guard let bell = hexBytes(bellID), bell.count == 16,
          let plaintext = try? JSONSerialization.data(withJSONObject: fields) else { return nil }
    let mid = messageID ?? Data((0..<16).map { _ in UInt8.random(in: 0...255) })
    let ts = ts ?? Int64(Date().timeIntervalSince1970)
    var aad = Data("blinkbell/v1".utf8)
    aad.append(bell)
    aad.append(mid)
    withUnsafeBytes(of: ts.bigEndian) { aad.append(contentsOf: $0) }
    guard let box = try? ChaChaPoly.seal(plaintext, using: SymmetricKey(data: secret), authenticating: aad) else { return nil }
    return ["enc": true, "ct": base64url(box.combined), "id": base64url(mid), "ts": ts]
  }

  static func base64url(_ d: Data) -> String {
    d.base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }

  static func hexBytes(_ hex: String) -> Data? {
    guard hex.count % 2 == 0 else { return nil }
    var out = Data()
    var i = hex.startIndex
    while i < hex.endIndex {
      let j = hex.index(i, offsetBy: 2)
      guard let b = UInt8(hex[i..<j], radix: 16) else { return nil }
      out.append(b)
      i = j
    }
    return out
  }

  /// A loud test message. Completes with a short human answer.
  func testRing(_ bell: Bell, completion: @escaping (String) -> Void) {
    let host = Host.current().localizedName ?? "this Mac"
    send(bell, message: [
      "title": "Wink test ring", "body": "Sent from Wink on \(host)", "state": "ok", "ring": true,
    ]) { status, result in
      switch status {
      case -1: completion("This bell's value is missing from the Keychain.")
      case 202:
        let delivered = result.reply?["delivered"].map { "\($0)" } ?? "?"
        completion("Rung\(self.encrypts(bell) ? ", encrypted" : ""). Devices reached: \(delivered).")
      case 404: completion("The relay doesn't know this bell: it was deleted, rekeyed or purged. Copy a fresh line from Blink.")
      case -2: completion("Couldn't encrypt the ring; check the bell's ID.")
      case 422 where !self.encrypts(bell):
        completion("The bell refused a plain message: it requires encryption. In Blink, choose Copy ring Setup for this bell, then Add Bell from Clipboard in Wink to add its Bell ID.")
      case 422: completion("The bell refused the message (422).")
      case 429: completion("The bell's message quota is used up; try again later.")
      case 0: completion("Couldn't reach \(self.relayURL): \(result.error?.localizedDescription ?? "no response").")
      default: completion("The relay answered \(status).")
      }
    }
  }
}

// MARK: - Which host is a tab talking to?

enum BellHostDetection {
  /// The ssh/mosh destination of the foreground process, as typed (alias or
  /// host, without user@), or nil if the foreground isn't ssh or mosh.
  static func remoteHost(foregroundPID pid: pid_t) -> String? {
    guard let argv = ProcessArguments.of(pid), let exe = argv.first.map({ ($0 as NSString).lastPathComponent }) else {
      return nil
    }
    switch exe {
    case "ssh": return sshDestination(Array(argv.dropFirst()))
    case "mosh", "wink-mosh": return moshDestination(Array(argv.dropFirst()))
    case "mosh-client":
      // mosh hands its original arguments to mosh-client after -#.
      if let i = argv.firstIndex(of: "-#"), i + 1 < argv.count {
        return moshDestination(argv[i + 1].split(separator: " ").map(String.init))
      }
      return nil
    default: return nil
    }
  }

  /// ssh options that take a value (from ssh(1)).
  private static let sshValueOptions = Set("BbcDEeFIiJLlmOoPpQRSWw".map { "-\($0)" })

  static func sshDestination(_ args: [String]) -> String? {
    var i = 0
    while i < args.count {
      let a = args[i]
      if a == "--" { i += 1; break }
      if a.hasPrefix("-") && a.count > 1 {
        // "-p 22" takes the next word; "-p22" or "-vvv" don't.
        if a.count == 2, sshValueOptions.contains(a) { i += 2 } else { i += 1 }
        continue
      }
      return stripUser(a)
    }
    return i < args.count ? stripUser(args[i]) : nil
  }

  static func moshDestination(_ args: [String]) -> String? {
    for a in args where !a.hasPrefix("-") {
      return stripUser(a) // mosh options are --name=value, so the first word is the host
    }
    return nil
  }

  private static func stripUser(_ s: String) -> String {
    var host = s
    if let at = host.lastIndex(of: "@") { host = String(host[host.index(after: at)...]) }
    if host.hasPrefix("ssh://") { host = String(host.dropFirst(6)) }
    return host
  }
}
