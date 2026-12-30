import SwiftUI

/// What Orion drafted, under its answer. One yes for all of it, or one at a time.
struct DraftCard: View {
    let model: AppModel
    let list: [Proposal]
    /// Command Return belongs to the newest card.
    let newest: Bool
    private var waiting: [Proposal] { list.filter { $0.state == .waiting } }
    private var busy: Bool { list.contains { $0.state == .doing } }

    var body: some View {
        let open = !waiting.isEmpty || busy
        VStack(alignment: .leading, spacing: 0) {
            ForEach(list) { p in
                if p.id != list.first?.id { Rectangle().fill(Color.line).frame(height: 1).padding(.horizontal, 12) }
                DraftRow(model: model, p: p, alone: list.count == 1)
            }
            if open {
                HStack(spacing: 8) {
                    Button { yes() } label: {
                        Text(busy ? "Saving…" : waiting.count == 1 ? "Accept" : "Accept all \(waiting.count)").font(Theme.text(13.5, .semibold)).foregroundStyle(Color.darkInk)
                            .padding(.horizontal, 14).frame(height: 28).background(Color.sky, in: .capsule).contentShape(.capsule)
                    }
                    .buttonStyle(.plain).focusable(false).disabled(busy).opacity(busy ? 0.6 : 1).help(newest ? "Accept (⌘↩)" : "Accept")
                    .background { if newest { Button("") { yes() }.keyboardShortcut(.return, modifiers: .command).opacity(0).disabled(busy).accessibilityHidden(true) } }
                    PillButton(waiting.count > 1 ? "Dismiss all" : "Dismiss") { model.orion.dismiss(waiting.map(\.id), model) }.disabled(busy)
                }
                .padding(.horizontal, 10).padding(.top, 2).padding(.bottom, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.sky.opacity(open ? 0.08 : 0.04), in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.sky.opacity(open ? 0.5 : 0.14), style: StrokeStyle(lineWidth: 1, dash: open ? [4, 3] : [])).allowsHitTesting(false) }
        .animation(.easeOut(duration: 0.2), value: list)
    }
    private func yes() { let ids = waiting.map(\.id); Task { await model.orion.accept(ids, model) } }
}

private struct DraftRow: View {
    let model: AppModel
    let p: Proposal
    let alone: Bool
    @State private var over = false

    private var color: String {
        if p.kind.isEvent { return model.calendarColor(p.calendar ?? p.home ?? "") }
        return model.area(p.area ?? "misc").color
    }
    private var gone: Bool { p.state == .no || p.state == .undone }

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            RoundedRectangle(cornerRadius: 2).fill(Color(hex: color)).frame(width: 4).opacity(gone ? 0.35 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(word).font(Theme.text(12)).foregroundStyle(p.state == .failed ? Color(hex: "#ffb3c6") : p.state == .done ? Color.sky : Color.mute)
                Text(p.title.isEmpty ? "(no title)" : p.title).fontWeight(.semibold).foregroundStyle(gone ? Color.mute : .white).strikethrough(gone || p.kind == .removeEvent || p.kind == .dropTask).fixedSize(horizontal: false, vertical: true)
                if let n = p.now { Text(n).font(Theme.text(13)).foregroundStyle(gone ? Color.mute : .white.opacity(0.85)) }
                if let b = p.before { Text("was " + b).font(Theme.text(12.5)).foregroundStyle(Color.mute) }
                if !gone { ForEach(p.more, id: \.self) { Text($0).font(Theme.text(12.5)).foregroundStyle(Color.mute).lineLimit(6) } }
                if let n = p.note { Text(n).font(Theme.text(12.5)).foregroundStyle(p.state == .failed ? Color(hex: "#ffb3c6") : Color.mute).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if p.state == .waiting, !alone {
                small("checkmark", "Accept this one") { Task { await model.orion.accept([p.id], model) } }
                small("xmark", "Dismiss this one") { model.orion.dismiss([p.id], model) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .contentShape(.rect)
        .background(Color.sky.opacity(over && p.shownDay != nil ? 0.06 : 0))
        .onHover { over = $0 }
        // Shows it on the calendar.
        .onTapGesture { if let d = p.shownDay { model.showOnCalendar(d) } }
        .accessibilityElement(children: .contain).accessibilityLabel("\(word): \(p.title)")
    }
    private var word: String {
        switch p.state {
        case .waiting: p.does
        case .doing: "Saving…"
        case .done: "✓ " + p.does
        case .no: "Dismissed"
        case .undone: "Undone"
        case .failed: "Not done"
        }
    }
    private func small(_ s: String, _ help: String, _ go: @escaping () -> Void) -> some View {
        PillButton(symbol: s, help: help, action: go).accessibilityLabel(help).frame(width: 26, height: 26)
    }
}

extension AppModel {
    func showOnCalendar(_ day: Int) {
        place = .now
        if view == .month { show(.week) }
        selected = day; grid?.show(day)
    }
}
