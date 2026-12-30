import SwiftUI

extension Theme {
    /// How wide the chat is, beside the sidebar's icons.
    static let chat: CGFloat = 340
}

extension AppModel {
    /// The room left of the pages: the sidebar, and the chat beside it.
    var lead: CGFloat { sidebarShown ? Theme.sidebar + (chatShown ? Theme.chat : 0) : Theme.gap }

    /// Opens the chat, or gives its field the keyboard when it's already there.
    func openChat() {
        if chatShown { orion.focus += 1; return }
        // In a small window it lies over the calendar, and there's no room for it beside a page.
        if chatFloats { place = .now }
        slide { sidebarPeek = false; sidebarShown = true; chatShown = true }
        orion.open(self)
    }
    func closeChat() {
        slide { chatShown = false }
        NSApp.keyWindow?.makeFirstResponder(nil)
    }
}

struct OrionPanel: View {
    let model: AppModel
    @FocusState private var typing: Bool
    /// The oldest ones only show when you ask for them.
    @State private var all = false
    private var orion: Orion { model.orion }
    private let most = 40

    var body: some View {
        VStack(spacing: 0) {
            head
            if orion.chat.messages.isEmpty { hello } else { talk }
            if let p = orion.problem { Text(p).font(Theme.text(13)).foregroundStyle(Color(hex: "#ffb3c6")).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.bottom, 8) }
            field
        }
        .padding(.vertical, Theme.gap)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: typing) { orion.typing = typing }
        .onChange(of: orion.focus, initial: true) {
            // Its field may only just be there.
            Task { for wait in [30, 250] { try? await Task.sleep(for: .milliseconds(wait)); if model.chatShown { typing = true } } }
        }
        .onChange(of: orion.chat.id) { all = false }
        .environment(\.openURL, OpenURLAction { url in ["https", "http", "mailto"].contains(url.scheme ?? "") ? .systemAction : .discarded })
    }

    private var head: some View {
        HStack(spacing: 2) {
            Text(Orion.name).font(Theme.text(16, .semibold)).foregroundStyle(.white)
            Spacer()
            if !orion.chats.isEmpty {
                Menu {
                    ForEach(orion.chats.reversed().prefix(30)) { c in
                        Button { orion.switchTo(c) } label: { Text(c.title); Text(c.messages.last?.at.formatted(date: .abbreviated, time: .shortened) ?? "") }
                    }
                    if !orion.chat.messages.isEmpty { Divider(); Button("Delete this chat", role: .destructive) { orion.delete(orion.chat) } }
                } label: { Image(systemName: "clock").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.mute).frame(width: 30, height: 30).contentShape(.circle) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Earlier chats").accessibilityLabel("Earlier chats")
            }
            PillButton(symbol: "square.and.pencil", help: "New chat") { orion.new() }
            PillButton(symbol: "xmark", help: "Close (Esc)") { model.closeChat() }
        }
        .padding(.leading, 14).padding(.trailing, 6).frame(height: 40)
    }

    private var hello: some View {
        VStack(alignment: .leading, spacing: 8) {
            Spacer()
            Text("What’s on your mind?").font(Theme.text(18, .semibold)).foregroundStyle(.white)
            Text("Orion sees your calendar and tasks, drafts changes for you to accept, and can read your mail, files, meetings, contacts and Craft.").foregroundStyle(Color.mute).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(.horizontal, 14).padding(.bottom, 14)
    }

    private var talk: some View {
        let list = orion.chat.messages, from = all ? 0 : max(0, list.count - most)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if from > 0 { Button("Show \(from) earlier") { all = true }.buttonStyle(.plain).foregroundStyle(Color.sky).frame(maxWidth: .infinity) }
                ForEach(list[from...]) { m in
                    if m.mine || !m.text.isEmpty || m.stopped { MessageView(message: m).equatable() }
                    if let s = m.saved { ForEach(Array(s.enumerated()), id: \.offset) { SavedRow(memory: model.memory, saved: $1) { model.openContext() } } }
                    if let d = m.drafts, !d.isEmpty { DraftCard(model: model, list: d, newest: m.id == list.last { $0.drafts?.contains { $0.state == .waiting } == true }?.id) }
                }
                if orion.busy, !orion.doing.isEmpty { Doing(text: orion.doing) }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .defaultScrollAnchor(.bottom).defaultScrollAnchor(.top, for: .alignment)
        .id(orion.chat.id)
    }

    private var field: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField("Ask \(Orion.name)", text: Bindable(orion).typed, axis: .vertical).textFieldStyle(.plain).lineLimit(1...8).focused($typing)
                .onSubmit { orion.send(model); typing = true }
                .padding(.vertical, 8).accessibilityLabel("Message to \(Orion.name)")
            let ready = orion.busy || !orion.typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            Button { orion.busy ? orion.stop() : orion.send(model) } label: {
                Image(systemName: orion.busy ? "stop.fill" : "arrow.up").font(.system(size: orion.busy ? 10 : 13, weight: .bold)).foregroundStyle(ready ? Color.darkInk : Color.mute)
                    .frame(width: 26, height: 26).background(ready ? Color.sky : Color.sky.opacity(0.12), in: .circle).contentShape(.circle)
            }
            .buttonStyle(.plain).focusable(false).disabled(!ready).help(orion.busy ? "Stop" : "Send").accessibilityLabel(orion.busy ? "Stop" : "Send").padding(.bottom, 5)
        }
        .padding(.leading, 12).padding(.trailing, 6)
        .background(Color.sky.opacity(0.08), in: .rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.sky.opacity(typing ? 0.45 : 0.18)).allowsHitTesting(false))
        .animation(.easeOut(duration: 0.15), value: typing)
        .padding(.horizontal, 10)
    }
}

