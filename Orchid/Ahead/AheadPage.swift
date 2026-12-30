import SwiftUI

/// Where you're going: every area on one page, and a page for each.
struct AheadPage: View {
    let model: AppModel
    private var ahead: Ahead { model.ahead }

    var body: some View {
        GeometryReader { geo in
            Group { if ahead.months, ahead.area == nil { MonthsAhead(model: model) } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let p = ahead.problem { Text(p).font(Theme.text(14)).foregroundStyle(Color(hex: "#ffd166")).padding(.bottom, 12) }
                    if let key = ahead.area { AreaAhead(model: model, area: ahead.find(key, model), width: geo.size.width) }
                    else { Overview(model: model, width: geo.size.width) }
                }
                .padding(EdgeInsets(top: 70, leading: 20, bottom: 40, trailing: 20))
            }
            .scrollIndicators(.never)
            // A new page starts at its top.
            .id(ahead.area)
            } }
            .overlay(alignment: .top) { top(geo.size.width) }
        }
        .background(Color(nsColor: Theme.window))
        .clipShape(.rect(cornerRadius: Theme.radius))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(Color.line).allowsHitTesting(false))
        .onAppear { model.need((model.today - 13)...model.today) }
        .accessibilityElement(children: .contain).accessibilityLabel("Ahead")
    }

    @ViewBuilder private func top(_ width: CGFloat) -> some View {
        HStack(spacing: 10) {
            if let key = ahead.area {
                let a = ahead.find(key, model), keys = ["all"] + ahead.all(model).map(\.key), i = keys.firstIndex(of: key) ?? 0
                RoundedRectangle(cornerRadius: 4).fill(Color(hex: a.color)).frame(width: 10, height: 10)
                Text(a.name).font(Theme.text(21, .semibold)).lineLimit(1).accessibilityIdentifier("ahead-title")
                Spacer(minLength: 0)
                HStack(spacing: 2) {
                    PillButton("All areas", help: "All areas (Esc)") { ahead.area = nil }
                    Bar()
                    PillButton(symbol: "chevron.left", help: "Previous area (←)") { ahead.step(-1, model) }.disabled(i == 0).opacity(i == 0 ? 0.35 : 1)
                    PillButton(symbol: "chevron.right", help: "Next area (→)") { ahead.step(1, model) }.disabled(i == keys.count - 1).opacity(i == keys.count - 1 ? 0.35 : 1)
                    Bar()
                    if width > 620, let u = model.log.pages?[key]?.link.flatMap({ URL(string: $0) }) { PillButton("Open in Craft") { NSWorkspace.shared.open(u) } }
                    PillButton("Look ahead", on: true) { ahead.start(key) }
                }
                .padding(4).blueGlass(.capsule).fixedSize()
            } else {
                Text("Ahead").font(Theme.text(21, .semibold)).accessibilityIdentifier("ahead-title")
                Spacer(minLength: 0)
                HStack(spacing: 2) {
                    PillButton("Big picture", on: !ahead.months) { ahead.months = false }
                    PillButton("Months", on: ahead.months) { ahead.months = true }
                    if ahead.months {
                        Bar()
                        PillButton(symbol: "minus", help: "Zoom out") { ahead.zoom(1 / 1.5) }.disabled(ahead.zoom <= 2.5).opacity(ahead.zoom <= 2.5 ? 0.35 : 1)
                        PillButton(symbol: "plus", help: "Zoom in") { ahead.zoom(1.5) }.disabled(ahead.zoom >= 24).opacity(ahead.zoom >= 24 ? 0.35 : 1)
                        PillButton("Today") { ahead.back += 1 }
                    } else if let key = ahead.turn(model) {
                        Bar()
                        PillButton(width > 620 ? "Look ahead: " + ahead.find(key, model).name : "Look ahead", on: true) { ahead.start(key) }
                    }
                }
                .padding(4).blueGlass(.capsule).fixedSize()
            }
        }
        .padding(EdgeInsets(top: 10, leading: 20, bottom: 14, trailing: 10))
        .background(LinearGradient(stops: [.init(color: Color(nsColor: Theme.window), location: 0.72), .init(color: Color(nsColor: Theme.window).opacity(0), location: 1)], startPoint: .top, endPoint: .bottom))
    }
    private struct Bar: View { var body: some View { Rectangle().fill(Color.sky.opacity(0.18)).frame(width: 1, height: 18).padding(.horizontal, 4) } }
}

