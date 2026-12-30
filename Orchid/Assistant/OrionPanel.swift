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
        orion.dictation.leave()
        slide { chatShown = false }
        NSApp.keyWindow?.makeFirstResponder(nil)
    }
}

struct OrionPanel: View {
    let model: AppModel
    @FocusState private var typing: Bool
    /// The oldest ones only show when you ask for them.
    @State private var all = false
    /// What you're looking for in earlier chats, while you are.
    @State private var looking: String?
    @State private var over = false
    private var orion: Orion { model.orion }
    private let most = 40

    var body: some View {
        VStack(spacing: 0) {
            head
            if looking != nil { search } else if orion.chat.messages.isEmpty { hello } else { talk }
            if let p = orion.problem { Text(p).font(Theme.text(13)).foregroundStyle(Color(hex: "#ffb3c6")).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.bottom, 8) }
            DictationRow(dictation: orion.dictation).padding(.horizontal, 14)
            field
        }
        .padding(.vertical, Theme.gap)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: typing) { orion.typing = typing }
        .onChange(of: orion.focus, initial: true) {
            // Its field may only just be there.
            Task { for wait in [30, 250] { try? await Task.sleep(for: .milliseconds(wait)); if model.chatShown { type() } } }
        }
        .onChange(of: orion.chat.id) { all = false; looking = nil }
        .dropDestination(for: URL.self) { urls, _ in orion.attach(urls.filter(\.isFileURL)); return true } isTargeted: { over = $0 }
        .overlay {
            if over {
                RoundedRectangle(cornerRadius: 14).strokeBorder(Color.sky, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])).background(Color(nsColor: Theme.raised).opacity(0.8), in: .rect(cornerRadius: 14))
                    .overlay { Text("Drop it here for Orion").font(Theme.text(15, .semibold)) }.padding(8).allowsHitTesting(false)
            }
        }
        .environment(\.openURL, OpenURLAction { url in ["https", "http", "mailto"].contains(url.scheme ?? "") ? .systemAction : .discarded })
    }

    private var head: some View {
        HStack(spacing: 2) {
            Text(Orion.name).font(Theme.text(16, .semibold)).foregroundStyle(.white)
            Spacer()
            if !orion.chats.isEmpty {
                Menu {
                    Button("Search\u{2026}") { looking = "" }
                    Divider()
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

    private var search: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.mute)
                TextField("Search earlier chats", text: Binding(get: { looking ?? "" }, set: { looking = $0 })).textFieldStyle(.plain).onExitCommand { looking = nil }
                PillButton(symbol: "xmark", help: "Done") { looking = nil; orion.focus += 1 }
            }
            .padding(.leading, 12).padding(.trailing, 4).frame(height: 34).background(Color.sky.opacity(0.08), in: .capsule).padding(.horizontal, 10).padding(.vertical, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(orion.search(looking ?? "").prefix(60)) { c in
                        Button { looking = nil; orion.switchTo(c) } label: {
                            VStack(alignment: .leading, spacing: 1) { Text(c.title).lineLimit(2); Text(c.started.formatted(date: .abbreviated, time: .shortened)).font(Theme.text(12)).foregroundStyle(Color.mute) }
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 7).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func pick() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true; p.canChooseDirectories = false; p.prompt = "Attach"
        p.begin { r in if r == .OK { orion.attach(p.urls) } }
    }

    /// The cursor goes to the end. The Mac would select everything, and the next key would wipe it.
    private func type() {
        let was = typing
        typing = true
        Task {
            if !was { try? await Task.sleep(for: .milliseconds(30)) }
            if typing, let e = NSApp.keyWindow?.firstResponder as? NSTextView, e.isFieldEditor, e.string == orion.typed { e.setSelectedRange(NSRange(location: (e.string as NSString).length, length: 0)) }
        }
    }

    private var talk: some View {
        let list = orion.chat.messages, from = all ? 0 : max(0, list.count - most)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if from > 0 { Button("Show \(from) earlier") { all = true }.buttonStyle(.plain).foregroundStyle(Color.sky).frame(maxWidth: .infinity) }
                ForEach(list[from...]) { m in
                    if (m.mine && !m.text.isEmpty) || !m.text.isEmpty || m.stopped { MessageView(message: m).equatable() }
                    if let f = m.files { Chips(names: f, mine: m.mine) }
                    if let s = m.saved { ForEach(Array(s.enumerated()), id: \.offset) { SavedRow(memory: model.memory, saved: $1) { model.openContext() } } }
                    if let d = m.drafts, !d.isEmpty { DraftCard(model: model, list: d, newest: m.id == list.last { $0.drafts?.contains { $0.state == .waiting } == true }?.id) }
                }
                if orion.busy, !orion.doing.isEmpty { Doing(text: orion.doing) }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(StayAtEnd(mine: list.last { $0.mine }?.id))
        }
        .defaultScrollAnchor(.bottom).defaultScrollAnchor(.top, for: .alignment)
        .id(orion.chat.id)
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !orion.attached.isEmpty { Chips(names: orion.attached, mine: false) { n in orion.attached.removeAll { $0 == n } }.padding(.top, 8).padding(.trailing, 6) }
            line
        }
        .padding(.leading, 6).padding(.trailing, 6)
        .background(Color.sky.opacity(0.08), in: .rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.sky.opacity(typing ? 0.45 : 0.18)).allowsHitTesting(false))
        .animation(.easeOut(duration: 0.15), value: typing)
        .padding(.horizontal, 10)
    }
    private var line: some View {
        HStack(alignment: .bottom, spacing: 6) {
            PillButton(symbol: "paperclip", help: "Attach files") { pick() }.padding(.bottom, 3)
            TextField("Ask \(Orion.name)", text: Bindable(orion).typed, axis: .vertical).textFieldStyle(.plain).lineLimit(1...8).focused($typing)
                .onSubmit { if orion.dictation.on { orion.dictation.stop() } else { orion.send(model) }; type() }
                .padding(.vertical, 8).accessibilityLabel("Message to \(Orion.name)")
            MicButton(dictation: orion.dictation) { orion.dictation.press(model); type() }.padding(.bottom, 5)
            let ready = orion.busy || !orion.attached.isEmpty || !orion.typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            Button { orion.busy ? orion.stop() : orion.send(model) } label: {
                Image(systemName: orion.busy ? "stop.fill" : "arrow.up").font(.system(size: orion.busy ? 10 : 13, weight: .bold)).foregroundStyle(ready ? Color.darkInk : Color.mute)
                    .frame(width: 26, height: 26).background(ready ? Color.sky : Color.sky.opacity(0.12), in: .circle).contentShape(.circle)
            }
            .buttonStyle(.plain).focusable(false).disabled(!ready || orion.dictation.on).opacity(orion.dictation.on ? 0.4 : 1).help(orion.busy ? "Stop" : "Send").accessibilityLabel(orion.busy ? "Stop" : "Send").padding(.bottom, 5)
        }
    }
}

