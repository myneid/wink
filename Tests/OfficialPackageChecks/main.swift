import Foundation

struct Entry: Decodable { let id, name, version: String; let url: URL }
let catalog = URL(fileURLWithPath: CommandLine.arguments[1])
let entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: catalog))
precondition(Set(entries.map(\.id)).count == entries.count)
for entry in entries {
  let legacy = entry.id == "org.blink.spotify"
  let root = legacy ? URL(fileURLWithPath: "Tests/fixtures/SpotifyRelease-0.4.2.cms")
    : catalog.deletingLastPathComponent().appendingPathComponent("packages/" + entry.url.lastPathComponent)
  var bytes = try Data(contentsOf:root)
  let package = try PluginPackage(officialCMS:bytes, expectedID:entry.id, root:root)
  precondition(package.manifest.id == entry.id && package.manifest.name == entry.name)
  if !legacy { precondition(package.manifest.version == entry.version) }
  precondition(package.signedFiles?[package.manifest.entry] != nil)
  precondition((try? PluginPackage(officialCMS:bytes, expectedID:"org.blink.wrong", root:root)) == nil)
  if legacy { let old = try PluginPackage(spotifyCMS:bytes,root:root); precondition(old.manifest.version == "0.4.2") }
  bytes[bytes.range(of:Data("manifest.json".utf8))!.lowerBound] ^= 1
  precondition((try? PluginPackage(officialCMS:bytes, expectedID:entry.id, root:root)) == nil)
  print("PASS: \(entry.id) verified, mismatched ID and modified content rejected")
}