// MARK: Every area

private struct Overview: View {
    let model: AppModel, width: CGFloat
    var body: some View {
        let recent = Back(model, range: (model.today - 13)...model.today, month: false), wide = width >= 900
        VStack(alignment: .leading, spacing: 0) {
            if model.log.pages == nil {
                Text("Your areas\u{2019} pages aren\u{2019}t set up here yet.").font(Theme.text(15)).foregroundStyle(Color.mute)
            } else {
                if wide {
                    Columns { Text("Area") } going: { Text("Where it\u{2019}s going") } horizon: { Text("On the horizon") } open: { Text("Still figuring out") } recent: { Text("Last 2 weeks") } looked: { Text("Looked ahead") }
                        .font(Theme.text(13)).foregroundStyle(Color.mute).padding(EdgeInsets(top: 4, leading: 10, bottom: 8, trailing: 10))
                    Rectangle().fill(Color.line).frame(height: 1).padding(.bottom, 6)
                }
                AreaRow(model: model, area: Ahead.everything, recent: recent, wide: wide)
                ForEach(model.ahead.groups(model), id: \.name) { g in
                    Text(g.name).font(Theme.text(13)).foregroundStyle(Color.mute).padding(EdgeInsets(top: 18, leading: 10, bottom: 5, trailing: 10))
                    ForEach(g.areas) { AreaRow(model: model, area: $0, recent: recent, wide: wide) }
                }
            }
        }
    }
}

private struct Columns<A: View, B: View, C: View, D: View, E: View, F: View>: View {
    @ViewBuilder var area: () -> A
    @ViewBuilder var going: () -> B
    @ViewBuilder var horizon: () -> C
    @ViewBuilder var open: () -> D
    @ViewBuilder var recent: () -> E
    @ViewBuilder var looked: () -> F
    var body: some View {
        Shares(shares: [0, 2.1, 1.3, 1.5, 0, 0], fixed: [200, 0, 0, 0, 104, 96]) {
            VStack(alignment: .leading, spacing: 2, content: area); VStack(alignment: .leading, spacing: 2, content: going); VStack(alignment: .leading, spacing: 2, content: horizon)
            VStack(alignment: .leading, spacing: 2, content: open); VStack(alignment: .leading, spacing: 2, content: recent); VStack(alignment: .leading, spacing: 2, content: looked)
        }
    }
}
/// Columns side by side: some with a set width, the others sharing what's left.
private struct Shares: Layout {
    let shares: [CGFloat], fixed: [CGFloat]
    private func widths(_ w: CGFloat) -> [CGFloat] {
        let left = max(0, w - fixed.reduce(0, +) - 20 * CGFloat(shares.count - 1)), sum = shares.reduce(0, +)
        return zip(shares, fixed).map { $0 > 0 ? left * $0 / sum : $1 }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 900
        return CGSize(width: w, height: zip(subviews, widths(w)).map { $0.sizeThatFits(.init(width: $1, height: nil)).height }.max() ?? 0)
    }
    func placeSubviews(in r: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = r.minX
        for (v, w) in zip(subviews, widths(r.width)) { v.place(at: CGPoint(x: x, y: r.minY), proposal: .init(width: w, height: nil)); x += w + 20 }
    }
}

private struct AreaRow: View {
    let model: AppModel, area: Area, recent: Back, wide: Bool
    @State private var over = false