/// Something Orion wrote down, so it never happens behind your back.
private struct SavedRow: View {
    let memory: Memory, saved: Orion.Saved
    let open: () -> Void
    var body: some View {
        let there = saved.raw.map { r in memory.note(saved.note)?.lines.contains { $0.raw == r } == true } ?? false
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: "text.book.closed").font(.system(size: 11)).foregroundStyle(Color.sky.opacity(there ? 1 : 0.5))
            Text((there ? "Remembered: " : "Forgotten: ") + saved.text).font(Theme.text(13)).foregroundStyle(Color.mute).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect).onTapGesture(perform: open)
            if there, let raw = saved.raw { PillButton(saved.old == nil ? "Forget" : "Undo", help: saved.old == nil ? "Forget this" : "Put the old line back") { memory.change(.swap(saved.note, old: raw, new: saved.old)) } }
            else if saved.raw == nil, let old = saved.old, memory.note(saved.note)?.lines.contains(where: { $0.raw == old }) != true { PillButton("Put back") { memory.change(.add(saved.note, line: old, title: nil, about: nil)) } }
        }
    }
}

/// What it's doing, breathing softly.
private struct Doing: View {
    let text: String
    @State private var dim = false
    var body: some View {
        Text(text + "…").foregroundStyle(Color.mute).opacity(dim ? 0.45 : 1)
            .onAppear { if !Still.on { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { dim = true } } }
    }
}

private struct MessageView: View, Equatable {
    let message: Orion.Message
    nonisolated static func == (a: Self, b: Self) -> Bool { a.message == b.message }
    var body: some View {
        if message.mine {
            Text(message.text).textSelection(.enabled).foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color.sky.opacity(0.17), in: .rect(cornerRadius: 16)).padding(.leading, 36).frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(Prose.lines(message.text).enumerated()), id: \.offset) { _, l in
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        if let m = l.mark { Text(m).foregroundStyle(Color.sky).monospacedDigit() }
                        Text(l.text).fontWeight(l.heading ? .semibold : nil).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(l.depth) * 14)
                }
                if message.stopped { Text("Stopped").font(Theme.text(12.5)).foregroundStyle(Color.mute) }
            }
            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// An answer's paragraphs and list items, with bold, italics and links in them.
enum Prose {
    struct Line { var text: AttributedString, mark: String?, heading = false, depth = 0 }
    static func lines(_ s: String) -> [Line] {
        var out: [Line] = []
        for raw in s.components(separatedBy: "\n") {
            let spaces = raw.prefix { $0 == " " }.count
            var t = raw.trimmingCharacters(in: .whitespaces), mark: String?, heading = false
            if t.isEmpty { continue }
            if let m = t.firstMatch(of: /^[-*•]\s+/) { t.removeSubrange(m.range); mark = "•" }
            else if let m = t.firstMatch(of: /^(\d{1,3})[.)]\s+/) { mark = "\(m.1)."; t.removeSubrange(m.range) }
            else if let m = t.firstMatch(of: /^#{1,6}\s+/) { t.removeSubrange(m.range); heading = true }
            out.append(Line(text: (try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(t), mark: mark, heading: heading, depth: mark == nil ? 0 : min(3, spaces / 2)))
        }
        return out
    }
}
