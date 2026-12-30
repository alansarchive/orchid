import SwiftUI

/// After a tick: how long did it take? Your guess is one tap. Left alone, it goes away.
struct TookPill: View {
    let model: AppModel, task: OrchidTask
    @State private var text = ""
    @State private var over = false
    /// What's typed isn't a length.
    @State private var wrong = false
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Text("How long did").foregroundStyle(Color.mute)
                Text(task.title).fontWeight(.semibold).lineLimit(1).truncationMode(.tail).frame(maxWidth: 220).fixedSize()
                Text("take?").foregroundStyle(Color.mute)
            }
            .padding(.leading, 10)
            ForEach(task.minutes > 0 ? [task.minutes] : [15, 30, 60], id: \.self) { m in
                PillButton(Clock.length(m), on: task.minutes > 0, help: task.minutes > 0 ? "Your guess" : "") { close { model.took(m) } }
            }
            TextField(task.minutes > 0 ? "Other" : "min", text: $text).textFieldStyle(.plain).labelsHidden().multilineTextAlignment(.center).focused($typing)
                .frame(width: 54, height: 28).background((wrong ? Color(hex: "#ff4d6d") : .sky).opacity(typing || wrong ? 0.24 : 0.09), in: .capsule)
                .onSubmit { if let m = Clock.minutes(text) { close { model.took(m) } } else if !text.isEmpty { wrong = true; typing = true } }
                .onChange(of: text) { wrong = false }.help(wrong ? "Try 45, 1h 30 or 1:30" : "Minutes, or 1h 30")
                .onExitCommand { close { model.asking = nil } }.accessibilityLabel("Minutes it took")
            PillButton(symbol: "xmark", help: "Skip") { close { model.asking = nil } }
        }
        .font(Theme.text(14)).padding(5).blueGlass(.capsule).shadow(color: .black.opacity(0.3), radius: 14, y: 4)
        .onHover { over = $0 }
        .task {
            // It waits while you're on it.
            var left = 15
            while left > 0 { try? await Task.sleep(for: .seconds(1)); if Task.isCancelled { return }; if !over, !typing { left -= 1 } }
            close { model.asking = nil }
        }
    }
    private func close(_ then: () -> Void) { withAnimation(Still.on ? nil : .easeOut(duration: 0.16), then) }
}