    var body: some View {
        let ahead = model.ahead, w = ahead.words[area.key], all = area.key == "all"
        let next = all ? nil : ahead.next(area.key, model), look = model.log.looks?[area.key]?.last
        let time = all ? 0 : recent.days.reduce(0) { $0 + ($1.all[area.key] ?? 0) }, done = all ? 0 : recent.done.filter { $0.task.area == area.key }.count
        Button { ahead.area = area.key } label: {
            Group {
                if wide {
                    Columns { name } going: { going(w) } horizon: { horizon(next) } open: { open(w) } recent: { lately(time, done) } looked: { looked(look) }
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack { name; Spacer(); looked(look) }
                        going(w); horizon(next); open(w)
                    }
                }
            }
            .font(Theme.text(14.5)).multilineTextAlignment(.leading)
            .padding(.horizontal, 10).padding(.vertical, 11).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.sky.opacity(over ? 0.08 : 0), in: .rect(cornerRadius: 12)).contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain).focusable(false).onHover { over = $0 }
        .accessibilityElement(children: .combine).accessibilityIdentifier("ahead-" + area.key)
    }
    private var name: some View {
        HStack(spacing: 10) { RoundedRectangle(cornerRadius: 4).fill(Color(hex: area.color)).frame(width: 10, height: 10); Text(area.name).font(Theme.text(15.5, .semibold)).lineLimit(1) }
    }
    @ViewBuilder private func going(_ w: Ahead.Words?) -> some View {
        if let t = w?.going.first { Text(t).font(Theme.text(16.5)).lineLimit(2) }
        else { Text(model.ahead.loading ? "Loading\u{2026}" : "Not written yet").foregroundStyle(Color.mute.opacity(0.62)) }
    }
    @ViewBuilder private func horizon(_ s: Ahead.Stop?) -> some View {
        if let s, let t = s.lines.first { Text(t).lineLimit(2); Text(AreaAhead.when(s) + ", " + Ahead.away(s.day, model.today)).font(Theme.text(13)).foregroundStyle(Color.mute) }
    }
    @ViewBuilder private func open(_ w: Ahead.Words?) -> some View { if let t = w?.open.first { Text(t).lineLimit(2) } }
    @ViewBuilder private func lately(_ time: Int, _ done: Int) -> some View {
        if time > 0 { Text(Clock.length(time)).font(Theme.text(14)).foregroundStyle(Color.mute) }
        if done > 0 { Text(done == 1 ? "1 task done" : "\(done) tasks done").font(Theme.text(13)).foregroundStyle(Color.mute) }
    }
    @ViewBuilder private func looked(_ day: Int?) -> some View {
        if let day { Text(Ahead.away(day, model.today)).font(Theme.text(14)).foregroundStyle(model.today - day > 14 ? Color(hex: "#ffb3c8") : Color.mute) }
    }
}

// MARK: One area

private struct AreaAhead: View {
    let model: AppModel, area: Area, width: CGFloat
    @State private var past = false

    static func when(_ s: Ahead.Stop) -> String { s.wholeMonth ? Day.date(s.day).formatted(.dateTime.month(.abbreviated).year()) : Back.short(s.day) }
    private var words: Ahead.Words { model.ahead.words[area.key] ?? .init() }
    private var none: String { model.ahead.loading ? "Loading\u{2026}" : "Nothing here yet." }
    private var big: CGFloat { min(23, max(19, width * 0.0175)) }

    var body: some View {
        let w = words, all = area.key == "all", first = model.log.tasksFirst?.contains(area.key) == true
        VStack(alignment: .leading, spacing: 22) {
            if !all, !first { path }
            if all {
                sides { block("How it all fits together", w.going, big); earlier } right: { block("What\u{2019}s growing", w.horizon, 17); block("What to let go of", w.open, 17) }
            } else if first {
                sides { now(17, "What you\u{2019}re doing"); block("Still figuring out", w.open, 17); earlier } right: {
                    block("Where it\u{2019}s going", w.going, 15)
                    if !w.horizon.isEmpty { block("On the horizon", w.horizon, 15) }
                    lately
                    if let l = model.log.links?[area.key], let u = URL(string: l.url) { Link(l.title, destination: u).font(Theme.text(14)) }
                }
            } else {
                let loose = w.horizon.filter { Ahead.dated($0, today: model.today) == nil }
                sides { block("Where it\u{2019}s going", w.going, big); if !loose.isEmpty { block("Also on the horizon", loose, 17) }; block("Still figuring out", w.open, 17); earlier } right: { AimBox(model: model, area: area); now(15, "What that means now"); lately }
            }
        }
    }

