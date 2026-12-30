import SwiftUI

/// Where you've been: the days along the top, then each area with what got done and the time it took.
struct BackPage: View {
    let model: AppModel

    private var title: String {
        let r = Back.range(model.backOff, month: model.backMonth, today: model.today)
        if model.backMonth { return Day.date(r.lowerBound).formatted(.dateTime.month(.wide).year()) }
        return Back.short(r.lowerBound) + " \u{2013} " + Back.short(r.upperBound)
    }

    var body: some View {
        let back = Back(model, off: model.backOff, month: model.backMonth)
        GeometryReader { geo in
            let wide = geo.size.width >= 820
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    DayStrip(model: model, back: back, narrow: geo.size.width < 640)
                    if wide {
                        HStack(alignment: .top, spacing: min(64, max(28, geo.size.width * 0.04))) {
                            areas(back, wide: true)
                            side(back).frame(width: max(260, geo.size.width * 0.27))
                        }
                    } else { areas(back, wide: geo.size.width >= 600); side(back) }
                }
                .padding(EdgeInsets(top: 74, leading: 20, bottom: 40, trailing: 20))
            }
            .scrollIndicators(.never)
            .overlay(alignment: .top) { top }
        }
        .background(Color(nsColor: Theme.window))
        .clipShape(.rect(cornerRadius: Theme.radius))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(Color.line).allowsHitTesting(false))
        .onAppear { model.need(back.range) }
        .onChange(of: back.range) { model.need(back.range) }
        .accessibilityElement(children: .contain).accessibilityLabel("Back")
    }

    private var top: some View {
        HStack(spacing: 14) {
            Text(title).font(Theme.text(21, .semibold)).lineLimit(1).fixedSize().accessibilityIdentifier("back-title")
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                let first = Back.range(model.backOff, month: model.backMonth, today: model.today).lowerBound <= (model.log.first ?? model.today)
                PillButton(symbol: "chevron.left", help: "Earlier ([)") { model.moveBack(-1) }.disabled(first).opacity(first ? 0.35 : 1)
                PillButton(model.backMonth ? "This month" : "This week") { model.backOff = 0 }
                PillButton(symbol: "chevron.right", help: "Later (])") { model.moveBack(1) }.disabled(model.backOff == 0).opacity(model.backOff == 0 ? 0.35 : 1)
                Rectangle().fill(Color.sky.opacity(0.18)).frame(width: 1, height: 18).padding(.horizontal, 4)
                PillButton("Week", on: !model.backMonth, help: "Week (W)") { model.backMonth = false; model.backOff = 0 }
                PillButton("Month", on: model.backMonth, help: "Month (M)") { model.backMonth = true; model.backOff = 0 }
            }
            .padding(4).blueGlass(.capsule)
        }
        .padding(EdgeInsets(top: 10, leading: 20, bottom: 14, trailing: 10))
        // What scrolls under goes away before it reaches the title.
        .background(LinearGradient(stops: [.init(color: Color(nsColor: Theme.window), location: 0.72), .init(color: Color(nsColor: Theme.window).opacity(0), location: 1)], startPoint: .top, endPoint: .bottom))
    }

    private func areas(_ back: Back, wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 5) {
                Text("\(back.came)").fontWeight(.semibold).foregroundStyle(.white); Text("came through")
                Text("·").opacity(0.6)
                Text("\(back.fell)").fontWeight(.semibold).foregroundStyle(.white); Text("fell short")
            }
            .font(Theme.text(15)).foregroundStyle(Color.mute).accessibilityElement(children: .combine)
            let most = max(60, back.sections.map { max($0.aim, $0.minutes) }.max() ?? 0)
            ForEach(back.sections) { s in
                VStack(alignment: .leading, spacing: 0) {
                    BarRow(area: s.area, name: s.area.name, note: s.done > 0 ? "\(s.done) done" : "", planned: s.aim, minutes: s.minutes, most: most, wide: wide, strong: true).modifier(ToAhead(model: model, key: s.area.key))
                    ForEach(s.rows) { r in BackRow(row: r, color: Color(hex: s.area.color), wide: wide) { if let d = r.day { model.showWeek(of: d) } } }
                }
            }
            if !back.base.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Heading("Baseline")
                    let most = max(60, back.base.filter { $0.id != Back.rest.key }.map { max($0.planned, $0.minutes) }.max() ?? 0)
                    ForEach(back.base) { b in BarRow(area: b.area, name: b.area.name, note: "", planned: b.planned, minutes: b.minutes, most: b.id == Back.rest.key ? nil : most, wide: wide, strong: false).modifier(ToAhead(model: model, key: b.area.key)) }
                }
                .padding(.top, 6)
            }
            if !back.quiet.isEmpty {
                Text("Nothing \(model.backOff < 0 ? "then" : model.backMonth ? "this month" : "this week"): " + back.quiet.joined(separator: ", ")).font(Theme.text(14)).foregroundStyle(Color.mute).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func side(_ back: Back) -> some View {
        VStack(alignment: .leading, spacing: 30) {
            VStack(alignment: .leading, spacing: 14) {
                Heading("What came up")
                if back.notes.isEmpty { Text("Nothing noted.").font(Theme.text(15)).foregroundStyle(Color.mute) }
                ForEach(back.notes, id: \.day) { n in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Back.full(n.day)).font(Theme.text(14, .semibold))
                        ForEach(Array(n.lines.enumerated()), id: \.offset) { Text($0.element).font(Theme.text(15)).lineSpacing(3).fixedSize(horizontal: false, vertical: true) }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                Heading("Patterns")
                let p = Back.patterns(model)
                ForEach(p.words, id: \.self) { Text($0).font(Theme.text(15)).lineSpacing(3).foregroundStyle(p.faint ? Color.mute : .white).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Heading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(Theme.text(14, .semibold)).foregroundStyle(Color.mute) }
}

private struct DayStrip: View {
    let model: AppModel, back: Back, narrow: Bool
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 30), spacing: narrow ? 3 : 6), count: 7), spacing: narrow ? 3 : 6) {
            ForEach(0..<Day.weekday(back.range.lowerBound), id: \.self) { _ in Color.clear.frame(height: 1).accessibilityHidden(true) }
            ForEach(back.days, id: \.day) { d in DayTile(day: d, done: back.finished[d.day] ?? 0, today: model.today, off: d.day > model.today || d.day < (model.log.first ?? .min), narrow: narrow) { model.showWeek(of: d.day) } }
        }
    }
}

