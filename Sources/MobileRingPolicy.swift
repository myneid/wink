import Foundation

enum MobileRingPolicy: String, CaseIterable {
  case always, away, never

  static var current: Self {
    get { Self(rawValue: UserDefaults.standard.string(forKey: "MobileRingPolicy") ?? "") ?? .away }
    set { UserDefaults.standard.set(newValue.rawValue, forKey: "MobileRingPolicy") }
  }

  var title: String {
    switch self {
    case .always: return "Always"
    case .away: return "Only When Away"
    case .never: return "Never"
    }
  }

  func allows(idle: @autoclosure () -> TimeInterval, threshold: TimeInterval, elapsed: TimeInterval) -> Bool {
    guard elapsed >= 30 else { return false }
    switch self {
    case .always: return true
    case .away: return idle() >= threshold
    case .never: return false
    }
  }
}

/// Both event types used to share TerminalBellRings. Keep that preference
/// as a read-only fallback so upgrading never re-enables a muted source.
enum TerminalRingSource {
  case terminal, clawChat

  private var key: String {
    switch self {
    case .terminal: return "GenericTerminalBellRings"
    case .clawChat: return "ClawChatRings"
    }
  }

  func enabled(in defaults: UserDefaults = .standard) -> Bool {
    defaults.object(forKey: key) as? Bool ??
      defaults.object(forKey: "TerminalBellRings") as? Bool ?? true
  }

  func toggle(in defaults: UserDefaults = .standard) {
    defaults.set(!enabled(in: defaults), forKey: key)
  }
}