    @ViewBuilder private func sides<L: View, R: View>(@ViewBuilder _ left: () -> L, @ViewBuilder right: () -> R) -> some View {
        let l = VStack(alignment: .leading, spacing: 30, content: left).frame(maxWidth: .infinity, alignment: .leading)
        let r = VStack(alignment: .leading, spacing: 30, content: right).frame(maxWidth: .infinity, alignment: .leading)
        if width >= 820 { HStack(alignment: .top, spacing: min(72, max(28, width * 0.045))) { l; r.frame(width: max(280, width * 0.36)) } } else { VStack(alignment: .leading, spacing: 30) { l; r } }
    }
    private func title(_ t: String) -> some View { Text(t).font(Theme.text(14, .semibold)).foregroundStyle(Color.mute) }
    private func block(_ t: String, _ lines: [String], _ size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: size * 0.5) {
            title(t)
            if lines.isEmpty { Text(none).font(Theme.text(15)).foregroundStyle(Color.mute) }
            ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element).font(Theme.text(size)).lineSpacing(size * 0.22).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
        }
    }

    /// The dates ahead, along a line.
    @ViewBuilder private var path: some View {
        let stops = model.ahead.path(area.key, model), color = Color(hex: area.color)
        if !stops.isEmpty {
            let at = stops.firstIndex { $0.day >= model.today } ?? stops.count
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(Array(stops.enumerated()), id: \.offset) { i, s in
                            if i == at { today(color) }
                            VStack(alignment: .leading, spacing: 3) {
                                ZStack(alignment: .leading) { Rectangle().fill(color.opacity(0.45)).frame(height: 2); Circle().fill(color).frame(width: 14, height: 14) }.padding(.bottom, 6)
                                HStack(alignment: .firstTextBaseline, spacing: 8) { Text(Self.when(s)).font(Theme.text(16, .semibold)); Text(Ahead.away(s.day, model.today)).font(Theme.text(13)).foregroundStyle(Color.mute) }.fixedSize()
                                ForEach(Array(s.lines.prefix(4).enumerated()), id: \.offset) { Text($0.element).padding(.trailing, 18).fixedSize(horizontal: false, vertical: true) }
                                if s.lines.count > 4 { Text("and \(s.lines.count - 4) more").foregroundStyle(Color.mute) }
                            }
                            .font(Theme.text(14.5)).frame(width: max(186, min(300, (width - 110) / CGFloat(stops.count))), alignment: .leading).opacity(s.day < model.today ? 0.55 : 1)
                        }
                        if at == stops.count { today(color) }
                    }
                    .padding(.vertical, 6)
                }
                .scrollIndicators(.never)
                .onAppear { if at > 0 { reader.scrollTo("today", anchor: UnitPoint(x: 0.25, y: 0)) } }
            }
        }
    }
    private func today(_ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ZStack(alignment: .leading) { Rectangle().fill(color.opacity(0.45)).frame(height: 2); RoundedRectangle(cornerRadius: 2).fill(Color.pink).frame(width: 4, height: 22).padding(.leading, 14) }.frame(height: 14).padding(.bottom, 6)
            Text("Today").font(Theme.text(13, .semibold)).foregroundStyle(Color.pink)
        }
        .frame(width: 62, alignment: .leading).id("today")
    }

    private func now(_ size: CGFloat, _ t: String) -> some View {
        let open = model.data.tasks.filter { $0.area == area.key && !$0.isDone }.sorted { ($0.due ?? $0.day ?? .max) < ($1.due ?? $1.day ?? .max) }
        return VStack(alignment: .leading, spacing: 8) {
            title(t)
            ForEach(Array(words.now.enumerated()), id: \.offset) { Text($0.element).font(Theme.text(size)).lineSpacing(3).fixedSize(horizontal: false, vertical: true) }
            VStack(spacing: 0) {
                ForEach(open) { t in
                    let d = t.due ?? t.day
                    line(t.title, d.map { (t.due != nil ? "due " : "") + ($0 == model.today ? "today" : $0 == model.today + 1 ? "tomorrow" : Back.short($0)) } ?? "", late: (d ?? .max) < model.today) { if let day = t.day { model.showWeek(of: day) } }
                }
            }
            if words.now.isEmpty, open.isEmpty { Text("No open tasks.").font(Theme.text(15)).foregroundStyle(Color.mute) }
        }
    }
    private var lately: some View {
        let b = Back(model, range: (model.today - 13)...model.today, month: true)
        let time = b.days.reduce(0) { $0 + ($1.all[area.key] ?? 0) }, done = b.done.filter { $0.task.area == area.key }
        return VStack(alignment: .leading, spacing: 8) {
            title("Last 2 weeks")
            if time > 0 { Text(Clock.length(time) + " logged").font(Theme.text(15)) }
            VStack(spacing: 0) {
                ForEach(done, id: \.task.id) { d in line(d.task.title, Back.short(d.day), late: false) { model.showWeek(of: d.day) } }
                ForEach(b.sections.first { $0.id == area.key }?.rows.filter { $0.kind == .log } ?? []) { r in line(r.title, r.when, late: false) { if let d = r.day { model.showWeek(of: d) } } }
            }
            if time == 0, done.isEmpty { Text("Nothing logged.").font(Theme.text(15)).foregroundStyle(Color.mute) }
        }
    }
    private func line(_ t: String, _ when: String, late: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                RoundedRectangle(cornerRadius: 4).fill(Color(hex: area.color)).frame(width: 10, height: 10)
                Text(t).font(Theme.text(15)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                Text(when).font(Theme.text(13)).monospacedDigit().foregroundStyle(late ? Color(hex: "#ffb3c8") : Color.mute)
            }
            .padding(.vertical, 6).contentShape(.rect)
        }
        .buttonStyle(.plain).focusable(false)
    }
    @ViewBuilder private var earlier: some View {
        if !words.past.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Button { past.toggle() } label: {
                    HStack(spacing: 6) { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).rotationEffect(.degrees(past ? 90 : 0)); Text("Earlier thoughts").font(Theme.text(14, .semibold)) }.foregroundStyle(Color.mute).contentShape(.rect)
                }
                .buttonStyle(.plain).focusable(false)
                if past { ForEach(Array(words.past.enumerated()), id: \.offset) { Text($0.element.text).font(Theme.text(15, $0.element.heading ? .semibold : .regular)).fixedSize(horizontal: false, vertical: true) } }
            }
        }
    }
}

