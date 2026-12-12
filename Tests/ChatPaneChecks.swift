import Foundation

@main struct ChatPaneChecks {
  static func main() {
    var actions = [[String]]()
    func check(_ route: String, client: Int32 = 73) {
      ChatPane.select(route, foreground: client) { args in
        switch args.first {
        case "list-clients": return "42 73 $2\n"
        case "list-panes":
          precondition(args[3] == "$2")
          return "%7 @8\n%9 @8\n"
        default: actions.append(args); return ""
        }
      }
    }
    check("clawchat")
    check("clawchat/42/7;bad")
    check("clawchat/42/7", client: 72)
    check("clawchat/41/7")
    check("clawchat/42/6")
    precondition(actions.isEmpty)
    check("clawchat/42/7")
    precondition(actions == [["select-window","-t","$2:@8",";","select-pane","-t","%7"]])
    print("Chat pane checks passed")
  }
}
