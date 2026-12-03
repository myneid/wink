import Foundation
let url = URL(fileURLWithPath:CommandLine.arguments[1])
var data = try Data(contentsOf:url)
let p = try PluginPackage(spotifyCMS:data,root:url)
precondition(p.manifest.version == "0.4.1" && p.signedFiles?["app.js"] != nil)
let i = data.range(of:Data("manifest.json".utf8))!.lowerBound
data[i] ^= 1
precondition((try? PluginPackage(spotifyCMS:data,root:url)) == nil)
print("Verified official release; modified content rejected")
