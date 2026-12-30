import SwiftUI

struct Suggestion: Identifiable, Hashable { var id: String; var title: String; var detail: String }

/// A field with matches right under it. Arrow keys choose, Return takes one.
struct SuggestField: View {
    let symbol: String
    let name: String
    @Binding var text: String
    let matches: [Suggestion]
    var credit: String?
    @FocusState.Binding var focused: Bool
    let pick: (Suggestion) -> Void
    var enter: () -> Void = {}
    @State private var at = 0

    private var open: Bool { focused && !matches.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol).foregroundStyle(Color.mute).frame(width: 18)
                TextField(name, text: $text).textFieldStyle(.plain).padding(.leading, 6).focused($focused)
                    .onSubmit { if open { pick(matches[min(at, matches.count - 1)]) } else { enter() } }
                    .onKeyPress(.downArrow) { guard open else { return .ignored }; at = min(at + 1, matches.count - 1); return .handled }
                    .onKeyPress(.upArrow) { guard open else { return .ignored }; at = max(at - 1, 0); return .handled }
            }
            .padding(.vertical, 6).padding(.trailing, 8)
            if open {
                Divider().overlay(Color.line)
                ForEach(Array(matches.enumerated()), id: \.element.id) { i, m in
                    Button { pick(m) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(m.title).lineLimit(1)
                            if !m.detail.isEmpty { Text(m.detail).font(Theme.text(12)).foregroundStyle(Color.mute).lineLimit(1) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 6)
                        .background(i == at ? Color.sky.opacity(0.16) : .clear).contentShape(.rect)
                    }
                    .buttonStyle(.plain).focusable(false)
                    .accessibilityLabel(m.detail.isEmpty ? m.title : "\(m.title), \(m.detail)")
                    .onHover { if $0 { at = i } }
                }
                // Google asks for its name in white, 12 points or more, wherever its places show.
                if let credit { Text(credit).font(.system(size: 12, weight: .regular)).foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 10).padding(.top, 1).padding(.bottom, 4) }
            }
        }
        .lightsUp(focused)
        .clipShape(.rect(cornerRadius: 8))
        .onChange(of: matches) { at = 0 }
    }
}

struct GuestField: View {
    let model: AppModel
    let draft: EventDraft
    let editable: Bool
    @State private var id = UUID()
    @State private var text = ""
    @FocusState private var focused: Bool

    private var matches: [Suggestion] {
        model.people.suggest(text, without: Set(draft.guests.map(\.email))).map { Suggestion(id: $0.email, title: $0.name, detail: $0.name == $0.email ? "" : $0.email) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(draft.guests) { g in
                HStack(spacing: 8) {
                    Image(systemName: "person").foregroundStyle(Color.mute).frame(width: 18).opacity(g.id == draft.guests.first?.id ? 1 : 0).padding(.trailing, 8)
                    Text(g.name).lineLimit(1).help(g.email)
                    Spacer()
                    if !draft.isNew { Text(g.status).foregroundStyle(Color.mute).font(Theme.text(12.5)) }
                    if editable, draft.inGoogle, !g.me {
                        Button { model.editDraft { $0.guests.removeAll { $0.email == g.email } } } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 20) }
                            .buttonStyle(.plain).foregroundStyle(Color.mute).focusable(false).accessibilityLabel("Remove \(g.name)")
                    }
                }
                .frame(minHeight: 28)
            }
            if editable, draft.inGoogle {
                SuggestField(symbol: draft.guests.isEmpty ? "person" : "plus", name: "Add guests", text: $text, matches: matches, focused: $focused, pick: { add($0.id, $0.title) }) {
                    if let (name, mail) = People.address(text) { add(mail, name ?? mail) }
                }
            } else if editable, !draft.guests.isEmpty {
                Text("Guests can only be invited from a Google calendar.").font(Theme.text(12.5)).foregroundStyle(Color.mute).padding(.leading, 34)
            }
        }
        // An address you typed counts when you save, also without Return.
        .onChange(of: text) {
            if text.isEmpty { Typing.open[id] = nil; return }
            Typing.open[id] = { keep in if keep, let (name, mail) = People.address(text) { add(mail, name ?? mail, stay: false) } }
        }
        .onDisappear { Typing.open[id] = nil }
    }

    private func add(_ mail: String, _ name: String, stay: Bool = true) {
        model.editDraft { d in if !d.guests.contains(where: { $0.email == mail }) { d.guests.append(Guest(name: name, email: mail)) }
            if model.meetFor.contains(d.calendarID), d.call == nil, d.location.isEmpty { d.addMeet = true }
        }
        text = ""
        if stay { focused = true }
    }
}

struct PlaceField: View {
    @Binding var text: String
    @State private var found: [Places.Place] = []
    @State private var taken: String?
    @State private var trouble: String?
    @State private var session = UUID().uuidString
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
        SuggestField(symbol: "mappin", name: "Location", text: $text,
                     matches: found.map { Suggestion(id: $0.id, title: $0.name, detail: $0.detail) }, credit: "Google Maps", focused: $focused, pick: { m in
            guard let p = found.first(where: { $0.id == m.id }) else { return }
            taken = p.full; text = p.full; found = []; session = UUID().uuidString
        })
            if focused, text.count > 2, text != taken, let trouble { Text(trouble).font(Theme.text(12.5)).foregroundStyle(Color.mute).fixedSize(horizontal: false, vertical: true) }
        }
        .task(id: text) {
            guard focused, text != taken else { found = []; return }
            // Waits for a pause in typing.
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { return }
            let new = await Places.search(text, session: session)
            if !Task.isCancelled { found = Array(new.prefix(5)); trouble = new.isEmpty ? Places.trouble : nil }
        }
    }
}
