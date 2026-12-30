import SwiftUI

/// After Google made a new call: its link, ready to send to someone.
struct CallPill: View {
    let model: AppModel, event: CalendarEvent
    @State private var copied = false
    @State private var over = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "video.fill").foregroundStyle(Color.sky).padding(.leading, 10)
            Text("Google Meet for").foregroundStyle(Color.mute).fixedSize()
            Text(event.title).fontWeight(.semibold).lineLimit(1).truncationMode(.tail).frame(maxWidth: 220).fixedSize()
            PillButton(copied ? "Copied" : "Copy link", on: true) {
                guard let c = event.call else { return }
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(c.url.absoluteString, forType: .string)
                copied = true
            }
            PillButton(symbol: "xmark", help: "Dismiss") { close() }
        }
        .font(Theme.text(14)).padding(5).blueGlass(.capsule).shadow(color: .black.opacity(0.3), radius: 14, y: 4)
        .onHover { over = $0 }
        .task {
            var left = 12
            while left > 0 { try? await Task.sleep(for: .seconds(1)); if Task.isCancelled { return }; if !over { left -= copied ? 4 : 1 } }
            close()
        }
    }
    private func close() { withAnimation(Still.on ? nil : .easeOut(duration: 0.16)) { model.callReady = nil } }
}
