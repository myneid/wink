import Foundation

@main struct MobileRingPolicyChecks {
  static func main() {
    func check(_ policy: MobileRingPolicy, _ idle: Double, _ elapsed: Double, _ expected: Bool) {
      precondition(policy.allows(idle: idle, threshold: 120, elapsed: elapsed) == expected)
    }
    check(.always, 0, 30, true)
    check(.always, 200, 29, false)
    check(.away, 119, .infinity, false)
    check(.away, 120, 30, true)
    check(.away, 120, 29, false)
    check(.never, 999, .infinity, false)
    for previous in [nil, true, false] as [Bool?] {
      let prefs = UserDefaults(suiteName: "wink.test." + UUID().uuidString)!
      if let previous { prefs.set(previous, forKey: "TerminalBellRings") }
      let initial = previous ?? true
      let plain = TerminalRingSource.terminal, chat = TerminalRingSource.clawChat
      precondition(plain.enabled(in: prefs) == initial && chat.enabled(in: prefs) == initial)
      plain.toggle(in: prefs)
      precondition(plain.enabled(in: prefs) != initial && chat.enabled(in: prefs) == initial)
      chat.toggle(in: prefs)
      precondition(plain.enabled(in: prefs) != initial && chat.enabled(in: prefs) != initial)
      plain.toggle(in: prefs)
      precondition(plain.enabled(in: prefs) == initial && chat.enabled(in: prefs) != initial)
      precondition(prefs.object(forKey: "TerminalBellRings") as? Bool == previous)
    }
    print("6 mobile policy and 15 source preference checks passed")
  }
}
