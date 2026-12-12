import Foundation
import CryptoKit

@main struct BellPreviewChecks {
  static func main() throws {
    let old = Data(#"{"id":"local","name":"Test","hosts":[],"isDefault":true}"#.utf8)
    var bell = try JSONDecoder().decode(Bell.self, from: old)
    let text = "User Test ✓"
    func fields(_ body: String? = text) -> [String: Any] {
      bell.privateRingFields(title: "Work", message: body, tab: "Shell", place: "Mac")
    }
    bell.bellID = String(repeating: "0", count: 32)
    precondition(fields()["body"] as? String == "Shell\nOn Mac, via Wink")
    bell.chatPreviews = true
    precondition(fields(nil)["title"] == nil && fields("")["title"] == nil)
    let key = Data(repeating: 1, count: 32)
    let mid = Data(repeating: 0, count: 16)
    let envelope = BellStore.seal(fields(), bellID: bell.bellID!, secret: key, messageID: mid, ts: 0)!
    precondition(envelope["body"] == nil && envelope["title"] == nil)
    var ct = (envelope["ct"] as! String).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while ct.count % 4 != 0 { ct += "=" }
    let box = try ChaChaPoly.SealedBox(combined: Data(base64Encoded: ct)!)
    let clear = try ChaChaPoly.open(box, using: SymmetricKey(data: key),
      authenticating: Data("blinkbell/v1".utf8) + Data(repeating: 0, count: 40))
    let result = try JSONDecoder().decode([String:String].self, from: clear)
    precondition(result == ["title":"ClawChat — Work", "body":text])
    bell.bellID = nil
    precondition(fields()["title"] == nil)
    print("Bell preview checks passed")
  }
}