/// Hours this week against your aim, for paid work only.
private struct AimBox: View {
    let model: AppModel, area: Area
    @State private var text = ""
    @FocusState private var typing: Bool
    var body: some View {
        if let aim = model.log.aims[area.key] {
            let done = Back(model, off: 0, month: false).days.reduce(0) { $0 + ($1.all[area.key] ?? 0) }
            VStack(alignment: .leading, spacing: 8) {
                Text("Hours this week").font(Theme.text(14, .semibold)).foregroundStyle(Color.mute)
                HStack(alignment: .firstTextBaseline, spacing: 5) { Text(Clock.length(done)).font(Theme.text(21, .semibold)); if aim.hours > 0 { Text("of " + Clock.length(Int(aim.hours * 60))).font(Theme.text(17)).foregroundStyle(Color.mute) } }
                if aim.hours > 0 {
                    GeometryReader { g in RoundedRectangle(cornerRadius: 4).fill(Color(hex: area.color)).frame(width: g.size.width * min(1, CGFloat(done) / CGFloat(aim.hours * 60))) }
                        .frame(maxWidth: 340).frame(height: 8).background(Color.sky.opacity(0.12), in: .rect(cornerRadius: 4))
                }
                HStack(spacing: 6) {
                    Text("Aim")
                    TextField("Hours", text: $text).textFieldStyle(.plain).labelsHidden().multilineTextAlignment(.center).foregroundStyle(.white).focused($typing).frame(width: 44, height: 28)
                        .background(Color.sky.opacity(typing ? 0.24 : 0.09), in: .rect(cornerRadius: 8)).onSubmit { typing = false }.accessibilityLabel("Hours a week")
                    Text("hours a week")
                }
                .font(Theme.text(14)).foregroundStyle(Color.mute)
            }
            .onAppear { text = show(aim.hours) }
            .onChange(of: typing) {
                guard !typing else { return }
                if let v = Double(text.replacingOccurrences(of: ",", with: ".")), v >= 0, v <= 60 { model.log.aims[area.key]?.hours = (v * 2).rounded() / 2 }
                text = show(model.log.aims[area.key]?.hours ?? 0)
            }
        }
    }
    private func show(_ h: Double) -> String { String(format: "%g", h) }
}

