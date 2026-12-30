import SwiftUI
import AppKit

/// One line of a menu made at the moment it opens.
struct RowChoice {
    var title: String, on = false, symbol: String?, color: String?, more: [RowChoice] = [], act: () -> Void = {}
    init(_ title: String, on: Bool = false, symbol: String? = nil, color: String? = nil, act: @escaping () -> Void) { self.title = title; self.on = on; self.symbol = symbol; self.color = color; self.act = act }
    init(_ title: String, more: [RowChoice]) { self.title = title; self.more = more }
    static var line: RowChoice { RowChoice("-") {} }
}

@MainActor final class RowMenu: NSObject {
    private var acts: [() -> Void] = []

    private func build(_ choices: [RowChoice]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for c in choices {
            if c.title == "-" { menu.addItem(.separator()); continue }
            let item = NSMenuItem(title: c.title, action: c.more.isEmpty ? #selector(pick(_:)) : nil, keyEquivalent: "")
            if c.more.isEmpty { item.target = self; item.tag = acts.count; item.state = c.on ? .on : .off; acts.append(c.act) } else { item.submenu = build(c.more) }
            if let s = c.symbol { item.image = NSImage(systemSymbolName: s, accessibilityDescription: nil) }
            if let hex = c.color {
                item.image = NSImage(size: NSSize(width: 10, height: 10), flipped: false) { r in NSColor(hex: hex).setFill(); NSBezierPath(ovalIn: r).fill(); return true }
            }
            menu.addItem(item)
        }
        return menu
    }
    @objc private func pick(_ item: NSMenuItem) { acts[item.tag]() }

    static func open(_ choices: [RowChoice], at point: NSPoint) {
        let me = RowMenu(), menu = me.build(choices)
        menu.appearance = NSAppearance(named: .darkAqua)
        // After the click is over, and belonging to the window, so VoiceOver finds it too.
        DispatchQueue.main.async {
            // popUp returns once it's closed, so `me` lives long enough.
            withExtendedLifetime(me) {
                if let window = NSApp.keyWindow ?? NSApp.mainWindow, let view = window.contentView {
                    _ = menu.popUp(positioning: nil, at: view.convert(window.convertPoint(fromScreen: point), from: nil), in: view)
                } else { _ = menu.popUp(positioning: nil, at: point, in: nil) }
            }
        }
    }
}

extension View {
    /// Opens a menu right under this, wherever in it you click.
    func opensMenu(_ name: String, height: CGFloat, _ menu: @escaping () -> [RowChoice]) -> some View {
        contentShape(.rect)
            .onTapGesture(coordinateSpace: .local) { p in
                let m = NSEvent.mouseLocation
                RowMenu.open(menu(), at: NSPoint(x: m.x - p.x, y: m.y - (height - p.y) - 4))
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityAddTraits(.isButton)
            .accessibilityAction { RowMenu.open(menu(), at: NSEvent.mouseLocation) }
    }
}