/// Starts and stops dictation, with a ring that follows your voice.
private struct MicButton: View {
    let dictation: Dictation, press: () -> Void
    @State private var over = false
    var body: some View {
        let on = dictation.state == .listening, wait = dictation.state == .reading || dictation.state == .fetching
        Button(action: press) {
            Image(systemName: on ? "stop.fill" : "mic.fill").font(.system(size: on ? 10 : 12, weight: .semibold))
                .foregroundStyle(on ? Color.darkInk : over ? .white : Color.mute)
                .frame(width: 26, height: 26).background(on ? Color.pink : Color.sky.opacity(over ? 0.12 : 0), in: .circle)
                .background { if on { Circle().fill(Color.pink.opacity(0.28)).scaleEffect(1.05 + 0.5 * CGFloat(dictation.loud)).animation(.linear(duration: 0.12), value: dictation.loud) } }
                .contentShape(.circle)
        }
        .buttonStyle(.plain).focusable(false).disabled(wait).opacity(wait ? 0.4 : 1).onHover { over = $0 }
        .help(on ? "Stop (\u{2318}D)" : "Dictate (\u{2318}D)").accessibilityLabel(on ? "Stop dictating" : "Dictate")
    }
}

/// What dictation is doing, over the field.
private struct DictationRow: View {
    let dictation: Dictation
    var body: some View {
        Group {
            switch dictation.state {
            case .off where dictation.canPutBack:
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text("Names fixed: " + dictation.fixes.map { "\($0.heard) \u{2192} \($0.right)" }.joined(separator: ", ")).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    PillButton("Put back", help: "The words the way they were heard") { dictation.putBack() }.fixedSize()
                }
            case .off: EmptyView()
            case .asking:
                VStack(alignment: .leading, spacing: 6) {
                    Text("Dictation listens on this Mac, so your voice never leaves it. It has to fetch its ears once, about 600 MB.").foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 4) { PillButton("Download", on: true) { dictation.fetch() }; PillButton("Not now") { dictation.notNow() } }
                }
            case .fetching:
                HStack(spacing: 7) {
                    Text(dictation.got < 0.99 ? "Fetching, \(Int(dictation.got * 100))%" : "Getting it ready, a minute at most").monospacedDigit()
                    ProgressView(value: min(1, dictation.got)).progressViewStyle(.linear).tint(Color.sky)
                    PillButton("Stop") { dictation.notNow() }.fixedSize()
                }
            case .listening: Text(dictation.ready ? "Listening. Return or \u{2318}D stops it." : "Listening. The words are on their way\u{2026}")
            case .reading: Text("Reading it once more\u{2026}")
            case .names: Text("Checking the names\u{2026}")
            }
        }
        .font(Theme.text(13)).foregroundStyle(Color.mute).frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, dictation.state == .off && !dictation.canPutBack ? 0 : 8)
    }
}

