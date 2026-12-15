// Verify that the real forkpty child can still reach the tab after exec.
import Foundation
import Darwin

var messages = [String]()
var frames = Data()
let bridge = GraphicsPipe { state, batch in
  if let state { messages.append(state) }
  if let batch { frames.append(Data(base64Encoded: batch)!) }
}!
let shell = CommandLine.arguments[1]
let script = "printf '!start\\n!live\\na=t,i=42;A' >&$WINK_GRAPHICS_FD; sleep .05; printf 'AAA\\n!end\\n' >&$WINK_GRAPHICS_FD"
let argv = [shell,"-c",script].map { (item: String) in item.withCString { strdup($0) } } + [nil]
let env = ["PATH=/usr/bin:/bin", "WINK_GRAPHICS_FD=\(bridge.writer)"].map { (item: String) in item.withCString { strdup($0) } } + [nil]
var master:Int32 = -1
let child = wink_pty_spawn(shell,argv,env,"/tmp",80,24,0,0,&master,bridge.writer)
precondition(child>0)
bridge.didSpawn()
let end = Date(timeIntervalSinceNow: 2)
while Date() < end && !messages.contains("") {
  RunLoop.current.run(until:Date(timeIntervalSinceNow:0.05))
}
close(master)
var status:Int32=0
waitpid(child,&status,0)
precondition(status==0 && messages.prefix(3).elementsEqual(["[IMG …] ","[IMG ✓] ",""]))
precondition(String(decoding:frames,as:UTF8.self)=="a=t,i=42;AAAA\n")
print("PASS PTY, split frames, tab status:",shell)
