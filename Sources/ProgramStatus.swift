import AppKit
import UserNotifications

// OSC 7501 program status (spec rev 0.4): programs such as coding agents say
// what they're doing (working, blocked on you, done, failed). wink.js keeps
// each tab's records and hands over the most urgent one. Wink then
//   - puts it on the tab title as a badge,
//   - notifies when a program in a tab you aren't looking at needs you,
//     finishes or fails,
//   - and, when the mobile notification policy allows it, rings the tab's
//     Blink Bell so it reaches your phone.
// A ring carries only the program name, what it needs and the host: never
// the program's own title or message, because Wink's rings are plain text.

struct ProgramStatus: Equatable {
  enum State: String { case idle, working, done, blocked, error }

  let mailReply: String?
  let route: String?
  let state: State
  let kind: String?     // blocked only: permission, question or auth
  let app: String?      // [A-Za-z0-9_.+-]{1,32}, checked in wink.js
  let title: String?
  let message: String?
  let progress: Int?

  init?(_ any: Any?) {
    guard let d = any as? [String: Any], let s = d["state"] as? String, let state = State(rawValue: s) else {
      return nil
    }
    mailReply = d["mailReply"] as? String
    route = d["id"] as? String
    self.state = state
    kind = d["kind"] as? String
    app = d["app"] as? String
    title = d["title"] as? String
    message = d["msg"] as? String
    progress = d["progress"] as? Int
  }

  /// Shown before the tab's title.
  var badge: String? {
    switch state {
    case .idle: return nil
    case .working: return progress.map { "◐ \($0)%" } ?? "◐"
    case .blocked: return "⚠︎"
    case .done: return "✓"
    case .error: return "✗"
    }
  }

  /// "claude needs permission", "make finished", …
  var headline: String {
    if mailReply != nil { return "EliteMail — New mail" }
    let who = app ?? "A program"
    switch state {
    case .blocked:
      switch kind {
      case "permission": return "\(who) needs permission"
      case "question": return "\(who) has a question"
      case "auth": return "\(who) needs you to sign in"
      default: return "\(who) needs you"
      }
    case .done: return "\(who) finished"
    case .error: return "\(who) failed"
    case .working: return "\(who) is working"
    case .idle: return "\(who) is idle"
    }
  }

  /// The Blink Bell state for this one.
  var bellState: String {
    switch state {
    case .idle: return "idle"
    case .working: return "busy"
    case .done: return "ok"
    case .blocked: return "attention"
    case .error: return "error"
    }
  }
}

/// Notifications and bell rings for program status, rate-limited per tab.
/// Also Wink's notification center delegate: without one, macOS drops every
/// banner while Wink is the frontmost app, which includes looking at another
/// Wink tab.
final class ProgramStatusAlerts: NSObject, UNUserNotificationCenterDelegate {
  static let shared = ProgramStatusAlerts()

  /// Call at launch, so a click on a notification that launched Wink lands.
  func install() {
    MailActions.register()
    UNUserNotificationCenter.current().delegate = self
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                              withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    // Terminal bells also present while their tab is focused.
    completionHandler([.banner, .list, .sound])
  }