/// Files with a message. A click opens one.
private struct Chips: View {
    let names: [String], mine: Bool
    var drop: ((String) -> Void)?
    var body: some View {
        VStack(alignment: mine ? .trailing : .leading, spacing: 5) {
            ForEach(names, id: \.self) { n in
                HStack(spacing: 6) {
                    Image(systemName: OrionFiles.symbol(n)).font(.system(size: 11)).foregroundStyle(Color.sky)
                    Text(n).font(Theme.text(13)).lineLimit(1).truncationMode(.middle)
                    if let drop { Button { drop(n) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.mute).frame(width: 18, height: 18).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Take \(n) off") }
                }
                .padding(.leading, 9).padding(.trailing, drop == nil ? 10 : 4).frame(height: 28)
                .background(Color.sky.opacity(0.13), in: .capsule).contentShape(.capsule)
                .onTapGesture { OrionFiles.open(n) }
                .contextMenu { Button("Open") { OrionFiles.open(n) }; Button("Show in Finder") { OrionFiles.reveal(n) } }
            }
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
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
            if there, let raw = saved.raw { PillButton(saved.old == nil ? "Forget" : "Undo", help: saved.old == nil ? "Forget this" : "Put the old line back") { memory.change(.swap(saved.note, old: raw, new: saved.old)) }.fixedSize() }
            else if saved.raw == nil, let old = saved.old, memory.note(saved.note)?.lines.contains(where: { $0.raw == old }) != true { PillButton("Put back") { memory.change(.add(saved.note, line: old, title: nil, about: nil)) }.fixedSize() }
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

/// Keeps the chat at its newest line while answers come in and the field below grows and shrinks, until you scroll up. Your own next message brings it back.
private struct StayAtEnd: NSViewRepresentable {
    let mine: UUID?
    func makeNSView(context: Context) -> Watch { let v = Watch(); v.mine = mine; return v }
    func updateNSView(_ v: Watch, context: Context) { if v.mine != mine { v.mine = mine; v.follow = true }; v.soon() }

    final class Watch: NSView {
        var mine: UUID?, follow = true
        private var waiting = false
        private weak var scroll: NSScrollView?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard window != nil, let s = enclosingScrollView else { return }
            scroll = s
            s.contentView.postsFrameChangedNotifications = true; s.contentView.postsBoundsChangedNotifications = true; s.documentView?.postsFrameChangedNotifications = true
            let n = NotificationCenter.default
            for name in [NSScrollView.didLiveScrollNotification, NSScrollView.didEndLiveScrollNotification] { n.addObserver(self, selector: #selector(scrolled), name: name, object: s) }
            for name in [NSView.frameDidChangeNotification, NSView.boundsDidChangeNotification] { n.addObserver(self, selector: #selector(moved), name: name, object: s.contentView) }
            if let d = s.documentView { n.addObserver(self, selector: #selector(moved), name: NSView.frameDidChangeNotification, object: d) }
            soon()
        }
        private var end: CGFloat? {
            guard let s = scroll, let d = s.documentView else { return nil }
            return max(-s.contentInsets.top, d.frame.height - s.contentView.bounds.height + s.contentInsets.bottom)
        }
        /// Only your own scrolling says whether to stay.
        @objc private func scrolled() { if let s = scroll, let end { follow = s.contentView.bounds.minY >= end - 12 } }
        @objc private func moved() { soon() }
        /// Right after the layout that's going on.
        func soon() {
            guard follow, !waiting else { return }
            waiting = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                waiting = false
                guard follow, let s = scroll, let end, s.contentView.bounds.minY < end - 0.5 else { return }
                s.contentView.scroll(to: NSPoint(x: s.contentView.bounds.minX, y: end)); s.reflectScrolledClipView(s.contentView)
            }
        }
    }
}
