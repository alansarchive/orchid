import SwiftUI

/// Everything Orion knows, to read, change or take away.
struct ContextPage: View {
    let model: AppModel
    @State private var open = Memory.rules
    @State private var files: [OrionFiles.File] = []
    private static let fileName = "*files", chatName = "*chats"
    @State private var words = ""
    @State private var new = ""
    @State private var erasing = false
    @State private var removing = false
    @FocusState private var adding: Bool
    private var memory: Memory { model.memory }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > 640
            HStack(alignment: .top, spacing: 0) {
                if wide { subjects.frame(width: 210); Rectangle().fill(Color.line).frame(width: 1) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if memory.gone != nil { HStack(spacing: 4) { Text("Forgotten.").foregroundStyle(Color.mute); PillButton("Put it back") { memory.putBack() } }.padding(.bottom, 8) }
                        if let p = memory.problem { Text(p).foregroundStyle(Color(hex: "#ffd166")).padding(.bottom, 12) }
                        if !words.trimmingCharacters(in: .whitespaces).isEmpty { results } else if open == Self.fileName { fileList } else if open == Self.chatName { chatList } else if let n = memory.note(open) ?? memory.notes.first { page(n, wide: wide) } else { nothing }
                    }
                    .frame(maxWidth: 720, alignment: .leading)
                    .padding(EdgeInsets(top: 16, leading: 24, bottom: 40, trailing: 24)).frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never).id(open)
            }
            .padding(.top, 58)
            .overlay(alignment: .top) { top(wide) }
        }
        .background(Color(nsColor: Theme.window))
        .clipShape(.rect(cornerRadius: Theme.radius))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(Color.line).allowsHitTesting(false))
        .dropDestination(for: URL.self) { urls, _ in
            for u in urls where u.isFileURL { do { _ = try OrionFiles.add(u) } catch { memory.problem = error.localizedDescription } }
            files = OrionFiles.list(); go(Self.fileName); return true
        }
        .onAppear { files = OrionFiles.list(); memory.start(model.craft); memory.sync(after: 20) }
        .confirmationDialog("Erase the notes\u{2019} history?", isPresented: $erasing) {
            Button("Erase it for good", role: .destructive) { memory.eraseHistory() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The notes stay as they are now. Everything deleted or changed before can\u{2019}t be brought back. GitHub can keep hidden copies for a while.") }
        .accessibilityElement(children: .contain).accessibilityLabel("Context")
    }

    private func top(_ wide: Bool) -> some View {
        HStack(spacing: 10) {
            Text("Context").font(Theme.text(21, .semibold)).accessibilityIdentifier("context-title")
            if memory.syncing { ProgressView().controlSize(.small) }
            else if let s = memory.synced, wide { Text("Shared \(s.formatted(.relative(presentation: .named)))").font(Theme.text(12.5)).foregroundStyle(Color.mute) }
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                if !wide {
                    Menu { ForEach(memory.notes) { n in Button(n.title) { go(n.name) } }; Divider(); Button("Files") { go(Self.fileName) }; if model.beeper.ready { Button("Chats") { go(Self.chatName) } } } label: { Text(open == Self.fileName ? "Files" : open == Self.chatName ? "Chats" : memory.note(open)?.title ?? "Notes").font(Theme.text(13.5)).padding(.horizontal, 10).frame(height: 30).contentShape(.capsule) }
                        .menuStyle(.button).buttonStyle(.plain).fixedSize()
                }
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.mute)
                    TextField("Search", text: $words).textFieldStyle(.plain).frame(width: wide ? 150 : 90).accessibilityLabel("Search what Orion knows")
                }
                .padding(.horizontal, 10).frame(height: 30)
                Menu {
                    Button("Show the files in Finder") { memory.reveal() }
                    if Memory.shared { Button("Erase the history for good\u{2026}", role: .destructive) { erasing = true } }
                } label: { Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.mute).frame(width: 30, height: 30).contentShape(.circle) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("More")
            }
            .padding(4).blueGlass(.capsule)
        }
        .padding(EdgeInsets(top: 10, leading: 24, bottom: 8, trailing: 10))
    }
    private func go(_ name: String) { words = ""; new = ""; open = name; if name == Self.fileName { files = OrionFiles.list() }; if name == Self.chatName { Task { await model.beeper.refresh() } } }

    private var subjects: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(memory.notes) { n in Subject(title: n.title, count: n.lines.count, on: n.name == open && words.isEmpty) { go(n.name) } }
                Rectangle().fill(Color.line).frame(height: 1).padding(.vertical, 8).padding(.horizontal, 10)
                Subject(title: "Files", count: files.count, on: open == Self.fileName && words.isEmpty) { go(Self.fileName) }
                if model.beeper.ready { Subject(title: "Chats", count: model.beeper.chats.isEmpty ? nil : model.beeper.chats.count, on: open == Self.chatName && words.isEmpty) { go(Self.chatName) } }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Connected").font(Theme.text(12.5)).foregroundStyle(Color.mute)
                    ForEach(OrionTools.appNames, id: \.self) { a in
                        let on = model.orion.apps?.contains(a)
                        HStack(spacing: 7) { Circle().fill(on == true ? Color.sky : Color.mute.opacity(0.35)).frame(width: 6, height: 6); Text(a).font(Theme.text(13)).foregroundStyle(on == true ? .white : Color.mute) }
                            .help(on == true ? "Orion can read \(a)" : on == nil ? "Known once Orion has started" : "Connect \(a) in your Claude account, under Connectors")
                    }
                    let b = model.beeper.ready
                    HStack(spacing: 7) { Circle().fill(b ? Color.sky : Color.mute.opacity(0.35)).frame(width: 6, height: 6); Text("Beeper").font(Theme.text(13)).foregroundStyle(b ? .white : Color.mute) }
                        .help(b ? "Orion can read Beeper while it\u{2019}s open" : "Connect Beeper in Settings, under Accounts")
                }
                .padding(.horizontal, 10).padding(.top, 16)
            }
            .padding(.horizontal, 10).padding(.vertical, 12)
        }
        .scrollIndicators(.never)
    }
    private struct Subject: View {
        let title: String, count: Int?, on: Bool, go: () -> Void
        @State private var over = false
        var body: some View {
            Button(action: go) {
                HStack { Text(title).font(Theme.text(14, on ? .semibold : .regular)).lineLimit(1); Spacer(minLength: 4); Text(count.map(String.init) ?? "").font(Theme.text(12)).foregroundStyle(Color.mute).monospacedDigit() }
                    .foregroundStyle(on || over ? .white : Color.mute).padding(.horizontal, 10).frame(height: 32)
                    .background(Color.sky.opacity(on ? 0.16 : over ? 0.08 : 0), in: .rect(cornerRadius: 9)).contentShape(.rect(cornerRadius: 9))
            }
            .buttonStyle(.plain).focusable(false).onHover { over = $0 }
        }
    }

    private func page(_ n: Memory.Note, wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(n.title).font(Theme.text(18, .semibold))
                Spacer()
                if !Memory.always.contains(n.name) {
                    PillButton(symbol: "trash", help: "Delete this note") { removing = true }
                        .confirmationDialog("Delete \u{201c}\(n.title)\u{201d} and everything in it?", isPresented: $removing) {
                            Button("Delete", role: .destructive) { memory.change(.remove(n.name)); go(Memory.rules) }
                            Button("Cancel", role: .cancel) {}
                        }
                }
            }.frame(height: 30)
            if !n.about.isEmpty { Text(n.about).foregroundStyle(Color.mute).padding(.top, 2) }
            VStack(alignment: .leading, spacing: 0) { ForEach(n.lines) { FactRow(memory: memory, note: n.name, line: $0) } }.padding(.top, 12)
            HStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.mute)
                TextField("Add something Orion should know", text: $new, axis: .vertical).textFieldStyle(.plain).focused($adding).lineLimit(1...6).onSubmit { add(n.name) }.accessibilityLabel("Add to \(n.title)")
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .background(Color.sky.opacity(0.06), in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.sky.opacity(adding ? 0.45 : 0.12)).allowsHitTesting(false))
            .padding(.top, 10)
        }
    }
    private func add(_ name: String) {
        let t = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if let no = Memory.refuses(t) { memory.problem = no; return }
        memory.change(.add(name, line: Memory.made(t, source: "you"), title: nil, about: nil))
        new = ""; adding = true
    }
    private var results: some View {
        let found = memory.find(words)
        return VStack(alignment: .leading, spacing: 0) {
            if found.isEmpty { Text("Nothing with those words.").foregroundStyle(Color.mute) }
            ForEach(Array(found.prefix(200).enumerated()), id: \.offset) { i, f in
                if i == 0 || found[i - 1].note.name != f.note.name { Button(f.note.title) { go(f.note.name) }.buttonStyle(.plain).font(Theme.text(13)).foregroundStyle(Color.sky).padding(EdgeInsets(top: i == 0 ? 0 : 16, leading: 0, bottom: 4, trailing: 0)) }
                FactRow(memory: memory, note: f.note.name, line: f.line)
            }
        }
    }
    private var fileList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Files").font(Theme.text(18, .semibold)).frame(height: 30)
            Text("What you gave Orion and what it made. They\u{2019}re in the Orion folder on your Mac. Drop files here to add them.").foregroundStyle(Color.mute).padding(.top, 2).padding(.bottom, 12)
            if files.isEmpty { Text("Nothing here yet.").foregroundStyle(Color.mute) }
            ForEach(files.prefix(300)) { f in FileRow(file: f) { OrionFiles.trash(f.name); files = OrionFiles.list() } }
        }
    }
    private var chatList: some View {
        let b = model.beeper, gone = b.off.filter { o in !b.chats.contains { $0.id == o.key } }.map { Beeper.Chat(id: $0.key, title: $0.value, network: "", group: false, unread: 0, last: nil, people: []) }.sorted { $0.title < $1.title }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) { Text("Chats").font(Theme.text(18, .semibold)); if b.checking { ProgressView().controlSize(.small) } }.frame(height: 30)
            Text("Orion can read these in Beeper, and never writes in them. Turn one off to keep it to yourself.").foregroundStyle(Color.mute).padding(.top, 2).padding(.bottom, 12)
            if let p = b.problem { Text(p).foregroundStyle(Color(hex: "#ffd166")).padding(.bottom, 12) }
            ForEach(gone + b.chats) { c in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(c.title.isEmpty ? "No name" : c.title).lineLimit(1)
                        Text([c.network, c.last?.formatted(date: .abbreviated, time: .omitted) ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(Theme.text(12)).foregroundStyle(Color.mute)
                    }
                    Spacer(minLength: 0)
                    Toggle("Orion can read \(c.title)", isOn: Binding(get: { b.off[c.id] == nil }, set: { b.turn(c, on: $0) })).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Color.sky)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
            }
        }
    }
    private struct FileRow: View {
        let file: OrionFiles.File, trash: () -> Void
        @State private var over = false
        var body: some View {
            HStack(spacing: 10) {
                Image(systemName: OrionFiles.symbol(file.name)).foregroundStyle(Color.sky).frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.name).lineLimit(1).truncationMode(.middle)
                    Text(file.at.formatted(date: .abbreviated, time: .shortened) + " · " + file.size.formatted(.byteCount(style: .file))).font(Theme.text(12)).foregroundStyle(Color.mute)
                }
                Spacer(minLength: 0)
                HStack(spacing: 0) { PillButton(symbol: "folder", help: "Show in Finder") { OrionFiles.reveal(file.name) }; PillButton(symbol: "trash", help: "Move to the Trash", action: trash) }.opacity(over ? 1 : 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.sky.opacity(over ? 0.05 : 0), in: .rect(cornerRadius: 9)).contentShape(.rect)
            .onHover { over = $0 }.onTapGesture { OrionFiles.open(file.name) }
        }
    }
    private var nothing: some View {
        Text("Nothing here yet. Orion saves what it learns, and you can write things down for it too.").foregroundStyle(Color.mute)
    }
}

