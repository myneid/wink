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
    print("6 mobile ring checks passed")
  }
}