private struct DayTile: View {
    let day: Back.DaySum, done: Int, today: Int, off: Bool, narrow: Bool
    let action: () -> Void
    @State private var over = false
    private var empty: Bool { !off && day.reach == 0 }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: narrow ? 3 : 4) {
                    Text(Back.weekday.string(from: Day.date(day.day))).lineLimit(1).fixedSize()
                    Text("\(Day.calendar.component(.day, from: Day.date(day.day)))").font(Theme.text(narrow ? 14 : 16, .semibold)).fixedSize()
                        .foregroundStyle(day.day == today ? Color.darkInk : .white).padding(.horizontal, day.day == today ? (narrow ? 3 : 6) : 0)
                        .background(day.day == today ? Color.pink : .clear, in: .rect(cornerRadius: 6))
                }
                .font(Theme.text(narrow ? 12 : 14))
                if !off {
                    let part = day.reach < 1320 && day.day < today
                    Text(empty ? (narrow ? "" : "Not logged") : Clock.length(day.total) + (narrow ? "" : " logged" + (part ? ", to " + Clock.short(day.reach) : ""))).font(Theme.text(narrow ? 12 : 13)).foregroundStyle(Color.mute).lineLimit(2)
                    if done > 0 { Text(narrow ? "\(done) done" : done == 1 ? "1 task" : "\(done) tasks").font(Theme.text(narrow ? 12 : 13)).foregroundStyle(Color.mute) }
                }
            }
            .padding(.horizontal, narrow ? 6 : 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 66, maxHeight: .infinity, alignment: .topLeading)
            .background { ZStack { Color.sky.opacity(over ? 0.15 : empty ? 0 : 0.07); if empty { Stripes().stroke(Color.white.opacity(0.035), lineWidth: 5) } } }
            .clipShape(.rect(cornerRadius: 12)).contentShape(.rect(cornerRadius: 12))
            .opacity(off ? 0.45 : 1)
        }
        .buttonStyle(.plain).focusable(false).onHover { over = $0 }
        .accessibilityLabel(Back.full(day.day) + ", open in the calendar")
    }

    private struct Stripes: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path(), x = -r.height
            while x < r.width { p.move(to: CGPoint(x: x, y: r.height)); p.addLine(to: CGPoint(x: x + r.height, y: 0)); x += 15 }
            return p
        }
    }
}

