import Foundation
import Security
import CryptoKit
var refs: CFTypeRef?
guard SecItemCopyMatching([kSecClass:kSecClassIdentity,kSecReturnRef:true,kSecMatchLimit:kSecMatchLimitAll] as CFDictionary,&refs) == errSecSuccess else {fatalError("No signing identities")}
let identity = (refs as! [SecIdentity]).first {
  var cert: SecCertificate?
  guard SecIdentityCopyCertificate($0,&cert) == errSecSuccess, let cert else {return false}
  return SHA256.hash(data:SecCertificateCopyData(cert) as Data).map { String(format:"%02x",$0) }.joined() == "31fd9d70d8bd6289483b15a2e5b7e36b59ffd05bdc19079b7c91ed1fa7cff2bc"
}
guard let identity else { fatalError("Missing Wink Developer ID signing identity") }
// Explicit allowlist: never sign a whole checkout or follow symlinks out of it.
let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 4 else { fatalError("usage: swift tools/sign-plugin.swift SOURCE OUTPUT manifest.json index.html [assets...]") }
let root = URL(fileURLWithPath:args[0],isDirectory:true).resolvingSymlinksInPath().standardizedFileURL
var files = [String:Data]()
for name in args.dropFirst(2) {
  let parts = name.split(separator:"/", omittingEmptySubsequences:false)
  let url = root.appendingPathComponent(name).standardizedFileURL
  guard parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }), !name.contains("\\"), url.resolvingSymlinksInPath() == url,
        try url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true, files[name] == nil
  else { fatalError("Invalid asset: " + name) }
  files[name] = try Data(contentsOf:url)
}
guard let manifest = files["manifest.json"], let meta = try JSONSerialization.jsonObject(with:manifest) as? [String:Any],
      let entry = meta["entry"] as? String, files[entry] != nil else { fatalError("Missing manifest or entry") }
let json = JSONEncoder(); json.outputFormatting = [.sortedKeys]
let data = try json.encode(files)
guard data.count < 8*1024*1024-65536 else { fatalError("Package too large") }
var encoder: CMSEncoder?, output: CFData?
guard CMSEncoderCreate(&encoder) == noErr, let encoder,
      CMSEncoderSetSignerAlgorithm(encoder,kCMSEncoderDigestAlgorithmSHA256) == noErr,
      CMSEncoderAddSigners(encoder,identity) == noErr,
      data.withUnsafeBytes({CMSEncoderUpdateContent(encoder,$0.baseAddress!,$0.count)}) == noErr,
      CMSEncoderCopyEncodedContent(encoder,&output) == noErr, let output else {fatalError("Signing failed")}
try (output as Data).write(to:URL(fileURLWithPath:args[1]),options:.atomic)
