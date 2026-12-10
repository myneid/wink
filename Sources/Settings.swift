import AppKit

// Appearance settings. Until you change something in Wink, it follows Blink's
// theme and font size.
final class Settings {
  static let shared = Settings()
  private let d = UserDefaults.standard

  /// Bundled in Resources and loaded by wink.js. Last in every chain, so it
  /// only supplies the Nerd Font / codicon icons the main font lacks.
  static let symbolsFontFamily = "\"Symbols Nerd Font Mono\""
  static let defaultFontFamily = "ui-monospace, Menlo, monospace, " + symbolsFontFamily

  var fontSize: Int {
    get {
      let v = d.integer(forKey: "fontSize")
      return v > 0 ? v : (BlinkConfig.shared.appearance.fontSize ?? 14)
    }
    set { d.set(min(max(newValue, 8), 48), forKey: "fontSize") }
  }

  /// Blink's bundled fonts, shipped in Resources/Fonts (declared in
  /// Fonts/fonts.css). Menlo comes with macOS.
  static let bundledFonts = [
    "DejaVu Sans Mono", "Fira Code", "Iosevka", "JetBrains Mono", "Menlo", "Roboto Mono", "Source Code Pro",
  ]

  /// The font picked in View ▸ Font, else Blink's; nil means the system monospace font.
  var fontName: String? {
    get {
      if let name = d.string(forKey: "fontName") { return name.isEmpty ? nil : name }
      if let blink = BlinkConfig.shared.appearance.fontName, !blink.isEmpty { return blink }
      return nil
    }
    set {
      // A pick from the menu replaces a hand-set fontFamily.
      d.removeObject(forKey: "fontFamily")
      d.set(newValue ?? "", forKey: "fontName")
    }
  }

  /// Back to following Blink's font.
  func resetFontName() {
    d.removeObject(forKey: "fontFamily")
    d.removeObject(forKey: "fontName")
  }

  /// CSS font-family: a hand-set `fontFamily` default, else `fontName`, falling
  /// back to the system monospace font if that font isn't available.
  var fontFamily: String {
    if let custom = d.string(forKey: "fontFamily") {
      return custom.contains("Symbols Nerd Font") ? custom : custom + ", " + Self.symbolsFontFamily
    }
    if let name = fontName {
      return "\"\(name)\", " + Self.defaultFontFamily
    }
    return Self.defaultFontFamily
  }

  /// Fixed-pitch font families installed on this Mac, minus the bundled ones.
  var installedMonospaceFonts: [String] {
    let skip = Set(Self.bundledFonts + Array(Self.registeredFamilies.values)
                   + ["Symbols Nerd Font Mono", "Apple Color Emoji"])
    var families = Set<String>()
    for name in NSFontManager.shared.availableFontNames(with: .fixedPitchFontMask) ?? [] {
      guard let family = NSFont(name: name, size: 12)?.familyName,
            !family.hasPrefix("."), !skip.contains(family) else { continue }
      families.insert(family)
    }
    return families.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
  }

  /// Bundled font name -> the family AppKit registered it under. Blink's
  /// Powerline builds are named e.g. "Source Code Pro for Powerline".
  private(set) static var registeredFamilies: [String: String] = [:]

  /// AppKit font for previewing `name` in the menu, if it's available.
  static func previewFont(_ name: String, size: CGFloat) -> NSFont? {
    NSFontManager.shared.font(withFamily: registeredFamilies[name] ?? name, traits: [], weight: 5, size: size)
  }

  /// Makes the bundled fonts available to AppKit too, so the menu can preview them.
  static func registerBundledFonts(in dir: URL = Bundle.main.resourceURL!.appendingPathComponent("Fonts")) {
    let urls = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
      .filter { ["ttf", "otf", "woff2"].contains($0.pathExtension) }
    CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
    for url in urls {
      let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] ?? []
      for d in descriptors {
        guard let family = CTFontDescriptorCopyAttribute(d, kCTFontFamilyNameAttribute) as? String,
              let name = bundledFonts.first(where: { family.hasPrefix($0) }) else { continue }
        registeredFamilies[name] = family
      }
    }
  }

  /// Keep a Blink-readable copy of ~/.ssh/config in Blink's iCloud Drive.
  var shareWithBlink: Bool {
    get { d.bool(forKey: "shareWithBlink") }
    set { d.set(newValue, forKey: "shareWithBlink") }
  }

  var optionIsMeta: Bool {
    get { d.bool(forKey: "optionIsMeta") }
    set { d.set(newValue, forKey: "optionIsMeta") }
  }

  var themeName: String {
    get {
      if let name = d.string(forKey: "theme"), themes[name] != nil { return name }
      if let blink = BlinkConfig.shared.appearance.themeName, themes[blink] != nil { return blink }
      return "Default"
    }
    set { d.set(newValue, forKey: "theme") }
  }

  var themeSource: String {
    guard let url = themes[themeName] else { return "" }
    return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
  }

  /// Bundled Blink themes, then Blink's custom themes, then ~/.config/wink/themes.
  var themes: [String: URL] {
    var out: [String: URL] = [:]
    let dirs = [
      Bundle.main.resourceURL!.appendingPathComponent("Themes"),
      BlinkConfig.winkDir.appendingPathComponent("themes"),
    ]
    for dir in dirs {
      for url in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
      where url.pathExtension == "js" {
        out[url.deletingPathExtension().lastPathComponent] = url
      }
      if dir == dirs[0] {
        out.merge(BlinkConfig.shared.customThemes) { _, blink in blink }
      }
    }
    return out
  }
}
