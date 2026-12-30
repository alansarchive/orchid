import SwiftUI

/// Says a new version is here, what's in it, and puts it in place.
struct UpdateCard: View {
    let model: AppModel
    private var updater: Updater { model.updater }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("A new Orchid is ready").font(Theme.text(16, .semibold))
            VStack(alignment: .leading, spacing: 5) {
                ForEach(updater.found?.notes ?? [], id: \.self) { note in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle().fill(Color.sky).frame(width: 5, height: 5).offset(y: -2)
                        Text(note).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack(spacing: 8) {
                Spacer()
                if updater.state == .installing {
                    ProgressView().controlSize(.small)
                    Text("Putting it in place").foregroundStyle(Color.mute)
                } else {
                    PillButton("Later") { withAnimation(.snappy(duration: 0.18)) { updater.asking = false } }
                    Button { updater.install { let why = await model.settle(for: 20); if why == nil { model.store.flush() }; return why } } label: {
                        Text(updater.state == .placed ? "Reopen" : "Update and reopen").font(Theme.text(13.5, .semibold)).foregroundStyle(Color.darkInk).padding(.horizontal, 14).frame(height: 30).background(Color.sky, in: .capsule).contentShape(.capsule)
                    }.buttonStyle(.plain).focusable(false)
                }
            }
            .frame(height: 30).padding(.top, 2)
        }
        .padding(18).frame(width: 360, alignment: .leading)
        .glassEffect(.regular.tint(Color(nsColor: Theme.glass)), in: .rect(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.sky.opacity(0.22)).allowsHitTesting(false))
    }
}