// MARK: A look ahead

/// One question at a time, over everything else. You write the answers in Craft.
struct LookAhead: View {
    let model: AppModel
    private var ahead: Ahead { model.ahead }

    var body: some View {
        let key = ahead.looking ?? "all", all = key == "all", i = ahead.question, a = ahead.find(key, model), w = ahead.words[key] ?? .init()
        let asks = all ? ["What happened this week?", "How does it all fit together right now?", "What\u{2019}s growing?", "What could you let go of?"]
                       : ["Where do you want this to go?", "What\u{2019}s changing around it?", "What are you still figuring out?", "What does that mean now, if anything?"]
        let said = all ? [[], w.going, w.horizon, w.open][i] : [w.going, w.horizon, w.open, w.now][i]
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text(a.name + (model.log.looks?[key].map { ", last looked at " + Ahead.away($0.last, model.today) } ?? "")).foregroundStyle(Color.mute)
                Spacer()
                HStack(spacing: 6) { ForEach(0..<4, id: \.self) { n in Capsule().fill(n <= i ? Color(hex: a.color) : Color.sky.opacity(0.2)).frame(width: 22, height: 4) } }.accessibilityLabel("Question \(i + 1) of 4")
                PillButton("Close", help: "Close (Esc)") { ahead.looking = nil }
            }
            .font(Theme.text(14)).padding(EdgeInsets(top: 16, leading: 90, bottom: 16, trailing: 24))
            // A lot of words scroll here; the rows above and below stay.
            GeometryReader { box in
            ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text(asks[i]).font(Theme.text(40, .light)).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("look-question")
                if all, i == 0 { week }
                else if said.isEmpty { Text(ahead.loading ? "Loading\u{2026}" : "A blank page.").font(Theme.text(17)).foregroundStyle(Color.mute) }
                else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("What you have so far").font(Theme.text(14)).foregroundStyle(Color.mute)
                        ForEach(Array(said.enumerated()), id: \.offset) { Text($0.element).font(Theme.text(19)).lineSpacing(5).fixedSize(horizontal: false, vertical: true) }
                    }
                }
            }
            .frame(maxWidth: 760, alignment: .leading).padding(.horizontal, 24).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: box.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            }
            .id(i).transition(.asymmetric(insertion: .offset(y: 14).combined(with: .opacity), removal: .identity))
            HStack(spacing: 12) {
                if i > 0 { PillButton("Back", help: "Back (←)") { go(-1) } }
                if all, i == 0 { PillButton("See the week") { ahead.looking = nil; model.backOff = 0; model.backMonth = false; model.openBack() } }
                else if let u = model.log.pages?[key]?.link.flatMap({ URL(string: $0) }) { PillButton("Write in Craft") { NSWorkspace.shared.open(u) } }
                Button { go(1) } label: { Text(i == 3 ? "Done looking" : "Next").font(Theme.text(14, .semibold)).foregroundStyle(Color.darkInk).padding(.horizontal, 18).frame(height: 36).background(Color.sky, in: .capsule).contentShape(.capsule) }
                    .buttonStyle(.plain).focusable(false)
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: "#071c33")).contentShape(.rect)
    }
    private func go(_ by: Int) { withAnimation(Still.on ? nil : .easeOut(duration: 0.22)) { ahead.move(by, model) } }
    private var week: some View {
        let b = Back(model, off: 0, month: false), time = b.days.reduce(0) { $0 + $1.total }, days = b.days.filter { $0.reach > 0 }.count
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(b.came) \(b.came == 1 ? "task" : "tasks") finished, \(Clock.length(time)) logged on \(days) \(days == 1 ? "day" : "days").")
            if b.fell > 0 { Text(b.fell == 1 ? "1 task didn\u{2019}t happen on its day." : "\(b.fell) tasks didn\u{2019}t happen on their day.") }
        }
        .font(Theme.text(19))
    }
}