/// One thing it knows. A click changes it.
private struct FactRow: View {
    let memory: Memory, note: String, line: Memory.Line
    @State private var over = false
    @State private var text: String?
    @FocusState private var typing: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if text != nil {
                    TextField("", text: Binding(get: { text ?? "" }, set: { text = $0 }), axis: .vertical).textFieldStyle(.plain).focused($typing).onSubmit(save).onExitCommand { text = nil }
                } else {
                    Text(line.text).fixedSize(horizontal: false, vertical: true)
                }
                if line.date != nil { Text([line.date?.formatted(.dateTime.month(.abbreviated).day().year()), line.source].compactMap { $0 }.joined(separator: " · ")).font(Theme.text(12)).foregroundStyle(Color.mute) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PillButton(symbol: "xmark", help: "Forget this") { memory.change(.swap(note, old: line.raw, new: nil)) }.opacity(over && text == nil ? 1 : 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color.sky.opacity(text != nil ? 0.1 : over ? 0.05 : 0), in: .rect(cornerRadius: 9))
        .contentShape(.rect)
        .onHover { over = $0 }
        .onTapGesture { if text == nil { text = line.text; Task { typing = true } } }
        .onChange(of: typing) { if !typing { save() } }
    }
    private func save() {
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        text = nil
        guard !t.isEmpty, t != line.text else { return }
        if let no = Memory.refuses(t) { memory.problem = no; return }
        memory.change(.swap(note, old: line.raw, new: Memory.made(t, source: "you")))
    }
}
