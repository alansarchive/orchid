import SwiftUI
import AppKit

/// Colours, sizes and type shared by the SwiftUI views and the AppKit calendar grid.
enum Theme {
    static let window = NSColor(hex: "#0a2540")
    static let raised = NSColor(hex: "#0e2e4f")
    static let line = NSColor(hex: "#8fd3ff").withAlphaComponent(0.14)
    static let ink = NSColor.white
    static let mute = NSColor(hex: "#a9c3da")
    static let sky = NSColor(hex: "#8fd3ff")
    static let pink = NSColor(hex: "#ff5c8a")
    static let hour = NSColor(hex: "#ffe45c")
    static let darkInk = NSColor(hex: "#062039")

    /// Tints the clear glass of the toolbar and day pills.
    static let glass = NSColor(hex: "#123456").withAlphaComponent(0.62)

    static let gap: CGFloat = 8
    static let radius: CGFloat = 14
    static let sidebar: CGFloat = 76

    // Looking a font up is slow, and every block on the calendar needs one.
    private static var fonts: [String: NSFont] = [:]
    private static let lock = NSLock()
    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        let key = "\(size) \(weight.rawValue)"
        lock.lock(); defer { lock.unlock() }
        if let font = fonts[key] { return font }
        let font = findFont(size, weight)
        fonts[key] = font
        return font
    }
    private static func findFont(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: "Hanken Grotesk",
            .traits: [NSFontDescriptor.TraitKey.weight: weight.rawValue],
        ])
        if let font = NSFont(descriptor: descriptor, size: size), font.familyName == "Hanken Grotesk" {
            return font
        }
        return .systemFont(ofSize: size, weight: weight)
    }

    static func text(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Hanken Grotesk", fixedSize: size).weight(weight)
    }
}

extension NSColor {
    convenience init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0xCFD8E3
        self.init(srgbRed: CGFloat((value >> 16) & 0xff) / 255,
                  green: CGFloat((value >> 8) & 0xff) / 255,
                  blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }

    /// `amount` of this colour over `base`, like CSS color-mix.
    func mixed(_ amount: CGFloat, over base: NSColor) -> NSColor {
        base.blended(withFraction: amount, of: self) ?? self
    }
}

extension Color {
    static let ink = Color.white
    static let mute = Color(nsColor: Theme.mute)
    static let sky = Color(nsColor: Theme.sky)
    static let pink = Color(nsColor: Theme.pink)
    static let line = Color(nsColor: Theme.line)
    static let darkInk = Color(nsColor: Theme.darkInk)
    init(hex: String) { self.init(nsColor: NSColor(hex: hex)) }
}

/// Whether the Mac asks for less motion. GitHub's Macs do, so the demo leaves it out, or its slides couldn't be seen or timed.
enum Still { static var on: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && !DemoCalendarSource.isOn } }
