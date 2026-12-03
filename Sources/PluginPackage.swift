import Foundation
import Security
import CryptoKit

/// Platform-neutral v1 manifest. Keep this file usable by a future iOS host.
struct PluginManifest: Decodable {
  let manifestVersion: Int
  let id: String
  let name: String
  let version: String
  let entry: String
  let permissions: [String]
}

struct PluginPackage {
  let root: URL
  let manifest: PluginManifest

  // A verified snapshot is immutable: WebKit never rereads unsigned HTML or JS.
  let signedFiles: [String: Data]?
  init(spotifyCMS bytes: Data, root: URL) throws {
    try self.init(officialCMS: bytes, expectedID: "org.blink.spotify", root: root)
  }
  init(officialCMS bytes: Data, expectedID: String, root: URL) throws {
    let invalid = Failure.invalid("Official package failed publisher or manifest verification")
    var decoder: CMSDecoder?
    guard !bytes.isEmpty, bytes.count <= 8*1024*1024, CMSDecoderCreate(&decoder) == noErr, let decoder,
          bytes.withUnsafeBytes({ CMSDecoderUpdateMessage(decoder, $0.baseAddress!, $0.count) }) == noErr,
          CMSDecoderFinalizeMessage(decoder) == noErr else { throw invalid }
    var status = CMSSignerStatus.unsigned
    var cert: SecCertificate?, content: CFData?
    guard CMSDecoderCopySignerStatus(decoder, 0, SecPolicyCreateBasicX509(), false, &status, nil, nil) == noErr,
          status == .valid, CMSDecoderCopySignerCert(decoder, 0, &cert) == noErr, let cert,
          SHA256.hash(data: SecCertificateCopyData(cert) as Data).map({ String(format:"%02x", $0) }).joined() == "31fd9d70d8bd6289483b15a2e5b7e36b59ffd05bdc19079b7c91ed1fa7cff2bc",
          CMSDecoderCopyContent(decoder, &content) == noErr, let content else { throw invalid }
    let files = try JSONDecoder().decode([String:Data].self, from: content as Data)
    guard let json = files["manifest.json"] else { throw invalid }
    manifest = try JSONDecoder().decode(PluginManifest.self, from: json)
    guard manifest.manifestVersion == 1, manifest.id == expectedID, manifest.id != "org.blink.apps",
          expectedID.range(of: #"^[a-z][a-z0-9]*(\.[a-z0-9][a-z0-9-]*)+$"#, options:.regularExpression) != nil,
          !manifest.name.isEmpty, manifest.name.count <= 100,
          Set(manifest.permissions).isSubset(of:["storage","database","spotify"]),
          !manifest.permissions.contains("spotify") || expectedID == "org.blink.spotify",
          manifest.entry.hasSuffix(".html"), files[manifest.entry] != nil,
          manifest.version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options:.regularExpression) != nil else { throw invalid }
    self.root = root; signedFiles = files
  }

  init(root: URL) throws {
    signedFiles = nil
    self.root = root.resolvingSymlinksInPath().standardizedFileURL
    let manifestURL = self.root.appendingPathComponent("manifest.json")
    let data = try Data(contentsOf: manifestURL)
    guard data.count <= 65536 else { throw Failure.invalid("Manifest too large") }
    manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
    guard manifest.manifestVersion == 1,
          manifest.id.range(of: "^[a-z][a-z0-9]*(\\.[a-z0-9][a-z0-9-]*)+$", options: .regularExpression) != nil,
          !manifest.name.isEmpty, manifest.name.count <= 100, !manifest.version.isEmpty,
          Set(manifest.permissions).isSubset(of: ["storage", "spotify", "database"]),
          manifest.entry.hasSuffix(".html") else { throw Failure.invalid("Unsupported manifest") }
    _ = try asset(manifest.entry)
  }

  func asset(_ path: String) throws -> URL {
    guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"),
          !path.split(separator: "/").contains("..") else { throw Failure.invalid("Invalid asset path") }
    let url = root.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
    guard url.path.hasPrefix(root.path + "/"),
          (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true else {
      throw Failure.invalid("Asset outside package or missing")
    }
    return url
  }

  enum Failure: LocalizedError {
    case invalid(String)
    var errorDescription: String? { if case .invalid(let reason) = self { return reason }; return nil }
  }
}