  /// A click on a program status notification brings its tab forward.
  func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                              withCompletionHandler completionHandler: @escaping () -> Void) {
    if let key = response.notification.request.content.userInfo["mailReply"] as? String,
       response.actionIdentifier == MailActions.archive || response.actionIdentifier == MailActions.delete {
      MailActions.answer(key, response.actionIdentifier)
      completionHandler()
      return
    }
    let id = response.notification.request.content.threadIdentifier
    let route = response.notification.request.content.userInfo["chatPane"] as? String
    DispatchQueue.main.async {
      if let prefix = ["program-status-", "terminal-bell-"].first(where: { id.hasPrefix($0) }) {
        let tab = String(id.dropFirst(prefix.count))
        if let controller = TerminalWindowController.all.first(where: { $0.tabID == tab }) {
          NSApp.activate(ignoringOtherApps: true)
          controller.window?.makeKeyAndOrderFront(nil)
          if let route { controller.revealChatPane(route) }
        }
      }
      completionHandler()
    }
  }

  /// Bells ▸ Ring Bell When a Program Needs You. On unless turned off.
  var ringsEnabled: Bool {
    get { UserDefaults.standard.object(forKey: "ProgramStatusRings") as? Bool ?? true }
    set { UserDefaults.standard.set(newValue, forKey: "ProgramStatusRings") }
  }

  /// How long without keyboard or mouse input counts as away from the Mac.
  /// `defaults write sh.wink.Wink ProgramStatusAwaySeconds 300` to change.
  var awaySeconds: TimeInterval {
    let v = UserDefaults.standard.double(forKey: "ProgramStatusAwaySeconds")
    return v > 0 ? v : 120
  }

  private var lastNotification: [String: TimeInterval] = [:]
  private var lastRing: [String: TimeInterval] = [:]

  /// `tab` identifies the tab for rate limits and for replacing its
  /// notification. `focused`: the tab is in front of you.
  func report(_ status: ProgramStatus, tab: String, tabTitle: String, focused: Bool,
              bell: () -> (Bell, String?)?) {
    let now = ProcessInfo.processInfo.systemUptime
    if status.mailReply.flatMap(MailActions.socketPath) != nil || !focused && now - (lastNotification[tab] ?? -.infinity) >= 3 {
      lastNotification[tab] = now
      notify(status, tab: tab, tabTitle: tabTitle)
    }
    if ringsEnabled, MobileRingPolicy.current.allows(
         idle: idleSeconds(), threshold: awaySeconds, elapsed: now - (lastRing[tab] ?? -.infinity)),
       let (bell, remote) = bell() {
      lastRing[tab] = now
      if let key = status.mailReply, let text = status.message,
         MailActions.ask(key, preview: text, bell: bell) { return }
      ring(status, bell: bell, host: remote)
    }
  }

  /// Every BEL gets its own local notification. Only phone rings are throttled.
  func reportTerminalBell(tab: String, tabTitle: String, preview: ProgramStatus? = nil, bell: () -> (Bell, String?)?) {
    notifyTerminalBell(tab: tab, tabTitle: tabTitle, preview: preview)
    let now = ProcessInfo.processInfo.systemUptime
    let source: TerminalRingSource = preview == nil ? .terminal : .clawChat
    if source.enabled(), MobileRingPolicy.current.allows(
         idle: idleSeconds(), threshold: awaySeconds, elapsed: now - (lastRing[tab] ?? -.infinity)),
       let (bell, remote) = bell() {
      lastRing[tab] = now
      let place = remote ?? Host.current().localizedName ?? "this Mac"
      var extra = bell.privateRingFields(title: preview?.title, message: preview?.message,
                                         tab: tabTitle, place: place)
      if let remote = remote { extra["meta"] = ["host": remote] }
      BellStore.shared.send(bell, message: [
        "title": "Terminal bell", "body": "On \(place), via Wink",
        "state": "attention", "ring": true, "meta": ["source": "bel"],
      ], private: extra) { status, _ in
        if status != 202 { NSLog("wink: terminal bell ring answered \(status)") }
      }
    }
  }

  /// Drops the tab's notifications once you're looking at it.
  func tabFocused(_ tab: String) {
    let center = UNUserNotificationCenter.current()
    center.removeDeliveredNotifications(withIdentifiers: [identifier(tab)])
    let thread = bellIdentifier(tab)
    let cutoff = Date()
    center.getDeliveredNotifications { delivered in
      let ids = delivered.filter {
        $0.request.content.threadIdentifier == thread && $0.date <= cutoff
      }.map { $0.request.identifier }
      if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }
  }

  func tabClosed(_ tab: String) {
    lastNotification[tab] = nil
    lastRing[tab] = nil
    tabFocused(tab)
  }

  private func bellIdentifier(_ tab: String) -> String { "terminal-bell-" + tab }

  private func notifyTerminalBell(tab: String, tabTitle: String, preview: ProgramStatus?) {
    let center = UNUserNotificationCenter.current()
    center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
      guard granted else { return }
      let content = UNMutableNotificationContent()
      if let preview {
        content.title = "ClawChat"
        content.subtitle = preview.title ?? ""
        content.body = preview.message ?? "New reply"
        if let route = preview.route { content.userInfo = ["chatPane": route] }
      } else {
        content.title = "Terminal bell"
        content.body = tabTitle
      }
      content.threadIdentifier = self.bellIdentifier(tab)
      center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
  }

  private func identifier(_ tab: String) -> String { "program-status-" + tab }

  private func notify(_ status: ProgramStatus, tab: String, tabTitle: String) {
    let center = UNUserNotificationCenter.current()
    center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
      guard granted else { return }
      let content = UNMutableNotificationContent()
      content.title = status.headline
      content.subtitle = tabTitle
      // Already checked for control characters and bidi overrides in wink.js.
      content.body = status.message ?? status.title ?? ""
      if status.state == .blocked || status.state == .error { content.sound = .default }
      content.threadIdentifier = self.identifier(tab)
      var identifier = self.identifier(tab)
      if let key = status.mailReply, MailActions.socketPath(key) != nil {
        content.categoryIdentifier = MailActions.category
        content.userInfo["mailReply"] = key
        identifier += "-" + key
      }
      center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }
  }

  private func ring(_ status: ProgramStatus, bell: Bell, host: String?) {
    let place = host ?? Host.current().localizedName ?? "this Mac"
    var meta: [String: Any] = ["source": "osc7501", "status": status.state.rawValue]
    if let app = status.app { meta["app"] = app }
    if let kind = status.kind { meta["kind"] = kind }
    // Encrypted rings may also carry the program's own text and the host
    // Blink should reconnect to; plain rings never do.
    var extra: [String: Any] = [:]
    if let text = status.message ?? status.title, !text.isEmpty { extra["body"] = "\(text)\nOn \(place), via Wink" }
    if let host = host { extra["meta"] = ["host": host] }
    BellStore.shared.send(bell, message: [
      "title": status.headline, "body": "On \(place), via Wink",
      "state": status.bellState, "ring": true, "meta": meta,
    ], private: extra) { status, _ in
      if status != 202 { NSLog("wink: program status ring answered \(status)") }
    }
  }

  /// Seconds since the last keyboard, mouse or trackpad input anywhere.
  private func idleSeconds() -> TimeInterval {
    guard let any = CGEventType(rawValue: UInt32.max) else { return 0 }
    return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
  }
}