/// An area's name, its time as a bar against what was planned, and the numbers.
private struct BarRow: View {
    let area: Area, name: String, note: String, planned: Int, minutes: Int
    /// The longest bar's minutes, or nil for no bar.
    let most: Int?
    let wide: Bool, strong: Bool

    var body: some View {
        let color = Color(hex: area.color)
        HStack(spacing: 14) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 4).fill(color).frame(width: 10, height: 10)
                Text(name).font(Theme.text(strong ? 15 : 14.5, strong ? .semibold : .medium)).lineLimit(1)
                if !note.isEmpty { Text(note).font(Theme.text(13)).foregroundStyle(Color.mute).fixedSize() }
            }
            .frame(width: wide ? 230 : 170, alignment: .leading)
            GeometryReader { g in
                if let most {
                    ZStack(alignment: .leading) {
                        if planned > 0 { RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.12)).strokeBorder(color.opacity(0.75), style: StrokeStyle(lineWidth: 1, dash: [3, 2])).frame(width: g.size.width * CGFloat(planned) / CGFloat(most)) }
                        if minutes > 0 { RoundedRectangle(cornerRadius: 4).fill(color).frame(width: max(3, g.size.width * CGFloat(minutes) / CGFloat(most))) }
                    }
                }
            }
            .frame(height: 10)
            HStack(spacing: 4) {
                if minutes > 0 || planned > 0 { Text(Clock.length(minutes)) }
                if planned > 0 { Text("of " + Clock.length(planned)).foregroundStyle(Color.mute) }
            }
            .font(Theme.text(14.5)).monospacedDigit().fixedSize().frame(width: 130, alignment: .trailing)
        }
        .frame(minHeight: strong ? 38 : 32)
        .accessibilityElement(children: .combine)
    }
}

private struct BackRow: View {
    let row: Back.Row, color: Color, wide: Bool
    let action: () -> Void
    @State private var over = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            mark.frame(width: 16)
            Button(action: action) {
                Text(row.title).foregroundStyle(row.kind == .slipped && !over ? Color.mute : over ? Color.sky : .white).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain).focusable(false).onHover { over = $0 }
            Text(row.when).font(Theme.text(13.5)).foregroundStyle(Color.mute).frame(width: wide ? 150 : 90, alignment: .leading)
            HStack(spacing: 4) {
                if !row.time.isEmpty { Text(row.time).foregroundStyle(row.kind == .slipped ? Color.mute : .white) }
                if !row.faint.isEmpty { Text(row.faint).foregroundStyle(Color.mute) }
            }
            .font(Theme.text(13.5)).monospacedDigit().fixedSize().frame(width: 130, alignment: .trailing)
        }
        .font(Theme.text(14.5)).padding(.vertical, 3).frame(minHeight: 30)
    }

    @ViewBuilder private var mark: some View {
        switch row.kind {
        case .done: Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Color.darkInk).frame(width: 14, height: 14).background(color, in: .circle).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
        case .open: Circle().strokeBorder(color, lineWidth: 1.5).frame(width: 14, height: 14).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
        case .log: Circle().fill(color).frame(width: 6, height: 6).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
        case .slipped: Circle().strokeBorder(color, style: StrokeStyle(lineWidth: 1.5, dash: [2.5, 2])).frame(width: 14, height: 14).opacity(0.75).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
        }
    }
}

/// An area's bar opens its page in Ahead, when it has one.
private struct ToAhead: ViewModifier {
    let model: AppModel, key: String
    @State private var over = false
    func body(content: Content) -> some View {
        if model.log.pages?[key] == nil { content } else {
            Button { model.openAhead(key) } label: { content.padding(.horizontal, 8).background(Color.sky.opacity(over ? 0.08 : 0), in: .rect(cornerRadius: 9)).padding(.horizontal, -8).contentShape(.rect) }
                .buttonStyle(.plain).focusable(false).onHover { over = $0 }.help("Where it\u{2019}s going")
        }
    }
}
