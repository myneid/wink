import Foundation
@main struct MailActionChecks {
  static func main() {
    precondition(MailActions.selection(Data(#"[["Delete"]]"#.utf8)) == MailActions.delete)
    precondition(MailActions.selection(Data(#"[["Archive"]]"#.utf8)) == MailActions.archive)
    for bad in ["[]", "null", #"[["Delete","Archive"]]"#, #"[["Trash"]]"#] {
      precondition(MailActions.selection(Data(bad.utf8)) == nil)
    }
    precondition(!MailActions.answer("../bad", MailActions.delete))
    if CommandLine.arguments.count == 3 {
      precondition(MailActions.answer(CommandLine.arguments[1], CommandLine.arguments[2]))
    }
    print("Mail actions OK")
  }
}
